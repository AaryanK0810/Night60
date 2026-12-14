import Foundation
import AVFoundation

enum CaptureMode: String, CaseIterable, Identifiable {
    case night = "Night"
    case trails = "Light Trails"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .night:
            return "Stacks frames to brighten dark scenes & reduce noise"
        case .trails:
            return "Captures light streaks, stars, and moving lights"
        }
    }

    var systemImage: String {
        switch self {
        case .night: return "moon.stars.fill"
        case .trails: return "sparkles"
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
}
