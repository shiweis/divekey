// Deterministic tests for the Skydive and AirPods adapters. They use a
// synthetic accessibility tree and synthetic device facts. No running
// Skydive, AirPods, audio output or Accessibility permission is needed.
import ApplicationServices
import AVFAudio
import CoreAudio
import Foundation

private var passed = 0
func test(_ scenario: String, _ run: () -> Void) {
    run()
    passed += 1
    print("PASS  \(scenario)")
}
func expect(_ ok: Bool, line: UInt = #line) {
    if !ok { fatalError("Expectation failed at Tests/Adapters/main.swift line \(line)") }
}

/// A synthetic accessibility element. Unlisted attributes are absent. Listed
/// failures behave like an AX timeout or other read error.
final class FakeNode: SkydiveNode {
    var values: [String: Any]
    var failing: Set<String>
    private(set) var reads = [String]()
    init(_ values: [String: Any] = [:], failing: Set<String> = []) {
        self.values = values
        self.failing = failing
    }
    func lookup(_ attribute: String) -> AXLookup {
        reads.append(attribute)
        if failing.contains(attribute) { return .failed }
        return values[attribute].map { .found($0) } ?? .absent
    }
}

func button(_ title: String, enabled: Bool = true, failing: Set<String> = []) -> FakeNode {
    FakeNode([kAXRoleAttribute: kAXButtonRole, kAXTitleAttribute: title, kAXEnabledAttribute: enabled], failing: failing)
}
func text(_ value: String) -> FakeNode {
    FakeNode([kAXRoleAttribute: kAXStaticTextRole, kAXValueAttribute: value])
}
func group(_ children: [FakeNode], role: String = kAXGroupRole) -> FakeNode {
    FakeNode([kAXRoleAttribute: role, kAXChildrenAttribute: children])
}
func app(_ windows: [FakeNode]) -> FakeNode {
    FakeNode([kAXWindowsAttribute: windows])
}

// MARK: Skydive status scan

test("an enabled composer without busy labels reports a clear work status") {
    let (indicator, activity) = Sky.indicators(app([group([button("Start voice"), text("Ask Skydive")])]))
    expect(indicator == "Voice available" && activity == .clear)
}

test("busy labels win over the voice button and map to Task running") {
    for (label, expected) in [("Working…", TaskActivity.working), ("Thinking...", .thinking)] {
        let (indicator, activity) = Sky.indicators(app([group([button("Start Voice"), text(label)])]))
        expect(indicator == "Task running" && activity == expected)
    }
}

test("a disabled composer button cannot confirm a clear work status") {
    let (indicator, activity) = Sky.indicators(app([group([button("Start voice", enabled: false)])]))
    expect(indicator == "Voice available" && activity == .unknown)
}

test("a timeout on one element keeps voice hints but marks work status unknown") {
    let slow = button("Help", failing: [kAXTitleAttribute])
    let (indicator, activity) = Sky.indicators(app([group([button("Start voice"), slow])]))
    expect(indicator == "Voice available" && activity == .unknown)
}

test("absent optional attributes do not make a reading incomplete") {
    // Buttons often have no description or help. That is not a failure.
    let plain = FakeNode([kAXRoleAttribute: kAXButtonRole, kAXTitleAttribute: "Start voice", kAXEnabledAttribute: true])
    let (_, activity) = Sky.indicators(app([group([plain])]))
    expect(activity == .clear)
}

test("the first matching state wins in priority order") {
    let (indicator, _) = Sky.indicators(app([group([button("Start voice"), text("Usage limit reached"),
                                                    button("Retry")])]))
    expect(indicator == "Usage pause")
}

test("mute is actionable only on a control, never from status text") {
    expect(Sky.indicators(app([group([text("Unmute")])])).0 == "")
    expect(Sky.indicators(app([group([button("Unmute microphone")])])).0 == "Mic muted")
}

