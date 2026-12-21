import Foundation

/// One slow AirPods start. The Bluetooth signal can arrive on either side of
/// voice confirmation. Only the controller can authorize a ready chime.
final class CallAudioCue {
    /// How long a confirmed start waits for the Bluetooth signal.
    static let patience = 1.05
    /// After a squeeze the switch is still to come: a squeeze only arrives as
    /// a media command while the AirPods play media audio. Skydive can show
    /// that it listens well over a second before the switch finishes.
    static let squeezePatience = 2.5

    let output: UInt32
    private let patience: Double
    private let monitor = BluetoothEventMonitor()
    private var started: Double?
    private var waiting: ((Double?) -> Void)?
    private var readyAt: Double?
    // Without the log stream no signal can come, so the short wait applies.
    private var blind = false
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    init(output: UInt32, patience: Double = CallAudioCue.patience) {
        self.output = output
        self.patience = patience
        // A denied or unavailable stream has no bearing on voice, gesture or
        // mute monitoring.
        do {
            try monitor.start(.callStart, receive: { [weak self] time in
                guard let self else { return }
                if self.waiting == nil { self.started = time }
                else { self.resolve(time) }
            }, unavailable: { [weak self] in self?.streamEnded() })
        } catch {
            blind = true
        }
    }

    private func streamEnded() {
        blind = true
        guard let readyAt, waiting != nil else { return }
        giveUp(after: max(0, readyAt + Self.patience - now))
    }

    private func giveUp(after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.resolve(nil)
        }
    }

    func voiceReady(after minimumDelay: Double, play: @escaping (_ signaled: Bool) -> Void) {
        let earliest = now + minimumDelay
        waiting = { [weak self] event in
            guard let self else { return }
            // Leave a short margin for the first audio buffers. Count from
            // the event timestamp so a delayed log doesn't add another wait.
            let due = max(earliest, event.map { $0 + 0.1 } ?? earliest)
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, due - self.now)) { [weak self] in
                guard self != nil else { return }
                play(event != nil)
            }
        }
        // Call audio that started while voice was still being confirmed
        // is up by now, however long the confirmation took.
        if let started {
            resolve(started)
        } else {
            readyAt = now
            giveUp(after: blind ? min(patience, Self.patience) : patience)
        }
    }

    // Whichever wins consumes the pending cue. Dropping this object also
    // cancels callbacks that were queued for a previous voice session.
    private func resolve(_ event: Double?) {
        guard let fire = waiting else { return }
        waiting = nil
        monitor.cancel()
        fire(event)
    }
}
