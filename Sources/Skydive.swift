import AppKit
import ApplicationServices
import CoreAudio
import Security

enum Sky {
    static let bundle = "com.openai.sky.dive"
    static let start = ["Start Voice", "Start Voice Mode", "Start Listening"]
    static let stop = ["Stop Voice", "Stop Voice Mode", "Stop Listening"]
    static var running: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first { !$0.isTerminated }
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
    // Some audio helper processes are not listed by NSWorkspace. Check only
    // the matching Skydive audio clients. Never read or store audio samples.
    static func familyInput() -> (Int, Bool?) {
        var addr = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyProcessObjectList,
                       mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        let root = AudioObjectID(kAudioObjectSystemObject)
        var bytes: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(root,&addr,0,nil,&bytes) == noErr, bytes > 0 else { return (0,nil) }
        var ids = [AudioObjectID](repeating:0,count:Int(bytes)/MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(root,&addr,0,nil,&bytes,&ids) == noErr else { return (0,nil) }
        var seen = 0
        var unknown = false
        for client in ids where client != kAudioObjectUnknown {
            var key: Unmanaged<CFString>?
            var length = UInt32(MemoryLayout.size(ofValue:key))
            addr.mSelector = kAudioProcessPropertyBundleID
            guard AudioObjectGetPropertyData(client,&addr,0,nil,&length,&key) == noErr,
                  let raw = key else { continue }
            let id = raw.takeRetainedValue() as String
            guard id == bundle || id.hasPrefix(bundle + ".") else { continue }
            seen += 1
            var active: UInt32 = 0
            length = UInt32(MemoryLayout<UInt32>.size)
            addr.mSelector = kAudioProcessPropertyIsRunningInput
            if AudioObjectGetPropertyData(client,&addr,0,nil,&length,&active) != noErr { unknown = true }
            else if active != 0 { return (seen,true) }
        }
        return (seen, unknown ? nil : false)
    }
    static func attribute(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var val: CFTypeRef?
        return AXUIElementCopyAttributeValue(el,name as CFString,&val) == .success ? val : nil
    }
    static func kids(_ el: AXUIElement) -> [AXUIElement] {
        attribute(el,kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    static func label(_ el: AXUIElement) -> String {
        (attribute(el,kAXTitleAttribute) as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
    }
    // Inspect only short control labels and known status messages in Skydive's own UI.
    // Never inspect the user’s draft or retain arbitrary text.
    static func indicators(_ root: AXUIElement) -> (String, TaskActivity) {
        var remaining = 65
        var complete = true
        var composer = false
        var found = Set<String>()
        // Optional attributes (such as button help) can legitimately be absent.
        // A timeout reading a sibling can hide a busy label, even if we found
        // the voice button. Keep the voice hints, but report an incomplete work status.
        func read(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
            var value: CFTypeRef?
            switch AXUIElementCopyAttributeValue(element, key as CFString, &value) {
            case .success: return value
            case .attributeUnsupported, .noValue: return nil
            default: complete = false; return nil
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
        func scan(_ node: AXUIElement, _ depth: Int) {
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
            for child in read(node,kAXChildrenAttribute) as? [AXUIElement] ?? [] where remaining > 0 {
                scan(child,depth + 1)
            }
        }
        for window in read(root,kAXWindowsAttribute) as? [AXUIElement] ?? [] { scan(window,0) }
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
            let result = AXUIElementPerformAction(item,kAXPressAction as CFString)
            if result == .success { return .sent }
            return result == .cannotComplete ? .timeout : .error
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
            let result = AXUIElementPerformAction(taskStop, kAXPressAction as CFString)
            if result == .success { return .sent }
            return result == .cannotComplete ? .timeout : .error
        }
    }
    static func inspect() -> Snapshot {
        guard let app = running else { return Snapshot(reading:Reading(note:"Skydive is closed.")) }
        let pid = app.processIdentifier
        var flags = [input(pid)]
        for agent in NSRunningApplication.runningApplications(withBundleIdentifier:"com.openai.sky.dive.agent") {
            flags.append(input(agent.processIdentifier))
        }
        let (clients,extra) = familyInput()
        if clients > 0 { flags.append(extra) }
        let mic: Bool? = flags.contains(true) ? true : (flags.contains(nil) ? nil : false)
        let state = mic.map { $0 ? "active" : "idle" } ?? "unverified"
        var snap = Snapshot(reading:Reading(open:true,input:mic,note:"Skydive is open · Input \(state)"),pid:pid)
        guard AXIsProcessTrusted() else {
            snap.reading.note += " · Accessibility needed"
            return snap
        }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.35)
        guard let bar = attribute(root,kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let session = kids(bar as! AXUIElement).first(where:{label($0) == "Session"}),
              let menu = kids(session).first else {
            snap.reading.note += " · Session menu unavailable"
            return snap
        }
        var hints = [String]()
        var sawTaskCommand = false
        for item in kids(menu) {
            let title = label(item)
            guard !title.isEmpty else { continue }
            let enabled = attribute(item,kAXEnabledAttribute) as? Bool
            if title == "Stop Skydive" {
                // The composer can expose an enabled button even when the menu
                // disables this command. Never target that button or duplicates.
                snap.reading.taskStopEnabled = sawTaskCommand ? nil : enabled
                snap.taskStop = snap.reading.taskStopEnabled == true ? item : nil
                sawTaskCommand = true
                continue
            }
            if enabled == true {
                if start.contains(title) { snap.begin = item; hints.append(title) }
                if stop.contains(title) { snap.end = item; hints.append(title) }
                if title.contains("Mute") || title.contains("Unmute") { hints.append(title) }
            }
        }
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
        snap.reading.note = (hints.isEmpty ? "No enabled voice command" : hints.joined(separator:" / ")) + " · Core Audio: " + state
        return snap
    }
}