test("text fields, text areas and web content are never read") {
    for role in [kAXTextFieldRole, kAXTextAreaRole, "AXWebArea"] {
        let draft = group([text("Working…"), button("Retry")], role: role)
        let (indicator, activity) = Sky.indicators(app([group([button("Start voice"), draft])]))
        expect(indicator == "Voice available" && activity == .clear)
        expect(!draft.reads.contains(kAXChildrenAttribute))
    }
}

test("long strings are skipped so transcripts never match a status") {
    let sentence = "I am still working on the spreadsheet you asked about earlier"
    let (indicator, _) = Sky.indicators(app([group([text(sentence)])]))
    expect(indicator == "")
}

test("deep or very large trees stop early and report an incomplete scan") {
    var deep = button("Start voice")
    for _ in 0..<12 { deep = group([deep]) }
    expect(Sky.indicators(app([group([button("Start voice"), deep])])).1 == .unknown)
    let wide = group([button("Start voice")] + (0..<80).map { _ in text("") })
    expect(Sky.indicators(app([wide])).1 == .unknown)
}

test("a missing window list reads as no status") {
    let (indicator, activity) = Sky.indicators(FakeNode([:], failing: [kAXWindowsAttribute]))
    expect(indicator == "" && activity == .unknown)
}

test("real AX children arrays cast to the generic node type") {
    // indicators() reads children as [Node]. Check that CFArray bridging
    // works through a generic cast, as it does for a concrete [AXUIElement].
    func children<Node>(_ value: Any, as type: Node.Type) -> [Node]? { value as? [Node] }
    let elements = [AXUIElementCreateApplication(getpid()), AXUIElementCreateSystemWide()] as CFArray
    expect(children(elements, as: AXUIElement.self)?.count == 2)
}

// MARK: Session menu

typealias Command = (item: Int, title: String, enabled: Bool?)

test("enabled voice commands become press targets and hints") {
    let menu = Sky.session([(1, "Start Voice", true), (2, "Stop Voice", false), (3, "Mute", true)] as [Command])
    expect(menu.begin == 1 && menu.end == nil && menu.hints == ["Start Voice", "Mute"])
    let live = Sky.session([(1, "Start Voice", false), (2, "Stop Listening", true), (3, "Unmute", true)] as [Command])
    expect(live.begin == nil && live.end == 2 && live.hints == ["Stop Listening", "Unmute"])
}

test("Stop Skydive is a target only when it appears once and is enabled") {
    let one = Sky.session([(1, "Start Voice", true), (7, "Stop Skydive", true)] as [Command])
    expect(one.taskStop == 7 && one.taskStopEnabled == true)
    let off = Sky.session([(7, "Stop Skydive", false)] as [Command])
    expect(off.taskStop == nil && off.taskStopEnabled == false)
    let unknown = Sky.session([(7, "Stop Skydive", nil)] as [Command])
    expect(unknown.taskStop == nil && unknown.taskStopEnabled == nil)
    let twice = Sky.session([(7, "Stop Skydive", true), (8, "Stop Skydive", true)] as [Command])
    expect(twice.taskStop == nil && twice.taskStopEnabled == nil)
}

test("unknown and empty menu titles are ignored") {
    let menu = Sky.session([(1, "", true), (2, "Start Voice Mode", true), (3, "New Session", true)] as [Command])
    expect(menu.begin == 2 && menu.end == nil && menu.taskStop == nil && menu.hints == ["Start Voice Mode"])
}

// MARK: Finding the Skydive process

test("the app list wins, and a missed listing falls back to the last Skydive process") {
    var asked = [pid_t]()
    let alive: (pid_t) -> Bool = { asked.append($0); return $0 == 42 }
    expect(Sky.resolve(listed: 7, previous: 42, isSkydive: alive) == 7 && asked.isEmpty)
    expect(Sky.resolve(listed: nil, previous: 42, isSkydive: alive) == 42)
    expect(Sky.resolve(listed: nil, previous: 9, isSkydive: alive) == nil)
    expect(Sky.resolve(listed: nil, previous: 0, isSkydive: alive) == nil && asked == [42, 9])
}

