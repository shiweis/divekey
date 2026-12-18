import Foundation

/// Tells a new AirPods connection from a short dropout or a quick switch to
/// iPhone and back. Only whether AirPods are the Mac's output matters here.
struct AirPodsArrival {
    /// AirPods back within this many seconds never count as a new connection.
    static let minimumAway = 60.0
    private var present: Bool?
    private var awaySince = -Double.infinity

    /// True when AirPods just became the output after being away long enough.
    /// The first reading only sets the starting point: AirPods that are
    /// already connected when DiveKey opens don't count.
    mutating func observe(airPods: Bool, at time: Double) -> Bool {
        defer { present = airPods }
        guard let was = present else { return false }
        if airPods { return !was && time - awaySince >= Self.minimumAway }
        if was { awaySince = time }
        return false
    }
}

/// Reports AirPods that connect and become the Mac's sound output. Like a
/// rearm, it waits for the route to hold for a second, and it wakes only for
/// a Core Audio change and a few brief checks after it, never on a timer.
final class AirPodsConnections {
    var connected: () -> Void = {}
    var away: () -> Void = {}
    private var arrival = AirPodsArrival()
    private var removeObserver: (() -> Void)?
    private var revision = 0
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    func start() -> Bool {
        removeObserver = StemInput.observeOutputs { [weak self] in
            guard let self else { return }
            self.revision += 1
            self.sample(revision: self.revision, attempts: 4, changedAt: self.now)
        }
        guard removeObserver != nil else { return false }
        _ = arrival.observe(airPods: StemInput.airPodsRoute != nil, at: now)
        return true
    }

    private func sample(revision: Int, attempts: Int, changedAt: Double) {
        let route = StemInput.airPodsRoute
        // Core Audio can announce a device before its UID or alive flag is
        // readable, so a missing route gets a few more looks.
        DispatchQueue.main.asyncAfter(deadline: .now() + (route == nil ? 0.5 : 1)) { [weak self] in
            guard let self, self.revision == revision else { return }
            let current = StemInput.airPodsRoute
            if let route, current == route {
                if self.arrival.observe(airPods: true, at: self.now) { self.connected() }
            } else if attempts > 0 {
                self.sample(revision: revision, attempts: attempts - 1, changedAt: changedAt)
            } else if current == nil {
                _ = self.arrival.observe(airPods: false, at: changedAt)
                self.away()
            }
        }
    }

    deinit { removeObserver?() }
}
