import Carbon.HIToolbox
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

/// A key with modifiers that DiveKey can press, as a macOS virtual key code.
/// Codes are key positions on the US layout, as in Carbon's kVK constants.
struct KeyChord: Equatable {
    struct Modifiers: OptionSet, Equatable {
        let rawValue: Int
        static let command = Modifiers(rawValue: 1 << 0)
        static let shift = Modifiers(rawValue: 1 << 1)
        static let option = Modifiers(rawValue: 1 << 2)
        static let control = Modifiers(rawValue: 1 << 3)
    }

    let key: UInt16
    let modifiers: Modifiers
    let label: String

    init(key: UInt16, modifiers: Modifiers, keyLabel: String) {
        self.key = key
        self.modifiers = modifiers
        let symbols: [(Modifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        label = symbols.filter { modifiers.contains($0.0) }.map { $0.1 }.joined() + keyLabel
    }

    /// An Electron-style accelerator, as Claude and ChatGPT save them:
    /// "Shift+Command+D", "CmdOrCtrl+Shift+D", "Ctrl+Alt+Space". Case doesn't
    /// matter. nil for what DiveKey can't press: two-step shortcuts, Fn or
    /// the Dictation key, Plus and other shifted symbols, or anything without
    /// exactly one key.
    init?(accelerator: String) {
        let text = accelerator.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        var modifiers = Modifiers()
        var key: (code: UInt16, label: String)?
        for part in text.components(separatedBy: "+") {
            let name = part.lowercased()
            if let modifier = Self.modifierNames[name] {
                modifiers.insert(modifier)
            } else if key == nil, let code = Self.keyNamed(name) {
                key = code
            } else {
                return nil
            }
        }
        guard let key else { return nil }
        self.init(key: key.code, modifiers: modifiers, keyLabel: key.label)
    }

    // On a Mac, Electron reads Super and Meta as Command too.
    private static let modifierNames: [String: Modifiers] = [
        "command": .command, "cmd": .command, "commandorcontrol": .command, "cmdorctrl": .command,
        "super": .command, "meta": .command, "mod": .command,
        "control": .control, "ctrl": .control,
        "alt": .option, "option": .option, "opt": .option,
        "shift": .shift
    ]

    private static let letters: [Int] = [kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F,
        kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M, kVK_ANSI_N, kVK_ANSI_O,
        kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T, kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X,
        kVK_ANSI_Y, kVK_ANSI_Z]
    private static let digits: [Int] = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
        kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
    private static let functionKeys: [Int] = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8,
        kVK_F9, kVK_F10, kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
    private static let named: [String: (Int, String)] = [
        "space": (kVK_Space, "Space"), "tab": (kVK_Tab, "Tab"),
        "enter": (kVK_Return, "Return"), "return": (kVK_Return, "Return"),
        "escape": (kVK_Escape, "Esc"), "esc": (kVK_Escape, "Esc"),
        "backspace": (kVK_Delete, "Delete"), "delete": (kVK_ForwardDelete, "Forward Delete"),
        "up": (kVK_UpArrow, "↑"), "down": (kVK_DownArrow, "↓"), "left": (kVK_LeftArrow, "←"), "right": (kVK_RightArrow, "→"),
        "home": (kVK_Home, "Home"), "end": (kVK_End, "End"),
        "pageup": (kVK_PageUp, "Page Up"), "pagedown": (kVK_PageDown, "Page Down"),
        "-": (kVK_ANSI_Minus, "-"), "=": (kVK_ANSI_Equal, "="), "[": (kVK_ANSI_LeftBracket, "["),
        "]": (kVK_ANSI_RightBracket, "]"), "\\": (kVK_ANSI_Backslash, "\\"), ";": (kVK_ANSI_Semicolon, ";"),
        "'": (kVK_ANSI_Quote, "'"), ",": (kVK_ANSI_Comma, ","), ".": (kVK_ANSI_Period, "."),
        "/": (kVK_ANSI_Slash, "/"), "`": (kVK_ANSI_Grave, "`")
    ]

    private static func keyNamed(_ name: String) -> (code: UInt16, label: String)? {
        let scalars = name.unicodeScalars
        if scalars.count == 1, let value = scalars.first?.value {
            if (97...122).contains(value) { return (UInt16(letters[Int(value - 97)]), name.uppercased()) }
            if (48...57).contains(value) { return (UInt16(digits[Int(value - 48)]), name) }
        }
        if name.hasPrefix("f"), let number = Int(name.dropFirst()), (1...functionKeys.count).contains(number) {
            return (UInt16(functionKeys[number - 1]), "F\(number)")
        }
        guard let entry = named[name] else { return nil }
        return (UInt16(entry.0), entry.1)
    }
}

/// The dictation shortcut an app's settings name.
enum SavedShortcut: Equatable {
    case chord(KeyChord)
    /// Turned off in the app, so there is nothing to press.
    case off
    /// Saved, but not something DiveKey can press. Holds the app's own text.
    case unsupported(String)
}

/// An app with a shortcut that starts and stops dictation in the chat being
/// typed in. The defaults were read from Claude 19.39161 and ChatGPT
/// 26.1215 on macOS, and both toggle. Each squeeze reads the shortcut from
/// the app's settings, so one the person changed works too.
struct DictationApp: Equatable {
    typealias Modifiers = KeyChord.Modifiers
    /// Where an app keeps its shortcut.
    enum Settings: Equatable {
        /// Claude's claude_desktop_config.json: preferences.dictationShortcut
        /// is "default", "off" or {"accelerator": "Shift+Command+D"}.
        case claudeConfig
        /// Codex's keybindings.json, which ChatGPT shares: a list of
        /// {"command", "key"} entries. Entries for a command replace its
        /// default, and a null key removes it.
        case codexKeybindings
    }

    let name: String
    let bundle: String
    /// The shortcut DiveKey presses: the app's default, or the saved one.
    let shortcut: KeyChord
    let settings: Settings
    /// Return pressed while the app dictates stops dictation and sends once
    /// the text is in, so DiveKey doesn't have to guess when it lands.
    /// ChatGPT's message box does this. Claude's does only behind a flag
    /// DiveKey can't read.
    let sendsWhileDictating: Bool
    /// The words appear in the message box as they're spoken, so little is
    /// left to transcribe once the microphone is off. Claude does this.
    let showsWordsLive: Bool

    var key: UInt16 { shortcut.key }
    var modifiers: Modifiers { shortcut.modifiers }
    var label: String { shortcut.label }

    static let claude = DictationApp(name: "Claude", bundle: "com.anthropic.claudefordesktop",
                                     shortcut: KeyChord(key: UInt16(kVK_ANSI_D), modifiers: .command, keyLabel: "D"),
                                     settings: .claudeConfig, sendsWhileDictating: false, showsWordsLive: true)
    // The ChatGPT app that includes Codex uses the Codex bundle identifier.
    static let chatGPT = DictationApp(name: "ChatGPT", bundle: "com.openai.codex",
                                      shortcut: KeyChord(key: UInt16(kVK_ANSI_D), modifiers: [.shift, .command], keyLabel: "D"),
                                      settings: .codexKeybindings, sendsWhileDictating: true, showsWordsLive: false)
    static let known = [claude, chatGPT]
    static let dictationCommand = "composer.toggleDictation"

    /// The same app pressing another shortcut.
    func pressing(_ chord: KeyChord) -> DictationApp {
        DictationApp(name: name, bundle: bundle, shortcut: chord, settings: settings,
                     sendsWhileDictating: sendsWhileDictating, showsWordsLive: showsWordsLive)
    }

    /// The settings file, from the home folder and the environment. Codex
    /// moves its folder with CODEX_HOME.
    func settingsPath(home: String, environment: [String: String]) -> String {
        switch settings {
        case .claudeConfig:
            return home + "/Library/Application Support/Claude/claude_desktop_config.json"
        case .codexKeybindings:
            let folder = environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? home + "/.codex"
            return folder + "/keybindings.json"
        }
    }

    /// The shortcut the settings file names. A missing or unreadable file,
    /// or a value in a shape DiveKey doesn't know, means the app's default.
    func savedShortcut(from data: Data?) -> SavedShortcut {
        let standard = SavedShortcut.chord(shortcut)
        guard let data, let json = try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed]) else {
            return standard
        }
        func parse(_ accelerator: String) -> SavedShortcut {
            KeyChord(accelerator: accelerator).map(SavedShortcut.chord) ?? .unsupported(accelerator)
        }
        switch settings {
        case .claudeConfig:
            guard let preferences = (json as? [String: Any])?["preferences"] as? [String: Any],
                  let value = preferences["dictationShortcut"] else { return standard }
            if let text = value as? String {
                switch text.lowercased() {
                case "default": return standard
                case "off": return .off
                default: return parse(text)
                }
            }
            if let accelerator = (value as? [String: Any])?["accelerator"] as? String { return parse(accelerator) }
            return standard
        case .codexKeybindings:
            guard let entries = json as? [[String: Any]] else { return standard }
            let mine = entries.filter { $0["command"] as? String == Self.dictationCommand }
            guard !mine.isEmpty else { return standard }
            let keys = mine.compactMap { $0["key"] as? String }
            if let chord = keys.lazy.compactMap(KeyChord.init(accelerator:)).first { return .chord(chord) }
            return keys.first.map(SavedShortcut.unsupported) ?? .off
        }
    }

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

/// Sending the message after a squeeze stopped dictation. Claude and ChatGPT
/// don't show their message box to other apps, so DiveKey can't see the
/// transcript arrive. It presses Return once the app's microphone has been
/// off long enough to transcribe what was said: briefly in an app that shows
/// the words as they're spoken, otherwise longer for a longer dictation.
struct DictationSend {
    /// The wait in an app that shows the words as they're spoken.
    static let liveWait = 0.5
    /// The shortest wait after the microphone turns off.
    static let shortestWait = 1.5
    /// Extra wait for each second of dictation.
    static let waitPerSecond = 0.05
    static let longestWait = 5.0
    /// A microphone still on this long after the stop means it didn't stop.
    static let micLimit = 8.0
    /// Return pressed while dictating should turn the microphone off within
    /// this long. If it doesn't, DiveKey stops dictation with the shortcut.
    static let returnStopLimit = 2.0
    /// Return, which sends in Claude and in ChatGPT's default settings.
    static let key = KeyChord(key: UInt16(kVK_Return), modifiers: [], keyLabel: "↩")

    let app: DictationApp
    let pid: pid_t
    let stopped: Double
    /// How long to wait once the microphone is off.
    let wait: Double
    private(set) var quietSince: Double?

    init(app: DictationApp, pid: pid_t, spoke: Double, stopped: Double) {
        self.app = app
        self.pid = pid
        self.stopped = stopped
        wait = app.showsWordsLive ? Self.liveWait :
            min(Self.longestWait, Self.shortestWait + Self.waitPerSecond * max(0, spoke))
    }

    enum Step: Equatable { case wait, send, micStillOn }

    /// One reading of the app's microphone. nil means it couldn't be read.
    mutating func observe(recording: Bool?, at time: Double) -> Step {
        if recording == false {
            let since = quietSince ?? time
            quietSince = since
            return time - since >= wait ? .send : .wait
        }
        if recording == true { quietSince = nil }
        return time - stopped >= Self.micLimit ? .micStillOn : .wait
    }
}