test("only Skydive's own executable path confirms a process") {
    expect(Sky.isSkydiveExecutable("/Users/me/.codex/skydive/Skydive.app/Contents/MacOS/Skydive"))
    expect(Sky.isSkydiveExecutable("/Applications/ChatGPT.app/Contents/Resources/Skydive.app/Contents/MacOS/Skydive"))
    expect(!Sky.isSkydiveExecutable("/Applications/ChatGPT.app/Contents/MacOS/ChatGPT"))
    expect(!Sky.isSkydiveExecutable("/tmp/Skydive.app/Contents/MacOS/SkydiveHelper"))
    expect(!Sky.isSkydiveProcess(getpid()))
    expect(!Sky.isSkydiveProcess(pid_t(Int32.max)))
}

test("Core Audio clients split into Skydive's own input and the screen-capture mic") {
    let none = Sky.clientInput([])
    expect(none == Sky.ClientInput(family: 0, familyInput: false, captureInput: false))
    let capturing = Sky.clientInput([("com.openai.sky.dive", false), ("com.apple.replayd", true),
                                     ("com.openai.sky.diver", true), ("com.example.recorder", true)])
    expect(capturing == Sky.ClientInput(family: 1, familyInput: false, captureInput: true))
    let own = Sky.clientInput([("com.openai.sky.dive.helper", true), ("com.apple.replayd", false)])
    expect(own == Sky.ClientInput(family: 1, familyInput: true, captureInput: false))
    let unread = Sky.clientInput([("com.openai.sky.dive", nil), ("com.apple.replayd", nil)])
    expect(unread == Sky.ClientInput(family: 1, familyInput: nil, captureInput: nil))
    let either = Sky.clientInput([("com.apple.replayd", nil), ("com.apple.replayd", true)])
    expect(either.captureInput == true && either.family == 0)
}

test("a closed reading has no voice, no quiet state and a plain summary") {
    let closed = Sky.Snapshot(reading: Reading(note: "Skydive is closed."))
    expect(!closed.reading.open && !closed.reading.quiet && !closed.reading.hasVoiceActivity)
    expect(closed.reading.taskSummary == "Skydive closed" && closed.reading.diagnostics == "Skydive is closed.")
    expect(closed.press(true) == .notSent && closed.press(false) == .notSent && closed.pressTaskStop() == .notSent)
}

// MARK: Headphone matching and the silent player

test("any Bluetooth audio device counts as headphones, and nothing else does") {
    expect(StemInput.isHeadphones(transport: kAudioDeviceTransportTypeBluetooth))
    expect(StemInput.isHeadphones(transport: kAudioDeviceTransportTypeBluetoothLE))
    for other in [kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeBuiltIn, kAudioDeviceTransportTypeAirPlay,
                  kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate,
                  kAudioDeviceTransportTypeUnknown] {
        expect(!StemInput.isHeadphones(transport: other))
    }
}

test("only AirPods get AirPods wording when headphones connect") {
    expect(StemInput.looksLikeAirPods(name: "Sam’s AirPods Pro", model: ""))
    expect(StemInput.looksLikeAirPods(name: "airpods", model: ""))
    expect(StemInput.looksLikeAirPods(name: "Kitchen", model: "AirPods Pro")) // Renamed AirPods.
    expect(!StemInput.looksLikeAirPods(name: "Beats Studio", model: "Beats"))
    let airPods = AirPodsPrompt.text(airPods: true), other = AirPodsPrompt.text(airPods: false)
    expect(airPods.title == "AirPods connected" && airPods.message.contains("squeezes"))
    expect(other.title == "Headphones connected" && !other.message.contains("squeeze") && other.message.contains("play/pause"))
}

