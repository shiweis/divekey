import Foundation

struct TaskLimit: Equatable {
    static let range = 1...240
    var enabled = false
    var minutes = 15

    // Keep the 0.1.23 keys. Only an explicit time limit with a valid
    // duration carries over. Older choices never authorize a fixed cutoff.
    static func load(from prefs: UserDefaults) -> Self {
        guard let value = prefs.object(forKey: "taskLimitMinutes") as? NSNumber,
              CFGetTypeID(value) != CFBooleanGetTypeID(),
              let minutes = value as? Int, range.contains(minutes) else { return Self() }
        return Self(enabled: prefs.string(forKey: "afterVoice") == "timeLimit", minutes: minutes)
    }

    func save(to prefs: UserDefaults) {
        prefs.set(minutes, forKey: "taskLimitMinutes")
        prefs.set(enabled ? "timeLimit" : "off", forKey: "afterVoice")
    }
}

// "Clear" means the composer was readable without a busy label. Skydive
// doesn't expose task IDs or guarantee that work has finished.
enum TaskActivity: String {
    case unknown = "Work status unknown"
    case clear = "No busy label"
    case working = "Working"
    case thinking = "Thinking"

    static func observed(_ labels: Set<String>, complete: Bool) -> Self {
        if labels.contains("Working") { return .working }
        if labels.contains("Thinking") { return .thinking }
        return complete && labels.contains("Voice available") ? .clear : .unknown
    }
}

struct Reading {
    var open = false
    var start = false
    var stop = false
    var input: Bool? = nil
    // Skydive can record through macOS screen capture. Core Audio then
    // credits the microphone to the capture service, which may be recording
    // for another app. Only Voice.attributed decides when it counts.
    var captureInput: Bool? = nil
    var note = ""
    var indicator = ""
    // Session → Stop Skydive is distinct from Stop Voice. A missing menu
    // item or an unreadable enabled flag cannot tell us whether a task ended.
    var taskStopEnabled: Bool?
    var activity: TaskActivity = .unknown
    var taskSummary: String {
        if !open { return "Skydive closed" }
        if taskStopEnabled == true { return "Stop Skydive available · " + activity.rawValue }
        if indicator == "Task running" { return "Work indicated" }
        return taskStopEnabled == false ? "No task reported" : "Task status unknown"
    }
    var diagnostics: String {
        open ? "Skydive open · " + taskSummary + "\n" + note : note
    }
    // Progress labels are diagnostic only. The time limit can interrupt work.
    var canStopTask: Bool { quiet && taskStopEnabled == true }
    // Either signal is enough to avoid starting over someone else's session.
    // Confirming that our own session is ready still requires stronger evidence.
    var hasVoiceActivity: Bool { stop || input == true }
    // A matching composer control and the Stop Voice menu independently
    // indicate voice mode even if Core Audio doesn't attribute the stream.
    var live: Bool {
        guard open && stop && !start else { return false }
        if ["Usage pause","Setup needed","Connection error","Mic muted","Connecting"].contains(indicator) { return false }
        return input == true || indicator == "Listening UI"
    }
    // Only for an already confirmed session. Skydive can hide the composer
    // while the Session menu still gives us control of voice.
    var canContinue: Bool {
        live || (open && stop && !start && (indicator.isEmpty || indicator == "Task running"))
    }
    var quiet: Bool {
        open && start && !stop && input == false
            && ["", "Voice available", "Task running"].contains(indicator)
    }
}

