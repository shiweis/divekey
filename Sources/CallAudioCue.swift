import Foundation

/// One slow AirPods start. The Bluetooth signal can arrive on either side of
/// voice confirmation. Only the controller can authorize a ready chime.
final class CallAudioCue {
    let output: UInt32
    private let monitor = BluetoothEventMonitor()
    private var started: Double?
    private var waiting: ((Double?) -> Void)?
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    init(output: UInt32) {
        self.output = output
        // A denied or unavailable stream takes the same path as a missing
        // event. It has no bearing on voice, gesture or mute monitoring.
        try? monitor.start(.callStart, receive: { [weak self] time in
            guard let self else { return }
            if self.waiting == nil { self.started = time }
            else { self.resolve(time) }
        }, unavailable: {})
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
        if let started, now - started <= 0.75 {
            resolve(started)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.05) { [weak self] in
                self?.resolve(nil)
            }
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
