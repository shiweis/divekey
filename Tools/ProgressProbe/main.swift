import AppKit
import ApplicationServices

let args = CommandLine.arguments
guard args.count == 2, let seconds = Int(args[1]), (1...300).contains(seconds) else {
    print("Usage: progress-probe SECONDS (1...300)")
    exit(2)
}
let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.sky.dive")
guard AXIsProcessTrusted(), apps.count == 1, let app = apps.first else {
    print("Open one copy of Skydive and check Accessibility access.")
    exit(1)
}

let root = AXUIElementCreateApplication(app.processIdentifier)
AXUIElementSetMessagingTimeout(root, 0.18)
func uptime() -> Double { ProcessInfo.processInfo.systemUptime }

func read(_ element: AXUIElement, _ key: String, onError: () -> Void = {}) -> CFTypeRef? {
    var result: CFTypeRef?
    switch AXUIElementCopyAttributeValue(element, key as CFString, &result) {
    case .success: return result
    case .attributeUnsupported, .noValue: return nil
    default:
        onError()
        return nil
    }
}

func menu() -> SessionMenu {
    // Title reads are limited to the menu bar and Session menu items.
    func title(_ item: AXUIElement) -> String {
        (read(item, kAXTitleAttribute) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    func children(_ item: AXUIElement) -> [AXUIElement] {
        read(item, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    var status = SessionMenu()
    guard let bar = read(root, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID(),
        let group = children(bar as! AXUIElement).first(where: { title($0) == "Session" }),
        let session = children(group).first
    else { return status }
    for item in children(session) {
        status.observe(title(item), enabled: read(item, kAXEnabledAttribute) as? Bool)
    }
    return status
}

func scan() -> Sample {
    var sample = Sample()
    var budget = 160
    var readFailed = false
    let until = uptime() + 0.34
    func attribute(_ el: AXUIElement, _ key: String) -> CFTypeRef? {
        read(el, key) { readFailed = true }
    }
    func size(_ el: AXUIElement) -> Size? {
        var value = CGSize.zero
        guard let raw = attribute(el, kAXSizeAttribute), CFGetTypeID(raw) == AXValueGetTypeID(),
            AXValueGetValue(raw as! AXValue, .cgSize, &value),
            let w = Int(exactly: value.width.rounded()), let h = Int(exactly: value.height.rounded())
        else { return nil }
        return Size(width: w, height: h)
    }
    func extent(_ el: AXUIElement) -> TextExtent {
        var range = CFRange()
        let bounds = size(el)
        if let raw = attribute(el, kAXVisibleCharacterRangeAttribute), CFGetTypeID(raw) == AXValueGetTypeID(),
            AXValueGetValue(raw as! AXValue, .cfRange, &range), range.location >= 0, range.length >= 0
        {
            return TextExtent(size: bounds, location: range.location, length: range.length)
        }
        let count = attribute(el, kAXNumberOfCharactersAttribute) as? Int
        return TextExtent(size: bounds, length: count)
    }
    func visit(_ el: AXUIElement, _ depth: Int) {
        guard depth < 14, let role = attribute(el, kAXRoleAttribute) as? String else {
            sample.partial = true
            return
        }
        budget -= 1
        if [kAXTextAreaRole, kAXTextFieldRole, "AXWebArea", "AXComboBox", "AXSearchField"].contains(role) {
            sample.fields += 1
            return
        }
        if attribute(el, "AXElementBusy") as? Bool == true { sample.busy = true }
        switch role {
        case "AXProgressIndicator", "AXBusyIndicator":
            sample.progress = true
            return
        case kAXStaticTextRole:
            sample.text.append(extent(el))
            return
        case kAXWindowRole: sample.windows.append(size(el))
        case kAXScrollAreaRole: sample.scrolls.append(size(el))
        case kAXGroupRole: sample.groups.append(size(el))
        case kAXButtonRole, kAXCheckBoxRole:
            sample.controls.append(size(el))
            return
        default: sample.others += 1
        }
        visitAll(attribute(el, kAXChildrenAttribute) as? [AXUIElement] ?? [], depth + 1)
    }
    func visitAll(_ elements: [AXUIElement], _ depth: Int) {
        for el in elements {
            guard budget > 0, uptime() < until else {
                sample.partial = true
                return
            }
            visit(el, depth)
        }
    }
    guard let windows = attribute(root, kAXWindowsAttribute) as? [AXUIElement], !windows.isEmpty else {
        return Sample(partial: true)
    }
    visitAll(windows, 0)
    sample.partial = sample.partial || readFailed || uptime() > until
    return sample
}

// Notifications are optional. Inspect the role only, never the changed value.
var observer: AXObserver?
var events = Set<String>()
let created = AXObserverCreate(
    app.processIdentifier,
    { _, el, notification, _ in
        switch notification as String {
        case kAXValueChangedNotification:
            if read(el, kAXRoleAttribute) as? String == kAXStaticTextRole { events.insert("text-event") }
        case kAXLayoutChangedNotification: events.insert("layout-event")
        case kAXResizedNotification: events.insert("resize-event")
        case kAXCreatedNotification: events.insert("create-event")
        default: break
        }
    }, &observer)
if created == .success, let observer {
    CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
    let names = [
        kAXValueChangedNotification, kAXLayoutChangedNotification, kAXResizedNotification, kAXCreatedNotification,
    ]
    let watched = names.filter { AXObserverAddNotification(observer, root, $0 as CFString, nil) == .success }
    print("Subscribed", watched.isEmpty ? "none" : watched.joined(separator: ","))
} else {
    print("Subscribed none")
}

let origin = uptime()
var previous: Sample?
while uptime() - origin < Double(seconds), !app.isTerminated {
    autoreleasepool {
        let status = menu()
        let row = scan()
        let flags = events.union(row.changes(since: previous)).sorted()
        events.removeAll()
        print(
            String(format: "%.3f", uptime() - origin), status.summary, row.summary,
            flags.isEmpty ? "-" : flags.joined(separator: ","))
        fflush(stdout)
        previous = row
    }
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.24))
}
