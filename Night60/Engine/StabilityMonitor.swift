import Foundation
import CoreMotion
import Combine

/// Monitors device motion to detect whether the iPhone is steady (e.g. on a tripod)
/// just like Apple's native Night Mode stability indicator.
final class StabilityMonitor: ObservableObject {
    @Published private(set) var isSteady: Bool = false

    private let motionManager = CMMotionManager()
    private var steadySampleCount: Int = 0
    private let requiredSteadySamples: Int = 8

    func start() {
        guard motionManager.isDeviceMotionAvailable else { return }
        motionManager.deviceMotionUpdateInterval = 0.1
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let rot = motion.rotationRate
            let acc = motion.userAcceleration

            let rotMagnitude = sqrt(rot.x * rot.x + rot.y * rot.y + rot.z * rot.z)
            let accMagnitude = sqrt(acc.x * acc.x + acc.y * acc.y + acc.z * acc.z)

            let currentlyStill = rotMagnitude < 0.035 && accMagnitude < 0.025
            if currentlyStill {
                self.steadySampleCount = min(self.steadySampleCount + 1, self.requiredSteadySamples)
            } else {
                self.steadySampleCount = 0
            }

            let newSteady = self.steadySampleCount >= self.requiredSteadySamples
            if newSteady != self.isSteady {
                self.isSteady = newSteady
            }
        }
    }

    func stop() {
        motionManager.stopDeviceMotionUpdates()
        steadySampleCount = 0
        isSteady = false
    }
}
