import Foundation

// This standalone test executable compiles the real Controller, Voice and
// StemRouter with synthetic adapters. Give both queues the same virtual clock
// and run equal-deadline callbacks in submission order, without wall-time waits.
struct ProcessInfo {
    static let processInfo = ProcessInfo()
    var systemUptime: Double { DispatchQueue.time }
}

struct DispatchQueue {
    enum QoS { case userInitiated }
    struct Deadline {
        let value: Double
        static func now() -> Self { Self(value: DispatchQueue.time) }
        static func + (lhs: Self, rhs: Double) -> Self { Self(value: lhs.value + rhs) }
        static func + (lhs: Self, rhs: DispatchTimeInterval) -> Self {
            guard case .seconds(let seconds) = rhs else { fatalError("Unexpected timer unit") }
            return lhs + Double(seconds)
        }
    }
    static let main = DispatchQueue(label: "main", qos: .userInitiated)
    static private(set) var time = 0.0
    static private var jobs: [(at: Double, run: () -> Void)] = []
    init(label: String, qos: QoS) {}
    func sync(execute: () -> Void) { execute() }
    func async(execute: @escaping () -> Void) { asyncAfter(deadline: .now(), execute: execute) }
    func asyncAfter(deadline: Deadline, execute: @escaping () -> Void) {
        let index = Self.jobs.firstIndex { $0.at > deadline.value } ?? Self.jobs.endIndex
        Self.jobs.insert((deadline.value, execute), at: index)
    }
    static func advance(_ seconds: Double) {
        let end = time + seconds
        var remaining = 10_000
        while let job = jobs.first, job.at <= end {
            guard remaining > 0 else { fatalError("Controller did not settle") }
            remaining -= 1
            jobs.removeFirst()
            time = job.at
            job.run()
        }
        time = end
    }
    static func reset() { jobs.removeAll(); time = 0 }
}

final class Keys {
    let toggleLabel = "Toggle"
    var onToggle: (() -> Void)?
    var onHold: ((Bool) -> Void)?
    func register() throws {}
}

final class StemInput {
    static var airPodsOutputID: UInt32? = 1
    static var airPodsSelected: Bool { airPodsOutputID != nil }
    private static var outputUID = "original-pair"
    static var airPodsRoute: AirPodsRoute? {
        airPodsOutputID.map { AirPodsRoute(device: $0, uid: outputUID) }
    }
    static var outputChanged: (() -> Void)?
    static func observeOutputs(_ changed: @escaping () -> Void) -> (() -> Void)? {
        expect(outputChanged == nil)
        outputChanged = changed
        return { outputChanged = nil }
    }
    static func select(_ device: UInt32?, uid: String = "original-pair") {
        airPodsOutputID = device
        outputUID = uid
        outputChanged?()
    }
    var onCommand: ((StemCommand, Double) -> Void)?
    var onDisarm: ((String) -> Void)?
    var onOutputLoss: ((String, ExclusiveControls?) -> Void)?
    var onEvent: ((String) -> Void)?
    var onReclaim: ((String) -> Void)?
    private var armedRoute: AirPodsRoute?
    var isArmed: Bool { armedRoute != nil }
    var armedOutput: UInt32? { armedRoute == Self.airPodsRoute ? armedRoute?.device : nil }
    var airPodsInputSelected = false
    var level: Float? = 0.32
    private(set) var levelReads = [Float?]()
    func outputLevel(_ device: UInt32) -> Float? {
        expect(device == 1 && isArmed)
        levelReads.append(level)
        return level
    }
    var controls: ExclusiveControls?
    var routeSummary: String { isArmed ? "on" : "off" }
    var squeeze: SingleSqueeze?
    private(set) var keptBudget: Bool?
    func arm(mode: StemMode, controls: ExclusiveControls? = nil, returningTo: AirPodsRoute? = nil,
             keepBudget: Bool = false) throws {
        enum Failure: Error { case outputChanged }
        guard let route = Self.airPodsRoute, returningTo == nil || route == returningTo else {
            throw Failure.outputChanged
        }
        keptBudget = keepBudget
        squeeze = mode == .toggle ? SingleSqueeze() : nil
        self.controls = controls
        armedRoute = route
    }
    func disarm() {
        squeeze?.cancel()
        squeeze = nil
        controls?.end()
        controls = nil
        armedRoute = nil
    }
    func loseOutput() {
        guard let route = armedRoute else { fatalError("Expected armed AirPods") }
        let previous = controls
        Self.select(nil)
        disarm()
        onOutputLoss?(route.uid, previous)
    }
    func squeezePress(_ command: StemCommand = .pause) {
        squeeze?.note(at: DispatchQueue.time - 0.006)
        deliver(command)
    }
    func deliver(_ command: StemCommand) {
        guard isArmed, controls?.consumes(command) != false else { return }
        onCommand?(command, DispatchQueue.time)
    }
}

final class NodStop {
    var onStop: (() -> Void)?
    var onStatus: ((String) -> Void)?
    var active = false
    func start() { active = true }
    func stop() { active = false }
}

final class AccessoryMute {
    static let shared = AccessoryMute()
    var press: (() -> Void)?
    func listen(_ handler: @escaping () -> Void) { press = handler }
    func cancel() { press = nil }
}

final class BluetoothMute {
    static var press: (() -> Void)?
    static var failed: (() -> Void)?
    static var failImmediately = false
    func listen(onPress: @escaping () -> Void, unavailable: @escaping () -> Void) {
        Self.press = onPress
        Self.failed = unavailable
        if Self.failImmediately { unavailable() }
    }
    func cancel() { Self.press = nil; Self.failed = nil }
}

enum BluetoothEventReader {
    enum Kind { case squeeze, callStart }
}

final class BluetoothEventMonitor {
    static var starts = 0
    static weak var active: BluetoothEventMonitor?
    var receive: ((Double) -> Void)?
    var unavailable: (() -> Void)?
    func start(_ kind: BluetoothEventReader.Kind, receive: @escaping (Double) -> Void,
               unavailable: @escaping () -> Void) throws {
        expect(kind == .callStart && Self.active == nil)
        Self.starts += 1
        Self.active = self
        self.receive = receive
        self.unavailable = unavailable
    }
    func cancel() {
        if Self.active === self { Self.active = nil }
        receive = nil
        unavailable = nil
    }
    deinit { cancel() }
}

final class TestMicrophone: MicrophoneRouting {
    var defaultInputUID: String? = "airpods"
    var builtInInputUID: String? = "mac"
    var receiverInputUID: String?
    var reject = false
    var writes = [String]()
    var onSelection: (() -> Void)?

    func setDefaultInput(_ uid: String, replacing expected: String) -> Bool {
        guard defaultInputUID == expected else { return false }
        expect(!Sky.active)
        writes.append(uid)
        guard !reject else { return false }
        defaultInputUID = uid
        if uid == builtInInputUID { onSelection?() }
        return true
    }
}

enum Sky {
    static var running: Int? = 1
    static var active = false
    static var taskStopEnabled: Bool?
    static var activity: TaskActivity = .clear
    static var taskPressResult: Snapshot.Press = .sent
    static var taskPresses = [Double]()
    static var checks = 0
    // Closed readings: one that persists, or a few missed app-list samples.
    static var reportsClosed = false
    static var missedListings = 0
    static let listening = Reading(open: true, stop: true, input: false, indicator: "Listening UI")
    static var activeReading = listening
    // The screen-capture microphone while voice is off. Unread by default.
    static var idleCapture: Bool?
    static var rejectStart = false
    static var ignoreStop = false
    static var allowKeyboardLaunch = false
    static var coldLaunch: (() -> Void)?
    static var beforeStart: (() -> Void)?
    static var presses = [Bool]()
    static func launch(_ completion: @escaping (String?) -> Void) {
        if running == nil, let coldLaunch {
            coldLaunch()
            completion(nil)
            return
        }
        guard allowKeyboardLaunch, running != nil else { fatalError("Live reclaim must never launch Skydive") }
        completion(nil)
    }
    struct Snapshot {
        let reading: Reading
        let pid: pid_t
        enum Press: String { case sent, notSent, timeout, error }
        func press(_ start: Bool) -> Press {
            if start { Sky.beforeStart?() }
            if start && Sky.rejectStart { return .notSent }
            Sky.presses.append(start)
            if !start && Sky.ignoreStop { return .timeout }
            Sky.active = start
            return .sent
        }
        func pressTaskStop() -> Press {
            let fresh = Sky.inspect()
            guard pid > 0, fresh.pid == pid,
                  reading.canStopTask, fresh.reading.canStopTask,
                  Sky.taskPressResult != .notSent else { return .notSent }
            Sky.taskPresses.append(DispatchQueue.time)
            if Sky.taskPressResult == .sent { Sky.taskStopEnabled = false }
            return Sky.taskPressResult
        }
    }
    static func inspect() -> Snapshot {
        checks += 1
        if reportsClosed || missedListings > 0 {
            missedListings = max(0, missedListings - 1)
            return Snapshot(reading: Reading(note: "Skydive is closed."), pid: 0)
        }
        let idle = Reading(open: true, start: true, input: false, captureInput: idleCapture,
                           indicator: "Voice available", activity: activity)
        var reading = active ? activeReading : idle
        reading.taskStopEnabled = taskStopEnabled
        return Snapshot(reading: reading, pid: pid_t(running ?? 0))
    }
}

/// The app in front and its microphone, as the dictation tests set them.
enum ActiveApp {
    struct Front: Equatable {
        let pid: pid_t
        let bundle: String?
    }
    static var front: Front?
    static var mic: Bool? = false
    static var running = true
    static var pressWorks = true
    static var presses = [String]()
    /// What the app's settings name. nil means the app's default.
    static var saved: SavedShortcut?
    static var onPress: (() -> Void)?
    static func reset() {
        front = nil
        mic = false
        running = true
        pressWorks = true
        presses = []
        saved = nil
        onPress = nil
    }
    static func isRunning(_ pid: pid_t) -> Bool { running }
    static func savedShortcut(_ app: DictationApp) -> SavedShortcut { saved ?? .chord(app.shortcut) }
    static func recording(_ app: DictationApp) -> Bool? { mic }
    static func press(_ chord: KeyChord, pid: pid_t) -> Bool {
        guard pressWorks else { return false }
        onPress?()
        presses.append("\(chord.label) \(pid)")
        return true
    }

}

func expect(_ result: Bool, line: Int = #line) {
    if !result { fatalError("Controller regression at line \(line)") }
}

func scenario(_ name: String, mode: StemMode = .separate, dimCycles: Int = 0,
              microphone: TestMicrophone? = nil, onGain: ((Float) -> Void)? = nil,
              _ test: (Controller) -> Void) {
    DispatchQueue.reset()
    Sky.running = 1
    Sky.presses = []
    Sky.active = false
    Sky.activeReading = Sky.listening
    Sky.idleCapture = nil
    Sky.taskStopEnabled = nil
    Sky.activity = .clear
    Sky.taskPressResult = .sent
    Sky.taskPresses = []
    Sky.checks = 0
    Sky.reportsClosed = false
    Sky.missedListings = 0
    Sky.rejectStart = false
    Sky.ignoreStop = false
    defer { Sky.beforeStart = nil; StemInput.select(1) }
    BluetoothMute.failImmediately = false
    BluetoothEventMonitor.starts = 0
    var gains = [Float]()
    let route = microphone ?? TestMicrophone()
    let c = Controller(access: { true }, ducking: AudioDucking { device, gain, _ in
        expect(device == 1)
        gains.append(gain)
        onGain?(gain)
        return 0
    }, microphone: route)
    expect(!c.useMacMicrophone)
    if let microphone {
        c.useMacMicrophone = true
        Sky.beforeStart = { expect(microphone.defaultInputUID == "mac") }
    }
    c.setup()
    if microphone != nil { c.stems.airPodsInputSelected = true }
    c.lowerAudio = true
    c.dimmingStrength = .strong // The tests use the deepest level.
    c.setTest(false)
    c.setMotion(true)
    c.bluetoothStop = true
    c.setStemMode(mode)
    c.toggleExclusive()
    expect(c.handsFree && c.stems.isArmed && !c.hasSession)
    c.stems.deliver(mode == .toggle ? .pause : .next)
    expect(!c.hasSession) // Initial one-second guard.
    DispatchQueue.advance(1.1)
    expect(gains.isEmpty && route.writes.isEmpty)
    test(c)
    if microphone == nil { expect(route.writes.isEmpty) }
    else { expect(c.stems.levelReads.isEmpty) }
    expect(gains.filter { $0 == 0.25 }.count == dimCycles)
    if dimCycles == 0 {
        expect(gains.isEmpty)
    } else {
        expect(gains.first == 0.25 && gains.last == 1)
        expect(gains.allSatisfy { (0.25...1).contains($0) })
        for (a, b) in zip(gains, gains.dropFirst()) {
            // A rapid restart may reapply attenuation before the fade finishes.
            expect(b == 0.25 || b > a)
        }
    }
    expect(!c.exclusive && !c.stems.isArmed && !c.nod.active)
    expect(!c.waitingForAirPods && !c.keepHandsFree && StemInput.outputChanged == nil)
    expect(BluetoothMute.press == nil && BluetoothMute.failed == nil && AccessoryMute.shared.press == nil)
    expect(BluetoothEventMonitor.active == nil)
    print("PASS live reclaim · \(name)")
}

func panel(_ c: Controller) -> PanelStatus {
    PanelStatus(c, trusted: true, sound: true)
}

func startListening(_ c: Controller) {
    let previous = Sky.presses
    c.stems.deliver(.next)
    expect(c.phase == .opening && c.stems.controls?.consumes(.pause) == true)
    DispatchQueue.advance(0.3)
    expect(c.phase == .live && c.nod.active && Sky.presses == previous + [true])
    expect(panel(c).kind == .listening)
    expect(BluetoothMute.press != nil && AccessoryMute.shared.press != nil)
}

func expectArmedIdle(_ c: Controller, _ original: ExclusiveControls?) {
    expect(!c.hasSession && !Sky.active && !c.nod.active)
    expect(c.handsFree && c.stems.isArmed && c.stems.controls === original)
    expect(original?.consumes(.next) == true && original?.consumes(.pause) == false)
    expect(BluetoothMute.press == nil && BluetoothMute.failed == nil && AccessoryMute.shared.press == nil)
}

func expectStopped(_ c: Controller) {
    DispatchQueue.advance(1)
    expect(!c.hasSession && !Sky.active && Sky.presses == [true, false])
}

do {
    let mic = TestMicrophone()
    scenario("Practice leaves the microphone alone", mode: .toggle, dimCycles: 1, microphone: mic) { c in
        c.toggleExclusive()
        c.setTest(true)
        c.toggleExclusive()
        DispatchQueue.advance(1.1)
        c.stems.squeezePress()
        DispatchQueue.advance(1)
        expect(c.hasSession && !Sky.active)
        c.stems.squeezePress()
        DispatchQueue.advance(3)
        expect(!c.hasSession && Sky.presses.isEmpty && mic.writes.isEmpty)
        c.toggleExclusive()
    }
}

do {
    let mic = TestMicrophone()
    scenario("each single-squeeze session borrows its own input", mode: .toggle, dimCycles: 2, microphone: mic) { c in
        let original = c.stems.controls
        c.stems.deliver(.pause) // Ear removal without a Bluetooth squeeze.
        DispatchQueue.advance(0.6)
        expect(mic.writes.isEmpty && Sky.presses.isEmpty)
        for prior in ["airpods", "usb"] {
            mic.defaultInputUID = prior
            c.stems.squeezePress()
            DispatchQueue.advance(0.5)
            expect(c.phase == .live && mic.defaultInputUID == "mac")
            c.stems.squeezePress()
            DispatchQueue.advance(0.1)
            expect(c.phase == .closing && mic.defaultInputUID == "mac")
            DispatchQueue.advance(1.4)
            expect(!c.hasSession && !Sky.active && mic.defaultInputUID == prior)
            expect(c.handsFree && c.stems.controls === original)
        }
        expect(Sky.presses == [true, false, true, false])
        expect(mic.writes == ["mac", "airpods", "mac", "usb"])
        c.toggleExclusive()
    }
}

for alreadySelected in [false, true] {
    let mic = TestMicrophone()
    let name = alreadySelected ? "no writes if the Mac mic is already selected" : "a manual input change survives stop"
    scenario(name, dimCycles: 1, microphone: mic) { c in
        if alreadySelected { mic.defaultInputUID = "mac" }
        startListening(c)
        if !alreadySelected { mic.defaultInputUID = "usb" }
        c.stems.deliver(.pause)
        expectStopped(c)
        c.toggleExclusive()
        DispatchQueue.advance(4)
        expect(mic.defaultInputUID == (alreadySelected ? "mac" : "usb"))
        expect(mic.writes == (alreadySelected ? [] : ["mac"]))
    }
}

for rejected in [false, true] {
    let mic = TestMicrophone()
    if rejected { mic.reject = true } else { mic.builtInInputUID = nil }
    let name = rejected ? "failed microphone switch blocks voice" : "missing Mac mic blocks voice"
    scenario(name, mode: .toggle, microphone: mic) { c in
        c.stems.squeezePress()
        DispatchQueue.advance(2)
        expect(!c.hasSession && !Sky.active && Sky.presses.isEmpty)
        expect(mic.defaultInputUID == "airpods" && mic.writes == (rejected ? ["mac"] : []))
    }
}

