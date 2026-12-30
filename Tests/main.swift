// Deterministic regression tests. No running apps, input devices or permissions needed.
import Foundation
import Darwin

private var passed = 0
func test(_ scenario: String, _ run: () -> Void) {
    run()
    passed += 1
    print("PASS  \(scenario)")
}
func expect(_ ok: Bool, line: UInt = #line) {
    if !ok { fatalError("Expectation failed at Tests/main.swift line \(line)") }
}

private final class FakeKeyboard {
    struct Conflict: Error { let label: String }
    var blocked = Set<String>()
    var active = [String: UInt32]()
    var attempts = [String]()

    func bind(_ key: Shortcut, id: UInt32) throws -> () -> Void {
        attempts.append(key.label)
        guard !blocked.contains(key.label), active[key.label] == nil else { throw Conflict(label: key.label) }
        active[key.label] = id
        return { expect(self.active.removeValue(forKey: key.label) == id) }
    }
}
test("Automatic tries whole pairs in order and releases partial reservations") {
    let keyboard = FakeKeyboard()
    var keys = ShortcutBindings()
    keyboard.blocked = ["⌃⌥D", "⌃⇧Space", "⌃⌥⇧D"]
    try! keys.select(.automatic, bind: keyboard.bind)
    expect(keyboard.attempts == ["⌃⌥V", "⌃⌥D", "⌃⇧Space", "⌃⌥⇧V", "⌃⌥⇧D", "⌃⌥F16", "⌃⌥F17"])
    expect(keys.isRegistered && keys.preset == .automatic)
    expect(keys.holdLabel == "⌃⌥F16" && keys.toggleLabel == "⌃⌥F17")
    try! keys.select(.functionKeys, bind: keyboard.bind)
    expect(keys.preset == .functionKeys && keyboard.attempts.count == 7 && keyboard.active.count == 2)
    keyboard.blocked = []
    try! keys.select(.automatic, bind: keyboard.bind)
    expect(keys.holdLabel == "⌃⌥V" && keys.toggleLabel == "⌃⌥D" && keyboard.active.count == 2)
}
test("manual conflicts preserve both original shortcuts without fallback") {
    let keyboard = FakeKeyboard()
    var keys = ShortcutBindings()
    try! keys.select(.controlOption, bind: keyboard.bind)
    let old = keyboard.active
    for label in ["⌃⇧Space", "⌃⇧D"] {
        keyboard.blocked = [label]
        do {
            try keys.select(.controlShift, bind: keyboard.bind)
            fatalError("Expected shortcut conflict")
        } catch {
            expect((error as? FakeKeyboard.Conflict)?.label == label)
        }
        expect(keys.preset == .controlOption && keyboard.active == old)
    }
    expect(keys.event(id: old["⌃⌥D"]!, pressed: true) == .toggle)
}
test("shortcut changes wait for release and stale events never trigger actions") {
    let keyboard = FakeKeyboard()
    var keys = ShortcutBindings()
    try! keys.select(.controlOption, bind: keyboard.bind)
    let hold = keyboard.active["⌃⌥V"]!, toggle = keyboard.active["⌃⌥D"]!
    for id in [hold,toggle] {
        expect(keys.event(id: id, pressed: false) == nil)
        expect(keys.event(id: id, pressed: true) == (id == hold ? .hold(true) : .toggle))
        expect(keys.event(id: id, pressed: true) == nil)
        do {
            try keys.select(.controlOptionShift, bind: keyboard.bind)
            fatalError("Changed shortcuts while a key was held")
        } catch { expect(keyboard.attempts.count == 2) }
        expect(keys.event(id: id, pressed: false) == (id == hold ? .hold(false) : nil))
    }
    try! keys.select(.controlOptionShift, bind: keyboard.bind)
    let newHold = keyboard.active["⌃⌥⇧V"]!
    expect(keys.event(id: newHold, pressed: true) == .hold(true))
    for id in [hold, toggle] {
        expect(keys.event(id: id, pressed: true) == nil)
        expect(keys.event(id: id, pressed: false) == nil)
    }
    expect(keys.clear() && !keys.clear() && keyboard.active.isEmpty)
    try! keys.select(.controlOptionShift, bind: keyboard.bind)
    expect(keys.event(id: newHold, pressed: false) == nil)
    expect(keys.event(id: newHold, pressed: true) == nil)
}
test("failed automatic registration leaves no keys and can be retried") {
    let keyboard = FakeKeyboard()
    keyboard.blocked = ["⌃⌥D", "⌃⇧D", "⌃⌥⇧D", "⌃⌥F17"]
    var keys = ShortcutBindings()
    do {
        try keys.select(.automatic, bind: keyboard.bind)
        fatalError("Expected no available shortcuts")
    } catch { expect(!keys.isRegistered && keyboard.active.isEmpty) }
    keyboard.blocked.remove("⌃⇧D")
    try! keys.select(.controlShift, bind: keyboard.bind)
    expect(keys.holdLabel == "⌃⇧Space" && keys.toggleLabel == "⌃⇧D")
}

let missing = Reading()
let off = Reading(open: true, start: true, input: false)
let live = Reading(open: true, stop: true, input: true)
let stopping = Reading(open: true, start: true, input: true)
let unknown = Reading(open: true, start: true, input: nil)

func pending() -> Voice {
    var v = Voice()
    v.begin(0)
    expect(v.step(off, 1) == .pressStart)
    return v
}
func speaking() -> Voice {
    var v = pending()
    expect(v.step(live, 2) == .ready)
    return v
}

