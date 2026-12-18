import AppKit
import ApplicationServices

/// Finds Skydive's floating panel so DiveKey's status badge can sit beside it.
/// Reads only window titles, element roles and frames over Accessibility,
/// never text, and window bounds from the window server.
enum SkydivePanel {
    static let windowTitle = "Skydive Launcher"
    static let badgeSize: CGFloat = 28
    static let gap: CGFloat = 6

    /// Where the panel is, in window server coordinates: the origin is the top
    /// left of the primary screen and y grows downward.
    struct Location: Equatable {
        var window: CGWindowID
        var bounds: CGRect // The whole launcher window, mostly transparent.
        var panel: CGRect  // The visible panel inside it.
        var layer: Int
    }

    /// The visible panel inside Skydive's launcher window: the first group,
    /// breadth first, that directly holds a button. The window around it is
    /// larger and mostly transparent.
    static func panel<Node: SkydiveNode>(in app: Node) -> (window: CGRect, panel: CGRect)? {
        guard case .found(let list) = app.lookup(kAXWindowsAttribute), let windows = list as? [Node] else { return nil }
        for window in windows {
            guard case .found(let title) = window.lookup(kAXTitleAttribute), title as? String == windowTitle,
                  let outer = frame(window) else { continue }
            var queue = children(window).map { ($0, 1) }
            var budget = 40
            while !queue.isEmpty, budget > 0 {
                let (node, depth) = queue.removeFirst()
                budget -= 1
                let kids = children(node)
                let holdsButton = kids.contains {
                    if case .found(let role) = $0.lookup(kAXRoleAttribute) { return role as? String == kAXButtonRole }
                    return false
                }
                if holdsButton, let inner = frame(node), outer.insetBy(dx: -1, dy: -1).contains(inner) {
                    return (outer, inner)
                }
                if depth < 6 { queue += kids.map { ($0, depth + 1) } }
            }
        }
        return nil
    }

    private static func children<Node: SkydiveNode>(_ node: Node) -> [Node] {
        guard case .found(let value) = node.lookup(kAXChildrenAttribute) else { return [] }
        return value as? [Node] ?? []
    }

    static func frame<Node: SkydiveNode>(_ node: Node) -> CGRect? {
        guard case .found(let position) = node.lookup(kAXPositionAttribute),
              case .found(let size) = node.lookup(kAXSizeAttribute),
              CFGetTypeID(position as CFTypeRef) == AXValueGetTypeID(),
              CFGetTypeID(size as CFTypeRef) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &extent),
              origin.x.isFinite, origin.y.isFinite, extent.width > 0, extent.height > 0,
              extent.width.isFinite, extent.height.isFinite else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    /// The on-screen Skydive window with these bounds, from a window server list.
    static func match(_ bounds: CGRect, pid: pid_t, in windows: [[String: Any]]) -> (id: CGWindowID, layer: Int)? {
        func number(_ info: [String: Any], _ key: CFString) -> NSNumber? { info[key as String] as? NSNumber }
        for info in windows {
            guard number(info, kCGWindowOwnerPID)?.int32Value == pid,
                  number(info, kCGWindowIsOnscreen)?.boolValue ?? true,
                  number(info, kCGWindowAlpha)?.doubleValue ?? 1 > 0,
                  let id = number(info, kCGWindowNumber)?.uint32Value,
                  let raw = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: raw),
                  abs(rect.minX - bounds.minX) < 1, abs(rect.minY - bounds.minY) < 1,
                  abs(rect.width - bounds.width) < 1, abs(rect.height - bounds.height) < 1 else { continue }
            return (id, number(info, kCGWindowLayer)?.intValue ?? 0)
        }
        return nil
    }

    /// Finds the panel of a running Skydive. Call off the main thread: each
    /// Accessibility read can wait up to Sky.readTimeout.
    static func locate(_ pid: pid_t) -> Location? {
        guard AXIsProcessTrusted() else { return nil }
        let app = Sky.bounded(AXUIElementCreateApplication(pid))
        guard let found = panel(in: app),
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let window = match(found.window, pid: pid, in: windows) else { return nil }
        return Location(window: window.id, bounds: found.window, panel: found.panel, layer: window.layer)
    }

    /// The current bounds of one window, or nil once it is off screen. Cheap:
    /// the window server answers without asking Skydive.
    static func bounds(of window: CGWindowID) -> CGRect? {
        var id = UnsafeRawPointer(bitPattern: UInt(window))
        guard let ids = CFArrayCreate(kCFAllocatorDefault, &id, 1, nil),
              let info = (CGWindowListCreateDescriptionFromArray(ids) as? [[String: Any]])?.first,
              (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue == true,
              (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0,
              let raw = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: raw)
    }

    /// The badge's frame in AppKit screen coordinates (origin at the bottom
    /// left of the primary screen): beside the panel's right end, vertically
    /// centered, or beside its left end when the right side runs off screen.
    static func badgeFrame(beside panel: CGRect, primaryHeight: CGFloat, screens: [CGRect]) -> CGRect {
        let flipped = CGRect(x: panel.minX, y: primaryHeight - panel.maxY, width: panel.width, height: panel.height)
        let y = (flipped.midY - badgeSize / 2).rounded()
        var x = (flipped.maxX + gap).rounded()
        let screen = screens.first { $0.contains(CGPoint(x: flipped.midX, y: flipped.midY)) }
            ?? screens.first { $0.intersects(flipped) }
        if let screen, x + badgeSize > screen.maxX {
            x = (flipped.minX - gap - badgeSize).rounded()
        }
        return CGRect(x: x, y: y, width: badgeSize, height: badgeSize)
    }
}