do {
    let mic = TestMicrophone()
    scenario("an existing voice session keeps its input", microphone: mic) { c in
        Sky.active = true
        c.stems.deliver(.next)
        DispatchQueue.advance(1)
        expect(!c.hasSession && c.externalVoice && Sky.active)
        expect(Sky.presses.isEmpty && mic.writes.isEmpty)
    }
}

do {
    let mic = TestMicrophone()
    scenario("cancel while selecting the microphone undoes a late switch", microphone: mic) { c in
        // Stop reaches the main queue before selection reports success.
        mic.onSelection = { [weak c] in DispatchQueue.main.async { c?.stop("Button") } }
        c.stems.deliver(.next)
        DispatchQueue.advance(2)
        expect(!c.hasSession && !Sky.active && Sky.presses.isEmpty)
        expect(mic.writes == ["mac", "airpods"] && mic.defaultInputUID == "airpods")
    }
}

do {
    let mic = TestMicrophone()
    scenario("failed Start preflight restores the prior microphone", microphone: mic) { c in
        Sky.rejectStart = true
        c.stems.deliver(.next)
        DispatchQueue.advance(1)
        expect(!c.hasSession && Sky.presses.isEmpty)
        expect(mic.writes == ["mac", "airpods"] && mic.defaultInputUID == "airpods")
    }
}

do {
    let mic = TestMicrophone()
    scenario("safety stop restores input only after confirmed silence", dimCycles: 1, microphone: mic) { c in
        startListening(c)
        c.lost("Screen lock")
        DispatchQueue.advance(0.1)
        expect(c.phase == .closing && mic.defaultInputUID == "mac")
        expectStopped(c)
        expect(mic.writes == ["mac", "airpods"] && mic.defaultInputUID == "airpods")
    }
}

do {
    let mic = TestMicrophone()
    scenario("failed input restoration warns without restarting voice", dimCycles: 1, microphone: mic) { c in
        startListening(c)
        mic.reject = true
        c.stems.deliver(.pause)
        expectStopped(c)
        expect(c.inputWarning != nil && mic.defaultInputUID == "mac")
        expect(mic.writes == ["mac", "airpods"])
        if c.handsFree { c.toggleExclusive() }
    }
}

do {
    let mic = TestMicrophone()
    scenario("uncertain stop holds the Mac microphone until a successful retry", dimCycles: 1, microphone: mic) { c in
        startListening(c)
        Sky.ignoreStop = true
        c.stems.deliver(.pause)
        DispatchQueue.advance(10)
        expect(c.phase == .uncertain && Sky.active && mic.defaultInputUID == "mac")
        Sky.ignoreStop = false
        c.stop("Retry", force: true)
        DispatchQueue.advance(1)
        expect(!c.hasSession && !Sky.active && Sky.presses == [true, false, false])
        expect(mic.writes == ["mac", "airpods"] && mic.defaultInputUID == "airpods")
    }
}

for cancel in [false, true] {
    DispatchQueue.reset()
    Sky.running = nil
    Sky.active = false
    Sky.presses = []
    let mic = TestMicrophone()
    let controller = Controller(access: { true }, microphone: mic)
    controller.setup()
    controller.useMacMicrophone = true
    controller.setTest(false)
    Sky.coldLaunch = {
        expect(!cancel && mic.defaultInputUID == "mac")
        Sky.running = 1
        Sky.active = true // A launch can open voice without a menu press.
    }
    controller.keys.onHold?(true)
    if cancel { controller.keys.onHold?(false) }
    DispatchQueue.advance(1)
    expect(Sky.presses.isEmpty)
    if !cancel {
        expect(controller.phase == .live && mic.defaultInputUID == "mac")
        controller.keys.onHold?(false)
        DispatchQueue.advance(1)
        expect(Sky.presses == [false])
    }
    expect(!controller.hasSession && !Sky.active && mic.defaultInputUID == "airpods")
    Sky.coldLaunch = nil
    print("PASS Mac microphone · cold launch, canceled during selection \(cancel)")
}

scenario("three sessions use the same arm across mute, Pause and external stop", dimCycles: 3) { c in
    let original = c.stems.controls
    c.start("Voice test", briefTest: true)
    for command: StemCommand in [.play, .pause, .playPause, .stop] { c.stems.deliver(command) }
    expect(!c.hasSession && c.handsFree && Sky.presses.isEmpty)
    startListening(c)
    c.keys.onHold?(true) // Ignored during a session.
    c.keys.onHold?(false) // An ignored shortcut must not own the session.
    expect(c.phase == .live)
    let lateMute = BluetoothMute.press
    let lateFailure = BluetoothMute.failed
    let lateAccessory = AccessoryMute.shared.press
    c.stems.deliver(.next)
    expect(c.phase == .live)
    lateMute?()
    expect(c.phase == .closing)
    expectStopped(c)
    expectArmedIdle(c, original)
    c.stems.deliver(.next) // Less than one second since confirmed silence.
    expect(!c.hasSession)
    DispatchQueue.advance(0.6)
    startListening(c)
    lateMute?()
    lateFailure?()
    lateAccessory?()
    DispatchQueue.advance(16) // Includes all the first session's delayed safety checks.
    expect(c.phase == .live && c.handsFree && Sky.presses == [true, false, true])
    c.stems.deliver(.pause)
    DispatchQueue.advance(1)
    expectArmedIdle(c, original)
    expect(Sky.presses == [true, false, true, false])
    DispatchQueue.advance(0.6)
    startListening(c)
    Sky.active = false
    DispatchQueue.advance(1.5)
    expectArmedIdle(c, original)
    expect(Sky.presses == [true, false, true, false, true])
    c.toggleExclusive()
}

scenario("buttons and shortcuts start voice while AirPods controls are on", dimCycles: 3) { c in
    let original = c.stems.controls
    c.start("Button")
    DispatchQueue.advance(0.3)
    expect(c.phase == .live && Sky.presses == [true] && c.stems.controls?.consumes(.pause) == true)
    c.stems.deliver(.pause) // A squeeze still stops it.
    expectStopped(c)
    expectArmedIdle(c, original)
    DispatchQueue.advance(0.6)
    c.keys.onToggle?()
    DispatchQueue.advance(0.3)
    expect(c.phase == .live && Sky.presses == [true, false, true])
    c.keys.onToggle?()
    DispatchQueue.advance(1)
    expect(!c.hasSession && Sky.presses == [true, false, true, false])
    expectArmedIdle(c, original)
    DispatchQueue.advance(0.6)
    c.keys.onHold?(true)
    DispatchQueue.advance(0.3)
    expect(c.phase == .live)
    c.keys.onHold?(false)
    DispatchQueue.advance(1)
    expect(!c.hasSession && Sky.presses == [true, false, true, false, true, false])
    expectArmedIdle(c, original)
    c.toggleExclusive()
}

scenario("ear removal cannot start voice, but still stops a verified squeeze", mode: .toggle, dimCycles: 1) { c in
    c.stems.deliver(.pause)
    DispatchQueue.advance(0.6)
    c.stems.deliver(.play)
    expect(!c.hasSession && Sky.presses.isEmpty)
    let stamp = DispatchQueue.time - 0.006
    c.stems.deliver(.pause)
    DispatchQueue.advance(0.15)
    expect(!c.hasSession)
    c.stems.squeeze?.note(at: stamp) // Log delivered after MediaPlayer.
    DispatchQueue.advance(0.4)
    expect(c.phase == .live && Sky.active)
    c.stems.squeeze?.disable()
    c.stems.deliver(.pause)
    expectStopped(c)
    DispatchQueue.advance(1.1)
    c.stems.squeezePress()
    DispatchQueue.advance(0.6)
    expect(!c.hasSession && Sky.presses == [true, false])
    c.toggleExclusive()
}

scenario("stale, later and lone Bluetooth events cannot authorize a Pause", mode: .toggle) { c in
    c.stems.squeeze?.note(at: DispatchQueue.time - 0.2)
    c.stems.deliver(.pause)
    DispatchQueue.advance(0.1)
    c.stems.squeeze?.note(at: DispatchQueue.time)
    DispatchQueue.advance(0.45)
    c.stems.deliver(.playPause)
    let stamp = DispatchQueue.time - 0.005
    DispatchQueue.advance(0.51)
    c.stems.squeeze?.note(at: stamp)
    expect(!c.hasSession && Sky.presses.isEmpty)
    c.toggleExclusive()
}

scenario("disarm cancels a pending squeeze across arm and Practice changes", mode: .toggle) { c in
    let old = c.stems.squeeze
    c.stems.deliver(.pause)
    let stamp = DispatchQueue.time - 0.005
    c.toggleExclusive()
    c.setTest(true)
    c.arm(true)
    old?.note(at: stamp)
    c.setTest(false)
    expect(c.testOnly)
    // A gesture change restarts the controls and drops the old squeeze too.
    c.setStemMode(.separate)
    expect(c.stemMode == .separate && c.stems.isArmed && !c.exclusive && c.stems.squeeze == nil)
    c.stems.deliver(.pause)
    DispatchQueue.advance(0.6)
    expect(!c.hasSession && Sky.presses.isEmpty)
    c.setStemMode(.toggle)
    expect(c.stemMode == .toggle && c.stems.isArmed && !c.exclusive)
    expect(c.stems.squeeze != nil && c.stems.squeeze !== old)
    old?.note(at: DispatchQueue.time - 0.005)
    c.stems.deliver(.pause)
    DispatchQueue.advance(0.6)
    expect(!c.hasSession && Sky.presses.isEmpty)
    c.arm(false)
}

scenario("the gesture can change while AirPods controls are on", mode: .toggle, dimCycles: 2) { c in
    let singleControls = c.stems.controls
    let filter = c.stems.squeeze
    c.stems.deliver(.pause) // A squeeze that Bluetooth hasn't confirmed yet.
    let stamp = DispatchQueue.time - 0.005
    c.setStemMode(.separate)
    let doubleControls = c.stems.controls
    expect(c.stemMode == .separate && c.handsFree && c.keepHandsFree && c.stems.keptBudget == true)
    expect(doubleControls != nil && doubleControls !== singleControls && c.stems.squeeze == nil)
    expect(singleControls?.consumes(.pause) == false && doubleControls?.consumes(.next) == true)
    filter?.note(at: stamp)
    c.stems.deliver(.next)
    DispatchQueue.advance(0.6)
    expect(!c.hasSession && Sky.presses.isEmpty) // Restarted controls wait a second.
    DispatchQueue.advance(0.5)
    startListening(c)
    c.setStemMode(.toggle) // Not while voice is on.
    expect(c.stemMode == .separate && c.stems.controls === doubleControls)
    c.stems.deliver(.pause)
    expectStopped(c)
    expectArmedIdle(c, doubleControls)
    c.setStemMode(.toggle)
    expect(c.stemMode == .toggle && c.handsFree && c.stems.controls !== doubleControls && c.stems.squeeze != nil)
    c.stems.squeezePress()
    DispatchQueue.advance(0.6)
    expect(!c.hasSession && Sky.presses == [true, false])
    DispatchQueue.advance(0.5)
    c.stems.squeezePress()
    DispatchQueue.advance(0.5)
    expect(c.phase == .live && Sky.presses == [true, false, true])
    c.stems.squeezePress()
    DispatchQueue.advance(1.5)
    expect(!c.hasSession && Sky.presses == [true, false, true, false])
    c.toggleExclusive()
}

scenario("a gesture change keeps the dry run's ten minutes", mode: .toggle) { c in
    c.toggleExclusive()
    c.setTest(true)
    c.toggleExclusive()
    let deadline = c.stems.controls?.practiceDeadline
    DispatchQueue.advance(5)
    c.setStemMode(.separate)
    expect(c.stemMode == .separate && c.exclusive && !c.handsFree && !c.keepHandsFree)
    expect(deadline != nil && c.stems.controls?.practiceDeadline == deadline)
    DispatchQueue.advance(590)
    expect(c.exclusive)
    DispatchQueue.advance(6)
    expect(!c.exclusive && !c.stems.isArmed)
}

scenario("Practice ignores removal while idle and stops on removal after a squeeze", mode: .toggle, dimCycles: 1) { c in
    c.toggleExclusive()
    c.setTest(true)
    c.toggleExclusive()
    DispatchQueue.advance(1.1)
    c.stems.deliver(.pause)
    DispatchQueue.advance(0.7)
    c.stems.deliver(.play)
    expect(!c.hasSession)
    c.stems.squeezePress()
    expect(c.hasSession)
    DispatchQueue.advance(2)
    c.stems.deliver(.pause)
    expect(!c.hasSession)
    DispatchQueue.advance(3)
    c.stems.deliver(.play)
    DispatchQueue.advance(1)
    expect(!c.hasSession && c.exclusive && Sky.presses.isEmpty)
    c.toggleExclusive()
}

scenario("a held Practice key cannot stop a new single-squeeze session", mode: .toggle, dimCycles: 1) { c in
    c.toggleExclusive()
    c.setTest(true)
    c.keys.onHold?(true)
    expect(c.hasSession)
    c.keys.onHold?(false)
    expect(!c.hasSession)
    c.keys.onHold?(true)
    DispatchQueue.advance(16)
    expect(!c.hasSession && Sky.presses.isEmpty)
    c.setTest(false)
    c.toggleExclusive()
    DispatchQueue.advance(1.1)
    c.stems.squeezePress()
    DispatchQueue.advance(0.4)
    expect(c.phase == .live && Sky.active)
    c.keys.onHold?(false)
    DispatchQueue.advance(1)
    expect(c.phase == .live && Sky.presses == [true])
    c.stems.deliver(.pause)
    expectStopped(c)
    c.toggleExclusive()
}

scenario("release still stops the original voice request before or after readiness") { c in
    c.toggleExclusive()
    Sky.allowKeyboardLaunch = true
    defer { Sky.allowKeyboardLaunch = false }
    for delay in [0.0, 0.3] {
        let previous = Sky.presses
        c.keys.onHold?(true)
        DispatchQueue.advance(delay)
        expect(c.phase == (delay == 0 ? .starting : .live))
        c.keys.onHold?(false)
        DispatchQueue.advance(1)
        expect(!c.hasSession && !Sky.active && Sky.presses == previous + [true, false])
    }
}

scenario("a release after a separate stop cannot end the next voice session") { c in
    c.toggleExclusive()
    Sky.allowKeyboardLaunch = true
    defer { Sky.allowKeyboardLaunch = false }
    c.keys.onHold?(true)
    DispatchQueue.advance(0.3)
    c.stop("Button")
    expectStopped(c)
    c.keys.onToggle?()
    DispatchQueue.advance(0.3)
    c.keys.onHold?(false)
    DispatchQueue.advance(1)
    expect(c.phase == .live && Sky.active && Sky.presses == [true, false, true])
    c.keys.onToggle?()
    DispatchQueue.advance(1)
    expect(!c.hasSession && !Sky.active && Sky.presses == [true, false, true, false])
}

scenario("disarming during voice stops it", dimCycles: 1) { c in
    startListening(c)
    c.toggleExclusive()
    expect(!c.stems.isArmed && c.phase == .closing)
    expectStopped(c)
}

scenario("synchronous Bluetooth failure suppresses ready cue and motion") { c in
    BluetoothMute.failImmediately = true
    var cues = [String]()
    c.sound = { cues.append($0); return 0.3 }
    c.stems.deliver(.next)
    DispatchQueue.advance(0.3)
    expect(c.phase == .closing && !c.nod.active && !cues.contains("Tink"))
    expectStopped(c)
}

scenario("loss of Bluetooth monitor stops voice", dimCycles: 1) { c in
    startListening(c)
    BluetoothMute.failed?()
    expectStopped(c)
}

scenario("idle checks remember external voice through unknown status until quiet") { c in
    c.arm(false)
    for signal in [Reading(open: true, stop: true, input: false), Reading(open: true, input: true)] {
        Sky.active = true
        Sky.activeReading = signal
        c.check()
        DispatchQueue.advance(0)
        expect(c.externalVoice && !c.hasSession && Sky.presses.isEmpty)
        Sky.activeReading = Reading(open: true)
        c.check()
        DispatchQueue.advance(0)
        expect(c.externalVoice && !c.hasSession && Sky.presses.isEmpty)
        Sky.active = false
        c.check()
        DispatchQueue.advance(0)
        expect(!c.externalVoice && !c.hasSession && Sky.presses.isEmpty)
    }
}

scenario("only explicit Stop Voice ends an externally detected session") { c in
    Sky.active = true
    c.check()
    DispatchQueue.advance(1)
    expect(c.externalVoice && !c.hasSession && Sky.active && Sky.presses.isEmpty)
    expect(panel(c).kind == .danger)
    c.stop("Button", force: true)
    DispatchQueue.advance(1)
    expect(!c.externalVoice && !c.hasSession && !Sky.active && Sky.presses == [false])
}

scenario("an idle check cannot mark a newer live session as external", dimCycles: 1) { c in
    Sky.active = true
    c.check()
    // FIFO places this transition between the worker's read and its main-queue reply.
    DispatchQueue.main.async {
        Sky.active = false
        c.stems.deliver(.next)
    }
    DispatchQueue.advance(0.3)
    expect(!c.externalVoice && c.phase == .live && c.handsFree && Sky.presses == [true])
    c.toggleExclusive()
    expectStopped(c)
}

