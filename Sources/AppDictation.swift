import Foundation

/// What a squeeze starts. Skydive is the default. With `activeApp`, a squeeze
/// while Claude or ChatGPT is in front toggles that app's own dictation in the
/// chat being typed in. In every other app a squeeze still starts Skydive.
enum SqueezeTarget: String, CaseIterable {
    // The default comes first, so the menu lists it first.
    case skydive, activeApp

    static let standard = SqueezeTarget.skydive

    /// The saved choice, or the default when nothing valid was saved.
    static func saved(_ value: String?) -> SqueezeTarget {
        value.flatMap(SqueezeTarget.init(rawValue:)) ?? standard
    }

    var title: String {
        self == .skydive ? "Skydive voice" : "Dictation in the app in front"
    }
}

/// An app with a shortcut that starts and stops dictation in the chat being
/// typed in. Both are the apps' defaults, read from Claude 19.39161 and
/// ChatGPT 26.1215 on macOS, and both toggle. Someone who changes the shortcut
/// in the app needs to change it back for squeezes to work.
struct DictationApp: Equatable {
    struct Modifiers: OptionSet, Equatable {
        let rawValue: Int
        static let command = Modifiers(rawValue: 1 << 0)
        static let shift = Modifiers(rawValue: 1 << 1)
        static let option = Modifiers(rawValue: 1 << 2)
        static let control = Modifiers(rawValue: 1 << 3)
    }

    let name: String
    let bundle: String
    /// A macOS virtual key code, as in Carbon's kVK constants.
    let key: UInt16
    let modifiers: Modifiers
    let label: String

    static let ansiD: UInt16 = 0x02
    static let claude = DictationApp(name: "Claude", bundle: "com.anthropic.claudefordesktop",
                                     key: ansiD, modifiers: .command, label: "⌘D")
    // The ChatGPT app that includes Codex uses the Codex bundle identifier.
    static let chatGPT = DictationApp(name: "ChatGPT", bundle: "com.openai.codex",
                                      key: ansiD, modifiers: [.shift, .command], label: "⇧⌘D")
    static let known = [claude, chatGPT]

    static func matching(_ bundle: String?) -> DictationApp? {
        known.first { $0.bundle == bundle }
    }

    /// The app itself or one of its helper processes, which record audio
    /// for Electron apps.
    func owns(_ client: String) -> Bool {
        client == bundle || client.hasPrefix(bundle + ".")
    }

    /// Whether any of the app's Core Audio clients is using a microphone.
    /// An app with no client isn't recording. An unreadable flag, with none
    /// reading on, leaves the answer unknown.
    func recording(_ clients: [(bundle: String, input: Bool?)]) -> Bool? {
        let flags = clients.filter { owns($0.bundle) }.map { $0.input }
        if flags.contains(true) { return true }
        return flags.contains(nil) ? nil : false
    }
}

/// One dictation a squeeze started. The shortcut is a toggle, so pressing it
/// after the app has stopped by itself would start dictation again. Only
/// Core Audio tells DiveKey whether the app is recording.
struct DictationSession {
    /// A start that the app's microphone never confirms ends after this long.
    static let confirmLimit = 5.0
    /// Quiet readings in a row, after a confirmed start, that mean the app
    /// stopped by itself: its own button, its time limit or a typed shortcut.
    static let quietReadsToEnd = 2

    let app: DictationApp
    let pid: pid_t
    let started: Double
    private(set) var heard = false
    private var quietReads = 0

    init(app: DictationApp, pid: pid_t, started: Double) {
        self.app = app
        self.pid = pid
        self.started = started
    }

    enum Change: Equatable { case none, confirmed, endedInApp, unconfirmed }

    /// One Core Audio reading. nil means it couldn't be read.
    mutating func observe(_ recording: Bool?, at time: Double) -> Change {
        if recording == true {
            quietReads = 0
            guard !heard else { return .none }
            heard = true
            return .confirmed
        }
        if !heard {
            return time - started >= Self.confirmLimit ? .unconfirmed : .none
        }
        guard recording == false else { return .none }
        quietReads += 1
        return quietReads >= Self.quietReadsToEnd ? .endedInApp : .none
    }

    /// Whether a stop should press the shortcut. Pressing while the app isn't
    /// recording would start dictation, so only a quiet reading holds it back.
    /// An unreadable one presses: the person asked to stop.
    static func shouldPress(recording: Bool?) -> Bool {
        recording != false
    }

    /// A stop that pressed nothing before the start was confirmed. The app
    /// can still open the microphone late, so watch until the start would
    /// have been called unconfirmed and stop a late start once.
    func watchesLateStart(recording: Bool?) -> Bool {
        !heard && recording == false
    }
}
