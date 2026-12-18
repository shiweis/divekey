import Foundation
import CoreFoundation

/// Experimental, stop-only accessory signal. It does not change macOS mute,
/// read the microphone, subscribe to logs, or opt into recording.
/// The notification name is undocumented and may disappear across releases.
/// See https://github.com/cyanicr/podsmute for the notification name.
final class AccessoryMute {
    static let shared = AccessoryMute()
    private init() {}
    private var stop: (() -> Void)?
    private let name = "com.apple.audioaccessoryd.MuteState" as CFString

    func listen(_ handler: @escaping () -> Void) {
        precondition(Thread.isMainThread)
        cancel()
        stop = handler
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(), { _,_,_,_,_ in
                // macOS delivers Darwin notifications on the main run loop.
                // Keep only the stop handler for the current armed session.
                guard Thread.isMainThread else { return }
                AccessoryMute.shared.stop?()
            }, name, nil, .deliverImmediately)
    }

    func cancel() {
        precondition(Thread.isMainThread)
        guard stop != nil else { return }
        stop = nil
        CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(), CFNotificationName(name), nil)
    }
}