for indicator in ["Listening UI", ""] {
    scenario("external voice stays untouched with \(indicator.isEmpty ? "only Stop Voice" : indicator)") { c in
        Sky.active = true
        Sky.activeReading.indicator = indicator
        c.stems.deliver(.next)
        DispatchQueue.advance(100)
        expect(!c.hasSession && !c.micUnverified && Sky.active && Sky.presses.isEmpty)
        expect(c.externalVoice)
    }
}

for mode in StemMode.allCases {
    for signal in [Reading(open: true, stop: true, input: false), Reading(open: true, input: true)] {
        let source = signal.stop ? "Stop Voice" : "active input"
        scenario("\(mode) ignores a squeeze during external \(source), even after silence", mode: mode) { c in
            Sky.active = true
            Sky.activeReading = signal
            if mode == .toggle { c.stems.squeezePress() } else { c.stems.deliver(.next) }
            DispatchQueue.advance(0.3)
            expect(c.externalVoice && panel(c).kind == .danger && !c.stems.isArmed)
            expect(Sky.active && Sky.presses.isEmpty)
            Sky.active = false
            DispatchQueue.advance(12)
            expect(!Sky.active && !c.hasSession && Sky.presses.isEmpty)
            c.check()
            DispatchQueue.advance(0)
            expect(c.idleStatus == .quiet && !c.handsFree && Sky.presses.isEmpty)
        }
    }
}

scenario("closed Skydive stays closed") { c in
    Sky.running = nil
    c.stems.deliver(.next)
    expect(!c.hasSession && Sky.presses.isEmpty)
}

scenario("failed Start preflight disarms without sending a command") { c in
    Sky.rejectStart = true
    c.stems.deliver(.next)
    DispatchQueue.advance(1)
    expect(!c.hasSession && Sky.presses.isEmpty)
}

for indicator in ["", "Task running", "Connecting"] {
    scenario("startup requires confirmation with \(indicator.isEmpty ? "only Stop Voice" : indicator)") { c in
        Sky.activeReading.indicator = indicator
        c.stems.deliver(.next)
        DispatchQueue.advance(2)
        expect(c.phase == .starting && !c.micUnverified && BluetoothMute.press == nil)
        DispatchQueue.advance(18)
        expect(!c.hasSession && !Sky.active && Sky.presses == [true, false])
        expect(!c.keepHandsFree && c.armIssue?.contains("didn’t confirm it was listening") == true)
    }
}

// Skydive 26.1214 records through ScreenCaptureKit, so Core Audio credits the
// microphone to the capture service and no listening label may show.
scenario("the screen-capture microphone confirms Skydive voice", dimCycles: 1) { c in
    let original = c.stems.controls
    Sky.idleCapture = false
    Sky.activeReading = Reading(open: true, stop: true, input: false, captureInput: true)
    startListening(c)
    expect(!c.micUnverified && c.state == "Listening")
    expect(c.eventText.contains("input active via screen capture"))
    c.stems.deliver(.pause)
    expectStopped(c)
    expectArmedIdle(c, original)
    expect(c.armIssue == nil)
    c.toggleExclusive()
}

for running in [true, false] {
    let name = running ? "a capture already running for another app" : "an unreadable capture state"
    scenario(name + " never confirms voice") { c in
        Sky.idleCapture = running ? true : nil
        Sky.activeReading = Reading(open: true, stop: true, input: false, captureInput: true)
        c.stems.deliver(.next)
        DispatchQueue.advance(2)
        expect(c.phase == .starting && Sky.presses == [true])
        DispatchQueue.advance(18)
        expect(!c.hasSession && !Sky.active && Sky.presses == [true, false] && !c.keepHandsFree)
    }
}

scenario("late voice activity disarms without stopping another session", dimCycles: 1) { c in
    let original = c.stems.controls
    startListening(c)
    BluetoothMute.press?()
    expectStopped(c)
    expectArmedIdle(c, original)
    Sky.active = true
    DispatchQueue.advance(2)
    expect(c.externalVoice && !c.hasSession && Sky.active && Sky.presses == [true, false])
}

scenario("task limits default off with no delayed reminder, monitoring or stop", dimCycles: 1) { c in
    expect(!c.taskLimit.enabled && c.taskLimit.minutes == 15)
    Sky.taskStopEnabled = true
    c.check()
    DispatchQueue.advance(0)
    expect(c.lastCheck.contains("Stop Skydive available") && !c.externalVoice)
    startListening(c)
    BluetoothMute.press?()
    expectStopped(c)
    DispatchQueue.advance(16)
    let checks = Sky.checks
    var lateCues = [String]()
    c.sound = { lateCues.append($0); return 0 }
    DispatchQueue.advance(1000)
    expect(!c.taskWarning && c.taskNote == nil && checks == Sky.checks)
    expect(lateCues.isEmpty && Sky.presses == [true, false] && Sky.taskPresses.isEmpty)
    c.arm(false)
}

func stopVoiceWithTask(_ c: Controller, enabled: Bool? = true) {
    c.taskLimit.enabled = true
    startListening(c)
    Sky.taskStopEnabled = enabled
    BluetoothMute.press?()
    expectStopped(c)
}

for (minutes, activity) in [(1, TaskActivity.working), (2, .thinking), (7, .unknown), (15, .clear)] {
    scenario("task limit counts \(minutes) min from confirmed voice off with activity \(activity)", dimCycles: 1) { c in
        let controls = c.stems.controls
        c.taskLimit.enabled = true
        c.taskLimit.minutes = minutes
        let interval = Double(minutes * 60)
        startListening(c)
        Sky.taskStopEnabled = true
        DispatchQueue.advance(interval + 5)
        expect(c.phase == .live && Sky.taskPresses.isEmpty && Sky.presses == [true])
        var confirmed = Double.nan
        c.update = { [weak c] in
            if confirmed.isNaN && c?.idleStatus == .quiet { confirmed = DispatchQueue.time }
        }
        Sky.activity = activity
        BluetoothMute.press?()
        expectStopped(c)
        expect(confirmed.isFinite)
        let due = confirmed + interval
        DispatchQueue.advance(due + 0.5 - DispatchQueue.time)
        expect(Sky.taskPresses.isEmpty)  // Second check still pending.
        DispatchQueue.advance(1.5)
        expect(Sky.taskPresses.count == 1 && (due + 1...due + 2).contains(Sky.taskPresses[0]))
        Sky.activity = .clear
        let checks = Sky.checks
        DispatchQueue.advance(3)
        expect(Sky.checks > checks && !c.taskWarning && Sky.taskStopEnabled == false)
        let settled = Sky.checks
        DispatchQueue.advance(interval + 5)
        expect(Sky.checks == settled && Sky.taskPresses.count == 1 && Sky.presses == [true, false])
        expectArmedIdle(c, controls)
        c.arm(false)
    }
}

scenario("disarming leaves the task limit active even if work starts between checks", dimCycles: 1) { c in
    c.taskLimit.minutes = 1
    stopVoiceWithTask(c)
    c.arm(false)
    DispatchQueue.advance(60)
    expect(Sky.taskPresses.isEmpty)
    Sky.activity = .working
    DispatchQueue.advance(2)
    expect(Sky.taskPresses.count == 1 && Sky.taskStopEnabled == false)
}

for change in ["no task at stop", "task finished", "relaunch", "opt out", "duration changed", "Practice", "external voice"] {
    scenario("task limit cancels on " + change, dimCycles: 1) { c in
        stopVoiceWithTask(c, enabled: change != "no task at stop")
        DispatchQueue.advance(45)
        switch change {
        case "no task at stop": break
        case "task finished": Sky.taskStopEnabled = false
        case "relaunch": Sky.running = 2
        case "opt out": c.taskLimit.enabled = false; c.taskLimit.enabled = true
        case "duration changed": c.taskLimit.minutes = 1
        case "Practice": c.arm(false); c.setTest(true); c.setTest(false)
        case "external voice": Sky.active = true
        default: fatalError()
        }
        DispatchQueue.advance(35)
        // A later task in the same process must not inherit a canceled timer.
        Sky.active = false
        Sky.taskStopEnabled = true
        DispatchQueue.advance(930)
        expect(Sky.taskPresses.isEmpty && Sky.presses == [true, false])
        c.arm(false)
    }
}

scenario("missing task command at voice off cannot schedule a later cancellation", dimCycles: 1) { c in
    stopVoiceWithTask(c, enabled: nil)
    expect(c.taskWarning && panel(c).kind == .caution)
    Sky.taskStopEnabled = true
    DispatchQueue.advance(930)
    expect(Sky.taskPresses.isEmpty)
    Sky.taskStopEnabled = false
    c.check()
    DispatchQueue.advance(0)
    expect(!c.taskWarning && c.lastCheck.contains("No task reported"))
    c.arm(false)
}

scenario("voice resuming between task limit checks prevents cancellation", dimCycles: 1) { c in
    c.taskLimit.minutes = 1
    stopVoiceWithTask(c)
    DispatchQueue.advance(60)
    expect(Sky.taskPresses.isEmpty)
    Sky.active = true
    DispatchQueue.advance(5)
    expect(c.externalVoice && Sky.active && !c.handsFree)
    expect(Sky.taskPresses.isEmpty && Sky.presses == [true, false])
}

scenario("another voice session gets a fresh fifteen minutes", dimCycles: 2) { c in
    stopVoiceWithTask(c)
    DispatchQueue.advance(890)
    startListening(c)
    BluetoothMute.press?()
    DispatchQueue.advance(899)
    expect(Sky.taskPresses.isEmpty)
    DispatchQueue.advance(5)
    expect(Sky.taskPresses.count == 1 && Sky.presses == [true, false, true, false])
    c.arm(false)
}

for result in [Sky.Snapshot.Press.timeout, .error] {
    scenario("task limit never repeats a task press after " + result.rawValue, dimCycles: 1) { c in
        stopVoiceWithTask(c)
        Sky.taskPressResult = result
        DispatchQueue.advance(1850)
        expect(Sky.taskPresses.count == 1 && Sky.taskStopEnabled == true)
        expect(c.taskWarning && Sky.presses == [true, false] && !Sky.active)
        c.arm(false)
    }
}

scenario("startup safety stop also protects against a lingering task") { c in
    c.taskLimit.enabled = true
    Sky.activeReading.indicator = ""
    c.stems.deliver(.next)
    DispatchQueue.advance(2)
    Sky.taskStopEnabled = true
    DispatchQueue.advance(15)
    expect(!c.hasSession && !Sky.active && !c.handsFree)
    DispatchQueue.advance(905)
    expect(Sky.taskPresses.count == 1 && Sky.presses == [true, false])
}

scenario("no arm or listening timeout and one reminder after a minute", dimCycles: 1) { c in
    let original = c.stems.controls
    var reminders = 0
    c.sound = { if $0 == "Reminder" { reminders += 1 }; return 0.3 }
    DispatchQueue.advance(601)
    expectArmedIdle(c, original)
    startListening(c)
    DispatchQueue.advance(59)
    expect(c.phase == .live && reminders == 0)
    DispatchQueue.advance(2)
    expect(c.phase == .live && reminders == 1)
    DispatchQueue.advance(70)
    expect(c.phase == .live && reminders == 1 && Sky.presses == [true])
    AccessoryMute.shared.press?()
    expectStopped(c)
    expectArmedIdle(c, original)
    c.arm(false)
}

scenario("an unconfirmed stop disarms and cannot be replayed", dimCycles: 1) { c in
    startListening(c)
    Sky.activeReading.indicator = "Mic muted"
    Sky.ignoreStop = true
    DispatchQueue.advance(100)
    expect(!c.stems.isArmed && !c.exclusive)
    c.lost("Screen lock")
    DispatchQueue.advance(5)
    expect(c.phase == .uncertain && Sky.active && Sky.presses == [true, false])
    c.check()
    DispatchQueue.advance(1)
    expect(panel(c).kind == .danger && panel(c).detail.contains("Retry Stop"))
}

scenario("confirmed voice persists when the listening indicator disappears", dimCycles: 1) { c in
    let original = c.stems.controls
    var cues = [String]()
    c.sound = { cues.append($0); return 0.3 }
    startListening(c)
    DispatchQueue.advance(31)
    expect(!c.micUnverified && cues == ["Accepted", "Tink"])
    // Hardware trace: Stop Voice remained enabled, with no Start, input idle
    // and no recognized composer label. No second start or listening deadline.
    Sky.activeReading.indicator = ""
    DispatchQueue.advance(28)
    expect(c.handsFree && c.phase == .live && c.micUnverified && cues == ["Accepted", "Tink"])
    DispatchQueue.advance(2)
    expect(cues == ["Accepted", "Tink", "Reminder"] && c.micUnverified)
    expect(panel(c).kind == .caution && panel(c).detail.contains("Squeeze once"))
    DispatchQueue.advance(600)
    expect(c.phase == .live && c.micUnverified && Sky.presses == [true])
    Sky.activeReading = Sky.listening
    DispatchQueue.advance(1)
    expect(c.phase == .live && !c.micUnverified && panel(c).kind == .listening)
    Sky.activeReading.indicator = "Task running"
    DispatchQueue.advance(10)
    expect(c.phase == .live && c.micUnverified && cues == ["Accepted", "Tink", "Reminder"])
    Sky.activeReading.indicator = ""
    DispatchQueue.advance(1)
    expect(c.micUnverified && BluetoothMute.press != nil)
    BluetoothMute.press?()
    expectStopped(c)
    expectArmedIdle(c, original)
    expect(!c.micUnverified && cues == ["Accepted", "Tink", "Reminder", "Pop"])
    c.toggleExclusive()
}

func expectSafetyStop(_ c: Controller) {
    expectStopped(c)
    expect(!c.stems.isArmed && !c.micUnverified)
    c.check()
    DispatchQueue.advance(0)
    expect(!c.action.localizedCaseInsensitiveContains("Check microphone"))
    expect(panel(c).kind == .idle && panel(c).title == "Voice off")
}

scenario("a brief reconnect recovers but a sustained reconnect disarms", dimCycles: 1) { c in
    startListening(c)
    Sky.activeReading.indicator = "Connecting"
    DispatchQueue.advance(3)
    Sky.activeReading = Sky.listening
    DispatchQueue.advance(4)
    expect(c.handsFree && c.phase == .live)
    Sky.activeReading.indicator = "Connecting"
    DispatchQueue.advance(7)
    expectSafetyStop(c)
}

scenario("loss of Stop Voice disarms and waits for the command to return", dimCycles: 1) { c in
    startListening(c)
    Sky.activeReading.indicator = ""
    DispatchQueue.advance(2)
    Sky.activeReading.stop = false
    DispatchQueue.advance(7)
    expect(!c.handsFree && c.phase == .closing && Sky.presses == [true])
    Sky.activeReading.stop = true
    expectSafetyStop(c)
}

for conflict in [false, true] {
    scenario(conflict ? "conflicting voice controls disarm" : "connection error disarms", dimCycles: 1) { c in
        startListening(c)
        Sky.activeReading.indicator = conflict ? "" : "Connection error"
        Sky.activeReading.start = conflict
        DispatchQueue.advance(7)
        expectSafetyStop(c)
    }
}

for missed in [1, 2] {
    scenario("\(missed) missed Skydive listing keeps hands-free voice on", dimCycles: 1) { c in
        startListening(c)
        Sky.missedListings = missed
        DispatchQueue.advance(3)
        expect(c.phase == .live && c.handsFree && !c.micUnverified && Sky.presses == [true])
        expect(c.eventText.contains("Skydive not found") && !c.eventText.contains("Lost Skydive voice status"))
        expect(panel(c).kind == .listening)
        BluetoothMute.press?()
        expectStopped(c)
        c.toggleExclusive()
    }
}

scenario("a closed reading that persists disarms hands-free", dimCycles: 1) { c in
    startListening(c)
    Sky.reportsClosed = true
    DispatchQueue.advance(0.7)
    expect(c.phase == .live && c.handsFree && Sky.presses == [true])
    DispatchQueue.advance(1.5)
    expect(!c.handsFree && c.phase == .closing)
    expect(c.eventText.contains("Lost Skydive voice status"))
    Sky.reportsClosed = false
    expectSafetyStop(c)
}

scenario("a closed Skydive is a calm idle state, but external voice stays flagged") { c in
    Sky.reportsClosed = true
    c.check()
    DispatchQueue.advance(0)
    expect(c.idleStatus == .closed && panel(c).kind == .idle && panel(c).title == "Skydive closed")
    expect(panel(c).detail.contains("before your next squeeze"))
    c.toggleExclusive()
    expect(!c.handsFree && panel(c).detail.contains("Start Voice opens Skydive"))
    expect(Sky.checks == 1) // No retry for a closed app.
    Sky.reportsClosed = false
    c.check()
    DispatchQueue.advance(0)
    expect(c.idleStatus == .quiet && panel(c).title == "Voice off")
    Sky.active = true
    c.check()
    DispatchQueue.advance(0)
    expect(c.externalVoice && panel(c).kind == .danger)
    Sky.reportsClosed = true
    c.check()
    DispatchQueue.advance(0)
    expect(c.externalVoice && panel(c).kind == .danger)
    Sky.reportsClosed = false
    Sky.active = false
    c.check()
    DispatchQueue.advance(0)
    expect(!c.externalVoice && c.idleStatus == .quiet && Sky.presses.isEmpty)
}

