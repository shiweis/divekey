import AppKit

/// One 18-point drawing for the menu bar and the app icon. The three
/// rounded waveform bars become cutouts when the stem controls are armed.
enum DiveKeyIcon {
    static let idle = template(filled: false)
    static let armed = template(filled: true)

    private static func template(filled: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            mark(filled: filled).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "DiveKey"
        return image
    }

    static func mark(filled: Bool) -> NSBezierPath {
        let path = NSBezierPath()
        path.windingRule = .evenOdd
        func letter(inset: CGFloat) {
            let radius = 8 - inset
            let corner = max(0.75, 2.5 - inset)
            let left = 1 + inset
            path.move(to: NSPoint(x: left + corner, y: 9 - radius))
            path.appendArc(withCenter: NSPoint(x: 9, y: 9), radius: radius,
                           startAngle: -90, endAngle: 90)
            path.appendArc(withCenter: NSPoint(x: left + corner, y: 9 + radius - corner),
                           radius: corner, startAngle: 90, endAngle: 180)
            path.appendArc(withCenter: NSPoint(x: left + corner, y: 9 - radius + corner),
                           radius: corner, startAngle: 180, endAngle: 270)
            path.close()
        }
        letter(inset: 0)
        if !filled { letter(inset: 1.75) }
        for (x, height) in [(5.5, 4.5), (8.75, 8.5), (12.0, 5.5)] {
            let bar = NSRect(x: x - 0.9, y: 9 - height / 2, width: 1.8, height: height)
            path.appendRoundedRect(bar, xRadius: 0.9, yRadius: 0.9)
        }
        return path
    }
}