test("the silent loop is one second of 16-bit mono PCM zeros") {
    let wav = StemInput.silentWAV()
    func u32(_ at: Int) -> UInt32 { wav.subdata(in: at..<at + 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) } }
    func u16(_ at: Int) -> UInt16 { wav.subdata(in: at..<at + 2).withUnsafeBytes { $0.loadUnaligned(as: UInt16.self) } }
    func tag(_ at: Int) -> String { String(decoding: wav.subdata(in: at..<at + 4), as: UTF8.self) }
    expect(wav.count == 44 + 96_000)
    expect(tag(0) == "RIFF" && u32(4) == UInt32(wav.count - 8) && tag(8) == "WAVE" && tag(12) == "fmt ")
    expect(u32(16) == 16 && u16(20) == 1 && u16(22) == 1 && u32(24) == 48_000)
    expect(u32(28) == 96_000 && u16(32) == 2 && u16(34) == 16)
    expect(tag(36) == "data" && u32(40) == 96_000)
    expect(wav.dropFirst(44).allSatisfy { $0 == 0 })
    let player = try! AVAudioPlayer(data: wav)
    expect(abs(player.duration - 1) < 0.01 && player.numberOfChannels == 1)
}

// MARK: Where the AirPods prompt appears

test("the prompt anchors to a menu bar icon only when it shows beside the notch") {
    let screen = NSRect(x: 0, y: 0, width: 1470, height: 956)
    let clear = (left: CGFloat(660), right: CGFloat(625)) // The notch spans x 660 to 845.
    func icon(_ x: CGFloat) -> NSRect { NSRect(x: x, y: 924, width: 24, height: 32) }
    expect(AirPodsPrompt.shows(icon(1000), on: screen, besideNotch: clear))
    expect(AirPodsPrompt.shows(icon(300), on: screen, besideNotch: clear))
    expect(!AirPodsPrompt.shows(icon(700), on: screen, besideNotch: clear)) // Behind the notch.
    expect(!AirPodsPrompt.shows(icon(650), on: screen, besideNotch: clear)) // Partly behind it.
    expect(AirPodsPrompt.shows(icon(700), on: screen, besideNotch: nil)) // No notch.
    expect(!AirPodsPrompt.shows(icon(-30), on: screen, besideNotch: nil)) // Off screen.
    expect(!AirPodsPrompt.shows(.zero, on: screen, besideNotch: nil))
    // A second display to the left has negative coordinates.
    let left = NSRect(x: -1920, y: 0, width: 1920, height: 1080)
    expect(AirPodsPrompt.shows(NSRect(x: -400, y: 1048, width: 24, height: 32), on: left, besideNotch: nil))
}

// MARK: Update settings

func repoInfo(publicKey: String?) -> [String: Any] {
    var info = NSDictionary(contentsOfFile: "Info.plist") as? [String: Any] ?? [:]
    info["SUPublicEDKey"] = publicKey
    return info
}
let sampleKey = Data(repeating: 7, count: 32).base64EncodedString()

test("the shipped Info.plist enables updates once a public key is added") {
    let info = repoInfo(publicKey: sampleKey)
    expect(info["SUFeedURL"] as? String == "https://github.com/shiweis/divekey/releases/latest/download/appcast.xml")
    expect(info["SURequireFeedBundleIdentifier"] as? Bool == true && info["SUAllowsPackageUpdates"] as? Bool == false)
    expect(UpdateFeed.configured(info))
    expect(!UpdateFeed.configured(repoInfo(publicKey: nil)))
}

test("updates stay off without a valid key, an https feed and signature checks") {
    let good = repoInfo(publicKey: sampleKey)
    func with(_ key: String, _ value: Any?) -> [String: Any] { var info = good; info[key] = value; return info }
    expect(!UpdateFeed.configured(with("SUPublicEDKey", "")))
    expect(!UpdateFeed.configured(with("SUPublicEDKey", "not base64")))
    expect(!UpdateFeed.configured(with("SUPublicEDKey", Data(count: 16).base64EncodedString())))
    expect(!UpdateFeed.configured(with("SUFeedURL", "http://github.com/appcast.xml")))
    expect(!UpdateFeed.configured(with("SUFeedURL", "https:///appcast.xml")))
    expect(!UpdateFeed.configured(with("SUFeedURL", nil)))
    expect(!UpdateFeed.configured(with("SURequireSignedFeed", false)))
    expect(!UpdateFeed.configured(with("SUVerifyUpdateBeforeExtraction", nil)))
}