scenario("AirPods return with Skydive closed cancels hands-free calmly") { c in
    c.resumeOnReturn = true
    c.stems.loseOutput()
    Sky.reportsClosed = true
    StemInput.select(1)
    DispatchQueue.advance(3)
    expect(!c.stems.isArmed && !c.waitingForAirPods && Sky.presses.isEmpty)
    expect(c.idleStatus == .closed && c.armIssue == "Skydive closed · Open it, then turn AirPods controls back on.")
    expect(panel(c).kind == .idle && panel(c).title == "Skydive closed")
}

for locked in [false, true] {
    scenario(locked ? "screen lock ends voice" : "output loss ends voice", dimCycles: 1) { c in
        startListening(c)
        Sky.activeReading.indicator = ""
        DispatchQueue.advance(7)
        expect(c.phase == .live && c.micUnverified)
        if locked {
            c.lost("Screen lock")
        } else {
            c.resumeOnReturn = true
            c.stems.loseOutput() // Unverified voice requires a manual check.
            StemInput.select(1)
            expect(!c.waitingForAirPods)
        }
        expectSafetyStop(c)
    }
}

scenario("output loss needs opt-in, monitor failure never schedules a return") { c in
    expect(!c.resumeOnReturn)
    c.stems.loseOutput()
    StemInput.select(1)
    DispatchQueue.advance(3)
    expect(!c.waitingForAirPods && !c.stems.isArmed)
    c.resumeOnReturn = true
    c.toggleExclusive()
    expect(c.handsFree)
    c.stems.disarm()
    c.stems.onDisarm?("Media monitoring unavailable")
    StemInput.select(1)
    DispatchQueue.advance(3)
    expect(!c.waitingForAirPods && !c.stems.isArmed && Sky.presses.isEmpty)
}

scenario("loss during startup stops voice without restoring controls") { c in
    c.resumeOnReturn = true
    Sky.activeReading.indicator = "Connecting"
    c.stems.deliver(.next)
    DispatchQueue.advance(0.3)
    expect(c.phase == .starting && Sky.active)
    c.stems.loseOutput()
    StemInput.select(1)
    DispatchQueue.advance(5)
    expect(!c.waitingForAirPods && !c.stems.isArmed && !c.hasSession)
    expect(!Sky.active && Sky.presses == [true, false])
}

for mode in StemMode.allCases {
    scenario("return requires a stable matching pair and a fresh gesture · " + mode.rawValue, mode: mode) { c in
        c.resumeOnReturn = true
        c.lowerAudio = false
        let original = c.stems.controls
        let oldFilter = c.stems.squeeze
        if mode == .toggle { c.stems.deliver(.pause) } // Unmatched when the route goes away.
        c.stems.loseOutput()
        expect(c.waitingForAirPods && !c.stems.isArmed)
        oldFilter?.note(at: DispatchQueue.time)
        StemInput.select(1, uid: "other-pair") // Core Audio can reuse a device ID.
        DispatchQueue.advance(10)
        expect(c.waitingForAirPods && !c.stems.isArmed && Sky.checks == 0)
        StemInput.select(2)
        DispatchQueue.advance(0.6)
        StemInput.select(nil)
        StemInput.select(2)
        DispatchQueue.advance(0.6)
        expect(c.waitingForAirPods && !c.stems.isArmed)
        DispatchQueue.advance(0.5)
        expect(!c.waitingForAirPods && c.handsFree && c.stems.armedOutput == 2 && c.stems.keptBudget == true)
        expect(c.stems.controls !== original && c.stems.controls?.mode == mode)
        if mode == .toggle { expect(c.stems.squeeze !== oldFilter) }
        expect(!c.eventText.contains("original-pair") && !c.eventText.contains("other-pair"))
        func squeeze() {
            if mode == .toggle { c.stems.squeezePress() } else { c.stems.deliver(.next) }
        }
        squeeze() // Return has its own one-second restart guard.
        DispatchQueue.advance(1.1)
        expect(!c.hasSession && Sky.presses.isEmpty)
        squeeze()
        DispatchQueue.advance(0.3)
        expect(c.phase == .live && Sky.presses == [true])
        BluetoothMute.press?()
        expectStopped(c)
        c.toggleExclusive()
    }
}

for reason in ["cancel", "opt out", "screen lock", "external voice", "Skydive closed", "mute stop off"] {
    scenario("return canceled · " + reason) { c in
        c.resumeOnReturn = true
        c.stems.loseOutput()
        let stale = StemInput.outputChanged
        StemInput.select(1)
        DispatchQueue.advance(0.8)
        expect(c.waitingForAirPods && !c.stems.isArmed)
        switch reason {
        case "cancel": c.toggleExclusive()
        case "opt out": c.resumeOnReturn = false
        case "screen lock": c.lost("Screen lock")
        case "external voice": Sky.active = true
        case "Skydive closed": Sky.running = nil
        default: c.bluetoothStop = false
        }
        DispatchQueue.advance(3)
        expect(!c.stems.isArmed && !c.waitingForAirPods)
        expect(Sky.active == (reason == "external voice"))
        Sky.active = false
        Sky.running = 1
        c.bluetoothStop = true
        c.resumeOnReturn = true
        stale?()
        DispatchQueue.advance(3)
        expect(!c.stems.isArmed && Sky.presses.isEmpty)
    }
}

scenario("Basic controls return without launching a closed Skydive") { c in
    c.toggleExclusive()
    c.resumeOnReturn = true
    Sky.running = nil
    c.arm(true)
    c.stems.loseOutput()
    StemInput.select(1)
    DispatchQueue.advance(3)
    expect(c.stems.isArmed && !c.exclusive && !c.waitingForAirPods)
    expect(Sky.running == nil && Sky.presses.isEmpty)
    c.arm(false)
}

for ignored in [false, true] {
    scenario("return during a safety stop · ignored \(ignored)", dimCycles: 1) { c in
        c.resumeOnReturn = true
        startListening(c)
        Sky.ignoreStop = ignored
        c.stems.loseOutput()
        expect(c.phase == .closing && !c.stems.isArmed)
        StemInput.select(1) // Already back by the time the stop completes.
        DispatchQueue.advance(0.2)
        expect(!c.stems.isArmed && Sky.presses == [true, false])
        DispatchQueue.advance(10)
        expect(!c.waitingForAirPods && Sky.presses == [true, false])
        if ignored {
            expect(c.phase == .uncertain && !c.stems.isArmed && Sky.active)
        } else {
            expect(c.handsFree && !c.hasSession && !Sky.active)
            c.toggleExclusive()
        }
    }
}

for away in [false, true] {
    scenario("Practice keeps its original expiry across returns · away \(away)") { c in
        c.toggleExclusive()
        c.setTest(true)
        c.resumeOnReturn = true
        c.toggleExclusive()
        for _ in 0..<2 {
            DispatchQueue.advance(295)
            c.stems.loseOutput()
            StemInput.select(1)
            DispatchQueue.advance(2)
            expect(c.exclusive && c.testOnly && !c.handsFree && !c.hasSession)
        }
        if away { c.stems.loseOutput() }
        DispatchQueue.advance(6.1)
        expect(!c.stems.isArmed && !c.waitingForAirPods)
        StemInput.select(1)
        DispatchQueue.advance(3)
        expect(!c.stems.isArmed && Sky.presses.isEmpty && Sky.checks == 0)
    }
}

// Sleep, lock and quit release hands-free without forgetting it. Before this,
// a squeeze after waking reached the music player instead of Skydive.
for mode in StemMode.allCases {
    scenario("sleep or lock pauses hands-free until the Mac is in use · " + mode.rawValue, mode: mode) { c in
        c.lowerAudio = false
        let original = c.stems.controls
        c.suspend("Screen lock")
        expect(!c.stems.isArmed && c.keepHandsFree && c.rearmPending)
        c.suspend("Display sleep") // Several notifications arrive for one pause.
        StemInput.select(nil)
        StemInput.select(1)
        DispatchQueue.advance(30)
        expect(!c.stems.isArmed && StemInput.outputChanged == nil && Sky.checks == 0)
        c.resume("Mac in use")
        DispatchQueue.advance(0.9)
        expect(!c.stems.isArmed && Sky.checks == 0) // The output must hold for a second.
        DispatchQueue.advance(0.2)
        expect(c.handsFree && !c.rearmPending && c.stems.controls !== original && c.stems.controls?.mode == mode)
        expect(StemInput.outputChanged == nil && Sky.presses.isEmpty && c.stems.keptBudget == false)
        func squeeze() {
            if mode == .toggle { c.stems.squeezePress() } else { c.stems.deliver(.next) }
        }
        squeeze() // A rearm has its own one-second restart guard.
        DispatchQueue.advance(1.1)
        expect(!c.hasSession && Sky.presses.isEmpty)
        squeeze()
        DispatchQueue.advance(0.3)
        expect(c.phase == .live && Sky.presses == [true])
        BluetoothMute.press?()
        expectStopped(c)
        expect(c.handsFree && c.keepHandsFree)
        c.toggleExclusive()
        expect(!c.keepHandsFree)
    }
}

scenario("sleep during voice stops it and rearms after wake") { c in
    c.lowerAudio = false
    startListening(c)
    c.suspend("Sleeping")
    expect(!c.stems.isArmed && c.phase == .closing)
    expectStopped(c)
    expect(c.rearmPending && !c.nod.active && BluetoothMute.press == nil)
    c.resume("Awake")
    DispatchQueue.advance(1.1)
    expect(c.handsFree && !c.hasSession && Sky.presses == [true, false])
    c.toggleExclusive()
}

scenario("an unconfirmed stop at sleep keeps hands-free off") { c in
    c.lowerAudio = false
    startListening(c)
    Sky.ignoreStop = true
    c.suspend("Sleeping")
    DispatchQueue.advance(10)
    expect(c.phase == .uncertain && Sky.active && !c.keepHandsFree)
    c.resume("Awake")
    DispatchQueue.advance(3)
    expect(!c.stems.isArmed && StemInput.outputChanged == nil)
    Sky.ignoreStop = false
    c.stop("Retry", force: true)
    DispatchQueue.advance(3)
    expect(!c.hasSession && !c.stems.isArmed && Sky.presses == [true, false, false])
}

scenario("a paused hands-free waits for quiet Skydive") { c in
    c.lowerAudio = false
    c.suspend("Display sleep")
    Sky.active = true // Voice that DiveKey didn't start.
    c.resume("Display wake")
    DispatchQueue.advance(1.1)
    expect(!c.stems.isArmed && c.rearmPending && c.externalVoice)
    DispatchQueue.advance(60)
    expect(!c.stems.isArmed && Sky.checks == 1 && Sky.presses.isEmpty)
    c.stems.deliver(.next)
    expect(!c.hasSession)
    Sky.active = false
    c.check()
    DispatchQueue.advance(0)
    expect(c.handsFree && !c.externalVoice && Sky.presses.isEmpty)
    c.toggleExclusive()
}

scenario("a paused hands-free retries while Skydive loads, without polling") { c in
    c.lowerAudio = false
    c.suspend("Screen lock")
    Sky.running = nil
    c.resume("Unlocked")
    DispatchQueue.advance(5)
    expect(c.rearmPending && Sky.checks == 0) // Never opens Skydive.
    Sky.running = 1
    Sky.active = true
    Sky.activeReading = Reading(open: true, input: false, note: "Session menu unavailable")
    c.retryHandsFree("Skydive opened") // Checks now, then after 2, 4 and 8 more seconds.
    DispatchQueue.advance(5)
    expect(!c.stems.isArmed && Sky.checks == 2 && c.idleStatus == .unavailable)
    Sky.active = false
    DispatchQueue.advance(8)
    expect(c.handsFree && Sky.checks == 3 && Sky.presses.isEmpty)
    c.toggleExclusive()
    DispatchQueue.advance(60)
    expect(Sky.checks == 3 && !c.stems.isArmed)
}

scenario("a paused hands-free stops retrying after two minutes until Skydive is used") { c in
    c.lowerAudio = false
    c.suspend("Screen lock")
    Sky.active = true
    Sky.activeReading = Reading(note: "Skydive is still loading")
    c.resume("Unlocked")
    DispatchQueue.advance(1.1) // Checks now, then after 2, 4, 8, 16, 32 and 60 more seconds.
    expect(Sky.checks == 1 && c.idleStatus == .closed && c.rearmPending)
    expect(panel(c).title == "Skydive closed")
    DispatchQueue.advance(122)
    expect(Sky.checks == 7 && !c.stems.isArmed)
    DispatchQueue.advance(600)
    expect(Sky.checks == 7 && c.eventText.contains("Switch to Skydive or open DiveKey to retry"))
    Sky.active = false
    c.retryHandsFree("Skydive active")
    DispatchQueue.advance(0)
    expect(c.handsFree && Sky.checks == 8 && Sky.presses.isEmpty)
    c.toggleExclusive()
}

scenario("sleep during a hands-free start keeps hands-free for after wake") { c in
    c.lowerAudio = false
    // Before Start Voice: the start is simply canceled.
    c.stems.deliver(.next)
    expect(c.phase == .opening)
    c.suspend("Sleeping")
    expect(!c.hasSession && Sky.presses.isEmpty && c.keepHandsFree && c.rearmPending)
    c.resume("Awake")
    DispatchQueue.advance(1.1)
    expect(c.handsFree)
    // A shortcut start that launches Skydive while hands-free waits for AirPods.
    c.suspend("Screen lock")
    StemInput.select(nil)
    c.resume("Unlocked")
    Sky.running = nil
    Sky.coldLaunch = { Sky.running = 1 }
    defer { Sky.coldLaunch = nil }
    c.start("Shortcut")
    expect(c.phase == .opening && c.rearmPending)
    c.suspend("Sleeping")
    DispatchQueue.advance(2)
    expect(!c.hasSession && c.keepHandsFree && c.rearmPending && Sky.presses.isEmpty)
    StemInput.select(1)
    c.resume("Awake")
    DispatchQueue.advance(1.1)
    expect(c.handsFree)
    c.toggleExclusive()
}

scenario("an unverified start stopped by sleep keeps hands-free off") { c in
    c.lowerAudio = false
    Sky.activeReading = Reading(open: true, stop: true, input: false, indicator: "Connecting")
    c.stems.deliver(.next)
    DispatchQueue.advance(0.3)
    expect(c.phase == .starting && Sky.presses == [true])
    c.suspend("Sleeping")
    DispatchQueue.advance(2)
    expect(!c.hasSession && Sky.presses == [true, false] && !c.keepHandsFree && !c.rearmPending)
    c.resume("Awake")
    DispatchQueue.advance(3)
    expect(!c.stems.isArmed && StemInput.outputChanged == nil)
}

for reason in ["cancel", "Practice", "mute stop off", "basic controls", "Stop Voice"] {
    scenario("a paused hands-free canceled · " + reason) { c in
        c.lowerAudio = false
        c.suspend("Screen lock")
        StemInput.select(nil) // The AirPods went back in the case.
        c.resume("Unlocked")
        DispatchQueue.advance(3)
        expect(c.rearmPending && !c.stems.isArmed)
        StemInput.select(1)
        switch reason {
        case "cancel": c.toggleExclusive()
        case "Practice": c.setTest(true)
        case "mute stop off": c.bluetoothStop = false
        case "basic controls": c.arm(true)
        default: c.stop("Button", force: true)
        }
        expect(!c.keepHandsFree && !c.rearmPending && StemInput.outputChanged == nil)
        DispatchQueue.advance(3)
        expect(!c.handsFree && Sky.presses.isEmpty)
        expect(c.stems.isArmed == (reason == "basic controls"))
        c.resume("Unlocked")
        c.check()
        DispatchQueue.advance(3)
        expect(!c.handsFree)
        if c.stems.isArmed { c.arm(false) }
    }
}

scenario("a safety disarm keeps hands-free off across sleep") { c in
    c.stems.disarm()
    c.stems.onDisarm?("Media monitoring unavailable")
    expect(!c.keepHandsFree && !c.rearmPending)
    c.suspend("Sleeping")
    c.resume("Awake")
    DispatchQueue.advance(3)
    expect(!c.stems.isArmed && StemInput.outputChanged == nil && Sky.checks == 0)
}

scenario("sleep during an AirPods return keeps hands-free for after wake") { c in
    c.lowerAudio = false
    c.resumeOnReturn = true
    c.stems.loseOutput()
    expect(c.waitingForAirPods && c.keepHandsFree && !c.rearmPending)
    c.suspend("Sleeping")
    expect(!c.waitingForAirPods && c.rearmPending && StemInput.outputChanged == nil)
    StemInput.select(2, uid: "other-pair") // The device ID isn't kept across a relaunch either.
    c.resume("Awake")
    DispatchQueue.advance(1.1)
    expect(c.handsFree && c.stems.armedOutput == 2)
    expect(!c.eventText.contains("original-pair") && !c.eventText.contains("other-pair"))
    c.toggleExclusive()
}

scenario("Basic controls and Practice tests don't come back after sleep") { c in
    c.toggleExclusive()
    c.arm(true)
    c.suspend("Sleeping")
    c.resume("Awake")
    DispatchQueue.advance(3)
    expect(!c.stems.isArmed && !c.rearmPending)
    c.setTest(true)
    c.toggleExclusive()
    expect(c.exclusive && !c.handsFree)
    c.suspend("Sleeping")
    c.resume("Awake")
    DispatchQueue.advance(3)
    expect(!c.stems.isArmed && !c.rearmPending && Sky.checks == 0)
}

