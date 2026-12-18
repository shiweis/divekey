import Foundation

/// Device IDs can change across Bluetooth connections. The UID stays in memory
/// only, and must match the output used for the original arming.
struct AirPodsRoute: Equatable {
    let device: UInt32
    let uid: String
}

/// Owns one wait, independent of whether the settings window is open. Dropping
/// the wait also invalidates queued Core Audio notifications and delayed checks.
/// Without a UID any AirPods qualify. Hands-free uses that to come back after
/// sleep, lock or a relaunch, when the original device is no longer known.
final class AirPodsReturn {
    let controls: ExclusiveControls?
    private let uid: String?
    private var removeObserver: (() -> Void)?
    private(set) var revision = 0

    init(uid: String?, controls: ExclusiveControls?) {
        self.uid = uid
        self.controls = controls
    }

    func watch(_ ready: @escaping (AirPodsRoute) -> Void) -> Bool {
        let changed = { [weak self] in
            guard let self else { return }
            self.revision += 1
            self.sample(revision: self.revision, attempts: 4, ready)
        }
        removeObserver = StemInput.observeOutputs(changed)
        guard removeObserver != nil else { return false }
        changed() // The output may already be back after a safety stop.
        return true
    }

    private func sample(revision: Int, attempts: Int, _ ready: @escaping (AirPodsRoute) -> Void) {
        guard revision == self.revision else { return }
        let output = StemInput.airPodsRoute
        let match = output != nil && (uid == nil || output?.uid == uid)
        // Core Audio can announce a device before its UID or alive flag is
        // readable. Retry only around a change, never poll while away.
        guard match || attempts > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + (match ? 1 : 0.5)) { [weak self] in
            guard let self, self.revision == revision else { return }
            if match, let output, StemInput.airPodsRoute == output {
                ready(output)
            } else if attempts > 0 {
                self.sample(revision: revision, attempts: attempts - 1, ready)
            }
        }
    }

    deinit { removeObserver?() }
}
