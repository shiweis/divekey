import Foundation

/// A single presentation for the window, VoiceOver and the menu bar. Last
/// commands and timestamps belong in Diagnostics, never in the current status.
struct PanelStatus {
    enum Kind { case idle, practice, working, listening, caution, danger }
    let kind: Kind
    let title: String
    let detail: String

    init(_ c: Controller, trusted: Bool, sound: Bool) {
        if c.phase == .uncertain {
            kind = .danger
            title = "Stop unconfirmed"
            detail = "Use Session → Stop Voice in Skydive. Then click Retry Stop to check again."
        } else if c.externalVoice {
            kind = .danger
            title = "Check Skydive"
            detail = "Skydive may be listening outside DiveKey. Use Stop Voice or check its Session menu."
        } else if c.phase != .idle {
            kind = c.micUnverified ? .caution : (c.phase == .live ? .listening : .working)
            title = c.state
            detail = c.phase == .opening || c.phase == .starting
                ? "Wait for listening to be confirmed before speaking." : c.info
        } else if c.hasSession {
            kind = .practice
            title = "Dry run"
            detail = "Voice stays off. Ends in 15 seconds or when you stop."
        } else if let dictation = c.dictation {
            kind = dictation.heard ? .listening : .working
            title = c.state
            detail = c.info
        } else if c.idleStatus == .failed {
            kind = .caution
            title = c.state
            detail = c.info
        } else if c.testOnly {
            kind = .idle
            title = "Dry run on"
            detail = "Squeezes, shortcuts and buttons play the chimes but never touch Skydive or the mic."
        } else if !trusted {
            kind = .caution
            title = "Accessibility needed"
            detail = "Turn on DiveKey in System Settings → Privacy & Security so it can start and stop Skydive voice."
        } else if c.taskWarning {
            kind = .caution
            title = "Check task"
            detail = c.taskNote ?? "A task may still be running after voice stopped. To end it, use Skydive → Session → Stop Skydive."
        } else if c.idleStatus == .quiet {
            kind = .idle
            title = "Voice off"
            if let note = c.taskNote {
                detail = note
            } else if c.handsFree {
                detail = c.stemMode == .toggle ?
                    "Squeeze once to talk, then once to stop. Wait a second before starting again." :
                    "Double-squeeze to talk. Squeeze once to stop. Wait a second between sessions."
            } else {
                detail = sound ? "Wait for the rising chime before speaking. Stop Voice leaves your task running." :
                    "Sounds are off. Watch for Voice on before speaking."
            }
        } else if c.idleStatus == .closed {
            kind = .idle
            title = "Skydive closed"
            detail = c.handsFree ? "Open Skydive before your next squeeze. A squeeze won’t open it." :
                "Start Voice opens Skydive. To turn on AirPods controls, open Skydive first."
        } else if c.idleStatus == .unavailable {
            kind = .caution
            title = "Check Skydive"
            detail = "Check the Session menu in Skydive, then click Check Skydive in Diagnostics."
        } else {
            kind = .idle
            title = "Voice off"
            detail = "When voice is on, Skydive can hear you, see the screen and take actions."
        }
    }
}
