import Foundation
import AVFoundation
import Photos
import UIKit
import Combine

enum CameraPermissionState {
    case unknown
    case authorized
    case denied
}

enum CaptureState: Equatable {
    case idle
    case countdown(remaining: Int)
    case capturing(elapsed: Double, total: Double, frames: Int)
    case processing
}

/// Manages the iPhone 13 AVFoundation capture session, custom long-exposure shutter/ISO control,
/// Metal GPU frame stacking, instant non-night Macro photo capture, and Photos saving.
final class CameraManager: NSObject, ObservableObject {
    // MARK: - Published UI State
    @Published var permissionState: CameraPermissionState = .unknown
    @Published var captureState: CaptureState = .idle
    @Published var settings = CaptureSettings()
    @Published var livePreviewImage: UIImage?
    @Published var lastCapturedImage: UIImage?
    @Published var statusBanner: String?
    @Published var focusPointOfInterest: CGPoint?
    @Published var sensorMinISO: Float = 34
    @Published var sensorMaxISO: Float = 3072
    @Published var activePerFrameDurationText: String = "1.0s"
    @Published var shutterFlashActive: Bool = false

    // MARK: - AVFoundation
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.night60.sessionQueue", qos: .userInitiated)
    private let videoQueue = DispatchQueue(label: "com.night60.videoQueue", qos: .userInitiated)
    private var videoInput: AVCaptureDeviceInput?
    private let videoOutput = AVCaptureVideoDataOutput()
    private let photoOutput = AVCapturePhotoOutput()
    private var currentDevice: AVCaptureDevice?

    // MARK: - Stacking & Capture Tracking (accessed on videoQueue)
    private let stacker = ExposureStacker()
    private var isAccumulating = false
    private var skippedInitialFrames = 0
    private var activeCaptureSettings = CaptureSettings()
    private var captureOrientation: UIImage.Orientation = .right
    private var lastPreviewUpdateTime: CFTimeInterval = 0

    // MARK: - Timers & Orientation
    private var countdownTimer: Timer?
    private var progressTimer: Timer?
    private var captureStartTime: Date?
    private var lastKnownDeviceOrientation: UIDeviceOrientation = .portrait

