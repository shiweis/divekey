import CoreMotion
import Foundation

/// Two quick excursions in the same direction, each followed by a return
/// to neutral. Pitch uses Core Motion radians and timestamps use seconds.
struct DoubleNod {
    private var last: TimeInterval?
    private var baseline = 0.0
    private var settlingUntil = 0.0
    private var departed: TimeInterval?
    private var peak = 0.0
    private var first: (direction: Double, time: TimeInterval)?
    var hasSamples: Bool { last != nil }
    var settled: Bool { last.map { $0 >= settlingUntil } ?? false }

    mutating func sample(pitch: Double, at t: TimeInterval) -> Bool {
        guard pitch.isFinite, t.isFinite else { self = Self(); return false }
        let degrees = pitch * 180 / .pi
        let dt = t - (last ?? t)
        last = t
        // A long look down or a gap in updates invalidates both gestures.
        if dt <= 0 || dt > 0.18 || t - (departed ?? t) > 0.65 {
            baseline = degrees
            settlingUntil = t + 0.25
            departed = nil
            peak = 0
            first = nil
            return false
        }
        let delta = degrees - baseline
        if t < settlingUntil {
            if abs(delta) > 4 { settlingUntil = t + 0.25 }
            baseline += (1 - exp(-dt / 0.08)) * delta
            return false
        }
        if let first, t - first.time > 0.85 { self.first = nil }
        if abs(delta) > 5 {
            if departed == nil { departed = t }
            if abs(delta) > abs(peak) { peak = delta }
            return false
        }
        guard let start = departed else {
            if first == nil { baseline += (1 - exp(-dt / 0.55)) * delta }
            return false
        }
        departed = nil
        let excursion = peak
        peak = 0
        guard abs(excursion) >= 12, t - start >= 0.08 else { return false }
        if let first {
            // An overshoot during the return must not replace the first dip.
            guard first.direction * excursion > 0, t - first.time >= 0.18 else { return false }
            self = Self()
            return true
        }
        first = (excursion, t)
        return false
    }
}

/// The controller calls start only during opted-in practice or voice input.
final class NodStop {
    var onStop: (() -> Void)?
    var onStatus: ((String) -> Void)?
    private var manager: CMHeadphoneMotionManager?
    private var detector = DoubleNod()
    private var reportedReady = false

    func start() {
        precondition(Thread.isMainThread)
        guard manager == nil else { return }
        let authorization = CMHeadphoneMotionManager.authorizationStatus()
        guard authorization != .restricted && authorization != .denied else {
            onStatus?("Double nod unavailable. Allow DiveKey in Privacy & Security → Motion & Fitness.")
            return
        }
        let source = CMHeadphoneMotionManager()
        guard source.isDeviceMotionAvailable else {
            onStatus?("Double nod unavailable. Use the shortcut or menu to stop.")
            return
        }
        manager = source
        // Keep waiting for the first permission dialog even if it takes >2s.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak source] in
            guard let self, let source, self.manager === source, !self.reportedReady else { return }
            self.onStatus?(self.detector.hasSamples
                ? "Double nod calibrating. Hold still briefly."
                : "No AirPods motion yet. Use the shortcut or menu to stop.")
        }
        source.startDeviceMotionUpdates(to: .main) { [weak self, weak source] motion, error in
            guard let self, let source, self.manager === source else { return }
            guard let motion, error == nil else {
                self.stop()
                self.onStatus?("AirPods motion unavailable. Use the shortcut or menu to stop.")
                return
            }
            if self.detector.sample(pitch: motion.attitude.pitch, at: motion.timestamp) {
                self.stop()
                self.onStop?()
            } else if !self.reportedReady && self.detector.settled {
                self.reportedReady = true
                self.onStatus?("AirPods motion ready. Nod twice to stop.")
            }
        }
    }

    func stop() {
        precondition(Thread.isMainThread)
        let old = manager
        manager = nil
        old?.stopDeviceMotionUpdates()
        detector = DoubleNod()
        reportedReady = false
    }

    deinit { manager?.stopDeviceMotionUpdates() }
}