/// All deadlines are monotonic. An AX timeout can mean the command was accepted.
/// A release before launch never schedules a start. A release after a press
/// waits for a possible late start and then shuts it down.
struct Voice {
    enum Phase: String { case idle, opening, starting, live, closing, uncertain }
    enum Effect: Equatable { case wait, pressStart, pressStop, ready, reminder, ended, failed, canceled }
    private(set) var phase: Phase = .idle
    private static let startTimeout = 13.0
    private var startRequestedAt: Double?
    var sentStart: Bool { startRequestedAt != nil }
    private var cold = false
    private var sentStop = false
    private var retryingStopPreflight = false
    private var retryQuietAfter = Double.infinity
    private var sawActive = false
    private var deadline = 0.0
    private var reminderAt: Double?
    private var quietSince: Double?
    // Whether the screen-capture microphone was off in this attempt's first
    // reading. Only then can it belong to the voice this attempt turned on.
    private var captureIdleAtStart: Bool?
    var monitoring: Bool { phase != .idle && phase != .uncertain }
    // A deadline must never retry a Stop whose outcome is unknown.
    var acceptsAutomaticStop: Bool { phase == .opening || phase == .starting || phase == .live }
    var risk: Bool { cold || sentStart || phase == .live || phase == .closing || phase == .uncertain }
    mutating func begin(_ t: Double, launching: Bool = false) {
        guard phase == .idle else { return }
        self = Voice()
        phase = .opening
        cold = launching
        deadline = t + 10
    }
    mutating func stop(_ t: Double) {
        guard phase != .closing else { return }
        if phase == .opening && !cold { self = Voice(); return }
        deadline = t + 7
        if phase == .uncertain, let startRequestedAt, !sawActive {
            // On explicit recheck, allow fresh stable silence after the original
            // startup window. An early release can time out before that window.
            retryQuietAfter = startRequestedAt + Self.startTimeout
            deadline = max(deadline, retryQuietAfter + 2)
        }
        phase = .closing
        reminderAt = nil
        sentStop = false
        retryingStopPreflight = false
        quietSince = nil
    }
    /// Call immediately after a failed preflight, only if no AX press was attempted.
    /// An attempted press, including an AX timeout, must never be replayed.
    mutating func pressNotDispatched(_ effect: Effect) {
        switch effect {
        case .pressStart:
            guard phase == .starting, let requested = startRequestedAt else { return }
            startRequestedAt = nil
            // Launch alone can start voice. Keep watching for a late activation.
            if cold { stop(requested) } else { self = Voice() }
        case .pressStop:
            guard phase == .closing, sentStop, !retryingStopPreflight else { return }
            sentStop = false
            retryingStopPreflight = true
        default: break
        }
    }
    /// Counts the screen-capture microphone as Skydive's input when it was off
    /// as this attempt began. It then also has to stop before a stop is
    /// confirmed. A capture that was already running never counts, so
    /// another app's recording can't confirm voice or block a start.
    func attributed(_ s: Reading) -> Reading {
        guard captureIdleAtStart == true, s.open, s.captureInput == true, s.input != true else { return s }
        var counted = s
        counted.input = true
        return counted
    }
    mutating func step(_ reading: Reading, _ t: Double) -> Effect {
        if captureIdleAtStart == nil && monitoring { captureIdleAtStart = reading.captureInput == false }
        let s = attributed(reading)
        switch phase {
        case .idle, .uncertain: return .wait
        case .opening:
            if t >= deadline {
                if cold { stop(t); return step(s,t) }
                self = Voice(); return .failed
            }
            // Some versions start listening as soon as the composer appears.
            if cold && s.live {
                sawActive = true
                phase = .live
                reminderAt = t + 60
                return .ready
            }
            // On a warm start, never queue a start behind an existing session.
            // Otherwise the owner stopping it could turn the microphone back on.
            if !cold && s.hasVoiceActivity { self = Voice(); return .canceled }
            if s.indicator == "Usage pause" || s.indicator == "Setup needed" {
                if cold && s.hasVoiceActivity { stop(t); return step(s,t) }
                self = Voice(); return .failed
            }
            if s.quiet {
                startRequestedAt = t
                phase = .starting
                deadline = t + Self.startTimeout
                return .pressStart
            }
        case .starting:
            if s.hasVoiceActivity { sawActive = true }
            if s.live {
                phase = .live
                reminderAt = t + 60
                return .ready
            }
            if t >= deadline { stop(t); return step(s, t) }
        case .live:
            // Only our already-confirmed voice connection can be ended by mute.
            // A busy task, paused run or muted external connection is not a trigger.
            if s.stop && !s.start && s.indicator == "Mic muted" {
                stop(t)
                return step(s, t)
            }
            // The reminder also matters when voice may still be listening
            // behind another window. Never infer a new start from the menu alone.
            if let due = reminderAt, t >= due, s.canContinue {
                reminderAt = nil
                quietSince = nil
                return .reminder
            }
            if s.quiet {
                if quietSince == nil { quietSince = t }
                if t - (quietSince ?? t) >= 0.25 { self = Voice(); return .ended }
            } else { quietSince = nil }
        case .closing:
            if s.hasVoiceActivity { sawActive = true }
            if s.stop && !sentStop && (!retryingStopPreflight || t < deadline) {
                sentStop = true
                quietSince = nil
                return .pressStop
            }
            // Do not treat a still-idle menu as proof when a start is in flight.
            if s.quiet && (!sentStart || sawActive || t >= retryQuietAfter) {
                if quietSince == nil { quietSince = t }
                let minimumQuiet = (cold || sentStart) && !sawActive ? 1.5 : 0.20
                if t - (quietSince ?? t) >= minimumQuiet {
                    let heard = sawActive
                    self = Voice()
                    return heard ? .ended : .canceled
                }
            } else { quietSince = nil }
            if t >= deadline {
                phase = .uncertain
                return .failed
            }
        }
        return .wait
    }
}
