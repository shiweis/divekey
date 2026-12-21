import AppKit

/// Finds the window of the app a squeeze dictates into, so DiveKey's status
/// badge can sit on it. Reads only window bounds from the window server:
/// no Accessibility, no titles and no window contents.
enum AppWindow {
    /// Smaller windows are tooltips, menus and other helpers.
    static let smallest: CGFloat = 200
    /// The badge's middle sits this far above the window's bottom edge, about
    /// level with the message box of a chat app.
    static let lift: CGFloat = 44
    static let inset: CGFloat = 12

    /// The app's frontmost ordinary window. The window server lists windows
    /// front to back.
    static func front(of pid: pid_t, in windows: [[String: Any]]) -> SkydivePanel.Location? {
        func number(_ info: [String: Any], _ key: CFString) -> NSNumber? { info[key as String] as? NSNumber }
        for info in windows {
            guard number(info, kCGWindowOwnerPID)?.int32Value == pid,
                  number(info, kCGWindowLayer)?.intValue == 0,
                  number(info, kCGWindowIsOnscreen)?.boolValue ?? true,
                  number(info, kCGWindowAlpha)?.doubleValue ?? 1 > 0,
                  let id = number(info, kCGWindowNumber)?.uint32Value,
                  let raw = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: raw),
                  rect.width >= smallest, rect.height >= smallest else { continue }
            return SkydivePanel.Location(window: id, bounds: rect, panel: rect, layer: 0)
        }
        return nil
    }

    static func locate(_ pid: pid_t) -> SkydivePanel.Location? {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        return front(of: pid, in: windows)
    }

    /// The badge's frame in AppKit screen coordinates: just outside the
    /// window's lower right edge, outside its lower left edge when the right
    /// side has no room, or inside the lower right corner when the window
    /// fills the screen. `screens` are the usable areas, without the menu
    /// bar and the Dock.
    static func badgeFrame(on window: CGRect, primaryHeight: CGFloat, screens: [CGRect]) -> CGRect {
        let size = SkydivePanel.badgeSize, gap = SkydivePanel.gap
        let flipped = CGRect(x: window.minX, y: primaryHeight - window.maxY, width: window.width, height: window.height)
        let y = (flipped.minY + min(lift, flipped.height / 2) - size / 2).rounded()
        var x = (flipped.maxX + gap).rounded()
        let screen = screens.first { $0.contains(CGPoint(x: flipped.midX, y: flipped.midY)) }
            ?? screens.first { $0.intersects(flipped) }
        if let screen, x + size > screen.maxX {
            x = (flipped.minX - gap - size).rounded()
            if x < screen.minX { x = (min(flipped.maxX, screen.maxX) - inset - size).rounded() }
        }
        return CGRect(x: x, y: y, width: size, height: size)
    }
}
