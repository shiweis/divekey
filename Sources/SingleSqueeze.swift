import Foundation

/// One arm, on the main queue. Bluetooth logging may arrive after MediaPlayer,
/// but the command itself must precede the Pause. A timestamp can match once.
final class SingleSqueeze {
    private struct Candidate {
        let received: Double
        let finish: (Bool) -> Void
    }
    private var pending: Candidate?
    private var evidence: Double?
    private var consumedThrough = -Double.infinity
    private(set) var available = true
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private let deliveryLimit = 0.5

    func note(at time: Double) {
        guard available, time > consumedThrough, time <= now else { return }
        evidence = time
        match()
    }

    func verify(_ received: Double, completion: @escaping (Bool) -> Void) {
        let remaining = received + deliveryLimit - now
        guard available, remaining > 0, received > consumedThrough else {
            completion(false)
            return
        }
        if let previous = pending {
            // Ambiguous inputs must not start a session on a delayed message.
            finish(previous, false)
            consumedThrough = max(consumedThrough, received)
            completion(false)
            return
        }
        pending = Candidate(received: received, finish: completion)
        match()
        guard pending != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining) { [weak self] in
            guard let self, let candidate = self.pending, candidate.received == received else { return }
            self.finish(candidate, false)
        }
    }

    private func match() {
        guard let candidate = pending, let time = evidence, time > consumedThrough,
              time <= candidate.received, candidate.received - time <= 0.12 else { return }
        finish(candidate, now - candidate.received < deliveryLimit)
    }

    private func finish(_ candidate: Candidate, _ matched: Bool) {
        pending = nil
        evidence = nil
        consumedThrough = candidate.received
        candidate.finish(matched)
    }

    func cancel() {
        pending = nil
        evidence = nil
        consumedThrough = now
    }

    func disable() {
        available = false
        cancel()
    }
}