    override init() {
        super.init()
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleOrientationChange),
            name: UIDevice.orientationDidChangeNotification,
            object: nil
        )
        checkPermissionsAndConfigure()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
    }

    @objc private func handleOrientationChange() {
        let current = UIDevice.current.orientation
        if current.isValidInterfaceOrientation {
            lastKnownDeviceOrientation = current
        }
    }

    // MARK: - Permissions & Setup

    func checkPermissionsAndConfigure() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            DispatchQueue.main.async { self.permissionState = .authorized }
            configureSession(lens: settings.lens)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    self?.permissionState = granted ? .authorized : .denied
                }
                if granted {
                    self?.configureSession(lens: self?.settings.lens ?? .wide)
                }
            }
        default:
            DispatchQueue.main.async { self.permissionState = .denied }
        }
    }

    private func configureSession(lens: CameraLens, applyMacroAfter: Bool = false) {
        let macroZoom = settings.macroZoom
        let macroFocus = settings.macroFocusPosition
        let macroTorch = settings.macroTorchEnabled

        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()

            if self.session.canSetSessionPreset(.hd4K3840x2160) {
                self.session.sessionPreset = .hd4K3840x2160
            } else {
                self.session.sessionPreset = .high
            }

            // Remove existing input if switching lenses
            if let existingInput = self.videoInput {
                self.session.removeInput(existingInput)
                self.videoInput = nil
            }

            guard let device = self.findDevice(for: lens) else {
                self.session.commitConfiguration()
                self.showBanner("Camera lens unavailable on this device.")
                return
            }

            do {
                let input = try AVCaptureDeviceInput(device: device)
                if self.session.canAddInput(input) {
                    self.session.addInput(input)
                    self.videoInput = input
                    self.currentDevice = device
                    self.publishSensorLimits(for: device)
                }
            } catch {
                self.session.commitConfiguration()
                self.showBanner("Failed to initialize camera: \(error.localizedDescription)")
                return
            }

            if !self.session.outputs.contains(self.videoOutput) {
                self.videoOutput.videoSettings = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
                ]
                self.videoOutput.alwaysDiscardsLateVideoFrames = true
                self.videoOutput.setSampleBufferDelegate(self, queue: self.videoQueue)
                if self.session.canAddOutput(self.videoOutput) {
                    self.session.addOutput(self.videoOutput)
                }
            }

            if !self.session.outputs.contains(self.photoOutput) {
                if self.session.canAddOutput(self.photoOutput) {
                    self.session.addOutput(self.photoOutput)
                }
            }

            self.session.commitConfiguration()

            if !self.session.isRunning {
                self.session.startRunning()
            }

            if applyMacroAfter {
                self.applyMacroHardwareLocked(
                    device: device,
                    zoom: macroZoom,
                    focusPosition: macroFocus,
                    torchEnabled: macroTorch
                )
            }
        }
    }

    private func findDevice(for lens: CameraLens) -> AVCaptureDevice? {
        if let exact = AVCaptureDevice.default(lens.deviceType, for: .video, position: .back) {
            return exact
        }
        return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    }

    private func publishSensorLimits(for device: AVCaptureDevice) {
        let minISO = device.activeFormat.minISO
        let maxISO = device.activeFormat.maxISO
        let maxDur = min(device.activeFormat.maxExposureDuration.seconds, 1.0)
        DispatchQueue.main.async {
            self.sensorMinISO = minISO
            self.sensorMaxISO = maxISO
            self.settings.manualISO = min(max(self.settings.manualISO, minISO), maxISO)
            self.activePerFrameDurationText = String(format: "%.1fs", maxDur)
        }
    }

    // MARK: - Mode, Lens & Macro Controls

    func selectMode(_ mode: CaptureMode) {
        guard captureState == .idle, settings.mode != mode else { return }
        settings.mode = mode

        if mode == .macro {
            // Non-Pro iPhone 13's 0.5x lens is fixed-focus, so Macro always uses the 1x Wide lens
            if settings.lens != .wide {
                settings.lens = .wide
                configureSession(lens: .wide, applyMacroAfter: true)
            } else {
                let zoom = settings.macroZoom
                let focus = settings.macroFocusPosition
                let torch = settings.macroTorchEnabled
                sessionQueue.async { [weak self] in
                    guard let self, let device = self.currentDevice else { return }
                    self.applyMacroHardwareLocked(
                        device: device,
                        zoom: zoom,
                        focusPosition: focus,
                        torchEnabled: torch
                    )
                }
            }
        } else {
            settings.macroTorchEnabled = false
            sessionQueue.async { [weak self] in
                guard let self, let device = self.currentDevice else { return }
                self.clearMacroHardwareLocked(device: device)
            }
        }
    }

    func switchLens(to lens: CameraLens) {
        guard captureState == .idle, settings.mode != .macro, settings.lens != lens else { return }
        settings.lens = lens
        configureSession(lens: lens)
    }

    func setMacroZoom(_ zoom: CGFloat) {
        guard captureState == .idle else { return }
        settings.macroZoom = zoom
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                let maxZoom = min(device.activeFormat.videoMaxZoomFactor, 5.0)
                device.videoZoomFactor = min(max(zoom, 1.0), maxZoom)
                device.unlockForConfiguration()
            } catch {
                print("Macro zoom error: \(error)")
            }
        }
    }

    func setMacroFocusPosition(_ position: Float) {
        guard captureState == .idle else { return }
        let clamped = min(max(position, 0.0), 0.35)
        settings.macroFocusPosition = clamped
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                if device.isLockingFocusWithCustomLensPositionSupported {
                    device.setFocusModeLocked(lensPosition: clamped, completionHandler: nil)
                }
                device.unlockForConfiguration()
            } catch {
                print("Macro focus error: \(error)")
            }
        }
    }

    func toggleMacroTorch() {
        guard settings.mode == .macro else { return }
        settings.macroTorchEnabled.toggle()
        let enabled = settings.macroTorchEnabled
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice, device.hasTorch else { return }
            do {
                try device.lockForConfiguration()
                if enabled && device.isTorchModeSupported(.on) {
                    try device.setTorchModeOn(level: 0.35)
                } else {
                    device.torchMode = .off
                }
                device.unlockForConfiguration()
            } catch {
                print("Macro torch error: \(error)")
            }
        }
    }

    private func applyMacroHardwareLocked(
        device: AVCaptureDevice,
        zoom: CGFloat,
        focusPosition: Float,
        torchEnabled: Bool
    ) {
        do {
            try device.lockForConfiguration()
            let maxZoom = min(device.activeFormat.videoMaxZoomFactor, 5.0)
            device.videoZoomFactor = min(max(zoom, 1.0), maxZoom)
            if device.isLockingFocusWithCustomLensPositionSupported {
                device.setFocusModeLocked(lensPosition: min(max(focusPosition, 0.0), 0.35), completionHandler: nil)
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
            if device.hasTorch {
                if torchEnabled && device.isTorchModeSupported(.on) {
                    try device.setTorchModeOn(level: 0.35)
                } else {
                    device.torchMode = .off
                }
            }
            device.unlockForConfiguration()
        } catch {
            print("Failed to apply macro settings: \(error)")
        }
    }

    private func clearMacroHardwareLocked(device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            device.videoZoomFactor = 1.0
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if device.hasTorch && device.torchMode != .off {
                device.torchMode = .off
            }
            device.unlockForConfiguration()
        } catch {
            print("Failed to reset macro settings: \(error)")
        }
    }

    func startSession() {
        let isMacro = settings.mode == .macro
        let zoom = settings.macroZoom
        let focus = settings.macroFocusPosition
        let torch = settings.macroTorchEnabled

        sessionQueue.async { [weak self] in
            guard let self, self.permissionState == .authorized else { return }
            if !self.session.isRunning {
                self.session.startRunning()
            }
            if isMacro, let device = self.currentDevice {
                self.applyMacroHardwareLocked(
                    device: device,
                    zoom: zoom,
                    focusPosition: focus,
                    torchEnabled: torch
                )
            }
        }
    }

    func stopSession() {
        cancelCapture()
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if let device = self.currentDevice, device.hasTorch, device.torchMode != .off {
                try? device.lockForConfiguration()
                device.torchMode = .off
                device.unlockForConfiguration()
            }
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    // MARK: - Tap to Focus / Meter

    func focus(at devicePoint: CGPoint, viewPoint: CGPoint) {
        guard captureState == .idle else { return }
        let isMacro = settings.mode == .macro

        DispatchQueue.main.async {
            self.focusPointOfInterest = viewPoint
        }

        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                // In Macro mode, preserve locked near-focus and only update exposure metering
                if !isMacro && device.isFocusPointOfInterestSupported && device.isFocusModeSupported(.autoFocus) {
                    device.focusPointOfInterest = devicePoint
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported && device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposurePointOfInterest = devicePoint
                    device.exposureMode = .continuousAutoExposure
                }
                device.unlockForConfiguration()
            } catch {
                print("Focus/metering error: \(error)")
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if self?.focusPointOfInterest == viewPoint {
                self?.focusPointOfInterest = nil
            }
        }
    }

    // MARK: - Capture Lifecycle

    func handleShutterTap() {
        switch captureState {
        case .idle:
            startCaptureFlow()
        case .countdown:
            cancelCapture()
        case .capturing:
            // Allow finishing early and saving the stacked exposure so far
            finishCapture(saveResult: true)
        case .processing:
            break
        }
    }

    private func startCaptureFlow() {
        // Non-night Macro snaps an instant full-ISP photo immediately with locked close-up focus
        if !settings.usesLongExposure {
            captureInstantMacroPhoto()
            return
        }

        guard stacker != nil else {
            showBanner("Metal GPU is unavailable on this device.")
            return
        }

        let timerSeconds = settings.selfTimer.rawValue
        if timerSeconds > 0 {
            beginCountdown(seconds: timerSeconds)
        } else {
            beginExposure()
        }
    }

    private func captureInstantMacroPhoto() {
        captureState = .processing
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        // Brief shutter flash feedback
        shutterFlashActive = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.shutterFlashActive = false
        }

        let videoOrientation = avVideoOrientation(for: lastKnownDeviceOrientation)
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if let connection = self.photoOutput.connection(with: .video),
               connection.isVideoOrientationSupported {
                connection.videoOrientation = videoOrientation
            }
            let photoSettings = AVCapturePhotoSettings()
            photoSettings.flashMode = .off
            self.photoOutput.capturePhoto(with: photoSettings, delegate: self)
        }
    }

    private func beginCountdown(seconds: Int) {
        var remaining = seconds
        captureState = .countdown(remaining: remaining)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        countdownTimer?.invalidate()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            remaining -= 1
            if remaining <= 0 {
                timer.invalidate()
                self.countdownTimer = nil
                self.beginExposure()
            } else {
                self.captureState = .countdown(remaining: remaining)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        }
    }

    private func beginExposure() {
        let currentSettings = settings
        let totalDuration = min(
            max(currentSettings.durationSeconds, CaptureSettings.minDuration),
            CaptureSettings.maxDuration
        )
        let orientation = uiImageOrientation(for: lastKnownDeviceOrientation)

        UIApplication.shared.isIdleTimerDisabled = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        livePreviewImage = nil
        captureStartTime = Date()
        captureState = .capturing(elapsed: 0, total: totalDuration, frames: 0)

        videoQueue.async { [weak self] in
            guard let self else { return }
            self.stacker?.reset()
            self.activeCaptureSettings = currentSettings
            self.captureOrientation = orientation
            self.skippedInitialFrames = 0
            self.lastPreviewUpdateTime = 0
            self.isAccumulating = true
        }

        configureHardwareForLongExposure(settings: currentSettings, totalDuration: totalDuration)

        progressTimer?.invalidate()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self, let start = self.captureStartTime else { return }
            let elapsed = Date().timeIntervalSince(start)
            if elapsed >= totalDuration {
                self.finishCapture(saveResult: true)
            } else if case .capturing(_, let total, let frames) = self.captureState {
                self.captureState = .capturing(elapsed: elapsed, total: total, frames: frames)
            }
        }
    }

    func cancelCapture() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        finishCapture(saveResult: false)
    }

    private func finishCapture(saveResult: Bool) {
        progressTimer?.invalidate()
        progressTimer = nil
        captureStartTime = nil
        UIApplication.shared.isIdleTimerDisabled = false

        restoreAutoExposure()

        if !saveResult {
            videoQueue.async { [weak self] in
                self?.isAccumulating = false
                self?.stacker?.reset()
            }
            DispatchQueue.main.async {
                self.livePreviewImage = nil
                self.captureState = .idle
            }
            return
        }

        DispatchQueue.main.async {
            self.captureState = .processing
        }

        videoQueue.async { [weak self] in
            guard let self else { return }
            self.isAccumulating = false

            let finalImage = self.stacker?.resolveImage(
                mode: self.activeCaptureSettings.mode,
                brightnessBoostEV: self.activeCaptureSettings.brightnessBoostEV,
                orientation: self.captureOrientation
            )
            let totalFrames = self.stacker?.frameCount ?? 0
            self.stacker?.reset()

            DispatchQueue.main.async {
                self.livePreviewImage = nil
                self.captureState = .idle

                if let finalImage {
                    self.lastCapturedImage = finalImage
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    self.saveToPhotos(finalImage, message: "Saved to Photos (\(totalFrames) frames stacked)")
                } else {
                    self.showBanner("No frames captured. Try a longer exposure.")
                }
            }
        }
    }

    // MARK: - Hardware Exposure Control (iPhone 13)

    private func configureHardwareForLongExposure(settings: CaptureSettings, totalDuration: Double) {
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            do {
                try device.lockForConfiguration()

                // Lock focus & white balance so neither drifts during a 30–60s capture
                if settings.mode == .macro && device.isLockingFocusWithCustomLensPositionSupported {
                    device.setFocusModeLocked(
                        lensPosition: min(max(settings.macroFocusPosition, 0.0), 0.35),
                        completionHandler: nil
                    )
                } else if device.isFocusModeSupported(.locked) {
                    device.focusMode = .locked
                }
                if device.isWhiteBalanceModeSupported(.locked) {
                    device.whiteBalanceMode = .locked
                }

                if device.isExposureModeSupported(.custom) {
                    let format = device.activeFormat
                    let minDur = format.minExposureDuration
                    let maxDur = format.maxExposureDuration

                    // Use up to 1.0s per frame (hardware limit on iPhone 13) for maximum light & lowest noise
                    let desiredSeconds = totalDuration <= 3.0 ? 0.5 : 1.0
                    let desiredTime = CMTime(seconds: desiredSeconds, preferredTimescale: 1000)
                    let clampedDuration = CMTimeClampToRange(
                        desiredTime,
                        range: CMTimeRange(start: minDur, end: maxDur)
                    )

                    let targetISO: Float
                    if settings.autoISO {
                        // Scale preview ISO for the longer per-frame shutter, plus a +3 EV night boost
                        let previewDur = max(device.exposureDuration.seconds, 0.001)
                        let ratio = Float(previewDur / max(clampedDuration.seconds, 0.001))
                        let scaled = device.iso * ratio * 8.0
                        targetISO = min(max(scaled, format.minISO), format.maxISO)
                    } else {
                        targetISO = min(max(settings.manualISO, format.minISO), format.maxISO)
                    }

                    device.setExposureModeCustom(duration: clampedDuration, iso: targetISO, completionHandler: nil)
                }

                device.unlockForConfiguration()
            } catch {
                print("Failed to configure long exposure: \(error)")
            }
        }
    }

    private func restoreAutoExposure() {
        let keepMacroFocus = (settings.mode == .macro)
        let macroFocusPos = settings.macroFocusPosition

        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
                if keepMacroFocus && device.isLockingFocusWithCustomLensPositionSupported {
                    device.setFocusModeLocked(
                        lensPosition: min(max(macroFocusPos, 0.0), 0.35),
                        completionHandler: nil
                    )
                } else if device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusMode = .continuousAutoFocus
                }
                if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                    device.whiteBalanceMode = .continuousAutoWhiteBalance
                }
                device.unlockForConfiguration()
            } catch {
                print("Failed to restore auto exposure: \(error)")
            }
        }
    }

    // MARK: - Photos Library Saving

    private func saveToPhotos(_ image: UIImage, message: String) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] status in
            guard status == .authorized || status == .limited else {
                self?.showBanner("Photo captured! Allow Photos access in Settings to auto-save.")
                return
            }

            guard let jpegData = image.jpegData(compressionQuality: 0.95) else {
                self?.showBanner("Could not encode final image.")
                return
            }

            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: jpegData, options: nil)
            }) { success, error in
                if success {
                    self?.showBanner(message)
                } else {
                    self?.showBanner("Save failed: \(error?.localizedDescription ?? "Unknown error")")
                }
            }
        }
    }

    private func showBanner(_ message: String) {
        DispatchQueue.main.async {
            self.statusBanner = message
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                if self?.statusBanner == message {
                    self?.statusBanner = nil
                }
            }
        }
    }

    private func uiImageOrientation(for deviceOrientation: UIDeviceOrientation) -> UIImage.Orientation {
        switch deviceOrientation {
        case .landscapeLeft:
            return .up
        case .landscapeRight:
            return .down
        case .portraitUpsideDown:
            return .left
        default:
            return .right
        }
    }

    private func avVideoOrientation(for deviceOrientation: UIDeviceOrientation) -> AVCaptureVideoOrientation {
        switch deviceOrientation {
        case .landscapeLeft:
            return .landscapeRight
        case .landscapeRight:
            return .landscapeLeft
        case .portraitUpsideDown:
            return .portraitUpsideDown
        default:
            return .portrait
        }
    }
}

