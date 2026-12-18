import Foundation

enum StemMode: String, CaseIterable {
    case separate, toggle

    var title: String {
        self == .separate ? "Double to start, single to stop" : "Single squeeze to toggle"
    }
    var instruction: String {
        self == .separate ? "Double squeeze to start" : "Single squeeze to start"
    }
    func starts(_ command: StemCommand) -> Bool {
        self == .separate ? command == .next : command == .pause || command == .playPause
    }
    var mediaHint: String {
        self == .separate ? "Next to talk · Pause to stop" : "Play/Pause to toggle voice"
    }
}

enum StemCommand: String {
    case next = "Next", pause = "Pause", playPause = "Play/Pause", play = "Play", stop = "Media Stop"
}

/// One arming, spanning any number of voice sessions. Remote command handlers may run off the
/// main thread and must decide synchronously whether to consume the command.
final class ExclusiveControls {
    static let seconds = 600
    static let title = "Try AirPods · \(seconds / 60)m"
    static let liveTitle = "Arm hands-free"
    let live: Bool
    let mode: StemMode
    let practiceDeadline: Double?
    var armSeconds: Int? { live ? nil : Self.seconds }
    init(live: Bool = false, mode: StemMode = .separate, practiceDeadline: Double? = nil) {
        self.live = live
        self.mode = mode
        self.practiceDeadline = live ? nil :
            (practiceDeadline ?? ProcessInfo.processInfo.systemUptime + Double(Self.seconds))
    }

    static func allowed(practice: Bool, busy: Bool) -> Bool {
        practice && !busy
    }
    static func liveAllowed(practice: Bool, busy: Bool, trusted: Bool, muteStop: Bool) -> Bool {
        !practice && !busy && trusted && muteStop
    }

    func permitsStart(practice: Bool, command: StemCommand?, brief: Bool) -> Bool {
        guard !brief, practice != live else { return false }
        // Practice can also be entered from its button or shortcut.
        guard let command else { return practice }
        return mode.starts(command)
    }

    private let lock = NSLock()
    private var busy = false
    private var ended = false

    func setBusy(_ value: Bool) { lock.withLock { busy = value } }
    func end() { lock.withLock { ended = true } }

    func consumes(_ command: StemCommand) -> Bool {
        lock.withLock { !ended && (mode.starts(command) || busy) }
    }
}

/// Media commands don't identify the physical device. In particular an automatic
/// Play on reinsertion should never turn on the mic. The armed silent player is
/// already playing, so the usual single squeeze arrives as Pause or Play/Pause.
struct StemRouter {
    enum Action { case start, stop, ignore }
    private var acceptStartsAfter = -Double.infinity
    private var lastToggleStart = -Double.infinity

    mutating func blockRestarts(at time: Double) {
        // A delayed Pause after a mute, stop, or timeout mustn't immediately reopen voice.
        acceptStartsAfter = max(acceptStartsAfter, time + 1)
        lastToggleStart = -.infinity
    }

    mutating func handle(_ command: StemCommand, mode: StemMode, busy: Bool,
                         received: Double, now: Double) -> Action {
        let single = command == .pause || command == .playPause
        if busy {
            guard command != .next else { return .ignore }
            if single && mode == .toggle && received - lastToggleStart < 0.25 { return .ignore }
            return .stop
        }
        guard received >= acceptStartsAfter, received <= now, now - received < 1 else { return .ignore }
        guard mode.starts(command) else { return .ignore }
        acceptStartsAfter = received + 0.4
        lastToggleStart = mode == .toggle ? received : -.infinity
        return .start
    }
}
