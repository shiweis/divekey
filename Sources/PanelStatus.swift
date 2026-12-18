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
            title = "Practicing"
            detail = "No voice command sent. Practice ends in 15 seconds or when you stop."
        } else if c.idleStatus == .failed {
            kind = .caution
            title = c.state
            detail = c.info
        } else if c.testOnly {
            kind = .idle
            title = "Practice ready"
            detail = "Test gestures and cues for 15 seconds. Practice never starts Skydive or opens the mic."
        } else if !trusted {
            kind = .caution
            title = "Access needed"
            detail = "Allow DiveKey in System Settings to control Skydive. You can still use Practice."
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
                    "Sound cues are off. Watch for Voice on before speaking."
            }
        } else if c.idleStatus == .closed {
            kind = .idle
            title = "Skydive closed"
            detail = c.handsFree ? "Open Skydive before your next squeeze. Hands-free won’t open it." :
                "Start Voice opens Skydive. To arm hands-free, open Skydive first."
        } else if c.idleStatus == .unavailable {
            kind = .caution
            title = "Check Skydive"
            detail = "Check the Session menu in Skydive, then use Diagnostics to refresh status."
        } else {
            kind = .idle
            title = "Live mode"
            detail = "Check Skydive before starting. It can hear you, see the screen and take actions."
        }
    }
}