do {
    DispatchQueue.reset()
    Sky.running = nil
    Sky.active = false
    Sky.activeReading = Sky.listening
    Sky.presses = []
    Sky.checks = 0
    BluetoothMute.failImmediately = false
    StemInput.select(nil)
    var saved = [Bool]()
    let c = Controller(access: { true }, ducking: AudioDucking { _, _, _ in 0 }, microphone: TestMicrophone())
    c.handsFreeChoiceChanged = { saved.append($0) }
    c.setup()
    c.setTest(false)
    expect(c.bluetoothStop && !c.keepHandsFree) // The mute stop is on by default.
    expect(c.stemMode == .toggle) // So is the single squeeze.
    c.bluetoothStop = false
    c.restoreHandsFree()
    expect(c.bluetoothStop && c.keepHandsFree && c.rearmPending && saved == [true])
    c.resume("Launch")
    DispatchQueue.advance(5)
    expect(!c.stems.isArmed && Sky.checks == 0)
    StemInput.select(1)
    DispatchQueue.advance(2)
    expect(!c.stems.isArmed && Sky.checks == 0) // Skydive is still closed. Never launch it.
    Sky.running = 1
    c.retryHandsFree("Skydive opened")
    DispatchQueue.advance(0)
    expect(c.handsFree && !c.hasSession && Sky.presses.isEmpty && saved == [true])
    DispatchQueue.advance(1.1)
    c.stems.squeezePress()
    DispatchQueue.advance(0.3)
    expect(c.phase == .live && Sky.presses == [true])
    BluetoothMute.press?()
    DispatchQueue.advance(1)
    expect(!c.hasSession && c.handsFree && Sky.presses == [true, false])
    c.suspend("Quit") // Quit keeps the choice for the next launch.
    expect(!c.stems.isArmed && saved == [true])
    c.resume("Launch")
    DispatchQueue.advance(1.1)
    expect(c.handsFree)
    c.toggleExclusive()
    expect(!c.stems.isArmed && !c.keepHandsFree && saved == [true, false] && StemInput.outputChanged == nil)
    print("PASS hands-free · a relaunch rearms once AirPods and a quiet Skydive are ready")
}

do {
    // Accessibility can be missing after an update. Practice is forced on.
    DispatchQueue.reset()
    Sky.running = 1
    Sky.active = false
    Sky.presses = []
    Sky.checks = 0
    StemInput.select(1)
    var trusted = false
    let c = Controller(access: { trusted }, ducking: AudioDucking { _, _, _ in 0 }, microphone: TestMicrophone())
    c.setup()
    c.setTest(true)
    c.restoreHandsFree()
    c.resume("Launch")
    DispatchQueue.advance(3)
    expect(c.rearmPending && !c.stems.isArmed && Sky.checks == 0)
    trusted = true
    c.setTest(false)
    DispatchQueue.advance(0)
    expect(c.handsFree && Sky.presses.isEmpty)
    c.toggleExclusive()
    expect(StemInput.outputChanged == nil)
    print("PASS hands-free · a relaunch without Accessibility waits for live mode")
}

do {
    // A new connection is AirPods back after a minute or more. AirPods already
    // there at launch, a dropout or a quick switch to iPhone don't count.
    var arrival = AirPodsArrival()
    expect(!arrival.observe(airPods: true, at: 0))
    expect(!arrival.observe(airPods: true, at: 5))
    expect(!arrival.observe(airPods: false, at: 10))
    expect(!arrival.observe(airPods: true, at: 69))
    expect(!arrival.observe(airPods: false, at: 100))
    expect(!arrival.observe(airPods: false, at: 130)) // Still away since 100.
    expect(arrival.observe(airPods: true, at: 160))
    expect(!arrival.observe(airPods: true, at: 161))
    var fresh = AirPodsArrival()
    expect(!fresh.observe(airPods: false, at: 0))
    expect(fresh.observe(airPods: true, at: 1)) // Away since before launch.

    DispatchQueue.reset()
    StemInput.select(nil)
    var connected = 0, away = 0
    var watch: AirPodsConnections? = AirPodsConnections()
    watch?.connected = { connected += 1 }
    watch?.away = { away += 1 }
    expect(watch?.start() == true)
    StemInput.select(1)
    DispatchQueue.advance(0.9)
    expect(connected == 0) // The output must hold for a second.
    DispatchQueue.advance(0.2)
    expect(connected == 1 && away == 0)
    StemInput.select(nil)
    DispatchQueue.advance(3) // Missing routes get a few more looks first.
    expect(away == 1)
    StemInput.select(1)
    DispatchQueue.advance(1.1)
    expect(connected == 1) // A dropout.
    StemInput.select(nil)
    DispatchQueue.advance(60)
    StemInput.select(1)
    StemInput.select(nil) // A flicker never counts.
    StemInput.select(1)
    DispatchQueue.advance(1.1)
    expect(connected == 2 && away == 2)
    StemInput.select(1, uid: "other-pair") // A route change while AirPods stay.
    DispatchQueue.advance(5)
    expect(connected == 2)
    watch = nil
    expect(StemInput.outputChanged == nil)
    StemInput.select(1)
    print("PASS AirPods connect · only a new connection counts, once the route holds")
}

do {
    // Connecting AirPods asks only while the controls are off and nothing
    // brings them back. Turning them on from the prompt uses the rearm checks.
    DispatchQueue.reset()
    Sky.running = nil
    Sky.active = false
    Sky.presses = []
    Sky.checks = 0
    StemInput.select(1)
    var saved = [Bool]()
    let c = Controller(access: { true }, ducking: AudioDucking { _, _, _ in 0 }, microphone: TestMicrophone())
    c.handsFreeChoiceChanged = { saved.append($0) }
    c.setup()
    expect(!c.offersControls) // Dry run is on until launch turns it off.
    c.chooseHandsFree("AirPods connected")
    expect(!c.keepHandsFree)
    c.setTest(false)
    c.resume("Launch")
    expect(c.offersControls)
    c.askOnConnect = false
    expect(!c.offersControls)
    c.askOnConnect = true
    c.suspend("Screen lock")
    expect(!c.offersControls)
    c.chooseHandsFree("AirPods connected")
    expect(!c.keepHandsFree)
    c.resume("Unlocked")
    expect(c.offersControls && saved.isEmpty)

    // Skydive is closed: the choice waits, and DiveKey never opens it.
    c.bluetoothStop = false
    c.chooseHandsFree("AirPods connected")
    expect(c.keepHandsFree && c.rearmPending && c.bluetoothStop && !c.offersControls && saved == [true])
    DispatchQueue.advance(5)
    expect(!c.stems.isArmed && Sky.checks == 0 && Sky.presses.isEmpty)
    Sky.running = 1
    c.retryHandsFree("Skydive opened")
    DispatchQueue.advance(0)
    expect(c.handsFree && Sky.checks == 1 && Sky.presses.isEmpty && !c.offersControls)
    expect(StemInput.outputChanged == nil)

    // Waiting for the same AirPods to return never asks.
    c.resumeOnReturn = true
    c.stems.loseOutput()
    expect(c.waitingForAirPods && !c.offersControls)
    c.toggleExclusive()
    expect(!c.waitingForAirPods && !c.keepHandsFree && c.offersControls && saved == [true, false])
    StemInput.select(1)

    // With Skydive open and quiet, Turn on works within a second.
    c.chooseHandsFree("AirPods connected")
    expect(c.rearmPending && !c.stems.isArmed)
    DispatchQueue.advance(1.1)
    expect(c.handsFree && !c.hasSession && Sky.presses.isEmpty && Sky.checks == 2)
    c.toggleExclusive()
    expect(!c.stems.isArmed && c.offersControls && StemInput.outputChanged == nil)
    c.setTest(true)
    expect(!c.offersControls)
    print("PASS AirPods connect · asks only while the controls are off, and Turn on never opens Skydive")
}

do {
    DispatchQueue.reset()
    Sky.presses = []
    Sky.active = false
    var gains = [Float]()
    let c = Controller(access: { false }, ducking: AudioDucking { _, gain, _ in
        gains.append(gain)
        return 0
    }, microphone: TestMicrophone())
    c.setup()
    c.setStemMode(.separate)
    c.toggleExclusive()
    c.stems.airPodsInputSelected = true
    DispatchQueue.advance(1.1)
    c.stems.deliver(.next)
    c.stems.deliver(.pause)
    expect(gains.isEmpty && !c.hasSession)
    c.lowerAudio = true
    c.dimmingStrength = .strong // The tests use the deepest level.
    DispatchQueue.advance(1.1)
    c.stems.deliver(.next)
    expect(gains == [0.25])
    c.stems.deliver(.pause)
    DispatchQueue.advance(1.5)
    expect(gains.count == 25 && gains.last == 1)
    c.stems.deliver(.next)
    DispatchQueue.advance(17)
    expect(gains.count == 50 && gains[25] == 0.25 && gains.last == 1 && !c.hasSession)
    expect(c.exclusive && c.stems.isArmed)
    DispatchQueue.advance(600)
    expect(!c.stems.isArmed && Sky.presses.isEmpty && c.stems.levelReads.isEmpty)
    print("PASS Practice · opt-in dimming, Pause, session timeout and arm expiry")
}

for live in [false, true] {
    DispatchQueue.reset()
    Sky.running = 1
    Sky.active = false
    Sky.activeReading = Sky.listening
    Sky.presses = []
    Sky.rejectStart = false
    Sky.ignoreStop = false
    BluetoothMute.failImmediately = false
    let c = Controller(access: { true }, ducking: AudioDucking { _, _, _ in 0 }, microphone: TestMicrophone())
    c.setup()
    if live {
        c.setTest(false)
        c.bluetoothStop = true
    } else {
        // Accessibility is granted and Skydive is running. Practice alone must block this.
        c.start("Live check", briefTest: true)
        expect(!c.hasSession)
        DispatchQueue.advance(16)
        expect(c.testOnly && !c.hasSession && !Sky.active && Sky.presses.isEmpty)
    }

    expect(!c.stems.isArmed && !c.hasSession)
    c.setStemMode(.toggle)
    expect(c.stemMode == .toggle && c.canArmExclusive)
    c.toggleExclusive()
    let original = c.stems.controls
    expect(c.exclusive && c.handsFree == live && c.stems.isArmed)
    var presses = [Bool]()
    var sessions: [(command: StemCommand, stopByMute: Bool)] = [(.pause, false)]
    if live { sessions.append((.pause, true)) }
    sessions.append((.playPause, false))
    for (command, stopByMute) in sessions {
        // Wait just under a second after arming or observing confirmed silence.
        DispatchQueue.advance(0.98)
        c.stems.squeezePress(command)
        expect(!c.hasSession && Sky.presses == presses)
        DispatchQueue.advance(0.04)
        c.stems.deliver(.next)
        expect(!c.hasSession)
        c.stems.deliver(.play)
        expect(!c.hasSession && Sky.presses == presses)

        c.stems.squeezePress(command)
        DispatchQueue.advance(0.3)
        if live { presses.append(true) }
        expect(c.hasSession && Sky.active == live && Sky.presses == presses)
        expect((c.phase == .live) == live && (BluetoothMute.press != nil) == live)
        if stopByMute {
            BluetoothMute.press?()
        } else {
            c.stems.deliver(command)
        }
        // Observe the asynchronous live stop within 10 ms of confirmation.
        for _ in 0..<100 where c.hasSession { DispatchQueue.advance(0.01) }
        if live { presses.append(false) }
        expect(!c.hasSession && !Sky.active && Sky.presses == presses)
        expect(c.exclusive && c.stems.isArmed && c.stems.controls === original)
        expect(BluetoothMute.press == nil && AccessoryMute.shared.press == nil)
    }
    c.toggleExclusive()
    expect(!c.exclusive && !c.stems.isArmed)
    print("PASS \(live ? "live reclaim" : "Practice") · single squeezes keep the same arm and respect restart guards")
}

scenario("only a matched squeeze gives immediate feedback while connecting", mode: .toggle, dimCycles: 1) { c in
    var sounds = [String]()
    c.sound = { sounds.append($0); return 0.1 }
    c.stems.deliver(.pause) // Earbud removal while idle.
    DispatchQueue.advance(0.6)
    c.stems.deliver(.play)
    expect(sounds.isEmpty)
    Sky.activeReading.indicator = "Connecting"
    let time = DispatchQueue.time
    c.stems.squeezePress()
    expect(sounds == ["Accepted"] && DispatchQueue.time == time && Sky.presses.isEmpty)
    DispatchQueue.advance(3)
    expect(sounds == ["Accepted"] && c.phase == .starting && Sky.presses == [true])
    expect(BluetoothEventMonitor.starts == 0) // Non-AirPods input.
    Sky.activeReading = Sky.listening
    DispatchQueue.advance(0.5)
    expect(c.phase == .live && sounds == ["Accepted", "Tink"])
    BluetoothMute.press?()
    expectStopped(c)
    expect(sounds == ["Accepted", "Tink", "Pop"])
    c.toggleExclusive()
}

for path in ["dimmed", "undimmed", "unavailable", "Mac mic", "Bluetooth stop", "quiet", "unverified"] {
    let macMic = path == "Mac mic" ? TestMicrophone() : nil
    let dim = path != "undimmed"
    // The quiet path runs long enough to see the low gain renewed once more
    // when media audio returns to the AirPods.
    scenario("rising cue after Connecting · " + path, mode: .toggle,
             dimCycles: dim ? (path == "quiet" ? 2 : 1) : 0, microphone: macMic) { c in
        var sounds = [String]()
        c.sound = { sounds.append($0); return 0.365 }
        c.lowerAudio = dim
        c.dimmingStrength = .strong // The tests use the deepest level.
        c.stems.airPodsInputSelected = true
        Sky.activeReading.indicator = "Connecting"
        c.stems.squeezePress()
        expect(sounds == ["Accepted"] && Sky.presses.isEmpty)
        DispatchQueue.advance(0.2)
        expect(c.phase == .starting)
        expect(BluetoothEventMonitor.starts == (macMic == nil ? 1 : 0))
        let late = BluetoothEventMonitor.active?.receive
        if path == "unavailable" {
            let unavailable = BluetoothEventMonitor.active?.unavailable
            BluetoothEventMonitor.active?.cancel()
            unavailable?()
        }
        Sky.activeReading = Sky.listening
        DispatchQueue.advance(0.11) // First live sample at 0.30 s.
        expect(c.phase == .live && BluetoothMute.press != nil && sounds == ["Accepted"])
        switch path {
        case "Bluetooth stop": BluetoothMute.press?()
        case "quiet": Sky.active = false
        case "unverified": Sky.activeReading.indicator = ""
        default: break
        }
        // After a squeeze the switch to call audio is still to come, so the
        // cue waits longer for it. Without the log stream no signal can come.
        // A session that already ended has no cue left to wait for.
        let short = ["unavailable", "Bluetooth stop"].contains(path)
        let patience = short ? CallAudioCue.patience : CallAudioCue.squeezePatience
        DispatchQueue.advance(patience - 0.03)
        // The AirPods cue is still pending just before the wait runs out.
        expect(sounds.contains("Tink") == (macMic != nil))
        DispatchQueue.advance(0.04)
        expect(BluetoothEventMonitor.active == nil)
        late?(DispatchQueue.time)
        DispatchQueue.advance(0.2)
        if c.phase == .live && Sky.active { BluetoothMute.press?() }
        DispatchQueue.advance(1)
        let interrupted = ["Bluetooth stop", "quiet", "unverified"].contains(path)
        expect(sounds == (interrupted ? ["Accepted", "Pop"] : ["Accepted", "Tink", "Pop"]))
        expect(!c.hasSession && !Sky.active)
        c.toggleExclusive()
    }
}

scenario("call audio before readiness still waits for voice and the 220 ms dimming ramp",
         mode: .toggle, dimCycles: 1) { c in
    var sounds = [String]()
    c.sound = { sounds.append($0); return 0.365 }
    c.stems.airPodsInputSelected = true
    Sky.activeReading.indicator = "Connecting"
    c.stems.squeezePress()
    DispatchQueue.advance(0.2)
    BluetoothEventMonitor.active?.receive?(DispatchQueue.time)
    DispatchQueue.advance(0.2)
    expect(c.phase == .starting && sounds == ["Accepted"])
    Sky.activeReading = Sky.listening
    DispatchQueue.advance(0.26) // Ready at 0.45 s. Dimming started 210 ms ago.
    expect(c.phase == .live && sounds == ["Accepted"])
    DispatchQueue.advance(0.02)
    expect(sounds == ["Accepted", "Tink"])
    BluetoothMute.press?()
    expectStopped(c)
    c.toggleExclusive()
}

