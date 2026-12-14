import SwiftUI

struct ContentView: View {
    @StateObject private var camera = CameraManager()
    @StateObject private var stability = StabilityMonitor()

    @State private var showProDrawer = false
    @State private var showPhotoReview = false

    private let accentAmber = Color(red: 1.0, green: 0.78, blue: 0.23)

    private var isCapturing: Bool {
        if case .capturing = camera.captureState { return true }
        return false
    }

    private var isBusy: Bool {
        camera.captureState != .idle
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch camera.permissionState {
            case .authorized:
                cameraWorkspace
            case .denied:
                permissionDeniedView
            case .unknown:
                ProgressView("Starting camera…")
                    .tint(accentAmber)
                    .foregroundStyle(.white)
            }
        }
        .statusBarHidden(true)
        .onAppear {
            camera.startSession()
            stability.start()
        }
        .onDisappear {
            stability.stop()
            camera.stopSession()
        }
        .sheet(isPresented: $showPhotoReview) {
            if let image = camera.lastCapturedImage {
                PhotoReviewSheet(image: image)
            }
        }
    }

    // MARK: - Main Camera Workspace

    private var cameraWorkspace: some View {
        VStack(spacing: 0) {
            topHUD
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 10)

            viewfinderSection
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 6)

            bottomControlPanel
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 12)
        }
    }

    // MARK: - Top HUD

    private var topHUD: some View {
        HStack(spacing: 10) {
            // Night Mode duration pill
            HStack(spacing: 5) {
                Image(systemName: camera.settings.mode.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                Text("\(Int(camera.settings.durationSeconds))s")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .monospacedDigit()
                if camera.settings.durationSeconds > 30 {
                    Text("EXT")
                        .font(.system(size: 9, weight: .heavy))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.black.opacity(0.25))
                        .clipShape(Capsule())
                }
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(accentAmber)
            .clipShape(Capsule())

            // Stability indicator
            HStack(spacing: 5) {
                Circle()
                    .fill(stability.isSteady ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(stability.isSteady ? "Steady" : "Use Tripod")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.12))
            .clipShape(Capsule())

            Spacer()

            // Self-timer quick toggle
            Button {
                let all = SelfTimerOption.allCases
                if let idx = all.firstIndex(of: camera.settings.selfTimer) {
                    camera.settings.selfTimer = all[(idx + 1) % all.count]
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                        .font(.system(size: 13, weight: .semibold))
                    Text(camera.settings.selfTimer.label)
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(camera.settings.selfTimer == .off ? .white.opacity(0.75) : accentAmber)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.12))
                .clipShape(Capsule())
            }
            .disabled(isBusy)

            // Pro controls toggle
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showProDrawer.toggle()
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(showProDrawer ? accentAmber : .white)
                    .frame(width: 34, height: 32)
                    .background(Color.white.opacity(0.12))
                    .clipShape(Circle())
            }
            .disabled(isBusy)
        }
    }

    // MARK: - Viewfinder & Live Stacking Overlay

    private var viewfinderSection: some View {
        ZStack {
            CameraPreviewView(session: camera.session) { devicePoint, viewPoint in
                camera.focus(at: devicePoint, viewPoint: viewPoint)
            }

            // Live stacked image preview during capture
            if let liveImage = camera.livePreviewImage, isCapturing {
                Image(uiImage: liveImage)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            }

            // Tap-to-focus reticle
            if let focusPoint = camera.focusPointOfInterest, !isBusy {
                RoundedRectangle(cornerRadius: 4)
                    .stroke(accentAmber, lineWidth: 1.5)
                    .frame(width: 72, height: 72)
                    .position(focusPoint)
                    .allowsHitTesting(false)
            }

            // Self-timer countdown overlay
            if case .countdown(let remaining) = camera.captureState {
                Text("\(remaining)")
                    .font(.system(size: 96, weight: .bold, design: .rounded))
                    .foregroundStyle(accentAmber)
                    .shadow(color: .black.opacity(0.7), radius: 12)
            }

            // Active capture progress badge
            if case .capturing(let elapsed, let total, let frames) = camera.captureState {
                VStack {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 8, height: 8)
                        Text(String(format: "%.1fs / %.0fs", elapsed, total))
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text("•")
                            .foregroundStyle(.white.opacity(0.5))
                        Text("\(frames) frames")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.85))
                            .monospacedDigit()
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .padding(.top, 14)

                    Spacer()

                    Text("Keep iPhone steady • Tap shutter to finish early")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.55))
                        .clipShape(Capsule())
                        .padding(.bottom, 14)
                }
            }

            // Processing overlay
            if case .processing = camera.captureState {
                VStack(spacing: 10) {
                    ProgressView()
                        .tint(accentAmber)
                        .scaleEffect(1.3)
                    Text("Developing Night Photo…")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .padding(20)
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }

            // Status toast banner
            if let banner = camera.statusBanner {
                VStack {
                    Text(banner)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.75))
                        .clipShape(Capsule())
                        .padding(.top, 14)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Lens selector overlay at bottom of viewfinder when idle
            if !isBusy {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        ForEach(CameraLens.allCases) { lens in
                            Button {
                                camera.switchLens(to: lens)
                            } label: {
                                Text(lens.rawValue)
                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                                    .foregroundStyle(camera.settings.lens == lens ? accentAmber : .white)
                                    .frame(width: 38, height: 30)
                                    .background(
                                        camera.settings.lens == lens
                                        ? Color.black.opacity(0.75)
                                        : Color.black.opacity(0.4)
                                    )
                                    .overlay(
                                        Capsule()
                                            .stroke(
                                                camera.settings.lens == lens ? accentAmber : Color.white.opacity(0.25),
                                                lineWidth: 1
                                            )
                                    )
                                    .clipShape(Capsule())
                            }
                        }
                    }
                    .padding(.bottom, 12)
                }
            }
        }
    }

    // MARK: - Bottom Controls

    private var bottomControlPanel: some View {
        VStack(spacing: 12) {
            if showProDrawer && !isBusy {
                proControlsDrawer
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            // Mode switcher
            HStack(spacing: 8) {
                ForEach(CaptureMode.allCases) { mode in
                    Button {
                        camera.settings.mode = mode
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: mode.systemImage)
                                .font(.system(size: 12))
                            Text(mode.rawValue)
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(camera.settings.mode == mode ? .black : .white.opacity(0.8))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(camera.settings.mode == mode ? accentAmber : Color.white.opacity(0.1))
                        .clipShape(Capsule())
                    }
                    .disabled(isBusy)
                }
            }

            // Exposure duration slider (1s to 60s) + quick presets
            VStack(spacing: 8) {
                HStack {
                    Text("Exposure")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))

                    Spacer()

                    HStack(spacing: 6) {
                        ForEach(CaptureSettings.quickPresets, id: \.self) { preset in
                            Button {
                                camera.settings.durationSeconds = preset
                            } label: {
                                Text("\(Int(preset))s")
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .foregroundStyle(
                                        Int(camera.settings.durationSeconds) == Int(preset) ? .black : .white.opacity(0.85)
                                    )
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(
                                        Int(camera.settings.durationSeconds) == Int(preset)
                                        ? accentAmber
                                        : Color.white.opacity(0.12)
                                    )
                                    .clipShape(Capsule())
                            }
                            .disabled(isBusy)
                        }
                    }
                }

                HStack(spacing: 10) {
                    Text("1s")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.55))

                    Slider(
                        value: $camera.settings.durationSeconds,
                        in: CaptureSettings.minDuration...CaptureSettings.maxDuration,
                        step: 1.0
                    )
                    .tint(accentAmber)
                    .disabled(isBusy)

                    Text("60s")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(accentAmber)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.white.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            // Shutter Row
            HStack {
                // Left slot: Cancel button during capture, or Last Photo thumbnail
                Group {
                    if isBusy {
                        Button {
                            camera.cancelCapture()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 50, height: 50)
                                .background(Color.white.opacity(0.15))
                                .clipShape(Circle())
                        }
                    } else if let thumb = camera.lastCapturedImage {
                        Button {
                            showPhotoReview = true
                        } label: {
                            Image(uiImage: thumb)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 50, height: 50)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(Color.white.opacity(0.35), lineWidth: 1.5)
                                )
                        }
                    } else {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                            .frame(width: 50, height: 50)
                            .overlay(
                                Image(systemName: "photo")
                                    .foregroundStyle(.white.opacity(0.3))
                            )
                    }
                }

                Spacer()

                shutterButton

                Spacer()

                // Right slot: Frame shutter readout
                VStack(spacing: 2) {
                    Text(camera.activePerFrameDurationText)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("per frame")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .frame(width: 56)
            }
            .padding(.top, 2)
        }
    }

    // MARK: - Pro Controls Drawer

    private var proControlsDrawer: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Night Boost")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
                Spacer()
                Text(String(format: "+%.1f EV", camera.settings.brightnessBoostEV))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(accentAmber)
                    .monospacedDigit()
            }
            Slider(value: $camera.settings.brightnessBoostEV, in: 0.0...3.0, step: 0.25)
                .tint(accentAmber)

            Divider().background(Color.white.opacity(0.15))

            HStack {
                Toggle(isOn: $camera.settings.autoISO) {
                    Text("Auto Night ISO")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                }
                .tint(accentAmber)
            }

            if !camera.settings.autoISO {
                HStack {
                    Text("ISO \(Int(camera.settings.manualISO))")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(accentAmber)
                        .frame(width: 68, alignment: .leading)
                        .monospacedDigit()

                    Slider(
                        value: $camera.settings.manualISO,
                        in: camera.sensorMinISO...camera.sensorMaxISO,
                        step: 25
                    )
                    .tint(accentAmber)
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.09))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Shutter Button with Progress Ring

    private var captureProgress: Double {
        if case .capturing(let elapsed, let total, _) = camera.captureState, total > 0 {
            return min(max(elapsed / total, 0.0), 1.0)
        }
        return 0.0
    }

    private var shutterButton: some View {
        Button {
            camera.handleShutterTap()
        } label: {
            ZStack {
                // Outer ring
                Circle()
                    .stroke(Color.white.opacity(0.35), lineWidth: 4)
                    .frame(width: 76, height: 76)

                // Active progress ring
                if isCapturing {
                    Circle()
                        .trim(from: 0, to: captureProgress)
                        .stroke(accentAmber, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                        .frame(width: 76, height: 76)
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.1), value: captureProgress)
                }

                // Inner button shape
                if isCapturing {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.red)
                        .frame(width: 28, height: 28)
                } else if case .countdown = camera.captureState {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(accentAmber)
                        .frame(width: 28, height: 28)
                } else {
                    Circle()
                        .fill(accentAmber)
                        .frame(width: 62, height: 62)
                }
            }
        }
        .disabled(camera.captureState == .processing)
    }

    // MARK: - Permission Denied State

    private var permissionDeniedView: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.fill")
                .font(.system(size: 48))
                .foregroundStyle(accentAmber)

            Text("Camera Access Required")
                .font(.title2.bold())
                .foregroundStyle(.white)

            Text("Night60 needs access to your iPhone 13 camera to capture long-exposure night photos up to 60 seconds.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Text("Open Settings")
                    .font(.headline)
                    .foregroundStyle(.black)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .background(accentAmber)
                    .clipShape(Capsule())
            }
        }
    }
}