// MARK: Skydive's floating panel

func framed(_ rect: CGRect, _ values: [String: Any]) -> FakeNode {
    var origin = rect.origin, size = rect.size
    var all = values
    all[kAXPositionAttribute] = AXValueCreate(.cgPoint, &origin)!
    all[kAXSizeAttribute] = AXValueCreate(.cgSize, &size)!
    return FakeNode(all)
}
// The launcher window as Skydive 26.1214 lays it out on a 1470 × 956 screen.
let launcherFrame = CGRect(x: 481, y: 5, width: 509, height: 116)
let panelFrame = CGRect(x: 615.5, y: 45, width: 240, height: 36)
func launcher(title: String = SkydivePanel.windowTitle, panel: CGRect = panelFrame) -> FakeNode {
    let composer = framed(panel, [kAXRoleAttribute: kAXGroupRole, kAXChildrenAttribute: [
        FakeNode([kAXRoleAttribute: kAXStaticTextRole]), FakeNode([kAXRoleAttribute: kAXScrollAreaRole]),
        FakeNode([kAXRoleAttribute: kAXButtonRole])]])
    let glow = framed(CGRect(x: 581.5, y: 11, width: 308, height: 104), [kAXRoleAttribute: kAXGroupRole])
    let host = framed(launcherFrame, [kAXRoleAttribute: kAXGroupRole, kAXChildrenAttribute: [glow, composer]])
    return framed(launcherFrame, [kAXRoleAttribute: kAXWindowRole, kAXTitleAttribute: title, kAXChildrenAttribute: [host]])
}

test("the panel is the group that holds Skydive's buttons, not the larger window") {
    let backdrop = framed(CGRect(x: 537, y: 0, width: 397, height: 169), [
        kAXRoleAttribute: kAXWindowRole, kAXTitleAttribute: "Skydive composer backdrop",
        kAXChildrenAttribute: [group([FakeNode([kAXRoleAttribute: kAXButtonRole])])]])
    let found = SkydivePanel.panel(in: app([backdrop, launcher()]))
    expect(found?.window == launcherFrame && found?.panel == panelFrame)
}

test("no launcher window, or one without buttons, means no panel") {
    expect(SkydivePanel.panel(in: app([launcher(title: "Settings")])) == nil)
    let empty = framed(launcherFrame, [kAXRoleAttribute: kAXWindowRole, kAXTitleAttribute: SkydivePanel.windowTitle,
                                       kAXChildrenAttribute: [group([text("Ask Skydive")])]])
    expect(SkydivePanel.panel(in: app([empty])) == nil)
    expect(SkydivePanel.panel(in: FakeNode(failing: [kAXWindowsAttribute])) == nil)
}

test("a group outside its window or without a frame is not the panel") {
    expect(SkydivePanel.panel(in: app([launcher(panel: CGRect(x: 2000, y: 45, width: 240, height: 36))])) == nil)
    expect(SkydivePanel.panel(in: app([launcher(panel: CGRect(x: 615, y: 45, width: 0, height: 36))])) == nil)
}