for changedOutput in [false, true] {
    scenario("call audio after readiness · changed output \(changedOutput)", mode: .toggle) { c in
        defer { StemInput.airPodsOutputID = 1 }
        var sounds = [String]()
        c.sound = { sounds.append($0); return 0.365 }
        c.lowerAudio = false
        c.stems.airPodsInputSelected = true
        func start() -> (Double) -> Void {
            Sky.activeReading.indicator = "Connecting"
            c.stems.squeezePress()
            DispatchQueue.advance(0.2)
            Sky.activeReading = Sky.listening
            DispatchQueue.advance(0.2)
            expect(c.phase == .live && BluetoothEventMonitor.active != nil)
            return BluetoothEventMonitor.active!.receive!
        }
        let old = start()
        BluetoothMute.press?()
        DispatchQueue.advance(2)
        expect(BluetoothEventMonitor.active == nil && sounds == ["Accepted", "Pop"])
        let current = start()
        old(DispatchQueue.time)
        DispatchQueue.advance(0.2)
        current(DispatchQueue.time)
        if changedOutput { StemInput.airPodsOutputID = 2 }
        DispatchQueue.advance(0.09)
        expect(sounds == ["Accepted", "Pop", "Accepted"])
        DispatchQueue.advance(0.02)
        let expected = ["Accepted", "Pop", "Accepted"] + (changedOutput ? [] : ["Tink"])
        expect(sounds == expected)
        current(DispatchQueue.time)
        DispatchQueue.advance(1.2)
        expect(sounds == expected && BluetoothEventMonitor.active == nil)
        BluetoothMute.press?()
        DispatchQueue.advance(1)
        expect(!c.hasSession && Sky.presses == [true, false, true, false])
        c.toggleExclusive()
    }
}

scenario("muted AirPods starts never watch for Bluetooth call audio") { c in
    c.cuesEnabled = { false }
    c.lowerAudio = false
    c.stems.airPodsInputSelected = true
    Sky.activeReading.indicator = "Connecting"
    c.stems.deliver(.next)
    DispatchQueue.advance(0.2)
    Sky.activeReading = Sky.listening
    DispatchQueue.advance(1.5)
    expect(c.phase == .live && BluetoothEventMonitor.starts == 0)
    BluetoothMute.press?()
    expectStopped(c)
    c.toggleExclusive()
}

scenario("cold keyboard launch waits for AirPods even without a Connecting label") { c in
    c.toggleExclusive()
    c.stems.airPodsInputSelected = true
    Sky.running = nil
    Sky.coldLaunch = { Sky.running = 1; Sky.active = true }
    defer { Sky.coldLaunch = nil }
    var sounds = [String]()
    c.sound = { sounds.append($0); return 0.365 }
    c.keys.onHold?(true)
    DispatchQueue.advance(1.04)
    expect(c.phase == .live && sounds.isEmpty && BluetoothEventMonitor.starts == 1)
    DispatchQueue.advance(0.02)
    expect(sounds == ["Tink"])
    c.keys.onHold?(false)
    DispatchQueue.advance(1)
    expect(sounds == ["Tink", "Pop"] && Sky.presses == [false])
}

// Simulate a route change at the exact moment Start Voice is sent. A baseline
// taken at the ready chime would already see the Bluetooth call level.
func stopAirPodsVoice(_ c: Controller) {
    c.stems.airPodsInputSelected = true
    Sky.beforeStart = {
        expect(c.stems.levelReads == [0.32])
        c.stems.level = 0.50
    }
    c.stems.squeezePress()
    DispatchQueue.advance(0.6)
    Sky.beforeStart = nil
    expect(c.phase == .live && c.stems.levelReads == [0.32])
    BluetoothMute.press?()
    for _ in 0..<100 where c.hasSession { DispatchQueue.advance(0.01) }
    expect(!c.hasSession && c.handsFree && !Sky.active && Sky.presses == [true, false])
}

for path in ["normal", "late", "still high", "unreadable"] {
    var calls = [(time: Double, gain: Float)]()
    scenario("AirPods mic · media return \(path)", mode: .toggle, dimCycles: 2,
             onGain: { calls.append((DispatchQueue.time, $0)) }) { c in
        stopAirPodsVoice(c)
        let off = DispatchQueue.time
        DispatchQueue.advance(1.3)
        // The measured media slider returned after 1.3 s. The Bluetooth
        // playback path was still switching for another half second.
        if path == "normal" {
            c.stems.level = 0.32
        } else if path == "late" {
            c.stems.level = 0.32
            DispatchQueue.advance(0.5)
            c.stems.level = 0.50
            DispatchQueue.advance(0.7)
            c.stems.level = 0.24
        } else if path == "unreadable" {
            c.stems.level = nil
        }
        DispatchQueue.advance(7)
        expect(c.stems.levelReads.count > 2)
        expect(calls.count == 26 && calls[0].gain == 0.25 && calls[1].gain == 0.25)
        let wait = calls[1].time - off
        switch path {
        case "normal": expect((2.25...2.7).contains(wait))
        case "late": expect((3.45...3.9).contains(wait))
        default: expect((3.95...4.3).contains(wait))
        }
        expect((0.25...0.5).contains(calls[2].time - calls[1].time))
        expect((1.8...2.2).contains(calls.last!.time - calls[2].time))
        expect(calls.last?.gain == 1)
        let reads = c.stems.levelReads.count
        DispatchQueue.advance(20)
        expect(c.stems.levelReads.count == reads)
        c.toggleExclusive()
    }
}

do {
    DispatchQueue.reset()
    Sky.active = false
    Sky.presses = []
    Sky.activeReading = Sky.listening
    var gains = [Float]()
    let c = Controller(access: { true }, ducking: AudioDucking { device, gain, _ in
        expect(device == 1)
        gains.append(gain)
        return 0
    }, microphone: TestMicrophone())
    c.setup()
    expect(c.dimmingStrength == .medium)
    c.lowerAudio = true
    c.dimmingStrength = .medium
    c.bluetoothStop = true
    c.setTest(false)
    c.setStemMode(.toggle)
    c.toggleExclusive()
    DispatchQueue.advance(1.1)
    stopAirPodsVoice(c)
    expect(gains == [0.5])
    // The picker becomes available while the AirPods still use call audio.
    c.dimmingStrength = .light
    c.stems.level = 0.32
    DispatchQueue.advance(6)
    expect(gains.count == AudioDucking.fadeSteps + 2 && gains[1] == 0.5 && gains.last == 1)
    expect(abs(gains[2] - powf(0.5, 1 - 1 / Float(AudioDucking.fadeSteps))) < 0.00001)
    c.stems.squeezePress()
    DispatchQueue.advance(0.6)
    expect(c.phase == .live && gains.last == sqrtf(0.5))
    BluetoothMute.press?()
    DispatchQueue.advance(6)
    expect(!c.hasSession && !Sky.active && gains.last == 1)
    c.toggleExclusive()
    print("PASS audio · AirPods refresh and fade keep the old strength until the next session")
}

for restart in [false, true] {
    var gains = [Float]()
    let action = restart ? "restart" : "route loss"
    scenario("AirPods mic · \(action) cancels pending output checks", mode: .toggle,
             dimCycles: restart ? 2 : 1, onGain: { gains.append($0) }) { c in
        stopAirPodsVoice(c)
        DispatchQueue.advance(1.8)
        expect(gains == [0.25])
        if restart {
            // Keep the old 50% call level visible through a slow reconnect.
            // No timer from the previous session may start releasing music.
            Sky.activeReading.indicator = "Connecting"
            c.stems.squeezePress()
            DispatchQueue.advance(5)
            expect(c.phase == .starting && gains == [0.25])
            Sky.activeReading = Sky.listening
            DispatchQueue.advance(0.6)
            expect(c.phase == .live)
        } else {
            c.stems.disarm()
            c.stems.onDisarm?("AirPods disconnected")
        }
        let reads = c.stems.levelReads.count
        DispatchQueue.advance(8)
        expect(c.stems.levelReads.count == reads)
        expect(gains == (restart ? [0.25, 0.25] : [0.25, 1]))
        if restart {
            // 50% still exceeds the original 32% media reference.
            BluetoothMute.press?()
            DispatchQueue.advance(3.5)
            expect(!c.hasSession && !Sky.active && gains == [0.25, 0.25])
            c.toggleExclusive()
            DispatchQueue.advance(6)
            expect(gains == [0.25, 0.25, 1])
        }
    }
}

for soundEnabled in [false, true] {
    DispatchQueue.reset()
    Sky.active = false
    Sky.presses = []
    Sky.activeReading = Sky.listening
    var levels = [Float]()
    let c = Controller(access: { true }, ducking: AudioDucking { device, gain, _ in
        expect(device == 1)
        levels.append(gain)
        return 0
    }, microphone: TestMicrophone())
    c.setup()
    c.lowerAudio = true
    c.dimmingStrength = .strong // The tests use the deepest level.
    c.useMacMicrophone = true
    c.stems.airPodsInputSelected = true
    c.bluetoothStop = true
    c.setTest(false)
    c.toggleExclusive()
    if soundEnabled { c.sound = { _ in 0.395 } }
    DispatchQueue.advance(1.1)
    c.stems.squeezePress()
    DispatchQueue.advance(0.6)
    expect(c.phase == .live && levels == [0.25])
    c.stems.deliver(.pause)
    for _ in 0..<100 where c.hasSession { DispatchQueue.advance(0.01) }
    expect(!c.hasSession && !Sky.active)
    DispatchQueue.advance(1.57)
    expect(levels == [0.25])
    DispatchQueue.advance(0.04)
    expect(levels.count == 2 && levels[1] > 0.25)
    DispatchQueue.advance(1.32)
    expect(levels.count == 24 && levels.last! < 1)
    DispatchQueue.advance(0.06)
    expect(levels.count == 25 && levels.last == 1 && c.stems.levelReads.isEmpty)
    for (a, b) in zip(levels, levels.dropFirst()) {
        expect((1.05...1.07).contains(b / a))
    }
    c.toggleExclusive()
    print("PASS audio · Mac microphone keeps the original fade, cues enabled \(soundEnabled)")
}

scenario("a quick restart cancels the previous scheduled audio release", dimCycles: 2) { c in
    startListening(c)
    c.stems.deliver(.pause)
    for _ in 0..<100 where c.hasSession { DispatchQueue.advance(0.01) }
    expect(!c.hasSession)
    DispatchQueue.advance(1.01)
    startListening(c)
    DispatchQueue.advance(1.5)
    expect(!c.eventText.contains("Audio restore requested"))
    c.lost("Output disconnected")
    DispatchQueue.advance(3)
    expect(!c.hasSession && !Sky.active)
}

scenario("stop detection is active before the delayed start cue", dimCycles: 1) { c in
    var sounds = [String]()
    c.sound = { sounds.append($0); return 0.395 }
    startListening(c)
    expect(sounds == ["Accepted"] && c.phase == .live)
    BluetoothMute.press?()
    expectStopped(c)
    expect(sounds == ["Accepted", "Pop"])
    c.toggleExclusive()
}

scenario("a squeeze start waits for call audio even when Skydive never shows Connecting", dimCycles: 1) { c in
    c.stems.airPodsInputSelected = true
    var sounds = [String]()
    c.sound = { sounds.append($0); return 0.395 }
    startListening(c)
    expect(sounds == ["Accepted"] && BluetoothEventMonitor.starts == 1)
    // Skydive listens, but the AirPods are still switching.
    DispatchQueue.advance(1.5)
    expect(c.phase == .live && sounds == ["Accepted"])
    BluetoothEventMonitor.active?.receive?(DispatchQueue.time)
    DispatchQueue.advance(0.09)
    expect(sounds == ["Accepted"])
    DispatchQueue.advance(0.02)
    expect(sounds == ["Accepted", "Tink"] && BluetoothEventMonitor.active == nil)
    BluetoothMute.press?()
    expectStopped(c)
    expect(sounds == ["Accepted", "Tink", "Pop"])
    c.toggleExclusive()
}

scenario("call audio that came up long before voice was confirmed needs no further wait",
         mode: .toggle, dimCycles: 1) { c in
    var sounds = [String]()
    c.sound = { sounds.append($0); return 0.365 }
    c.stems.airPodsInputSelected = true
    Sky.activeReading.indicator = "Connecting"
    c.stems.squeezePress()
    DispatchQueue.advance(0.2)
    BluetoothEventMonitor.active?.receive?(DispatchQueue.time)
    DispatchQueue.advance(2)
    expect(c.phase == .starting && sounds == ["Accepted"])
    Sky.activeReading = Sky.listening
    DispatchQueue.advance(0.6)
    expect(c.phase == .live && sounds == ["Accepted", "Tink"])
    BluetoothMute.press?()
    expectStopped(c)
    c.toggleExclusive()
}

scenario("dimming settles before the live start cue", dimCycles: 1) { c in
    var sounds = [String]()
    c.sound = { sounds.append($0); return 0.395 }
    startListening(c)
    expect(sounds == ["Accepted"] && BluetoothEventMonitor.starts == 0)
    DispatchQueue.advance(0.1)
    expect(sounds == ["Accepted", "Tink"])
    BluetoothMute.press?()
    expectStopped(c)
    expect(sounds == ["Accepted", "Tink", "Pop"])
    c.toggleExclusive()
}

do {
    DispatchQueue.reset()
    var events = [String]()
    var reject = false
    let c = Controller(access: { false }, ducking: AudioDucking { _, gain, _ in
        if reject { return -1 }
        events.append(gain == 0.25 ? "lower" : (gain == 1 ? "restore" : "fade"))
        return 0
    }, microphone: TestMicrophone())
    c.sound = { events.append($0); return 0.395 }
    c.setup()
    c.arm(true)
    c.stems.airPodsInputSelected = true
    c.lowerAudio = true
    c.dimmingStrength = .strong // The tests use the deepest level.
    c.start("Practice")
    DispatchQueue.advance(0.21)
    expect(events == ["lower"])
    DispatchQueue.advance(0.02)
    expect(events == ["lower", "Tink"])
    c.stop("Practice")
    DispatchQueue.advance(0.42)
    expect(events == ["lower", "Tink", "Pop"] && !c.hasSession)
    DispatchQueue.advance(0.04)
    expect(events.last == "fade")
    DispatchQueue.advance(1.5)
    expect(events.last == "restore")

    events = []
    c.start("Practice")
    DispatchQueue.advance(0.1)
    c.stop("Practice")
    c.start("Practice")
    DispatchQueue.advance(0.6)
    expect(events == ["lower", "Pop", "lower", "Tink"])
    c.stop("Practice")
    c.lost("Output disconnected")
    expect(events.last == "restore")
    let before = events
    DispatchQueue.advance(1)
    expect(events == before)

    events = []
    c.arm(true)
    reject = true
    c.start("Practice")
    expect(events == ["Tink"])
    c.stop("Practice")
    DispatchQueue.advance(1)
    expect(events == ["Tink", "Pop"])
    print("PASS cues · ramp, falling cue, restart, route loss and unavailable dimming")
}


for failure in [false, true] {
    DispatchQueue.reset()
    var levels = [Float]()
    let c = Controller(access: { false }, ducking: AudioDucking { device, gain, _ in
        expect(device == 1)
        levels.append(gain)
        return failure && levels.count == 3 ? -1 : 0
    }, microphone: TestMicrophone())
    c.setup()
    c.arm(true)
    c.lowerAudio = true
    c.dimmingStrength = .strong // The tests use the deepest level.
    c.start("Practice")
    c.stop("Practice")
    DispatchQueue.advance(0.1)
    if failure {
        expect(levels.count == 4 && levels.last == 1)
        expect(c.eventText.contains("Music fade unavailable"))
    } else {
        expect(levels.count == 3 && levels.last! < 1)
        c.start("Practice")
        expect(levels.last == 0.25 && !levels.contains(1))
        DispatchQueue.advance(2)
        expect(levels.count == 4 && c.hasSession)
        c.stop("Practice")
        DispatchQueue.advance(0.2)
        c.lost("Output disconnected")
        expect(levels.last == 1)
    }
    let final = levels
    DispatchQueue.advance(4)
    expect(levels == final)
    print("PASS audio · no delayed updates after fade interruption, injected failure \(failure)")
}

// MARK: Dictation in the app in front

let claudeFront = ActiveApp.Front(pid: 42, bundle: "com.anthropic.claudefordesktop")
let chatGPTFront = ActiveApp.Front(pid: 43, bundle: "com.openai.codex")

ActiveApp.reset()
scenario("a squeeze in Claude toggles its dictation and leaves Skydive alone", mode: .toggle) { c in
    var sounds = [String]()
    c.sound = { sounds.append($0); return 0.1 }
    c.squeezeTarget = .activeApp
    c.lowerAudio = false // Dimming has its own scenario.
    ActiveApp.front = claudeFront
    let original = c.stems.controls
    c.stems.deliver(.pause) // Ear removal without a Bluetooth squeeze.
    DispatchQueue.advance(0.6)
    expect(!c.dictating && ActiveApp.presses.isEmpty)
    c.stems.squeezePress()
    DispatchQueue.advance(0.1)
    expect(c.dictating && !c.hasSession && Sky.presses.isEmpty)
    expect(ActiveApp.presses == ["⌘D 42"] && sounds == ["Accepted"])
    expect(panel(c).kind == .working && original?.consumes(.next) == true)
    ActiveApp.mic = true
    DispatchQueue.advance(0.5)
    expect(sounds == ["Accepted", "Tink"] && panel(c).kind == .listening && panel(c).title == "Dictating in Claude")
    expect(BluetoothMute.press != nil && AccessoryMute.shared.press != nil && !c.nod.active)
    // Switching apps doesn't move the stop: it goes to the app that dictates.
    ActiveApp.front = chatGPTFront
    DispatchQueue.advance(3)
    expect(c.dictating && ActiveApp.presses.count == 1)
    c.stems.squeezePress()
    DispatchQueue.advance(0.1)
    expect(!c.dictating && ActiveApp.presses == ["⌘D 42", "⌘D 42"] && sounds.last == "Pop")
    expect(BluetoothMute.press == nil && AccessoryMute.shared.press == nil)
    ActiveApp.mic = false
    c.stems.squeezePress() // Within a second of the stop.
    DispatchQueue.advance(2)
    expect(ActiveApp.presses.count == 2 && Sky.presses.isEmpty && !c.hasSession)
    expect(c.handsFree && c.stems.controls === original)
    c.toggleExclusive()
}

