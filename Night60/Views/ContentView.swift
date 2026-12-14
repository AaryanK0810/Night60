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

    private var isMacroMode: Bool {
        camera.settings.mode == .macro
    }

    private var usesLongExposure: Bool {
        camera.settings.usesLongExposure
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
        HStack(spacing: 8) {
            // Mode / duration pill
            HStack(spacing: 5) {
                Image(systemName: camera.settings.mode.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                if usesLongExposure {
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
                } else {
                    Text("Macro")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                }
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(usesLongExposure ? accentAmber : Color.white)
            .clipShape(Capsule())

            // Stability indicator (long-exposure modes) or Macro Light torch button
            if usesLongExposure {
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
            }

            Spacer()

            // Soft LED fill light toggle in Macro mode
            if isMacroMode {
                Button {
                    camera.toggleMacroTorch()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: camera.settings.macroTorchEnabled ? "flashlight.on.fill" : "flashlight.off.fill")
                            .font(.system(size: 13, weight: .semibold))
                        Text(camera.settings.macroTorchEnabled ? "On" : "Light")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(camera.settings.macroTorchEnabled ? .black : .white.opacity(0.85))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(camera.settings.macroTorchEnabled ? accentAmber : Color.white.opacity(0.12))
                    .clipShape(Capsule())
                }
                .disabled(isBusy)
            }

            // Self-timer quick toggle (for long-exposure modes)
            if usesLongExposure {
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
    }

    // MARK: - Viewfinder & Live Stacking Overlay

    private var viewfinderSection: some View {
        ZStack {
            CameraPreviewView(session: camera.session) { devicePoint, viewPoint in
                camera.focus(at: devicePoint, viewPoint: viewPoint)
            }

            // Live stacked image preview during long-exposure capture
            if let liveImage = camera.livePreviewImage, isCapturing {
                Image(uiImage: liveImage)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            }

            // Brief flash feedback for instant non-night Macro snap
            Color.white
                .opacity(camera.shutterFlashActive ? 0.65 : 0.0)
                .animation(.easeOut(duration: 0.14), value: camera.shutterFlashActive)
                .allowsHitTesting(false)

            // Tap-to-focus / exposure reticle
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

            // Processing overlay (only for multi-frame night stacking)
            if case .processing = camera.captureState, usesLongExposure {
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

            // Status toast banner or Macro distance guide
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
            } else if isMacroMode && !isBusy {
                VStack {
                    Text("Hold ~10–12 cm away • Move slightly to sharpen")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.55))
                        .clipShape(Capsule())
                        .padding(.top, 12)
                    Spacer()
                }
            }

            // Bottom viewfinder overlay: Macro Zoom pills (1x/2x/3x) or Lens pills (0.5x/1x)
            if !isBusy {
                VStack {
                    Spacer()
                    if isMacroMode {
                        HStack(spacing: 8) {
                            ForEach(CaptureSettings.macroZoomPresets, id: \.self) { zoom in
                                let active = abs(camera.settings.macroZoom - zoom) < 0.05
                                Button {
                                    camera.setMacroZoom(zoom)
                                } label: {
                                    Text("\(Int(zoom))x")
                                        .font(.system(size: 12, weight: .bold, design: .rounded))
                                        .foregroundStyle(active ? accentAmber : .white)
                                        .frame(width: 40, height: 30)
                                        .background(active ? Color.black.opacity(0.78) : Color.black.opacity(0.42))
                                        .overlay(
                                            Capsule()
                                                .stroke(active ? accentAmber : Color.white.opacity(0.25), lineWidth: 1)
                                        )
                                        .clipShape(Capsule())
                                }
                            }
                        }
                        .padding(.bottom, 12)
                    } else {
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
    }

    // MARK: - Bottom Controls

    private var bottomControlPanel: some View {
        VStack(spacing: 10) {
            if showProDrawer && usesLongExposure && !isBusy {
                proControlsDrawer
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            // Mode switcher: Night | Light Trails | Macro
            HStack(spacing: 6) {
                ForEach(CaptureMode.allCases) { mode in
                    let active = camera.settings.mode == mode
                    let activeColor = (mode == .macro && !camera.settings.macroNightStack) ? Color.white : accentAmber
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            camera.selectMode(mode)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: mode.systemImage)
                                .font(.system(size: 12))
                            Text(mode.rawValue)
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(active ? .black : .white.opacity(0.82))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(active ? activeColor : Color.white.opacity(0.1))
                        .clipShape(Capsule())
                    }
                    .disabled(isBusy)
                }
            }

            // Macro control card (Standard vs Night Stack + Fine Focus slider)
            if isMacroMode {
                macroControlCard
            }

            // Exposure duration slider (1s to 60s) when using Night, Light Trails, or Night Macro
            if usesLongExposure {
                exposureDurationCard
            }

            // Shutter Row
            HStack {
                // Left slot: Cancel button during capture, or Last Photo thumbnail
                Group {
                    if isBusy && usesLongExposure {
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

                // Right slot: Macro zoom or Per-frame shutter readout
                VStack(spacing: 2) {
                    if !usesLongExposure {
                        Text("\(Int(camera.settings.macroZoom))x")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text("instant")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.55))
                    } else {
                        Text(camera.activePerFrameDurationText)
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text("per frame")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
                .frame(width: 56)
            }
            .padding(.top, 2)
        }
    }

    // MARK: - Macro Controls Card

    private var macroControlCard: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Macro Type")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))

                Spacer()

                HStack(spacing: 6) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            camera.settings.macroNightStack = false
                            showProDrawer = false
                        }
                    } label: {
                        Text("Standard")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(!camera.settings.macroNightStack ? .black : .white.opacity(0.85))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(!camera.settings.macroNightStack ? Color.white : Color.white.opacity(0.12))
                            .clipShape(Capsule())
                    }
                    .disabled(isBusy)

                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            camera.settings.macroNightStack = true
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "moon.fill")
                                .font(.system(size: 9))
                            Text("Night Stack")
                                .font(.system(size: 11, weight: .bold))
                        }
                        .foregroundStyle(camera.settings.macroNightStack ? .black : .white.opacity(0.85))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(camera.settings.macroNightStack ? accentAmber : Color.white.opacity(0.12))
                        .clipShape(Capsule())
                    }
                    .disabled(isBusy)
                }
            }

            HStack(spacing: 10) {
                Text("Closest")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(usesLongExposure ? accentAmber : .white)

                Slider(
                    value: Binding(
                        get: { camera.settings.macroFocusPosition },
                        set: { camera.setMacroFocusPosition($0) }
                    ),
                    in: 0.0...0.35,
                    step: 0.01
                )
                .tint(usesLongExposure ? accentAmber : .white)
                .disabled(isBusy)

                Text("Near")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Exposure Duration Card

    private var exposureDurationCard: some View {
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
                        .fill(usesLongExposure ? accentAmber : Color.white)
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

            Text("Night60 needs access to your iPhone 13 camera to capture long-exposure night and macro photos.")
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