test("the launcher window is matched to the on-screen window with the same bounds") {
    func info(_ id: Int, pid: Int32, _ rect: CGRect, layer: Int = 104) -> [String: Any] {
        // The window server returns numbers as NSNumber.
        [kCGWindowNumber as String: NSNumber(value: id), kCGWindowOwnerPID as String: NSNumber(value: pid),
         kCGWindowLayer as String: NSNumber(value: layer), kCGWindowIsOnscreen as String: NSNumber(value: true),
         kCGWindowAlpha as String: NSNumber(value: 1.0), kCGWindowBounds as String: rect.dictionaryRepresentation]
    }
    let windows = [info(7, pid: 42, CGRect(x: 0, y: 0, width: 1470, height: 956), layer: 102),
                   info(8, pid: 99, launcherFrame), info(9, pid: 42, launcherFrame)]
    let match = SkydivePanel.match(launcherFrame, pid: 42, in: windows)
    expect(match?.id == 9 && match?.layer == 104)
    expect(SkydivePanel.match(panelFrame, pid: 42, in: windows) == nil)
}

test("the badge sits beside the panel's right end, centered, in AppKit coordinates") {
    let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
    let frame = SkydivePanel.badgeFrame(beside: panelFrame, primaryHeight: 956, screens: [screen])
    // The panel spans y 875…911 from the bottom, so its middle is 893.
    expect(frame == CGRect(x: 862, y: 879, width: 28, height: 28))
}

test("the badge moves to the left end when the right side is off screen") {
    let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
    let edge = CGRect(x: 1220, y: 45, width: 240, height: 36)
    let frame = SkydivePanel.badgeFrame(beside: edge, primaryHeight: 956, screens: [screen])
    expect(frame.maxX == 1214 && frame.minY == 879)
}

test("the dictation app's frontmost ordinary window is the badge's anchor") {
    func info(_ id: Int, pid: Int32, _ rect: CGRect, layer: Int = 0, onscreen: Bool = true) -> [String: Any] {
        [kCGWindowNumber as String: NSNumber(value: id), kCGWindowOwnerPID as String: NSNumber(value: pid),
         kCGWindowLayer as String: NSNumber(value: layer), kCGWindowIsOnscreen as String: NSNumber(value: onscreen),
         kCGWindowAlpha as String: NSNumber(value: 1.0), kCGWindowBounds as String: rect.dictionaryRepresentation]
    }
    let chat = CGRect(x: 200, y: 100, width: 800, height: 600)
    let windows = [info(1, pid: 42, CGRect(x: 0, y: 0, width: 1470, height: 33), layer: 25), // A status item.
                   info(2, pid: 42, CGRect(x: 300, y: 200, width: 180, height: 40)),           // A tooltip.
                   info(3, pid: 99, CGRect(x: 0, y: 33, width: 1470, height: 900)),            // Another app.
                   info(4, pid: 42, chat, onscreen: false),
                   info(5, pid: 42, chat),
                   info(6, pid: 42, CGRect(x: 50, y: 50, width: 900, height: 700))]
    let found = AppWindow.front(of: 42, in: windows)
    expect(found == SkydivePanel.Location(window: 5, bounds: chat, panel: chat, layer: 0))
    expect(AppWindow.front(of: 7, in: windows) == nil)
}

test("the badge sits outside the app window's lower right edge, or inside when there is no room") {
    let screen = CGRect(x: 0, y: 70, width: 1470, height: 853) // Without the Dock and the menu bar.
    // The window spans y 256…856 from the bottom.
    let free = AppWindow.badgeFrame(on: CGRect(x: 200, y: 100, width: 800, height: 600), primaryHeight: 956, screens: [screen])
    expect(free == CGRect(x: 1006, y: 286, width: 28, height: 28))
    let right = AppWindow.badgeFrame(on: CGRect(x: 660, y: 100, width: 800, height: 600), primaryHeight: 956, screens: [screen])
    expect(right == CGRect(x: 626, y: 286, width: 28, height: 28))
    let filled = AppWindow.badgeFrame(on: CGRect(x: 0, y: 33, width: 1470, height: 853), primaryHeight: 956, screens: [screen])
    expect(filled == CGRect(x: 1430, y: 100, width: 28, height: 28))
}

print("Passed \(passed) Skydive, AirPods and update adapter tests.")