ActiveApp.reset()
scenario("dictation stopped in the app, by a mute press or by Stop Voice keeps the controls on") { c in
    var sounds = [String]()
    c.sound = { sounds.append($0); return 0.1 }
    c.squeezeTarget = .activeApp
    c.lowerAudio = false // Dimming has its own scenario.
    ActiveApp.front = chatGPTFront
    let original = c.stems.controls
    func dictate() {
        let before = ActiveApp.presses.count
        c.stems.deliver(.next)
        DispatchQueue.advance(0.1)
        expect(c.dictating && ActiveApp.presses.count == before + 1 && ActiveApp.presses.last == "⇧⌘D 43")
        expect(original?.consumes(.pause) == true)
        ActiveApp.mic = true
        DispatchQueue.advance(0.3)
        expect(sounds.last == "Tink")
    }
    dictate()
    // Its own button or time limit: two quiet readings end it without a press.
    ActiveApp.mic = false
    DispatchQueue.advance(1.5)
    expect(c.dictating)
    DispatchQueue.advance(1)
    expect(!c.dictating && ActiveApp.presses.count == 1 && sounds.last == "Pop")
    expect(original?.consumes(.pause) == false)
    DispatchQueue.advance(1)
    dictate()
    BluetoothMute.press?()
    DispatchQueue.advance(0.1)
    expect(!c.dictating && ActiveApp.presses.count == 3 && sounds.last == "Pop")
    ActiveApp.mic = false
    DispatchQueue.advance(1)
    dictate()
    c.stop("Button", force: true)
    DispatchQueue.advance(0.1)
    expect(!c.dictating && ActiveApp.presses.count == 5 && c.handsFree && c.stems.controls === original)
    expect(Sky.presses.isEmpty && !c.hasSession)
    c.toggleExclusive()
}

for (target, front) in [(SqueezeTarget.activeApp, ActiveApp.Front(pid: 7, bundle: "com.apple.Terminal")),
                        (SqueezeTarget.skydive, claudeFront)] {
    ActiveApp.reset()
    scenario("\(target.title) with \(front.bundle ?? "") in front starts Skydive", dimCycles: 1) { c in
        c.squeezeTarget = target
        ActiveApp.front = front
        startListening(c)
        expect(!c.dictating)
        c.stems.deliver(.pause)
        expectStopped(c)
        expect(ActiveApp.presses.isEmpty)
        c.toggleExclusive()
    }
}

ActiveApp.reset()
scenario("a dry run never presses an app's shortcut", mode: .toggle, dimCycles: 1) { c in
    c.squeezeTarget = .activeApp
    ActiveApp.front = claudeFront
    c.toggleExclusive()
    c.setTest(true)
    c.toggleExclusive()
    DispatchQueue.advance(1.1)
    c.stems.squeezePress()
    DispatchQueue.advance(1)
    expect(c.hasSession && !c.dictating)
    c.stems.squeezePress()
    DispatchQueue.advance(3)
    expect(!c.hasSession && ActiveApp.presses.isEmpty && Sky.presses.isEmpty)
    c.toggleExclusive()
}

ActiveApp.reset()
scenario("unconfirmed and late dictation starts") { c in
    var sounds = [String]()
    c.sound = { sounds.append($0); return 0.1 }
    c.squeezeTarget = .activeApp
    c.lowerAudio = false // Dimming has its own scenario.
    ActiveApp.front = claudeFront
    // The app never opens the microphone: no second press, and a warning.
    c.stems.deliver(.next)
    DispatchQueue.advance(4.5)
    expect(c.dictating && ActiveApp.presses.count == 1)
    DispatchQueue.advance(1)
    expect(!c.dictating && ActiveApp.presses.count == 1 && sounds.last == "Basso" && c.state == "Check Claude")
    // A quick stop before the microphone opens presses nothing, then stops a late start once.
    DispatchQueue.advance(1)
    c.stems.deliver(.next)
    DispatchQueue.advance(0.5)
    c.stems.deliver(.pause)
    DispatchQueue.advance(0.5)
    expect(!c.dictating && ActiveApp.presses.count == 2)
    ActiveApp.mic = true
    DispatchQueue.advance(0.5)
    expect(ActiveApp.presses.count == 3)
    ActiveApp.mic = false
    DispatchQueue.advance(5)
    expect(ActiveApp.presses.count == 3 && !c.dictating)
    c.toggleExclusive()
}

ActiveApp.reset()
scenario("a squeeze while the app already dictates stops it") { c in
    var sounds = [String]()
    c.sound = { sounds.append($0); return 0.1 }
    c.squeezeTarget = .activeApp
    c.lowerAudio = false // Dimming has its own scenario.
    ActiveApp.front = claudeFront
    ActiveApp.mic = true
    c.stems.deliver(.next)
    DispatchQueue.advance(0.5)
    expect(!c.dictating && ActiveApp.presses == ["⌘D 42"] && !sounds.contains("Tink") && sounds.last == "Pop")
    c.toggleExclusive()
}

for quits in [false, true] {
    ActiveApp.reset()
    scenario(quits ? "the app quitting ends dictation" : "losing the controls stops dictation") { c in
        c.squeezeTarget = .activeApp
        c.lowerAudio = false // Dimming has its own scenario.
        ActiveApp.front = claudeFront
        c.stems.deliver(.next)
        DispatchQueue.advance(0.1)
        ActiveApp.mic = true
        DispatchQueue.advance(0.5)
        expect(panel(c).kind == .listening)
        if quits {
            ActiveApp.running = false
            DispatchQueue.advance(1.1)
            expect(!c.dictating && ActiveApp.presses.count == 1 && c.handsFree)
            c.toggleExclusive()
        } else {
            c.toggleExclusive()
            DispatchQueue.advance(0.1)
            expect(!c.dictating && ActiveApp.presses.count == 2)
        }
    }
}

ActiveApp.reset()
scenario("dictation lowers other audio and fades it back", dimCycles: 3) { c in
    var sounds = [String]()
    c.sound = { sounds.append($0); return 0.1 }
    c.squeezeTarget = .activeApp
    ActiveApp.front = claudeFront
    // Another input: dim when the microphone comes on, chime after the ramp.
    c.stems.deliver(.next)
    DispatchQueue.advance(0.1)
    expect(c.dictating && c.stems.levelReads.isEmpty)
    ActiveApp.mic = true
    DispatchQueue.advance(0.2)
    expect(sounds == ["Accepted"])
    DispatchQueue.advance(0.4)
    expect(sounds == ["Accepted", "Tink"] && panel(c).kind == .listening)
    c.stems.deliver(.pause)
    DispatchQueue.advance(0.1)
    ActiveApp.mic = false
    expect(!c.dictating && sounds.last == "Pop")
    DispatchQueue.advance(1.4)
    let low = c.stems.levelReads.count
    DispatchQueue.advance(2)
    // The AirPods as the microphone: the fade waits for media audio to settle.
    c.stems.airPodsInputSelected = true
    c.stems.deliver(.next)
    DispatchQueue.advance(0.1)
    expect(c.stems.levelReads.count == low + 1)
    ActiveApp.mic = true
    DispatchQueue.advance(0.5)
    BluetoothEventMonitor.active?.receive?(DispatchQueue.time)
    DispatchQueue.advance(0.3)
    expect(sounds.last == "Tink")
    BluetoothMute.press?()
    DispatchQueue.advance(0.1)
    ActiveApp.mic = false
    expect(!c.dictating && sounds.last == "Pop")
    DispatchQueue.advance(2)
    expect(c.stems.levelReads.count > low + 2)
    DispatchQueue.advance(6)
    c.toggleExclusive()
}

ActiveApp.reset()
scenario("an earbud coming out stops dictation without sending", mode: .toggle) { c in
    c.squeezeTarget = .activeApp
    c.lowerAudio = false // Dimming has its own scenario.
    c.sendDictation = true
    ActiveApp.front = chatGPTFront
    func dictate() {
        c.stems.squeezePress()
        DispatchQueue.advance(0.1)
        ActiveApp.mic = true
        DispatchQueue.advance(1.5)
        expect(c.dictating)
    }
    // A Pause with no Bluetooth squeeze: the shortcut stops it, and no Return.
    dictate()
    c.stems.deliver(.pause)
    DispatchQueue.advance(0.3)
    expect(c.dictating && ActiveApp.presses == ["⇧⌘D 43"])
    DispatchQueue.advance(0.3)
    expect(!c.dictating && ActiveApp.presses == ["⇧⌘D 43", "⇧⌘D 43"] && c.sending == nil)
    expect(c.info.contains("Stopped without sending"))
    ActiveApp.mic = false
    DispatchQueue.advance(6)
    expect(ActiveApp.presses.count == 2)
    // A squeeze sends.
    dictate()
    c.stems.squeezePress()
    DispatchQueue.advance(0.1)
    expect(!c.dictating && ActiveApp.presses.last == "↩ 43" && ActiveApp.presses.count == 4)
    ActiveApp.mic = false
    DispatchQueue.advance(2)
    c.toggleExclusive()
}

ActiveApp.reset()
scenario("with the double squeeze gesture, a Pause while the AirPods record doesn't send") { c in
    c.squeezeTarget = .activeApp
    c.lowerAudio = false // Dimming has its own scenario.
    c.sendDictation = true
    c.stems.airPodsInputSelected = true
    ActiveApp.front = chatGPTFront
    func dictate() {
        c.stems.deliver(.next)
        DispatchQueue.advance(0.1)
        ActiveApp.mic = true
        DispatchQueue.advance(1.5)
        expect(c.dictating)
    }
    dictate()
    c.stems.deliver(.pause)
    DispatchQueue.advance(0.1)
    expect(!c.dictating && ActiveApp.presses == ["⇧⌘D 43", "⇧⌘D 43"] && c.info.contains("Stopped without sending"))
    ActiveApp.mic = false
    DispatchQueue.advance(6)
    expect(ActiveApp.presses.count == 2)
    // The squeeze itself arrives as a mute press, and that sends.
    dictate()
    BluetoothMute.press?()
    DispatchQueue.advance(0.1)
    expect(!c.dictating && ActiveApp.presses.last == "↩ 43")
    ActiveApp.mic = false
    DispatchQueue.advance(2)
    c.toggleExclusive()
}

ActiveApp.reset()
scenario("with the AirPods as the microphone, the dictation chime waits for call audio") { c in
    var sounds = [String]()
    c.sound = { sounds.append($0); return 0.1 }
    c.squeezeTarget = .activeApp
    c.lowerAudio = false // Dimming has its own scenario.
    c.stems.airPodsInputSelected = true
    ActiveApp.front = chatGPTFront
    // The Bluetooth signal arrives after the app's microphone flag.
    c.stems.deliver(.next)
    DispatchQueue.advance(0.1)
    expect(BluetoothEventMonitor.starts == 1 && BluetoothEventMonitor.active != nil)
    ActiveApp.mic = true
    DispatchQueue.advance(0.5)
    expect(c.dictating && panel(c).kind == .listening && sounds == ["Accepted"])
    BluetoothEventMonitor.active?.receive?(DispatchQueue.time)
    DispatchQueue.advance(0.05)
    expect(sounds == ["Accepted"])
    DispatchQueue.advance(0.1)
    expect(sounds == ["Accepted", "Tink"] && BluetoothEventMonitor.active == nil)
    c.stems.deliver(.pause)
    DispatchQueue.advance(0.1)
    ActiveApp.mic = false
    DispatchQueue.advance(1.5)
    // No signal: the chime plays after the timeout.
    c.stems.deliver(.next)
    DispatchQueue.advance(0.1)
    ActiveApp.mic = true
    DispatchQueue.advance(2.4)
    expect(sounds == ["Accepted", "Tink", "Pop", "Accepted"])
    DispatchQueue.advance(0.6)
    expect(sounds.last == "Tink" && BluetoothEventMonitor.starts == 2)
    // A stop before the chime is due cancels it.
    c.stems.deliver(.pause)
    DispatchQueue.advance(0.1)
    ActiveApp.mic = false
    DispatchQueue.advance(1.5)
    c.stems.deliver(.next)
    DispatchQueue.advance(0.1)
    ActiveApp.mic = true
    DispatchQueue.advance(0.5)
    c.stems.deliver(.pause)
    DispatchQueue.advance(0.1)
    ActiveApp.mic = false
    expect(BluetoothEventMonitor.active == nil)
    DispatchQueue.advance(3)
    expect(Array(sounds.suffix(2)) == ["Accepted", "Pop"] && BluetoothEventMonitor.starts == 3)
    c.toggleExclusive()
}

let dictationMic = TestMicrophone()
ActiveApp.reset()
scenario("dictation borrows the Mac's microphone only with Use the Mac's microphone on",
         mode: .toggle, microphone: dictationMic) { c in
    c.squeezeTarget = .activeApp
    c.lowerAudio = false // Dimming has its own scenario.
    ActiveApp.front = claudeFront
    // Off, the default: dictation records from the AirPods.
    c.useMacMicrophone = false
    c.stems.squeezePress()
    DispatchQueue.advance(0.1)
    expect(c.dictating && ActiveApp.presses == ["⌘D 42"])
    ActiveApp.mic = true
    DispatchQueue.advance(0.5)
    BluetoothMute.press?() // A squeeze in call audio.
    DispatchQueue.advance(0.1)
    ActiveApp.mic = false
    DispatchQueue.advance(1.5)
    expect(!c.dictating && ActiveApp.presses.count == 2 && dictationMic.writes.isEmpty)
    // On: the input switches before the press.
    c.useMacMicrophone = true
    ActiveApp.onPress = { expect(dictationMic.defaultInputUID == "mac") }
    c.stems.squeezePress()
    DispatchQueue.advance(0.1)
    expect(c.dictating && ActiveApp.presses.count == 3 && dictationMic.writes == ["mac"])
    ActiveApp.mic = true
    DispatchQueue.advance(0.5)
    expect(panel(c).title == "Dictating in Claude")
    // The input comes back only after the app closes the Mac's microphone.
    c.stems.squeezePress()
    DispatchQueue.advance(0.5)
    expect(!c.dictating && ActiveApp.presses.count == 4 && dictationMic.defaultInputUID == "mac")
    ActiveApp.mic = false
    DispatchQueue.advance(0.5)
    expect(dictationMic.defaultInputUID == "airpods" && dictationMic.writes == ["mac", "airpods"])
    // A start the microphone never confirms gives it back when it's called off.
    DispatchQueue.advance(1)
    c.stems.squeezePress()
    DispatchQueue.advance(4.5)
    expect(c.dictating && dictationMic.defaultInputUID == "mac")
    DispatchQueue.advance(1)
    expect(!c.dictating && c.state == "Check Claude" && dictationMic.defaultInputUID == "airpods")
    expect(dictationMic.writes == ["mac", "airpods", "mac", "airpods"] && ActiveApp.presses.count == 5)
    c.toggleExclusive()
}

let handoffMic = TestMicrophone()
ActiveApp.reset()
scenario("starting Skydive stops dictation and gives its input back first",
         mode: .toggle, dimCycles: 2, microphone: handoffMic) { c in
    c.squeezeTarget = .activeApp
    ActiveApp.front = chatGPTFront
    c.stems.squeezePress()
    DispatchQueue.advance(0.1)
    ActiveApp.mic = true
    DispatchQueue.advance(0.5)
    expect(c.dictating && handoffMic.writes == ["mac"])
    c.start("Keyboard")
    DispatchQueue.advance(0.5)
    expect(!c.dictating && ActiveApp.presses == ["⇧⌘D 43", "⇧⌘D 43"])
    // Skydive borrows the Mac's microphone itself, from the restored input.
    expect(c.phase == .live && Sky.presses == [true] && handoffMic.writes == ["mac", "airpods", "mac"])
    ActiveApp.mic = false
    c.stop("Button")
    DispatchQueue.advance(3)
    expect(!c.hasSession && handoffMic.writes == ["mac", "airpods", "mac", "airpods"])
    c.toggleExclusive()
}

ActiveApp.reset()
scenario("a shortcut changed in the app is the one pressed") { c in
    c.squeezeTarget = .activeApp
    c.lowerAudio = false // Dimming has its own scenario.
    ActiveApp.front = claudeFront
    ActiveApp.saved = .chord(KeyChord(accelerator: "Ctrl+Alt+Space")!)
    c.stems.deliver(.next)
    DispatchQueue.advance(0.1)
    ActiveApp.mic = true
    DispatchQueue.advance(0.5)
    expect(c.dictating && panel(c).title == "Dictating in Claude")
    // The stop presses the same keys, even if the setting changes meanwhile.
    ActiveApp.saved = nil
    c.stems.deliver(.pause)
    DispatchQueue.advance(0.1)
    expect(!c.dictating && ActiveApp.presses == ["⌃⌥Space 42", "⌃⌥Space 42"])
    c.toggleExclusive()
}

