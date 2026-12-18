import AppKit

/// A small DiveKey badge beside Skydive's floating panel, for when the menu
/// bar icon is hidden behind the notch. It follows the panel, hides when the
/// panel is gone and opens DiveKey when clicked. It never takes focus.
final class FloatingStatus {
    struct Look: Equatable {
        var symbol: String? // nil draws the DiveKey mark.
        var filled: Bool
        var tint: NSColor
        var summary: String
    }

    var onClick: (() -> Void)? {
        get { badge.onClick }
        set { badge.onClick = newValue }
    }
    var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            if enabled { stale = true; check() } else { stop() }
        }
    }

    private let window: NSPanel
    private let badge = Badge(frame: NSRect(x: 0, y: 0, width: SkydivePanel.badgeSize, height: SkydivePanel.badgeSize))
    private let queue = DispatchQueue(label: "app.divekey.floating-status", qos: .utility)
    private var location: SkydivePanel.Location?
    private var look: Look?
    private var timer: Timer?
    private var searching = false
    // Look again over Accessibility at the next check, even if the launcher
    // window kept its bounds. The panel inside can change size on its own.
    private var stale = true
    private var misses = 0

    init() {
        window = NSPanel(contentRect: badge.frame, styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: true)
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = true
        window.canHide = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.allowsToolTipsWhenApplicationIsInactive = true
        window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.contentView = badge
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.stale = true
            self?.check()
        }
        // While Skydive is closed nothing polls. Its launch wakes the check.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard let self, app?.bundleIdentifier == Sky.bundle else { return }
                self.stale = true
                self.misses = 0
                self.schedule(note.name == NSWorkspace.didLaunchApplicationNotification ? 1 : 0.1)
            }
        }
    }

    /// The badge's frame in screen coordinates while it is on screen, for
    /// anchoring other small windows to it.
    var visibleFrame: NSRect? { window.isVisible ? window.frame : nil }

    func show(_ next: Look) {
        guard next != look else { return }
        look = next
        badge.show(next)
        place()
        // Skydive's panel can change size when voice starts or stops.
        stale = true
        schedule(0.3)
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        location = nil
        stale = true
        misses = 0
        window.orderOut(nil)
    }

    /// The window server knows where the launcher window is without asking
    /// Skydive, so the check every two seconds is cheap. Accessibility reads
    /// happen only when the window appears, moves or changes size, or when
    /// DiveKey's status changes.
    private func check() {
        guard enabled else { return }
        guard let pid = Sky.running?.processIdentifier else {
            timer?.invalidate()
            location = nil
            window.orderOut(nil)
            return
        }
        if !stale, let location, SkydivePanel.bounds(of: location.window) == location.bounds {
            schedule(2)
            return
        }
        guard !searching else { return }
        searching = true
        queue.async { [weak self] in
            let found = SkydivePanel.locate(pid)
            DispatchQueue.main.async {
                guard let self else { return }
                self.searching = false
                guard self.enabled else { return }
                let moved = found != self.location
                self.location = found
                self.stale = moved
                self.misses = found == nil ? self.misses + 1 : 0
                self.place()
                // Follow a drag or an animation closely until it settles. Look
                // for a missing panel less and less often, up to every 10 s.
                self.schedule(found == nil ? min(10, Double(1 << min(self.misses, 4))) : (moved ? 0.15 : 2))
            }
        }
    }

    private func schedule(_ delay: TimeInterval) {
        guard enabled else { return }
        timer?.invalidate()
        let next = Timer(timeInterval: delay, repeats: false) { [weak self] _ in self?.check() }
        next.tolerance = delay * 0.25
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    private func place() {
        guard enabled, let location, look != nil,
              let primary = NSScreen.screens.first?.frame.height else {
            window.orderOut(nil)
            return
        }
        let frame = SkydivePanel.badgeFrame(beside: location.panel, primaryHeight: primary,
                                            screens: NSScreen.screens.map(\.frame))
        // Stay just above Skydive's panel so its backdrop never covers the badge.
        let layer = min(max(location.layer + 1, NSWindow.Level.statusBar.rawValue), NSWindow.Level(rawValue: 200).rawValue)
        if window.level.rawValue != layer { window.level = NSWindow.Level(rawValue: layer) }
        if window.frame != frame { window.setFrame(frame, display: true) }
        if !window.isVisible { window.orderFrontRegardless() }
    }
}

/// A dark circle with the DiveKey mark or a status symbol, tinted like the
/// menu bar icon.
private final class Badge: NSView {
    var onClick: (() -> Void)?
    private let image = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = frame.width / 2
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.85).cgColor
        layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        layer?.borderWidth = 0.5
        image.imageScaling = .scaleProportionallyUpOrDown
        image.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        image.frame = bounds.insetBy(dx: 6, dy: 6)
        addSubview(image)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ look: FloatingStatus.Look) {
        image.image = look.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            ?? (look.filled ? DiveKeyIcon.armed : DiveKeyIcon.idle)
        image.contentTintColor = look.tint
        toolTip = look.summary + " · Click to open DiveKey"
        setAccessibilityLabel(look.summary)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func accessibilityPerformPress() -> Bool { onClick?(); return onClick != nil }
}