// MARK: - AVCapturePhotoCaptureDelegate (Instant Non-Night Macro)

extension CameraManager: AVCapturePhotoCaptureDelegate {
    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        if let error {
            DispatchQueue.main.async {
                self.captureState = .idle
                self.showBanner("Macro capture failed: \(error.localizedDescription)")
            }
            return
        }

        guard let data = photo.fileDataRepresentation(),
              let image = UIImage(data: data) else {
            DispatchQueue.main.async {
                self.captureState = .idle
                self.showBanner("Could not process macro photo.")
            }
            return
        }

        DispatchQueue.main.async {
            self.captureState = .idle
            self.lastCapturedImage = image
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            self.saveToPhotos(image, message: "Saved Macro photo to Photos")
        }
    }
}

// MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard isAccumulating,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let stacker else {
            return
        }

        // Skip the very first frame right after locking shutter so stale preview frames don't pollute the stack
        if skippedInitialFrames < 1 {
            skippedInitialFrames += 1
            return
        }

        let count = stacker.accumulate(pixelBuffer: pixelBuffer, mode: activeCaptureSettings.mode)

        let now = CACurrentMediaTime()
        let shouldRefreshPreview = (count == 1) || (now - lastPreviewUpdateTime >= 0.45)

        var previewImage: UIImage?
        if shouldRefreshPreview {
            lastPreviewUpdateTime = now
            previewImage = stacker.resolveImage(
                mode: activeCaptureSettings.mode,
                brightnessBoostEV: activeCaptureSettings.brightnessBoostEV,
                orientation: captureOrientation
            )
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if case .capturing(let elapsed, let total, _) = self.captureState {
                self.captureState = .capturing(elapsed: elapsed, total: total, frames: count)
            }
            if let previewImage {
                self.livePreviewImage = previewImage
            }
        }
    }
}