for (saved, detail) in [(SavedShortcut.off, "is off"), (.unsupported("Cmd+K Cmd+D"), "Cmd+K Cmd+D")] {
    ActiveApp.reset()
    scenario("a dictation shortcut DiveKey can't press warns without pressing · \(detail)") { c in
        var sounds = [String]()
        c.sound = { sounds.append($0); return 0.1 }
        var shown = 0
        c.show = { shown += 1 }
        c.squeezeTarget = .activeApp
        c.lowerAudio = false // Dimming has its own scenario.
        ActiveApp.front = chatGPTFront
        ActiveApp.saved = saved
        let original = c.stems.controls
        c.stems.deliver(.next)
        DispatchQueue.advance(1)
        expect(!c.dictating && !c.hasSession && ActiveApp.presses.isEmpty && Sky.presses.isEmpty)
        expect(sounds == ["Basso"] && shown == 1 && c.state == "Check ChatGPT" && c.info.contains(detail))
        expect(c.handsFree && c.stems.controls === original && original?.consumes(.pause) == false)
        c.toggleExclusive()
    }
}

/// Start Claude dictation with a squeeze and let the microphone confirm it.
func dictateInClaude(_ c: Controller) {
    let before = ActiveApp.presses.count
    c.stems.squeezePress()
    DispatchQueue.advance(0.1)
    expect(c.dictating && ActiveApp.presses.count == before + 1)
    ActiveApp.mic = true
    DispatchQueue.advance(1.5)
    expect(panel(c).title == "Dictating in Claude")
}

ActiveApp.reset()
scenario("in Claude, a squeeze stop presses Return half a second after its microphone is off", mode: .toggle) { c in
    var sounds = [String]()
    c.sound = { sounds.append($0); return 0.1 }
    c.squeezeTarget = .activeApp
    c.lowerAudio = false // Dimming has its own scenario.
    c.sendDictation = true
    ActiveApp.front = claudeFront
    dictateInClaude(c)
    c.stems.squeezePress()
    DispatchQueue.advance(0.1)
    expect(!c.dictating && c.sending != nil && ActiveApp.presses == ["⌘D 42", "⌘D 42"])
    expect(c.info.contains("Sends once Claude has the text") && sounds.last == "Pop")
    // The app takes a moment to close the microphone.
    DispatchQueue.advance(1)
    expect(ActiveApp.presses.count == 2)
    ActiveApp.mic = false
    DispatchQueue.advance(0.3)
    expect(ActiveApp.presses.count == 2 && c.sending != nil)
    DispatchQueue.advance(0.7)
    expect(ActiveApp.presses == ["⌘D 42", "⌘D 42", "↩ 42"] && c.sending == nil && c.info.contains("Pressed Return in Claude"))
    expect(c.state == "Dictation off" && sounds.last == "Pop" && c.handsFree)
    DispatchQueue.advance(5)
    expect(ActiveApp.presses.count == 3)
    c.toggleExclusive()
}

ActiveApp.reset()
scenario("only a squeeze stop sends, and a microphone that stays on doesn't", mode: .toggle) { c in
    var sounds = [String]()
    c.sound = { sounds.append($0); return 0.1 }
    c.squeezeTarget = .activeApp
    c.lowerAudio = false // Dimming has its own scenario.
    ActiveApp.front = claudeFront
    func stopBySqueeze() {
        c.stems.squeezePress()
        DispatchQueue.advance(0.1)
        expect(!c.dictating)
    }
    // Off, the default.
    dictateInClaude(c)
    stopBySqueeze()
    ActiveApp.mic = false
    DispatchQueue.advance(6)
    expect(c.sending == nil && !ActiveApp.presses.contains("↩ 42"))
    c.sendDictation = true
    // Stop Voice and the app's own stop never send.
    dictateInClaude(c)
    c.stop("Button", force: true)
    DispatchQueue.advance(0.1)
    ActiveApp.mic = false
    DispatchQueue.advance(6)
    expect(c.sending == nil && !ActiveApp.presses.contains("↩ 42"))
    dictateInClaude(c)
    ActiveApp.mic = false
    DispatchQueue.advance(2.5)
    expect(!c.dictating && c.sending == nil)
    DispatchQueue.advance(6)
    expect(!ActiveApp.presses.contains("↩ 42"))
    // The app ignores the stop and keeps its microphone on.
    dictateInClaude(c)
    stopBySqueeze()
    expect(c.sending != nil && ActiveApp.presses.last == "⌘D 42")
    DispatchQueue.advance(DictationSend.micLimit - 0.5)
    expect(c.sending != nil)
    DispatchQueue.advance(1)
    expect(c.sending == nil && c.info.contains("microphone stayed on") && !ActiveApp.presses.contains("↩ 42"))
    // A stop DiveKey couldn't press doesn't send either.
    ActiveApp.mic = false
    DispatchQueue.advance(2)
    dictateInClaude(c)
    ActiveApp.pressWorks = false
    stopBySqueeze()
    expect(c.sending == nil && c.state == "Check Claude")
    ActiveApp.pressWorks = true
    ActiveApp.mic = false
    DispatchQueue.advance(6)
    expect(!ActiveApp.presses.contains("↩ 42") && sounds.last == "Basso")
    c.toggleExclusive()
}

ActiveApp.reset()
scenario("another squeeze before Return dictates more instead of sending") { c in
    c.squeezeTarget = .activeApp
    c.lowerAudio = false // Dimming has its own scenario.
    c.sendDictation = true
    ActiveApp.front = chatGPTFront
    func dictate() {
        c.stems.deliver(.next)
        DispatchQueue.advance(0.1)
        ActiveApp.mic = true
        DispatchQueue.advance(1.5)
        expect(c.dictating)
    }
    // ChatGPT stopped by itself just before the squeeze, so Return waits.
    dictate()
    ActiveApp.mic = false
    DispatchQueue.advance(0.5)
    c.stems.deliver(.pause)
    DispatchQueue.advance(0.1)
    expect(!c.dictating && c.sending != nil)
    DispatchQueue.advance(1.1)
    dictate()
    expect(c.sending == nil)
    DispatchQueue.advance(3)
    expect(c.dictating && !ActiveApp.presses.contains("↩ 43"))
    // Turning the setting off cancels a waiting send too.
    ActiveApp.mic = false
    DispatchQueue.advance(0.5)
    c.stems.deliver(.pause)
    DispatchQueue.advance(0.1)
    expect(c.sending != nil)
    c.sendDictation = false
    expect(c.sending == nil)
    DispatchQueue.advance(6)
    expect(!ActiveApp.presses.contains("↩ 43"))
    c.toggleExclusive()
}

ActiveApp.reset()
scenario("in ChatGPT, Return stops dictation and ChatGPT sends once it has the text") { c in
    var sounds = [String]()
    c.sound = { sounds.append($0); return 0.1 }
    c.squeezeTarget = .activeApp
    c.lowerAudio = false // Dimming has its own scenario.
    c.sendDictation = true
    ActiveApp.front = chatGPTFront
    func dictate() {
        c.stems.deliver(.next)
        DispatchQueue.advance(0.1)
        ActiveApp.mic = true
        DispatchQueue.advance(1.5)
        expect(c.dictating)
    }
    dictate()
    c.stems.deliver(.pause)
    DispatchQueue.advance(0.1)
    expect(!c.dictating && c.sending == nil && ActiveApp.presses == ["⇧⌘D 43", "↩ 43"])
    expect(c.info.contains("ChatGPT sends once it has the text") && sounds.last == "Pop")
    ActiveApp.mic = false
    DispatchQueue.advance(6)
    expect(ActiveApp.presses.count == 2 && c.info.contains("sends once it has the text"))
    // Return that doesn't stop it: DiveKey stops with the shortcut instead.
    dictate()
    c.stems.deliver(.pause)
    DispatchQueue.advance(DictationSend.returnStopLimit - 0.2)
    expect(ActiveApp.presses == ["⇧⌘D 43", "↩ 43", "⇧⌘D 43", "↩ 43"])
    DispatchQueue.advance(0.5)
    expect(ActiveApp.presses.count == 5 && ActiveApp.presses.last == "⇧⌘D 43" && c.info.contains("didn’t send on Return"))
    ActiveApp.mic = false
    DispatchQueue.advance(6)
    expect(ActiveApp.presses.count == 5)
    // Stopped in the app just before the squeeze: Return after the wait.
    dictate()
    ActiveApp.mic = false
    DispatchQueue.advance(0.5)
    expect(c.dictating)
    c.stems.deliver(.pause)
    DispatchQueue.advance(0.1)
    expect(!c.dictating && ActiveApp.presses.count == 6 && c.sending != nil)
    DispatchQueue.advance(2.5)
    expect(ActiveApp.presses.count == 7 && ActiveApp.presses.last == "↩ 43")
    // Off: the shortcut stops it as before.
    c.sendDictation = false
    dictate()
    c.stems.deliver(.pause)
    DispatchQueue.advance(3)
    expect(Array(ActiveApp.presses.suffix(2)) == ["⇧⌘D 43", "⇧⌘D 43"])
    c.toggleExclusive()
}

ActiveApp.reset()
scenario("a failed press warns and ends dictation") { c in
    c.squeezeTarget = .activeApp
    c.lowerAudio = false // Dimming has its own scenario.
    ActiveApp.front = claudeFront
    ActiveApp.pressWorks = false
    c.stems.deliver(.next)
    DispatchQueue.advance(0.5)
    expect(!c.dictating && ActiveApp.presses.isEmpty && c.state == "Check Claude")
    c.toggleExclusive()
}
ActiveApp.reset()

// MARK: The button on a DJI Mic

func djiMic() -> TestMicrophone {
    let mic = TestMicrophone()
    mic.receiverInputUID = "dji"
    return mic
}

for controlsOn in [true, false] {
    let mic = djiMic()
    scenario("the DJI Mic button starts and stops Skydive from its own microphone · AirPods controls \(controlsOn)",
             mode: .toggle, dimCycles: controlsOn ? 2 : 0, microphone: mic) { c in
        Sky.allowKeyboardLaunch = true
        defer { Sky.allowKeyboardLaunch = false }
        c.useMacMicrophone = false
        Sky.beforeStart = { expect(mic.defaultInputUID == "dji") }
        if !controlsOn { c.toggleExclusive() }
        var sounds = [String]()
        c.sound = { sounds.append($0); return 0.1 }
        for round in 1...2 {
            c.micButton()
            DispatchQueue.advance(1)
            expect(c.phase == .live && Sky.presses.count == round * 2 - 1 && c.startedByMicButton)
            expect(panel(c).kind == .listening && c.info.contains("mic’s button"))
            expect(sounds.first == "Accepted" && sounds.contains("Tink"))
            expect(mic.defaultInputUID == "dji")
            c.micButton()
            DispatchQueue.advance(3)
            expect(!c.hasSession && !Sky.active && Sky.presses.count == round * 2 && sounds.last == "Pop")
            expect(mic.defaultInputUID == "airpods" && mic.writes.count == round * 2)
            expect(c.handsFree == controlsOn)
        }
        if controlsOn { c.toggleExclusive() }
    }
}

ActiveApp.reset()
do {
    let mic = djiMic()
    scenario("the DJI Mic button dictates in the app in front and sends", mode: .toggle, microphone: mic) { c in
        c.useMacMicrophone = false
        c.lowerAudio = false // Dimming has its own scenario.
        c.squeezeTarget = .activeApp
        c.sendDictation = true
        ActiveApp.front = claudeFront
        // A squeeze later in this scenario dictates from the AirPods as usual.
        ActiveApp.onPress = { expect(mic.defaultInputUID == "dji" || !c.dictating || !c.startedByMicButton) }
        c.micButton()
        DispatchQueue.advance(0.1)
        expect(c.dictating && ActiveApp.presses == ["⌘D 42"] && mic.writes == ["dji"])
        ActiveApp.mic = true
        DispatchQueue.advance(0.5)
        expect(panel(c).title == "Dictating in Claude" && c.info.contains("mic’s button"))
        c.micButton()
        DispatchQueue.advance(0.1)
        expect(!c.dictating && ActiveApp.presses.count == 2 && c.sending != nil && mic.defaultInputUID == "dji")
        ActiveApp.mic = false
        DispatchQueue.advance(1.5)
        expect(ActiveApp.presses == ["⌘D 42", "⌘D 42", "↩ 42"] && mic.writes == ["dji", "airpods"])
        // A squeeze stops what the button started, and the button what a squeeze started.
        c.micButton()
        DispatchQueue.advance(0.1)
        ActiveApp.mic = true
        DispatchQueue.advance(0.5)
        c.stems.squeezePress()
        DispatchQueue.advance(0.7)
        ActiveApp.mic = false
        DispatchQueue.advance(2)
        expect(!c.dictating && ActiveApp.presses.count == 6 && mic.defaultInputUID == "airpods")
        c.stems.squeezePress()
        DispatchQueue.advance(0.1)
        ActiveApp.mic = true
        DispatchQueue.advance(1.5)
        expect(c.dictating && !c.startedByMicButton && mic.writes.count == 4)
        c.micButton()
        DispatchQueue.advance(0.1)
        ActiveApp.mic = false
        DispatchQueue.advance(2)
        expect(!c.dictating && ActiveApp.presses.count == 9 && mic.writes.count == 4)
        ActiveApp.onPress = nil
        // Another app in front: Skydive, as for a squeeze.
        ActiveApp.front = ActiveApp.Front(pid: 7, bundle: "com.apple.Terminal")
        Sky.beforeStart = { expect(mic.defaultInputUID == "dji") }
        c.micButton()
        DispatchQueue.advance(1)
        expect(c.phase == .live && ActiveApp.presses.count == 9)
        c.micButton()
        DispatchQueue.advance(3)
        expect(!c.hasSession && mic.defaultInputUID == "airpods")
        c.toggleExclusive()
    }
}

ActiveApp.reset()
for dictates in [false, true] {
    let mic = djiMic()
    scenario("unplugging the DJI receiver stops what its button started · dictation \(dictates)",
             mode: .toggle, microphone: mic) { c in
        c.useMacMicrophone = false
        c.lowerAudio = false // Dimming has its own scenario.
        c.sendDictation = true
        Sky.beforeStart = nil
        if dictates { c.squeezeTarget = .activeApp; ActiveApp.front = claudeFront }
        // Nothing running, or started another way: nothing to stop.
        c.micReceiverLost()
        c.start("Keyboard")
        DispatchQueue.advance(1)
        c.micReceiverLost()
        expect(c.phase == .live)
        c.stop("Keyboard")
        DispatchQueue.advance(3)
        expect(!c.hasSession && Sky.presses == [true, false])
        c.micButton()
        DispatchQueue.advance(0.5)
        if dictates { ActiveApp.mic = true }
        DispatchQueue.advance(0.5)
        expect(dictates ? c.dictating : c.phase == .live)
        // macOS moves the default input when the device goes.
        mic.receiverInputUID = nil
        mic.defaultInputUID = "mac"
        c.micReceiverLost()
        ActiveApp.mic = false
        DispatchQueue.advance(3)
        expect(!c.dictating && !c.hasSession && !Sky.active && c.sending == nil)
        expect(mic.defaultInputUID == "mac" && mic.writes == ["dji"])
        expect(ActiveApp.presses.isEmpty == !dictates && !ActiveApp.presses.contains("↩ 42"))
        c.toggleExclusive()
    }
    ActiveApp.reset()
}

do {
    let mic = TestMicrophone()
    scenario("without the DJI mic as an input, its button doesn't start Skydive", mode: .toggle, microphone: mic) { c in
        c.useMacMicrophone = false
        c.micButton()
        DispatchQueue.advance(2)
        expect(!c.hasSession && Sky.presses.isEmpty && mic.writes.isEmpty && c.info.contains("DJI mic"))
    }
}

scenario("the DJI Mic button does nothing while the Mac is locked or asleep", mode: .toggle) { c in
    c.suspend("Locked")
    c.micButton()
    DispatchQueue.advance(2)
    expect(!c.hasSession && Sky.presses.isEmpty)
    c.resume("Unlocked")
    DispatchQueue.advance(3)
    expect(c.handsFree)
    c.toggleExclusive()
}

do {
    let mic = djiMic()
    scenario("the DJI Mic button works while DiveKey waits for the AirPods, which still come back",
             mode: .toggle, microphone: mic) { c in
        Sky.allowKeyboardLaunch = true
        defer { Sky.allowKeyboardLaunch = false }
        c.useMacMicrophone = false
        c.resumeOnReturn = true
        Sky.beforeStart = { expect(mic.defaultInputUID == "dji") }
        mic.defaultInputUID = "mac"
        c.stems.airPodsInputSelected = false
        c.stems.loseOutput()
        DispatchQueue.advance(1)
        expect(c.waitingForAirPods)
        c.micButton()
        DispatchQueue.advance(1)
        expect(c.phase == .live && !c.waitingForAirPods && c.keepHandsFree)
        c.micButton()
        DispatchQueue.advance(3)
        expect(!c.hasSession && mic.defaultInputUID == "mac" && c.rearmPending)
        StemInput.select(1)
        DispatchQueue.advance(5)
        expect(c.handsFree)
        c.toggleExclusive()
    }
}