test("idle does not poll, start, or interfere with external voice") {
    var v = Voice()
    expect(!v.monitoring && !v.risk)
    expect(v.step(off, 0) == .wait)
    expect(v.step(live, 100) == .wait)
    expect(v.phase == .idle && !v.sentStart)
}
test("release while launching cancels even if Skydive subsequently appears") {
    var v = Voice()
    v.begin(0)
    expect(v.monitoring && v.step(missing, 1) == .wait)
    v.stop(2)
    expect(v.step(off, 3) == .wait)
    expect(!v.sentStart && !v.monitoring && !v.risk)
}
test("cold launch with immediate auto-voice never issues a duplicate command") {
    var v = Voice()
    v.begin(0,launching:true)
    expect(v.risk && v.step(missing,0.1) == .wait)
    expect(v.step(live,1.1) == .ready && !v.sentStart)
    v.stop(1.5)
    expect(v.step(live,1.6) == .pressStop)
    expect(v.step(off,1.7) == .wait && v.step(off,2.1) == .ended)
}
test("early key up on a cold launch protects against late auto-voice") {
    var v = Voice()
    v.begin(0,launching:true)
    v.stop(0.1)
    expect(v.step(missing,0.2) == .wait)
    expect(v.step(off,0.5) == .wait)
    expect(v.step(live,1.1) == .pressStop && !v.sentStart)
    expect(v.step(off,1.7) == .wait && v.step(off,2.1) == .ended)
}
test("canceling a cold launch leaves the quiet composer alone") {
    var v = Voice()
    v.begin(0,launching:true)
    v.stop(0.1)
    expect(v.step(off,0.2) == .wait)
    expect(v.step(off,0.6) == .wait)
    expect(v.step(off,1.9) == .canceled && !v.risk)
}
test("launch deadline prevents a stale start") {
    var v = Voice()
    v.begin(0)
    expect(v.step(unknown, 1) == .wait)
    expect(v.step(Reading(open: true), 2) == .wait)
    expect(v.step(missing, 9.9) == .wait)
    expect(v.step(off, 10) == .failed)
    expect(!v.monitoring && !v.risk)
}
test("a warm start cannot wait for another voice session to end") {
    for activity in [live, stopping, Reading(open: true, stop: true, input: false),
                     Reading(open: true, start: true, stop: true, input: false)] {
        var v = Voice()
        v.begin(0)
        expect(v.step(unknown, 0.1) == .wait)
        expect(v.step(activity, 0.2) == .canceled)
        expect(v.step(off, 0.3) == .wait)
        expect(!v.sentStart && !v.monitoring && !v.risk)
    }
}
test("an unreadable menu can recover before a warm start") {
    var v = Voice()
    v.begin(0)
    expect(v.step(unknown, 0.1) == .wait)
    expect(v.step(off, 0.2) == .pressStart)
}
test("failed start preflight never retries or adopts a warm external session") {
    var v = pending()
    v.pressNotDispatched(.pressStart)
    expect(v.phase == .idle && !v.sentStart && !v.risk)
    expect(v.step(off, 1.2) == .wait)
    expect(v.step(live, 1.4) == .wait && !v.monitoring)
}
test("failed cold start preflight still guards against delayed automatic voice") {
    var v = Voice()
    v.begin(0, launching: true)
    expect(v.step(off, 1) == .pressStart)
    v.pressNotDispatched(.pressStart)
    expect(v.phase == .closing && !v.sentStart && v.risk)
    expect(v.step(off, 1.2) == .wait)
    expect(v.step(off, 2) == .wait)
    expect(v.step(live, 2.2) == .pressStop)
    expect(v.step(off, 2.4) == .wait && v.step(off, 2.7) == .ended)
}
test("missed stop preflight retries only on a fresh enabled stop") {
    var v = speaking()
    v.stop(3)
    expect(v.step(live, 3.1) == .pressStop)
    v.pressNotDispatched(.pressStop)
    expect(v.step(missing, 3.2) == .wait)
    expect(v.step(off, 3.3) == .wait)
    expect(v.step(live, 3.4) == .pressStop)
    expect(v.step(live, 3.6) == .wait)
    expect(v.step(off, 4) == .wait && v.step(off, 4.25) == .ended)
}
test("stop preflight retry is limited to one within the original deadline") {
    for retryInTime in [true, false] {
        var v = speaking()
        v.stop(3)
        expect(v.step(live, 3.1) == .pressStop)
        v.pressNotDispatched(.pressStop)
        if retryInTime {
            expect(v.step(live, 4) == .pressStop)
            v.pressNotDispatched(.pressStop)
            expect(v.step(live, 5) == .wait)
        }
        expect(v.step(live, 10) == .failed && v.phase == .uncertain)
    }
}
test("one start, confirmed readiness, one voice stop, verified silence") {
    var v = pending()
    v.begin(1.1)
    expect(v.step(off, 1.2) == .wait)
    expect(v.step(Reading(open: true, stop: true, input: false), 1.4) == .wait)
    expect(v.step(stopping, 1.6) == .wait)
    expect(v.step(live, 2) == .ready)
    expect(v.step(live, 3) == .wait)
    v.stop(4)
    expect(v.step(live, 4) == .pressStop)
    v.stop(4.1)
    expect(v.step(live, 4.2) == .wait)
    expect(v.step(stopping, 4.4) == .wait)
    expect(v.step(off, 4.5) == .wait)
    expect(v.step(unknown, 4.6) == .wait)
    expect(v.step(off, 5) == .wait)
    expect(v.step(off, 5.25) == .ended)
    expect(v.phase == .idle && !v.monitoring && !v.risk)
}
test("release after start request catches late microphone activation") {
    var v = pending()
    v.stop(1.1)
    expect(v.step(off, 1.2) == .wait)
    expect(v.step(off, 2) == .wait)
    expect(v.step(live, 3) == .pressStop)
    expect(v.step(off, 3.1) == .wait)
    expect(v.step(off, 3.4) == .ended)
}
test("unconfirmed start times out without a false success chime") {
    var v = pending()
    expect(v.step(off, 14) == .wait)
    expect(v.phase == .closing && v.risk)
    expect(v.step(off, 21) == .failed)
    expect(v.phase == .uncertain && v.risk)
}
test("retry Stop after unconfirmed start requires fresh stable quiet") {
    var v = pending()
    expect(v.step(off, 14) == .wait && v.step(off, 21) == .failed)
    v.stop(22)
    expect(v.step(off, 22) == .wait && v.step(off, 23) == .wait)
    expect(v.step(unknown, 23.25) == .wait)
    expect(v.step(off, 23.5) == .wait && v.step(off, 24.75) == .wait)
    expect(v.step(off, 25) == .canceled && !v.risk)
}
test("early Stop retry waits out the pending start and can catch late voice") {
    var v = pending()
    v.stop(2)
    expect(v.step(off, 9) == .failed)
    v.stop(9)
    expect(v.step(off, 9.25) == .wait && v.step(off, 13.75) == .wait)
    expect(v.step(off, 14) == .wait)
    var late = v
    expect(late.step(live, 14.5) == .pressStop)
    expect(v.step(off, 15.25) == .wait && v.step(off, 15.5) == .canceled)
}
test("lost stop confirmation warns and blocks another start until resolved") {
    var v = speaking()
    v.stop(3)
    expect(v.step(live, 3) == .pressStop)
    expect(v.step(missing, 5) == .wait)
    expect(v.step(unknown, 10) == .failed)
    expect(v.phase == .uncertain && v.risk)
    v.begin(11)
    expect(v.step(off, 11) == .wait && v.phase == .uncertain)
    v.stop(12)
    expect(v.step(live, 12) == .pressStop)
    expect(v.step(off, 13) == .wait)
    expect(v.step(off, 13.25) == .ended)
}
test("one reminder leaves voice active until manually stopped") {
    var v = speaking()
    expect(v.step(live, 62) == .reminder)
    expect(v.phase == .live && v.monitoring && v.risk)
    expect(v.step(live, 62.2) == .wait)
    expect(v.step(live, 122) == .wait)
    expect(v.step(live, 3602) == .wait && v.phase == .live)
    v.stop(3603)
    expect(v.step(live, 3603) == .pressStop)
    expect(v.step(off, 3604) == .wait && v.step(off, 3604.25) == .ended)
}
test("external stop requires stable silence") {
    var v = speaking()
    expect(v.step(off, 3) == .wait)
    expect(v.step(live, 3.1) == .wait)
    expect(v.step(off, 3.5) == .wait)
    expect(v.step(off, 3.8) == .ended)
}

