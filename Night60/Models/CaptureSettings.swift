import Foundation
import AVFoundation

enum CaptureMode: String, CaseIterable, Identifiable {
    case night = "Night"
    case trails = "Light Trails"
    case macro = "Macro"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .night:
            return "Stacks frames to brighten dark scenes & reduce noise"
        case .trails:
            return "Captures light streaks, stars, and moving lights"
        case .macro:
            return "Close-up focus lock (~10–12 cm) for standard or night macro"
        }
    }

    var systemImage: String {
        switch self {
        case .night: return "moon.stars.fill"
        case .trails: return "sparkles"
        case .macro: return "camera.macro"
        }
    }
}

enum CameraLens: String, CaseIterable, Identifiable {
    case ultraWide = "0.5x"
    case wide = "1x"

    var id: String { rawValue }

    var deviceType: AVCaptureDevice.DeviceType {
        switch self {
        case .ultraWide: return .builtInUltraWideCamera
        case .wide: return .builtInWideAngleCamera
        }
    }
}

enum SelfTimerOption: Int, CaseIterable, Identifiable {
    case off = 0
    case threeSeconds = 3
    case fiveSeconds = 5

    var id: Int { rawValue }

    var label: String {
        rawValue == 0 ? "Off" : "\(rawValue)s"
    }
}

struct CaptureSettings {
    /// Total exposure duration in seconds (1...60).
    var durationSeconds: Double = 30.0
    static let minDuration: Double = 1.0
    static let maxDuration: Double = 60.0
    static let quickPresets: [Double] = [10, 30, 45, 60]

    var mode: CaptureMode = .night
    var lens: CameraLens = .wide
    var selfTimer: SelfTimerOption = .threeSeconds

    /// Additional exposure boost applied after stacking in Night mode (0.0 to 3.0 EV).
    var brightnessBoostEV: Double = 1.0

    /// When true, automatically picks high-sensitivity ISO suited for night scenes.
    var autoISO: Bool = true
    /// Manual ISO value used when `autoISO` is false (clamped to iPhone 13 sensor range).
    var manualISO: Float = 800

    // MARK: - Macro Mode Settings (Non-Pro iPhone 13 Wide Lens)
    /// When false, Macro shoots crisp instant non-night photos with Auto Exposure.
    /// When true, Macro uses 1–60s Metal GPU Night Stacking for low-light close-ups.
    var macroNightStack: Bool = false
    /// Digital magnification on the 1x Wide lens in Macro mode (1.0x, 2.0x, 3.0x).
    var macroZoom: CGFloat = 2.0
    static let macroZoomPresets: [CGFloat] = [1.0, 2.0, 3.0]
    /// Fine near-range lens focus position (0.0 = closest physical focus ~10–12 cm, 0.30 = near).
    var macroFocusPosition: Float = 0.0
    /// Soft LED fill torch for close-up subjects when phone casts a shadow.
    var macroTorchEnabled: Bool = false

    /// True whenever the current mode uses multi-frame long-exposure stacking.
    var usesLongExposure: Bool {
        mode != .macro || macroNightStack
    }
}
