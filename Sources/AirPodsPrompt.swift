import AppKit

/// Asks whether to turn on AirPods controls when AirPods or other Bluetooth
/// headphones connect. A small panel under an anchor such as the menu bar
/// icon, or in the top right corner without one. It never takes focus from
/// the app in front, and DiveKey closes it once the question no longer applies.
final class AirPodsPrompt: NSObject {
    enum Answer { case turnOn, notNow, never }
    /// Other headphones get their own words: "squeeze" only fits AirPods.
    static func text(airPods: Bool) -> (title: String, message: String) {
        airPods ? ("AirPods connected", "Turn on AirPods controls? Your squeezes will go to Skydive instead of your music.")
            : ("Headphones connected",
               "Turn on AirPods controls? Their play/pause button will go to Skydive instead of your music.")
    }
    private var title = ""
    private var message = ""
    private static let width: CGFloat = 340
    private static let inset: CGFloat = 16
    private var panel: NSPanel?
    private var reply: ((Answer) -> Void)?
    var isShown: Bool { panel != nil }

    /// `anchor` is a visible rectangle in screen coordinates.
    func show(below anchor: NSRect?, airPods: Bool, reply: @escaping (Answer) -> Void) {
        close()
        self.reply = reply
        (title, message) = Self.text(airPods: airPods)
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 100),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .utilityWindow
        let content = makeContent()
        panel.contentView = content
        panel.setContentSize(content.fittingSize)
        panel.setAccessibilityLabel(title)
        place(panel, below: anchor)
        panel.orderFrontRegardless()
        self.panel = panel
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: title + ". " + message,
            .priority: NSAccessibilityPriorityLevel.high.rawValue
        ])
    }

    func close() {
        reply = nil
        panel?.orderOut(nil)
        panel = nil
    }

    @objc private func accept() { answer(.turnOn) }
    @objc private func postpone() { answer(.notNow) }
    @objc private func stopAsking() { answer(.never) }

    private func answer(_ choice: Answer) {
        let reply = self.reply
        close()
        reply?(choice)
    }

    func makeContent() -> NSView {
        let inner = Self.width - 2 * Self.inset
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        let body = NSTextField(wrappingLabelWithString: message)
        body.font = .systemFont(ofSize: 12)
        body.textColor = .secondaryLabelColor
        body.preferredMaxLayoutWidth = inner - 48
        let text = NSStackView(views: [heading, body])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        let top = NSStackView(views: [icon, text])
        top.alignment = .top
        top.spacing = 12

        let never = button("Don’t ask again", #selector(stopAsking))
        let later = button("Not now", #selector(postpone))
        later.keyEquivalent = "\u{1b}"
        let turnOn = button("Turn on", #selector(accept))
        turnOn.keyEquivalent = "\r"
        turnOn.bezelColor = .controlAccentColor
        let gap = NSView()
        gap.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [never, gap, later, turnOn])
        buttons.spacing = 8

        let stack = NSStackView(views: [top, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: Self.inset, left: Self.inset, bottom: Self.inset, right: Self.inset)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let background = NSVisualEffectView()
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        background.maskImage = Self.rounded(12)
        background.addSubview(stack)
        for view in [icon, body, buttons] as [NSView] { view.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 36),
            icon.heightAnchor.constraint(equalToConstant: 36),
            body.widthAnchor.constraint(equalToConstant: inner - 48),
            buttons.widthAnchor.constraint(equalToConstant: inner),
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.widthAnchor.constraint(equalToConstant: Self.width)
        ])
        return background
    }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        let button = FirstClickButton(title: title, target: self, action: action)
        button.bezelStyle = .push
        return button
    }

    /// Under the anchor, kept on its screen. Without one, in the top right
    /// corner of the screen with the menu bar, where notifications appear.
    private func place(_ panel: NSPanel, below anchor: NSRect?) {
        let size = panel.frame.size
        if let anchor, let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchor) }) {
            let frame = screen.visibleFrame
            let x = min(max(anchor.midX - size.width / 2, frame.minX + 8), frame.maxX - size.width - 8)
            let top = min(anchor.minY - 6, frame.maxY - 6)
            panel.setFrameTopLeftPoint(NSPoint(x: x, y: max(top, frame.minY + size.height)))
        } else if let frame = (NSScreen.screens.first ?? NSScreen.main)?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: frame.maxX - size.width - 12, y: frame.maxY - 12))
        }
    }

    /// The menu bar icon's frame on screen, or nil when macOS hides it: with
    /// the menu bar hidden, or behind the camera notch when the menu bar is
    /// full.
    static func visibleFrame(of item: NSStatusItem?) -> NSRect? {
        guard let button = item?.button, let window = button.window, let screen = window.screen,
              window.isVisible, window.occlusionState.contains(.visible) else { return nil }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        let shown = shows(frame, on: screen.frame, besideNotch: screen.auxiliaryTopLeftArea.flatMap { left in
            screen.auxiliaryTopRightArea.map { (left: left.width, right: $0.width) }
        })
        return shown ? frame : nil
    }

    /// Menu bar items show only on the screen and beside the notch. The
    /// notch's edges follow from the widths of the clear areas on either side.
    static func shows(_ icon: NSRect, on screen: NSRect, besideNotch clear: (left: CGFloat, right: CGFloat)?) -> Bool {
        guard !icon.isEmpty, screen.contains(icon) else { return false }
        guard let clear else { return true }
        return icon.maxX <= screen.minX + clear.left || icon.minX >= screen.maxX - clear.right
    }

    private static func rounded(_ radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// The app in front keeps focus, so the first click must act.
private final class FirstClickButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