test("two matching Skydive controls indicate Voice even when Core Audio stays idle") {
    var v = pending()
    var ui = Reading(open:true,stop:true,input:false)
    expect(v.step(ui,1.1) == .wait)
    ui.indicator = "Listening UI"
    expect(v.step(ui,1.5) == .ready)
    v.stop(2)
    expect(v.step(ui,2.1) == .pressStop)
    expect(v.step(off,2.2) == .wait && v.step(off,2.7) == .ended)
}
test("a screen-capture mic that starts after the press confirms voice and must stop") {
    var quietOff = off
    quietOff.captureInput = false
    var v = Voice()
    v.begin(0)
    expect(v.step(quietOff, 0.1) == .pressStart)
    var capture = Reading(open: true, stop: true, input: false, captureInput: true)
    expect(!capture.live && capture.hasVoiceActivity)
    expect(v.step(capture, 1) == .ready && v.attributed(capture).live)
    v.stop(2)
    expect(v.step(capture, 2.1) == .pressStop)
    capture = Reading(open: true, start: true, input: false, captureInput: true)
    expect(capture.quiet && !v.attributed(capture).quiet)
    expect(v.step(capture, 2.2) == .wait && v.step(capture, 3) == .wait)
    expect(v.step(quietOff, 3.1) == .wait && v.step(quietOff, 3.35) == .ended)
    expect(!v.attributed(Reading(open: true, stop: true, captureInput: true)).live)
}
test("a screen-capture mic already on, or unreadable, never confirms voice") {
    for before: Bool? in [true, nil] {
        var idle = off
        idle.captureInput = before
        var v = Voice()
        v.begin(0)
        expect(v.step(idle, 0.1) == .pressStart)
        let capture = Reading(open: true, stop: true, input: false, captureInput: true)
        expect(v.attributed(capture).input == false)
        expect(v.step(capture, 1) == .wait && v.step(capture, 13) == .wait)
        expect(v.step(capture, 13.2) == .pressStop && v.phase == .closing)
        var stopped = off
        stopped.captureInput = true
        expect(v.step(stopped, 13.3) == .wait && v.step(stopped, 13.55) == .ended)
    }
}
test("inconsistent controls, muted, paused or connecting never chime ready") {
    for status in ["Connecting","Usage pause","Mic muted","Connection error","Setup needed"] {
        var v = pending()
        var x = live
        x.indicator = status
        expect(v.step(x,1.2) == .wait)
    }
    var y = off
    y.indicator = "Listening UI"
    expect(!y.live && !y.quiet)
}
test("contradictory voice indicators cannot authorize start or confirm silence") {
    for indicator in ["Listening UI", "Mic muted", "Connecting", "Connection error"] {
        var conflict = off
        conflict.indicator = indicator
        expect(!conflict.quiet)
        var opening = Voice()
        opening.begin(0)
        expect(opening.step(conflict, 1) == .wait && !opening.sentStart)
        var v = speaking()
        expect(v.step(conflict, 3) == .wait && v.step(conflict, 4) == .wait)
        v.stop(5)
        expect(v.step(conflict, 6) == .wait && v.step(conflict, 7) == .wait)
        expect(v.step(off, 8) == .wait && v.step(off, 8.25) == .ended)
    }
}
// 20 Hz synthetic pitch stream, in degrees relative to a neutral position.
func nodCount(_ samples: [Double]) -> Int {
    var nod = DoubleNod()
    var count = 0
    let neutral = Array(repeating: 0.0, count: 8)
    for (index, angle) in (neutral + samples).enumerated() {
        if nod.sample(pitch: angle * .pi / 180, at: Double(index) / 20) { count += 1 }
    }
    return count
}
let down: [Double] = [7, 15, 18, 11, 3, 0, 0]
let up = down.map { -$0 }
test("two full same-direction nods trigger once") {
    expect(nodCount(down + down) == 1)
    expect(nodCount(up + up) == 1)
}
test("single, mixed, shallow, and widely separated movements stay quiet") {
    expect(nodCount(down) == 0)
    expect(nodCount(down + up) == 0)
    expect(nodCount((down + down).map { $0 / 2 }) == 0)
    expect(nodCount(down + Array(repeating: 0, count: 20) + down) == 0)
}
let muted = Reading(open: true, stop: true, input: false, indicator: "Mic muted")
test("a muted mic during startup cannot claim readiness or request a stop") {
    var v = pending()
    expect(v.step(muted, 1.5) == .wait && v.phase == .starting)
    expect(v.step(live, 2) == .ready)
    expect(v.step(muted, 2.1) == .pressStop)
    expect(v.step(muted, 2.2) == .wait && v.phase == .closing)
    expect(v.step(off, 3) == .wait && v.step(off, 3.25) == .ended)
}
test("a mute signal cannot stop a session DiveKey did not start") {
    var v = Voice()
    expect(v.step(muted, 0) == .wait)
    v.begin(1)
    expect(v.step(muted, 1.5) == .canceled && !v.sentStart)
    expect(v.step(live, 2) == .wait)
    expect(v.step(muted, 3) == .wait && !v.risk)
}
test("only a valid, explicitly enabled task limit survives an upgrade") {
    let suite = "DiveKey.TaskLimitTests." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    expect(TaskLimit.load(from: prefs) == TaskLimit())
    prefs.set(true, forKey: "taskReminder")
    expect(!TaskLimit.load(from: prefs).enabled)
    prefs.set(23, forKey: "taskLimitMinutes")
    for old in ["remind", "autoStop", "off", "unknown"] {
        prefs.set(old, forKey: "afterVoice")
        let limit = TaskLimit.load(from: prefs)
        expect(!limit.enabled && limit.minutes == 23)
    }
    prefs.set("timeLimit", forKey: "afterVoice")
    for invalid: Any? in [nil, true, "15", 1.5, 0, -1, 241] {
        prefs.set(invalid, forKey: "taskLimitMinutes")
        expect(TaskLimit.load(from: prefs) == TaskLimit())
    }
    for minutes in [1, 15, 240] {
        prefs.set(minutes, forKey: "taskLimitMinutes")
        let limit = TaskLimit(enabled: true, minutes: minutes)
        expect(TaskLimit.load(from: prefs) == limit)
    }
    for enabled in [false, true] {
        let limit = TaskLimit(enabled: enabled, minutes: 37)
        limit.save(to: prefs)
        expect(TaskLimit.load(from: prefs) == limit)
    }
}
test("task time limits depend on voice and command availability, independent of work labels") {
    expect(TaskActivity.observed(["Voice available", "Thinking"], complete: true) == .thinking)
    expect(TaskActivity.observed(["Voice available", "Working"], complete: true) == .working)
    expect(TaskActivity.observed(["Working"], complete: false) == .working)
    expect(TaskActivity.observed(["Voice available"], complete: false) == .unknown)
    expect(TaskActivity.observed([], complete: true) == .unknown)
    var task = off
    task.taskStopEnabled = true
    for activity in [TaskActivity.working, .thinking, .unknown, .clear] {
        task.activity = activity
        expect(task.canStopTask)
    }
    task.input = nil
    expect(!task.canStopTask)
    task.input = true
    expect(!task.canStopTask)
    task.input = false
    task.stop = true
    expect(!task.canStopTask)
    task.stop = false
    task.taskStopEnabled = nil
    expect(!task.canStopTask)
}
test("task command availability never confirms listening or a voice stop") {
    for enabled in [true, false, nil] as [Bool?] {
        var quiet = off
        quiet.taskStopEnabled = enabled
        expect(quiet.quiet && !quiet.live && quiet.canStopTask == (enabled == true))
        var speaking = live
        speaking.taskStopEnabled = enabled
        expect(speaking.live && !speaking.quiet && !speaking.canStopTask)
        var unknown = missing
        unknown.taskStopEnabled = enabled
        expect(!unknown.live && !unknown.quiet && !unknown.canStopTask)
    }
    expect(off.taskSummary == "Task status unknown")
    expect(missing.taskSummary == "Skydive closed")
}
test("a task running or an ambiguous mute signal cannot trigger voice stop") {
    var v = speaking()
    var task = live
    task.indicator = "Task running"
    expect(v.step(task, 3) == .wait)
    var conflict = muted
    conflict.start = true
    expect(v.step(conflict, 4) == .wait)
    conflict.start = false
    conflict.stop = false
    expect(v.step(conflict, 5) == .wait && v.phase == .live)
    expect(v.step(muted, 6) == .pressStop)
    var working = off
    working.indicator = "Task running"
    expect(v.step(working, 7) == .wait && v.step(working, 7.25) == .ended)
}
for cold in [false, true] {
    test("\(cold ? "cold" : "warm") reminder is due one minute after readiness") {
        var v = Voice()
        v.begin(0, launching: cold)
        if cold { expect(v.step(missing, 1) == .wait) }
        else { expect(v.step(off, 1) == .pressStart) }
        expect(v.step(live, 5) == .ready)
        for time in [20.0, 35, 60, 64.99] {
            expect(v.step(live, time) == .wait && v.phase == .live)
        }
        expect(v.step(live, 65) == .reminder && v.phase == .live)
        expect(v.step(live, 125) == .wait)
    }
}
test("manual stop at the reminder boundary takes priority over the beep") {
    var v = speaking()
    v.stop(62)
    expect(v.step(live, 62) == .pressStop)
    expect(v.step(live, 62.1) == .wait && v.phase == .closing)
    expect(v.step(off, 63) == .wait && v.step(off, 63.25) == .ended)
    expect(v.step(live, 64) == .wait && v.phase == .idle)
}
test("mute at the reminder boundary requests voice stop without a beep") {
    var v = speaking()
    expect(v.step(muted, 62) == .pressStop && v.phase == .closing)
    expect(v.step(off, 63) == .wait && v.step(off, 63.25) == .ended)
}
test("external silence at the reminder boundary suppresses stale reminders") {
    var v = speaking()
    expect(v.step(off, 62) == .wait)
    expect(v.step(off, 62.25) == .ended)
    expect(v.step(live, 123) == .wait && v.phase == .idle)
}
test("a delayed reminder waits for fresh evidence of continued voice") {
    var v = speaking()
    expect(v.step(missing, 62) == .wait)
    expect(v.step(unknown, 63) == .wait)
    var paused = live
    paused.indicator = "Usage pause"
    expect(v.step(paused, 64) == .wait)
    let ui = Reading(open: true, stop: true, input: false, indicator: "Listening UI")
    expect(v.step(ui, 65.3) == .reminder && v.phase == .live)
    expect(v.step(live, 66) == .wait)
}
test("menu-only continuity never relaxes startup or overrides contradictory signals") {
    for input in [false, nil] as [Bool?] {
        for indicator in ["", "Task running"] {
            var reading = Reading(open: true, stop: true, input: input, indicator: indicator)
            expect(!reading.live && !reading.quiet && reading.canContinue)
            var cold = Voice()
            cold.begin(0, launching: true)
            expect(cold.step(reading, 1) == .wait && cold.phase == .opening)
            reading.start = true
            expect(!reading.canContinue)
        }
    }
    for indicator in ["Mic muted", "Connecting", "Usage pause", "Setup needed", "Connection error", "Voice available"] {
        expect(!Reading(open: true, stop: true, input: false, indicator: indicator).canContinue)
    }
}
test("a new session gets its own full minute and one reminder") {
    var v = speaking()
    expect(v.step(live, 62.5) == .reminder)
    v.stop(63)
    expect(v.step(live, 63) == .pressStop)
    expect(v.step(off, 64) == .wait && v.step(off, 64.25) == .ended)
    v.begin(70)
    expect(v.step(off, 71) == .pressStart)
    expect(v.step(live, 72) == .ready)
    expect(v.step(live, 131.99) == .wait)
    expect(v.step(live, 132) == .reminder)
    expect(v.step(live, 192) == .wait && v.phase == .live)
}
test("separate controls require Next to start and ignore repeated Next while busy") {
    var r = StemRouter()
    expect(r.handle(.play, mode: .separate, busy: false, received: 1, now: 1) == .ignore)
    expect(r.handle(.pause, mode: .separate, busy: false, received: 2, now: 2) == .ignore)
    expect(r.handle(.playPause, mode: .separate, busy: false, received: 3, now: 3) == .ignore)
    expect(r.handle(.next, mode: .separate, busy: false, received: 4, now: 4.1) == .start)
    expect(r.handle(.next, mode: .separate, busy: true, received: 5, now: 5) == .ignore)
    expect(r.handle(.pause, mode: .separate, busy: true, received: 6, now: 6) == .stop)
}
test("toggle ignores Next and automatic Play but accepts Play/Pause") {
    var r = StemRouter()
    expect(r.handle(.next, mode: .toggle, busy: false, received: 1, now: 1) == .ignore)
    expect(r.handle(.play, mode: .toggle, busy: false, received: 2, now: 2) == .ignore)
    expect(r.handle(.playPause, mode: .toggle, busy: false, received: 3, now: 3.1) == .start)
    expect(r.handle(.next, mode: .toggle, busy: true, received: 4, now: 4) == .ignore)
    expect(r.handle(.play, mode: .toggle, busy: true, received: 5, now: 5) == .stop)
}
test("duplicate toggle notifications cannot immediately stop a new session") {
    var r = StemRouter()
    expect(r.handle(.pause, mode: .toggle, busy: false, received: 1, now: 1) == .start)
    expect(r.handle(.playPause, mode: .toggle, busy: true, received: 1.1, now: 1.1) == .ignore)
    expect(r.handle(.pause, mode: .toggle, busy: true, received: 1.24, now: 1.24) == .ignore)
    expect(r.handle(.playPause, mode: .toggle, busy: true, received: 1.25, now: 1.25) == .stop)
}
test("idle starts expire at one second in both modes") {
    var separate = StemRouter(), toggle = StemRouter()
    expect(separate.handle(.next, mode: .separate, busy: false, received: 1, now: 2) == .ignore)
    expect(toggle.handle(.pause, mode: .toggle, busy: false, received: 1, now: 2) == .ignore)
    expect(toggle.handle(.playPause, mode: .toggle, busy: false, received: 2, now: 4) == .ignore)
    expect(separate.handle(.next, mode: .separate, busy: false, received: 5, now: 5.99) == .start)
}
test("restart lock rejects presses received during cooldown even when delivered later") {
    var r = StemRouter()
    r.blockRestarts(at: 4)
    expect(r.handle(.next, mode: .separate, busy: false, received: 3.9, now: 4.1) == .ignore)
    expect(r.handle(.pause, mode: .toggle, busy: false, received: 4.9, now: 4.9) == .ignore)
    expect(r.handle(.next, mode: .separate, busy: false, received: 4.95, now: 5.05) == .ignore)
    expect(r.handle(.pause, mode: .toggle, busy: false, received: 5.1, now: 5.1) == .start)
}
test("stale commands and restart lock never suppress an intentional stop") {
    var r = StemRouter()
    r.blockRestarts(at: 4)
    expect(r.handle(.play, mode: .separate, busy: true, received: 1, now: 4.1) == .stop)
    expect(r.handle(.pause, mode: .toggle, busy: true, received: 2, now: 4.2) == .stop)
    expect(r.handle(.playPause, mode: .separate, busy: true, received: 3, now: 4.3) == .stop)
}
test("only idle Practice can start a practice trial") {
    for practice in [false, true] {
        for busy in [false, true] {
            expect(ExclusiveControls.allowed(practice: practice, busy: busy) == (practice && !busy))
        }
    }
}
test("live reclaim requires explicit live mode, mute fallback and Accessibility") {
    for mask in 0..<16 {
        let allowed = ExclusiveControls.liveAllowed(practice: mask & 1 != 0, busy: mask & 2 != 0,
            trusted: mask & 4 != 0, muteStop: mask & 8 != 0)
        expect(allowed == (mask == 12))
    }
}
test("opt-in single squeeze consumes Pause and Play/Pause without making Play a start command") {
    let controls = ExclusiveControls(live: true, mode: .toggle)
    for event: StemCommand in [.next, .pause, .play, .playPause, .stop] {
        let permitted = event == .pause || event == .playPause
        expect(controls.consumes(event) == permitted)
        expect(controls.permitsStart(practice: false, command: event, brief: false) == permitted)
        expect(!controls.permitsStart(practice: true, command: event, brief: false))
    }
    expect(controls.permitsStart(practice: false, command: nil, brief: false)) // Buttons and shortcuts
    controls.end()
    expect(!controls.consumes(.pause))
}
test("default hands-free starts only on Next and keeps the handoff monitor running") {
    let trial = ExclusiveControls(live: true)
    expect(trial.armSeconds == nil && ExclusiveControls().armSeconds == 600)
    expect(!AutoReclaim.arguments(timeout: trial.armSeconds).contains("--timeout"))
    expect(AutoReclaim.arguments(timeout: ExclusiveControls().armSeconds).contains("605"))
    expect(!trial.permitsStart(practice: true, command: .next, brief: false))
    expect(trial.permitsStart(practice: false, command: nil, brief: false))
    expect(!trial.permitsStart(practice: false, command: nil, brief: true))
    expect(!trial.permitsStart(practice: false, command: .next, brief: true))
    expect(trial.permitsStart(practice: false, command: .next, brief: false))
    expect(!trial.consumes(.pause))
    trial.setBusy(true)
    expect(trial.consumes(.pause))
    trial.setBusy(false)
    expect(!trial.consumes(.pause) && trial.consumes(.next))
    trial.end()
    expect(!trial.consumes(.next))
    expect(!ExclusiveControls().permitsStart(practice: false, command: .next, brief: false))
}
test("a test deadline cannot retry an ambiguous stop after Skydive mute") {
    var v = Voice()
    expect(!v.acceptsAutomaticStop)
    v.begin(0)
    expect(v.acceptsAutomaticStop && v.step(off, 1) == .pressStart)
    expect(v.acceptsAutomaticStop && v.step(live, 2) == .ready)
    var muted = live
    muted.indicator = "Mic muted"
    expect(v.acceptsAutomaticStop && v.step(muted, 3) == .pressStop)
    expect(!v.acceptsAutomaticStop && v.step(missing, 11) == .failed)
    expect(v.phase == .uncertain && !v.acceptsAutomaticStop)
}
test("exclusive Practice accepts Next, declines idle transport, consumes stops while busy") {
    let trial = ExclusiveControls()
    let playback: [StemCommand] = [.pause, .playPause, .play, .stop]
    expect(trial.consumes(.next))
    for event in playback { expect(!trial.consumes(event)) }
    trial.setBusy(true)
    for event in playback + [.next] { expect(trial.consumes(event)) }
    trial.setBusy(false)
    expect(trial.consumes(.next))
    for event in playback { expect(!trial.consumes(event)) }
}
test("ending an exclusive trial also invalidates delayed callback decisions") {
    let old = ExclusiveControls(), current = ExclusiveControls()
    old.setBusy(true)
    old.end()
    old.setBusy(true)
    for event: StemCommand in [.next, .pause, .play, .playPause, .stop] { expect(!old.consumes(event)) }
    expect(current.consumes(.next))
}
private let diveOwner = "【 local ❯ app.divekey.DiveKey (123) DiveKey 】"
private let musicOwner = "【 local ❯ com.example.Music (456) 音乐 】"
private func handoff(_ from: String, _ to: String, _ tick: UInt64, source: String = "mediaremoted") -> Data {
    let msg = "[Local] activeNowPlayingClient changed from \(from) to \(to)"
    return Data(#"{"processImagePath":"/usr/libexec/\#(source)","eventMessage":"\#(msg)","machTimestamp":\#(tick)}"#.utf8) + Data([10])
}
test("auto reclaim distinguishes loss from return across fragmented records") {
    var r = HandoffReader(since: 10)
    let loss = handoff(diveOwner, musicOwner, 11)
    expect(r.read(loss.dropLast(2), now: 13) == nil)
    expect(r.read(loss.suffix(2), now: 13) == .lost)
    expect(r.read(loss, now: 13) == nil)
    expect(r.read(handoff(musicOwner, diveOwner, 12), now: 13) == .returned)
    expect(r.read(handoff(diveOwner, musicOwner, 13) + handoff(musicOwner, diveOwner, 14), now: 14) == .returned)
}
test("auto reclaim ignores old, future, foreign and ambiguous handoffs") {
    var r = HandoffReader(since: 100)
    expect(r.read(handoff(diveOwner, musicOwner, 99), now: 110) == nil)
    expect(r.read(handoff(diveOwner, musicOwner, 111), now: 110) == nil)
    expect(r.read(handoff(diveOwner, musicOwner, 101, source: "other"), now: 110) == nil)
    expect(r.read(handoff(diveOwner, "<private>", 102), now: 110) == .unknown)
    expect(r.read(handoff(" app.divekey.DiveKey.other (345)", musicOwner, 103), now: 110) == .unknown)
    expect(r.read(handoff(diveOwner, diveOwner, 104), now: 110) == .unknown)
    expect(r.read(handoff(diveOwner, musicOwner, 105), now: UInt64.max) == nil)
    expect(r.read(Data(repeating: 32, count: 20000) + handoff(diveOwner, musicOwner, 106), now: 110) == nil)
    expect(r.read(handoff(diveOwner, musicOwner, 107), now: 110) == .lost)
}
test("auto reclaim rate limits contention within a rolling ten minutes") {
    var b = ReclaimBudget()
    expect(b.take(at: 0))
    expect(!b.take(at: 2.99))
    for n in 1...11 { expect(b.take(at: Double(3 * n))) }
    expect(!b.take(at: 100))
    expect(!b.take(at: 599.99))
    expect(b.take(at: 600))
    expect(b.take(at: 603))
    for n in 1...100 { expect(b.take(at: 603 + Double(60 * n))) }
}
test("single squeeze is the default gesture and a saved choice wins") {
    expect(StemMode.standard == .toggle && StemMode.allCases.first == .standard)
    expect(StemMode.saved(nil) == .toggle && StemMode.saved("") == .toggle && StemMode.saved("double") == .toggle)
    expect(StemMode.saved("separate") == .separate && StemMode.saved("toggle") == .toggle)
}
test("dedicated media Stop is stop-only in either mode") {
    for mode in StemMode.allCases {
        var router = StemRouter()
        expect(router.handle(.stop, mode: mode, busy: false, received: 1, now: 1) == .ignore)
        expect(router.handle(.stop, mode: mode, busy: true, received: 2, now: 2) == .stop)
    }
}
// Synthetic newline-delimited log records. These tests never launch the log tool.
private let muteTick: UInt64 = 9_007_199_254_740_993
private let muteCommand = "Received Software Mute (control cmd 0x27)"
private func muteRecord(_ tick: UInt64 = muteTick, process: String = "/usr/sbin/bluetoothd",
                        message: String = muteCommand) -> Data {
    Data(#"{"processImagePath":"\#(process)","eventMessage":"\#(message)","machTimestamp":\#(tick)}"#.utf8)
        + Data([10])
}
test("Bluetooth mute requires a complete record across fragmented reads") {
    var reader = MuteLineReader(since: muteTick)
    let record = muteRecord(message: "Accessory · \(muteCommand) (test)")
    for byte in record.dropLast() {
        expect(!reader.received(Data([byte]), at: muteTick))
    }
    expect(reader.received(Data([10]), at: muteTick))
    expect(!reader.received(Data(), at: muteTick))
    expect(!reader.received(Data([10]), at: muteTick))
}
test("Bluetooth mute skips filter headers, malformed lines and unrelated records") {
    var reader = MuteLineReader(since: muteTick)
    let header = Data("Filtering the log data using \(muteCommand)\n\n{bad json}\n".utf8)
    let unrelated = muteRecord(process: "/usr/sbin/notbluetoothd")
        + muteRecord(message: "Received Software Mute (control cmd 0x28)")
    expect(!reader.received(header + unrelated, at: muteTick))
    expect(reader.received(header + unrelated + muteRecord(), at: muteTick))
}
test("Bluetooth mute rejects records outside the active session without replay") {
    var reader = MuteLineReader(since: muteTick)
    expect(!reader.received(muteRecord(muteTick - 1), at: muteTick))
    expect(!reader.received(muteRecord(muteTick + 1), at: muteTick))
    expect(!reader.received(Data([10]), at: muteTick + 1))
    expect(reader.received(muteRecord(), at: muteTick + 1))
    var next = MuteLineReader(since: muteTick + 1)
    expect(!next.received(muteRecord(), at: muteTick + 1))
}
test("Bluetooth mute expires at one second even when the first fragment was fresh") {
    var scale = mach_timebase_info_data_t()
    mach_timebase_info(&scale)
    let expiry = muteTick + 1_000_000_000 * UInt64(scale.denom) / UInt64(scale.numer)
    var reader = MuteLineReader(since: muteTick)
    expect(!reader.received(muteRecord().dropLast(), at: muteTick))
    expect(!reader.received(Data([10]), at: expiry))
    expect(reader.received(muteRecord(muteTick + 1), at: expiry))
}
test("Bluetooth mute discards overflowing lines through the next newline and recovers") {
    var reader = MuteLineReader(since: muteTick)
    let record = muteRecord().dropLast()
    let full = record + Data(repeating: 32, count: 16_384 - record.count)
    expect(!reader.received(full, at: muteTick))
    expect(!reader.received(Data([32, 10]), at: muteTick))
    expect(reader.received(full + Data([10]), at: muteTick))
}
private let pauseMessage = "Received AVRCP Pause command from device <private>"
test("AVRCP reader preserves both incoming commands across fragments without replay") {
    var reader = BluetoothEventReader(.squeeze, since: muteTick - 1)
    let pause = muteRecord(message: pauseMessage)
    let toggle = muteRecord(muteTick + 2, message: "Received AVRCP PlayPause command from device <private>")
    let now = muteTick + 3
    expect(reader.read(pause.dropLast(), now: now).isEmpty)
    expect(reader.read(Data([10]) + pause + toggle, now: now) == [muteTick, muteTick + 2])
    expect(reader.read(muteRecord(muteTick + 1, message: pauseMessage) + toggle, now: now).isEmpty)
}
test("AVRCP reader requires an anchored bluetoothd command and recovers after overflow") {
    var reader = BluetoothEventReader(.squeeze, since: muteTick - 1)
    let wrongSource = muteRecord(process: "/tmp/bluetoothd", message: pauseMessage)
    let other = muteRecord(message: "Received AVRCP Play command from device <private>")
    let embedded = muteRecord(message: "Forwarded " + pauseMessage)
    expect(reader.read(Data("{bad json}\n".utf8) + wrongSource + other + embedded, now: muteTick).isEmpty)
    let pause = muteRecord(message: pauseMessage)
    expect(reader.read(pause.dropLast() + Data(repeating: 32, count: 16_384), now: muteTick).isEmpty)
    expect(reader.read(Data([10]), now: muteTick).isEmpty)
    expect(reader.read(pause, now: muteTick) == [muteTick])
}
test("AVRCP reader enforces the arm time and 750 ms freshness at line completion") {
    var scale = mach_timebase_info_data_t()
    mach_timebase_info(&scale)
    let limit = muteTick + 750_000_000 * UInt64(scale.denom) / UInt64(scale.numer)
    var reader = BluetoothEventReader(.squeeze, since: muteTick - 1)
    let pause = muteRecord(message: pauseMessage)
    expect(reader.read(muteRecord(muteTick - 1, message: pauseMessage), now: muteTick).isEmpty)
    expect(reader.read(muteRecord(muteTick + 1, message: pauseMessage), now: muteTick).isEmpty)
    expect(reader.read(pause.dropLast(), now: muteTick).isEmpty)
    expect(reader.read(Data([10]), now: limit + 1).isEmpty)
    expect(reader.read(muteRecord(muteTick + 1, message: pauseMessage), now: limit + 1) == [muteTick + 1])
}
private let callStart = "HFP Stream State: Start Advanced Transport: disabled"
private func callRecord(_ tick: UInt64 = muteTick, process: String = "/usr/sbin/bluetoothd",
                        subsystem: String = "com.apple.bluetooth", category: String = "Server.Audio",
                        message: String = callStart) -> Data {
    Data(#"{"processImagePath":"\#(process)","subsystem":"\#(subsystem)","category":"\#(category)","eventMessage":"\#(message)","machTimestamp":\#(tick)}"#.utf8)
        + Data([10])
}
test("only the call audio stream has a timeout and its filter excludes squeezes") {
    let squeeze = BluetoothEventMonitor.arguments(for: .squeeze)
    let audio = BluetoothEventMonitor.arguments(for: .callStart)
    expect(!squeeze.contains("--timeout") && squeeze.last!.contains("Received AVRCP Pause"))
    expect(!squeeze.last!.contains("HFP") && !audio.last!.contains("AVRCP"))
    expect(audio.starts(with: ["stream", "--style", "ndjson", "--timeout", "30", "--predicate"]))
    expect(audio.last!.contains(#"process == "bluetoothd""#))
    expect(audio.last!.contains(#"subsystem == "com.apple.bluetooth""#))
    expect(audio.last!.contains(#"category == "Server.Audio""#))
    expect(audio.last!.contains(#"eventMessage BEGINSWITH "HFP Stream State: Start Advanced Transport: ""#))
}
test("call audio and squeeze readers accept only their own Bluetooth event") {
    var audio = BluetoothEventReader(.callStart, since: muteTick - 1)
    var squeeze = BluetoothEventReader(.squeeze, since: muteTick - 1)
    let records = callRecord() + muteRecord(muteTick + 1, message: pauseMessage)
    expect(audio.read(records, now: muteTick + 1) == [muteTick])
    expect(squeeze.read(records, now: muteTick + 1) == [muteTick + 1])
    expect(audio.read(records, now: muteTick + 1).isEmpty)
}
test("call audio requires an anchored start from the Bluetooth audio server") {
    var reader = BluetoothEventReader(.callStart, since: muteTick - 1)
    for invalid in [Data("{bad json}\n".utf8), callRecord(process: "/tmp/bluetoothd"),
                    callRecord(subsystem: "other"), callRecord(category: "other"),
                    muteRecord(message: callStart), callRecord(message: "Forwarded " + callStart),
                    callRecord(message: "HFP Stream State: Stop Advanced Transport: disabled"),
                    callRecord(message: "HFP Stream State: Starting Advanced Transport: disabled")] {
        expect(reader.read(invalid, now: muteTick).isEmpty)
    }
    expect(reader.read(callRecord().dropLast(), now: muteTick).isEmpty)
    expect(reader.read(Data([10]), now: muteTick) == [muteTick])
}
test("call audio rejects events before monitoring, in the future or over 750 ms old") {
    var scale = mach_timebase_info_data_t()
    mach_timebase_info(&scale)
    let expiry = muteTick + 750_000_000 * UInt64(scale.denom) / UInt64(scale.numer)
    var reader = BluetoothEventReader(.callStart, since: muteTick - 1)
    expect(reader.read(callRecord(muteTick - 1), now: muteTick).isEmpty)
    expect(reader.read(callRecord(muteTick + 1), now: muteTick).isEmpty)
    expect(reader.read(callRecord().dropLast(), now: muteTick).isEmpty)
    expect(reader.read(Data([10]), now: expiry + 1).isEmpty)
    expect(reader.read(callRecord(muteTick + 1), now: expiry + 1) == [muteTick + 1])
}
private func cueStats(_ name: String) -> (seconds: Double, peak: Int) {
    guard let data = Cues.waveform(name) else { fatalError("Missing cue") }
    expect(data.starts(with: Array("RIFF".utf8)) && data.count > 44)
    let pcm = data.dropFirst(44)
    var peak = 0
    for i in stride(from: pcm.startIndex, to: pcm.endIndex, by: 2) {
        let bits = UInt16(pcm[i]) | (UInt16(pcm[i+1]) << 8)
        peak = max(peak, abs(Int(Int16(bitPattern: bits))))
    }
    return (Double(pcm.count) / 96000.0, peak)
}
test("the squeeze acknowledgement is short and softer than the ready chime") {
    let tap = cueStats("Accepted")
    expect((0.08...0.12).contains(tap.seconds))
    expect(tap.peak > cueStats("Reminder").peak)
    expect(tap.peak * 2 < cueStats("Tink").peak)
}
test("the reminder is brief and softer than the start and stop cues") {
    let reminder = cueStats("Reminder")
    expect((0.1...0.2).contains(reminder.seconds))
    expect(reminder.peak > 0)
    expect(reminder.peak * 3 < min(cueStats("Tink").peak, cueStats("Pop").peak))
}
test("a steady AirPods level still allows time for Bluetooth to switch") {
    var fade = AirPodsFade(device: 7, initial: 0.5)
    expect(fade.observe(0.5, elapsed: 0.6) == .wait)
    expect(fade.observe(0.5, elapsed: 2.0) == .wait)
    expect(fade.observe(0.5, elapsed: 2.1) == .settled)
}
test("AirPods recovery accepts a quieter setting but requires a full stable second") {
    var fade = AirPodsFade(device: 7, initial: 0.32)
    expect(fade.observe(0.5, elapsed: 1.2) == .wait)
    expect(fade.observe(0.32, elapsed: 1.5) == .wait)
    expect(fade.observe(0.2, elapsed: 2.2) == .wait)
    expect(fade.observe(0.2, elapsed: 3.1) == .wait)
    expect(fade.observe(0.205, elapsed: 3.3) == .settled)
}
test("an unreadable or higher AirPods level resets settling and eventually times out") {
    for reading: Float? in [nil, 0.5] {
        var fade = AirPodsFade(device: 7, initial: 0.24)
        expect(fade.observe(0.24, elapsed: 0.6) == .wait)
        expect(fade.observe(reading, elapsed: 1.9) == .wait)
        expect(fade.observe(0.24, elapsed: 2.3) == .wait)
        expect(fade.observe(reading, elapsed: 3.9) == .wait)
        expect(fade.observe(reading, elapsed: 4) == .timeout)
    }
    var unknown = AirPodsFade(device: 7, initial: nil)
    expect(unknown.observe(0.24, elapsed: 1) == .wait)
    expect(unknown.observe(0.24, elapsed: 3.9) == .wait)
    expect(unknown.observe(nil, elapsed: 4) == .timeout)
}
test("dimming lowers once and releases only the original output") {
    var calls = [(UInt32, Float, Float)]()
    let audio = AudioDucking { calls.append(($0, $1, $2)); return 0 }
    expect(audio.restore() == nil && calls.isEmpty)
    expect(audio.lower(on: 0) != nil && calls.isEmpty)
    expect(audio.lower(on: 7) != nil && audio.lower(on: 8) == nil)
    expect(audio.restore() != nil && audio.restore() == nil)
    expect(calls.count == 2)
    expect(calls[0] == (7, 0.25, 0.2) && calls[1] == (7, 1, 0.5))
}
test("each dimming strength fades in equal decibel steps from its requested gain") {
    let levels: [(DimmingStrength, Float)] = [(.light, sqrtf(0.5)), (.medium, 0.5), (.strong, 0.25)]
    for (strength, expected) in levels {
        var gains = [Float]()
        let audio = AudioDucking { _, gain, _ in gains.append(gain); return 0 }
        expect(audio.lower(on: 7, strength: strength) != nil && gains == [expected])
        for step in 1..<AudioDucking.fadeSteps { expect(audio.fadeStep(step)) }
        expect(audio.restore() != nil && gains.last == 1)
        let ratio = powf(1 / expected, 1 / Float(AudioDucking.fadeSteps))
        for (previous, next) in zip(gains, gains.dropFirst()) {
            expect(previous < next && abs(next / previous - ratio) < 0.00001)
        }
    }
}
test("a failed restart cannot fade a retained target from an earlier session") {
    var results: [Int32] = [0, 0, -1, -1, 0]
    var gains = [Float]()
    let audio = AudioDucking { device, gain, _ in
        expect(device == 7)
        gains.append(gain)
        return results.removeFirst()
    }
    expect(audio.lower(on: 7) != nil && audio.canFade)
    expect(audio.fadeStep(20))
    expect(audio.lower(on: 7)?.contains("failed") == true && !audio.canFade)
    expect(!audio.fadeStep(1) && audio.restore()?.contains("failed") == true)
    expect(!audio.fadeStep(1) && audio.lower(on: 8) == nil)
    expect(audio.restore() != nil && results.isEmpty)
    expect(gains.count == 5 && gains.suffix(2) == [1, 1])
}
test("failed dimming never raises audio and a failed release can be retried") {
    var results: [Int32] = [-1, 0, -2, 0]
    var outputs = [UInt32]()
    let audio = AudioDucking { device, _, _ in
        outputs.append(device)
        return results.removeFirst()
    }
    expect(audio.lower(on: 12)?.contains("failed") == true && audio.restore() == nil)
    expect(audio.lower(on: 16) != nil)
    expect(audio.restore()?.contains("failed") == true)
    expect(audio.lower(on: 23) == nil && audio.restore() != nil)
    expect(outputs == [12, 16, 16, 16] && results.isEmpty)
}
test("a squeeze starts Skydive unless dictation in the app in front was chosen") {
    expect(SqueezeTarget.standard == .skydive && SqueezeTarget.allCases.first == .skydive)
    expect(SqueezeTarget.saved(nil) == .skydive && SqueezeTarget.saved("dictation") == .skydive)
    expect(SqueezeTarget.saved("activeApp") == .activeApp && SqueezeTarget.saved("skydive") == .skydive)
}
test("only Claude and ChatGPT have dictation shortcuts, ⌘D and ⇧⌘D by default") {
    expect(DictationApp.matching("com.anthropic.claudefordesktop") == .claude)
    expect(DictationApp.matching("com.openai.codex") == .chatGPT)
    for other in [nil, "", "com.openai.sky.dive", "com.anthropic.claudefordesktop.helper", "com.apple.Terminal"] {
        expect(DictationApp.matching(other) == nil)
    }
    expect(DictationApp.claude.key == 0x02 && DictationApp.claude.modifiers == .command)
    expect(DictationApp.chatGPT.key == 0x02 && DictationApp.chatGPT.modifiers == [.shift, .command])
    expect(DictationApp.claude.label == "⌘D" && DictationApp.chatGPT.label == "⇧⌘D")
}
test("accelerators from the apps' settings become key presses") {
    func chord(_ text: String) -> String? {
        KeyChord(accelerator: text).map { "\($0.label) \($0.key) \($0.modifiers.rawValue)" }
    }
    expect(chord("Shift+Command+D") == "⇧⌘D 2 3" && chord("CmdOrCtrl+Shift+D") == "⇧⌘D 2 3")
    expect(chord("cmd+shift+d") == chord("Shift+Command+D") && chord(" Command+D ") == "⌘D 2 1")
    expect(chord("Ctrl+Alt+Space") == "⌃⌥Space 49 12" && chord("Option+F5") == "⌥F5 96 4")
    expect(chord("Control+Option+Shift+Command+0") == "⌃⌥⇧⌘0 29 15" && chord("Cmd+/") == "⌘/ 44 1")
    expect(chord("F13") == "F13 105 0" && chord("Super+Return") == "⌘Return 36 1" && chord("Meta+Up") == "⌘↑ 126 1")
    for unsupported in ["", "Cmd", "Cmd+Shift", "Cmd+K Cmd+D", "Fn+D", "Dictation", "Cmd+D+E", "Cmd++",
                        "Cmd+Plus", "Cmd+!", "F21", "Cmd+Ä", "Hyper+D"] {
        expect(KeyChord(accelerator: unsupported) == nil)
    }
}
test("Claude's shortcut comes from its desktop config") {
    let claude = DictationApp.claude
    func read(_ json: String?) -> SavedShortcut { claude.savedShortcut(from: json.map { Data($0.utf8) }) }
    let standard = SavedShortcut.chord(claude.shortcut)
    expect(read(nil) == standard && read("") == standard && read("not json") == standard && read("[]") == standard)
    expect(read(#"{"mcpServers": {}}"#) == standard && read(#"{"preferences": {"quickEntryDictationShortcut": "capslock"}}"#) == standard)
    expect(read(#"{"preferences": {"dictationShortcut": "default"}}"#) == standard)
    expect(read(#"{"preferences": {"dictationShortcut": "off"}}"#) == .off)
    expect(read(#"{"preferences": {"dictationShortcut": {"accelerator": "Alt+Command+D"}}}"#) ==
           .chord(KeyChord(key: 0x02, modifiers: [.option, .command], keyLabel: "D")))
    expect(read(#"{"preferences": {"dictationShortcut": {"accelerator": "Fn"}}}"#) == .unsupported("Fn"))
    expect(read(#"{"preferences": {"dictationShortcut": 7}}"#) == standard)
    expect(claude.settingsPath(home: "/Users/a", environment: ["CODEX_HOME": "/x"]) ==
           "/Users/a/Library/Application Support/Claude/claude_desktop_config.json")
}
test("ChatGPT's shortcut comes from the Codex keybindings") {
    let chatGPT = DictationApp.chatGPT
    func read(_ json: String?) -> SavedShortcut { chatGPT.savedShortcut(from: json.map { Data($0.utf8) }) }
    let standard = SavedShortcut.chord(chatGPT.shortcut)
    expect(read(nil) == standard && read("{}") == standard && read(#"[{"command": "other", "key": "Cmd+D"}]"#) == standard)
    expect(read(#"[{"command": "composer.toggleDictation", "key": "CmdOrCtrl+Alt+D"}]"#) ==
           .chord(KeyChord(key: 0x02, modifiers: [.option, .command], keyLabel: "D")))
    expect(read(#"[{"command": "composer.toggleDictation", "key": null}]"#) == .off)
    // Several keys: the first one DiveKey can press. Comments and trailing commas are allowed.
    expect(read("""
        [ // mine
          {"command": "composer.toggleDictation", "key": "Cmd+K Cmd+D"},
          {"command": "composer.toggleDictation", "key": "Ctrl+Shift+D"},
        ]
        """) == .chord(KeyChord(key: 0x02, modifiers: [.control, .shift], keyLabel: "D")))
    expect(read(#"[{"command": "composer.toggleDictation", "key": "Cmd+K Cmd+D"}]"#) == .unsupported("Cmd+K Cmd+D"))
    expect(chatGPT.settingsPath(home: "/Users/a", environment: [:]) == "/Users/a/.codex/keybindings.json")
    expect(chatGPT.settingsPath(home: "/Users/a", environment: ["CODEX_HOME": ""]) == "/Users/a/.codex/keybindings.json")
    expect(chatGPT.settingsPath(home: "/Users/a", environment: ["CODEX_HOME": "/opt/codex"]) == "/opt/codex/keybindings.json")
    expect(chatGPT.pressing(KeyChord(accelerator: "Cmd+E")!).label == "⌘E" && chatGPT.pressing(chatGPT.shortcut) == chatGPT)
}
test("an app records when it or one of its helpers uses the microphone") {
    let claude = DictationApp.claude
    expect(claude.recording([]) == false)
    expect(claude.recording([("com.anthropic.claudefordesktopx", true), ("com.openai.codex", true)]) == false)
    expect(claude.recording([("com.anthropic.claudefordesktop", false),
                             ("com.anthropic.claudefordesktop.helper", true)]) == true)
    expect(claude.recording([("com.anthropic.claudefordesktop.helper", nil),
                             ("com.anthropic.claudefordesktop", false)]) == nil)
    expect(claude.recording([("com.anthropic.claudefordesktop.helper", nil),
                             ("com.anthropic.claudefordesktop", true)]) == true)
}
test("dictation is confirmed by the microphone and ends when the app stops it") {
    var session = DictationSession(app: .claude, pid: 4, started: 10)
    expect(session.observe(false, at: 10.25) == .none && session.observe(nil, at: 11) == .none)
    expect(session.observe(true, at: 11.5) == .confirmed && session.heard)
    expect(session.observe(true, at: 12.5) == .none)
    // Two quiet samples in a row end it. An unreadable one between them doesn't reset the count.
    expect(session.observe(false, at: 13.5) == .none && session.observe(true, at: 14.5) == .none)
    expect(session.observe(false, at: 15.5) == .none && session.observe(nil, at: 16.5) == .none)
    expect(session.observe(false, at: 17.5) == .endedInApp)
}
test("a start the microphone never confirms ends without another press") {
    var session = DictationSession(app: .chatGPT, pid: 4, started: 10)
    expect(session.observe(nil, at: 14.9) == .none)
    expect(session.observe(false, at: 15) == .unconfirmed && !session.heard)
}
test("a stop presses the toggle unless the app is quiet") {
    expect(DictationSession.shouldPress(recording: true) && DictationSession.shouldPress(recording: nil))
    expect(!DictationSession.shouldPress(recording: false))
    var session = DictationSession(app: .claude, pid: 4, started: 0)
    // Quiet before confirmation: the app may still open the microphone late.
    expect(session.watchesLateStart(recording: false) && !session.watchesLateStart(recording: nil))
    _ = session.observe(true, at: 1)
    expect(!session.watchesLateStart(recording: false))
}
test("sending waits for the microphone to stay off long enough to transcribe") {
    var send = DictationSend(app: .chatGPT, pid: 4, spoke: 10, stopped: 20)
    expect(send.wait == 2)
    // Still on, or unreadable, keeps waiting.
    expect(send.observe(recording: true, at: 20.25) == .wait && send.observe(recording: nil, at: 20.5) == .wait)
    expect(send.observe(recording: false, at: 21) == .wait && send.observe(recording: false, at: 22.75) == .wait)
    // The microphone coming back on starts the wait again.
    expect(send.observe(recording: true, at: 22.9) == .wait && send.quietSince == nil)
    expect(send.observe(recording: false, at: 23) == .wait && send.observe(recording: nil, at: 24) == .wait)
    expect(send.observe(recording: false, at: 25) == .send)
}
test("the wait grows with the dictation, within limits, and a stuck microphone ends it") {
    expect(DictationSend(app: .chatGPT, pid: 4, spoke: 0, stopped: 0).wait == DictationSend.shortestWait)
    expect(DictationSend(app: .chatGPT, pid: 4, spoke: -3, stopped: 0).wait == DictationSend.shortestWait)
    expect(DictationSend(app: .chatGPT, pid: 4, spoke: 30, stopped: 0).wait == 3)
    expect(DictationSend(app: .chatGPT, pid: 4, spoke: 600, stopped: 0).wait == DictationSend.longestWait)
    var stuck = DictationSend(app: .chatGPT, pid: 4, spoke: 5, stopped: 0)
    expect(stuck.observe(recording: true, at: DictationSend.micLimit - 0.25) == .wait)
    expect(stuck.observe(recording: nil, at: DictationSend.micLimit) == .micStillOn)
    expect(DictationSend.key.label == "↩" && DictationSend.key.modifiers.isEmpty)
}
test("ChatGPT sends on Return while dictating, Claude half a second after its microphone is off") {
    expect(DictationApp.chatGPT.sendsWhileDictating && !DictationApp.claude.sendsWhileDictating)
    expect(DictationApp.claude.showsWordsLive && !DictationApp.chatGPT.showsWordsLive)
    expect(DictationApp.chatGPT.pressing(KeyChord(accelerator: "Cmd+E")!).sendsWhileDictating)
    expect(DictationApp.claude.pressing(KeyChord(accelerator: "Cmd+E")!).showsWordsLive)
    for spoke in [0.0, 30, 600] {
        expect(DictationSend(app: .claude, pid: 4, spoke: spoke, stopped: 0).wait == DictationSend.liveWait)
    }
    var claude = DictationSend(app: .claude, pid: 4, spoke: 60, stopped: 0)
    expect(claude.observe(recording: false, at: 1) == .wait && claude.observe(recording: false, at: 1.5) == .send)
    expect(DictationSend.returnStopLimit < DictationSend.micLimit)
}
test("one press of the DJI Mic button counts once, when it comes back up") {
    var button = MicButton()
    let up = MicButton.volumeUp, low = MicButton.volumeDown
    expect(button.report(up, down: true, at: 10) == .none && button.report(up, down: true, at: 10.05) == .none)
    expect(button.report(up, down: false, at: 10.11) == .press)
    expect(button.report(up, down: false, at: 10.2) == .none) // A release without a press.
    // Both volume directions in one press are the same button.
    expect(button.report(low, down: true, at: 20) == .none && button.report(up, down: true, at: 20.01) == .none)
    expect(button.report(low, down: false, at: 20.1) == .none && button.report(up, down: false, at: 20.12) == .press)
    expect(button.report(low, down: true, at: 30) == .none && button.report(low, down: false, at: 30.1) == .press)
    // Mute and other controls are not the button.
    expect(button.report(0xE2, down: true, at: 40) == .none && button.report(0xE2, down: false, at: 40.1) == .none)
}
test("holding the DJI Mic button to pair, or double-pressing it to switch modes, isn't a command") {
    var button = MicButton()
    let up = MicButton.volumeUp
    func press(_ start: Double, _ length: Double = 0.1) -> MicButton.Event {
        expect(button.report(up, down: true, at: start) == .none)
        return button.report(up, down: false, at: start + length)
    }
    expect(press(10, 2) == .held)
    expect(button.timing == "down 2.00 s")
    expect(press(20) == .press && press(20.3) == .burst && press(20.7) == .burst)
    expect(button.timing == "down 0.10 s, 0.30 s after the last")
    expect(press(21.4) == .press)
    // The receiver left with the button down. The next press is a new one.
    expect(button.report(up, down: true, at: 30) == .none)
    button.reset()
    expect(button.report(up, down: false, at: 30.1) == .none && press(31) == .press)
}
test("only a DJI receiver's USB input counts as the DJI mic") {
    expect(MicButton.isReceiver(name: "Wireless Mic Rx", model: "Wireless Mic Rx:2CA3:4011"))
    expect(MicButton.isReceiver(name: "Anything", model: "A:B:2ca3:4115"))
    // Another DJI product, and another maker's microphone with the same name.
    expect(!MicButton.isReceiver(name: "DJI Mic", model: "Osmo:2CA3:0020"))
    expect(!MicButton.isReceiver(name: "Wireless Mic Rx", model: "Wireless Mic Rx:1234:4011"))
    // A model without USB numbers falls back to the name.
    expect(MicButton.isReceiver(name: "Wireless Mic Rx", model: "") && MicButton.isReceiver(name: "DJI MIC MINI", model: "x"))
    expect(!MicButton.isReceiver(name: "MacBook Air Microphone", model: "") && !MicButton.isReceiver(name: "", model: ""))
}
print("\(passed) tests passed")
