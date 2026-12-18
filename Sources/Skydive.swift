import AppKit
import ApplicationServices
import CoreAudio
import Security

/// The result of reading one accessibility attribute. A missing optional
/// attribute is normal. Any other error leaves the reading incomplete.
enum AXLookup {
    case found(Any)
    case absent
    case failed
}

/// The accessibility reads that the status scan needs. AXUIElement conforms
/// below. Tests use a synthetic tree.
protocol SkydiveNode {
    func lookup(_ attribute: String) -> AXLookup
}

extension AXUIElement: SkydiveNode {
    func lookup(_ attribute: String) -> AXLookup {
        var value: CFTypeRef?
        switch AXUIElementCopyAttributeValue(Sky.bounded(self), attribute as CFString, &value) {
        case .success: return value.map { .found($0) } ?? .absent
        case .attributeUnsupported, .noValue: return .absent
        default: return .failed
        }
    }
}

enum Sky {
    static let bundle = "com.openai.sky.dive"
    static let start = ["Start Voice", "Start Voice Mode", "Start Listening"]
    static let stop = ["Stop Voice", "Stop Voice Mode", "Stop Listening"]
    static var running: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first { !$0.isTerminated }
    }

    // NSWorkspace refreshes its app list on the main run loop, and inspect()
    // runs on a worker queue. A read there can briefly miss a running Skydive.
    // Before reporting it closed, ask the kernel whether the last Skydive
    // process still exists. A reused process ID needs Skydive's executable path.
    static func resolve(listed: pid_t?, previous: pid_t, isSkydive: (pid_t) -> Bool) -> pid_t? {
        if let listed, listed > 0 { return listed }
        return previous > 0 && isSkydive(previous) ? previous : nil
    }
    static func isSkydiveProcess(_ pid: pid_t) -> Bool {
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard kill(pid, 0) == 0 || errno == EPERM,
              proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
        return isSkydiveExecutable(String(cString: path))
    }
    static func isSkydiveExecutable(_ path: String) -> Bool {
        path.hasSuffix("/Skydive.app/Contents/MacOS/Skydive")
    }
    // Only inspect() reads or writes this, always on the controller's serial worker queue.
    private static var lastPID: pid_t = 0

    // An AX messaging timeout applies to one element object, not to its
    // children or to equal elements. Set it on every element before reading
    // so no part of a check can stall for the system default of several seconds.
    static let readTimeout: Float = 0.35
    @discardableResult
    static func bounded(_ element: AXUIElement) -> AXUIElement {
        AXUIElementSetMessagingTimeout(element, readTimeout)
        return element
    }
    static var appURL: URL? {
        let local = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/skydive/Skydive.app")
        let urls = [local, NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.openai.codex")?.appendingPathComponent("Contents/Resources/Skydive.app"),
                    URL(fileURLWithPath:"/Applications/ChatGPT.app/Contents/Resources/Skydive.app"),
                    NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)]
        return urls.compactMap { $0 }.first { url in
            guard Bundle(url:url)?.bundleIdentifier == bundle else { return false }
            var code: SecStaticCode?, requirement: SecRequirement?
            let flags = SecCSFlags(rawValue:0)
            let policy = "anchor apple generic and certificate leaf[subject.OU] = \"2DC432GLL2\" and identifier \"com.openai.sky.dive\""
            guard SecStaticCodeCreateWithPath(url as CFURL,flags,&code) == errSecSuccess,
                  SecRequirementCreateWithString(policy as CFString,flags,&requirement) == errSecSuccess,
                  let code, let requirement else { return false }
            return SecStaticCodeCheckValidity(code,flags,requirement) == errSecSuccess
        }
    }

    static func launch(_ completion: @escaping (String?) -> Void) {
        if running != nil { completion(nil); return }
        guard let url = appURL else { completion("Install ChatGPT for Mac with Skydive first."); return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(at:url, configuration:config) { app, error in
            DispatchQueue.main.async { completion(error?.localizedDescription ?? (app == nil ? "Launch failed" : nil)) }
        }
    }

    // Only reads CoreAudio per-process activity flags. No audio tap or microphone access.
    static func input(_ pid: pid_t) -> Bool? {
        var p = pid
        var obj = AudioObjectID(kAudioObjectUnknown)
        var a = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyTranslatePIDToProcessObject,
                                           mScope:kAudioObjectPropertyScopeGlobal, mElement:kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a,
                                         UInt32(MemoryLayout<pid_t>.size), &p, &size, &obj) == noErr else { return nil }
        if obj == kAudioObjectUnknown { return false }
        a.mSelector = kAudioProcessPropertyIsRunningInput
        var on: UInt32 = 0
        guard AudioObjectGetPropertyData(obj,&a,0,nil,&size,&on) == noErr else { return nil }
        return on != 0
    }
    // Skydive 26.1214 records voice through ScreenCaptureKit. The capture
    // service then runs the microphone, so Core Audio credits it, not Skydive.
    static let captureService = "com.apple.replayd"

    struct ClientInput: Equatable {
        var family = 0
        var familyInput: Bool? = false
        var captureInput: Bool? = false
    }
    // Some audio helper processes are not listed by NSWorkspace. Check only
    // the matching Skydive audio clients and the screen-capture service.
    // Never read or store audio samples.
    static func clientInput() -> ClientInput {
        var addr = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyProcessObjectList,
                       mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        let root = AudioObjectID(kAudioObjectSystemObject)
        var bytes: UInt32 = 0
        let unread = ClientInput(familyInput: nil, captureInput: nil)
        guard AudioObjectGetPropertyDataSize(root,&addr,0,nil,&bytes) == noErr, bytes > 0 else { return unread }
        var ids = [AudioObjectID](repeating:0,count:Int(bytes)/MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(root,&addr,0,nil,&bytes,&ids) == noErr else { return unread }
        var clients = [(bundle: String, input: Bool?)]()
        for client in ids where client != kAudioObjectUnknown {
            var key: Unmanaged<CFString>?
            var length = UInt32(MemoryLayout.size(ofValue:key))
            addr.mSelector = kAudioProcessPropertyBundleID
            guard AudioObjectGetPropertyData(client,&addr,0,nil,&length,&key) == noErr,
                  let raw = key else { continue }
            let id = raw.takeRetainedValue() as String
            guard id == bundle || id.hasPrefix(bundle + ".") || id == captureService else { continue }
            var active: UInt32 = 0
            length = UInt32(MemoryLayout<UInt32>.size)
            addr.mSelector = kAudioProcessPropertyIsRunningInput
            let read = AudioObjectGetPropertyData(client,&addr,0,nil,&length,&active) == noErr
            clients.append((id, read ? active != 0 : nil))
        }
        return clientInput(clients)
    }
    static func clientInput(_ clients: [(bundle: String, input: Bool?)]) -> ClientInput {
        func merge(_ flags: [Bool?]) -> Bool? {
            flags.contains(true) ? true : (flags.contains(nil) ? nil : false)
        }
        let family = clients.filter { $0.bundle == bundle || $0.bundle.hasPrefix(bundle + ".") }
        return ClientInput(family: family.count, familyInput: merge(family.map { $0.input }),
                           captureInput: merge(clients.filter { $0.bundle == captureService }.map { $0.input }))
    }
    static func attribute(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var val: CFTypeRef?
        return AXUIElementCopyAttributeValue(bounded(el),name as CFString,&val) == .success ? val : nil
    }
    static func kids(_ el: AXUIElement) -> [AXUIElement] {
        attribute(el,kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    static func label(_ el: AXUIElement) -> String {
        (attribute(el,kAXTitleAttribute) as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
    }
    // Inspect only short control labels and known status messages in Skydive's own UI.
    // Never inspect the user’s draft or retain arbitrary text.
    static func indicators<Node: SkydiveNode>(_ root: Node) -> (String, TaskActivity) {
        var remaining = 65
        var complete = true
        var composer = false
        var found = Set<String>()
        // Optional attributes (such as button help) can legitimately be absent.
        // A timeout reading a sibling can hide a busy label, even if we found
        // the voice button. Keep the voice hints, but report an incomplete work status.
        func read(_ element: Node, _ key: String) -> Any? {
            switch element.lookup(key) {
            case .found(let value): return value
            case .absent: return nil
            case .failed: complete = false; return nil
            }
        }
        let states: [(String,[String])] = [
            ("Usage pause",["out of usage","continue with credits","usage limit reached","out of credits"]),
            ("Setup needed",["enable microphone","allow microphone","allow screen recording","sign in","get started","start setup"]),
            ("Connection error",["retry","try again","connection failed","disconnected","couldn’t connect","reconnect"]),
            ("Mic muted",["unmute microphone","unmute","unmute mic","unmute skydive"]),
            ("Connecting",["connecting","connecting…","connecting...","starting voice…","reconnecting…"]),
            ("Listening UI",["listening","listening…","listening...","mute microphone","mute mic","mute skydive","mute"]),
            ("Working",["working","working…","working..."]),
            ("Thinking",["thinking","thinking…","thinking..."]),
            ("Task running",["stop task","stop action"]),
            ("Voice available",["start voice","start listening","start voice mode","speak to skydive"])
        ]
        func scan(_ node: Node, _ depth: Int) {
            guard remaining > 0, depth < 9 else { complete = false; return }
            remaining -= 1
            guard let role = read(node,kAXRoleAttribute) as? String else { complete = false; return }
            if role == kAXButtonRole || role == kAXStaticTextRole || role == kAXCheckBoxRole {
                let names = role == kAXStaticTextRole ? [kAXValueAttribute] :
                    [kAXTitleAttribute,kAXDescriptionAttribute,kAXHelpAttribute]
                for name in names {
                    guard let raw = read(node,name) as? String, raw.utf8.count < 55 else { continue }
                    let text = raw.lowercased().trimmingCharacters(in:.whitespacesAndNewlines)
                    if let label = states.first(where:{ $0.1.contains(text) }) {
                        // Mute is actionable. Never infer it from transcript or status text.
                        if label.0 == "Mic muted" && role == kAXStaticTextRole { continue }
                        if label.0 == "Voice available" && role == kAXButtonRole &&
                            read(node,kAXEnabledAttribute) as? Bool == true { composer = true }
                        found.insert(label.0)
                    }
                }
                return
            }
            guard role != kAXTextFieldRole && role != kAXTextAreaRole && role != "AXWebArea" else { return }
            for child in read(node,kAXChildrenAttribute) as? [Node] ?? [] where remaining > 0 {
                scan(child,depth + 1)
            }
        }
        for window in read(root,kAXWindowsAttribute) as? [Node] ?? [] { scan(window,0) }
        let activity = TaskActivity.observed(found, complete: composer && complete && remaining > 0)
        // Keep voice detection independent of the task timer.
        let first = states.first(where:{ found.contains($0.0) })?.0 ?? ""
        return (first == "Working" || first == "Thinking" ? "Task running" : first, activity)
    }
    struct Snapshot {
        var reading: Reading
        var begin, end, taskStop: AXUIElement?
        var pid: pid_t = 0
        enum Press: String { case notSent, sent, timeout, error }
        func press(_ isStart: Bool) -> Press {
            guard pid == Sky.running?.processIdentifier, let item = isStart ? begin : end,
                  (isStart ? Sky.start : Sky.stop).contains(Sky.label(item)),
                  Sky.attribute(item,kAXEnabledAttribute) as? Bool == true else { return .notSent }
            // No keystrokes, no task-stop shortcut, no retry after ambiguous AX results.
            return Sky.perform(item)
        }

        // Only the specific Session menu item from the final snapshot can
        // cancel a task. Recheck the voice command too in case it just changed.
        func pressTaskStop() -> Press {
            let startCheck = ProcessInfo.processInfo.systemUptime
            guard reading.canStopTask, AXIsProcessTrusted(), pid == Sky.running?.processIdentifier,
                  let begin, end == nil, let taskStop,
                  Sky.start.contains(Sky.label(begin)),
                  Sky.attribute(begin, kAXEnabledAttribute) as? Bool == true,
                  Sky.label(taskStop) == "Stop Skydive",
                  Sky.attribute(taskStop, kAXEnabledAttribute) as? Bool == true,
                  Sky.input(pid) == false,
                  ProcessInfo.processInfo.systemUptime - startCheck < 0.5 else { return .notSent }
            return Sky.perform(taskStop)
        }
    }
    // Reads use the short timeout. A press keeps the system default, as it
    // always has, so a slow but accepted command is less often reported as a
    // timeout. A late reply still counts as an attempt and is never retried.
    private static func perform(_ item: AXUIElement) -> Snapshot.Press {
        AXUIElementSetMessagingTimeout(item, 0)
        let result = AXUIElementPerformAction(item, kAXPressAction as CFString)
        if result == .success { return .sent }
        return result == .cannotComplete ? .timeout : .error
    }

    struct SessionMenu<Item> {
        var begin, end, taskStop: Item?
        var taskStopEnabled: Bool?
        var hints = [String]()
    }
    // Reads only command titles and enabled flags from Skydive's Session menu.
    static func session<Item>(_ items: [(item: Item, title: String, enabled: Bool?)]) -> SessionMenu<Item> {
        var menu = SessionMenu<Item>()
        var sawTaskCommand = false
        for (item, title, enabled) in items where !title.isEmpty {
            if title == "Stop Skydive" {
                // The composer can expose an enabled button even when the menu
                // disables this command. Never target that button or duplicates.
                menu.taskStopEnabled = sawTaskCommand ? nil : enabled
                menu.taskStop = menu.taskStopEnabled == true ? item : nil
                sawTaskCommand = true
                continue
            }
            guard enabled == true else { continue }
            if start.contains(title) { menu.begin = item; menu.hints.append(title) }
            if stop.contains(title) { menu.end = item; menu.hints.append(title) }
            if title.contains("Mute") || title.contains("Unmute") { menu.hints.append(title) }
        }
        return menu
    }
    static func inspect() -> Snapshot {
        let listed = running?.processIdentifier
        let audio = clientInput()
        guard let pid = resolve(listed: listed, previous: lastPID, isSkydive: isSkydiveProcess) else {
            lastPID = 0
            return Snapshot(reading:Reading(captureInput:audio.captureInput,note:"Skydive is closed."))
        }
        lastPID = pid
        var flags = [input(pid)]
        for agent in NSRunningApplication.runningApplications(withBundleIdentifier:"com.openai.sky.dive.agent") {
            flags.append(input(agent.processIdentifier))
        }
        if audio.family > 0 { flags.append(audio.familyInput) }
        let mic: Bool? = flags.contains(true) ? true : (flags.contains(nil) ? nil : false)
        var state = mic.map { $0 ? "active" : "idle" } ?? "unverified"
        if mic != true && audio.captureInput == true { state += " · Screen capture mic on" }
        var snap = Snapshot(reading:Reading(open:true,input:mic,captureInput:audio.captureInput,
                                            note:"Skydive is open · Input \(state)"),pid:pid)
        let lag = listed == nil ? " · Not yet listed by macOS" : ""
        snap.reading.note += lag
        guard AXIsProcessTrusted() else {
            snap.reading.note += " · Accessibility needed"
            return snap
        }
        let root = AXUIElementCreateApplication(pid)
        guard let bar = attribute(root,kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let session = kids(bar as! AXUIElement).first(where:{label($0) == "Session"}),
              let menu = kids(session).first else {
            snap.reading.note += " · Session menu unavailable"
            return snap
        }
        let commands = kids(menu).compactMap { item -> (item: AXUIElement, title: String, enabled: Bool?)? in
            let title = label(item)
            return title.isEmpty ? nil : (item, title, attribute(item,kAXEnabledAttribute) as? Bool)
        }
        let parsed = Sky.session(commands)
        var hints = parsed.hints
        (snap.begin, snap.end, snap.taskStop) = (parsed.begin, parsed.end, parsed.taskStop)
        snap.reading.taskStopEnabled = parsed.taskStopEnabled
        if mic != true || snap.end != nil {
            let unmute = hints.contains { ["unmute microphone","unmute mic","unmute","unmute skydive"].contains($0.lowercased()) }
            if unmute && snap.end != nil {
                snap.reading.indicator = "Mic muted"
            } else {
                (snap.reading.indicator, snap.reading.activity) = indicators(root)
            }
            if !snap.reading.indicator.isEmpty { hints.append(snap.reading.indicator) }
        }
        snap.reading.start = snap.begin != nil
        snap.reading.stop = snap.end != nil
        snap.reading.note = (hints.isEmpty ? "No enabled voice command" : hints.joined(separator:" / ")) + " · Core Audio: " + state + lag
        return snap
    }
}
