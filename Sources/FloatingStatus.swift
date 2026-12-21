import AppKit

/// A small DiveKey badge beside Skydive's floating panel, for when the menu
/// bar icon is hidden behind the notch. It follows the panel, hides when the
/// panel is gone and opens DiveKey when clicked. It never takes focus.
///
/// When a squeeze dictates into the app in front, the badge sits on that
/// app's window instead, so it shows where the squeeze goes.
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

    /// Whether a squeeze starts dictation in the app in front, when that app
    /// has its own dictation.
    var followsApps = false {
        didSet { if followsApps != oldValue { retarget() } }
    }
    /// The app DiveKey is dictating into, whichever app is in front.
    var dictating: pid_t? {
        didSet { if dictating != oldValue { retarget() } }
    }

    /// What the badge sits beside.
    private enum Anchor: Equatable {
        case skydive(pid_t)
        case app(pid_t)
    }
    private var wanted: Anchor? {
        if let dictating { return .app(dictating) }
        if followsApps, let front = ActiveApp.front, DictationApp.matching(front.bundle) != nil {
            return .app(front.pid)
        }
        return Sky.running.map { .skydive($0.processIdentifier) }
    }
    /// The anchor `location` belongs to.
    private var anchor: Anchor?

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
    // Skydive's panel can change shape while its window stays the same, for
    // example around "Heard you" after a stop, so one read can catch a
    // passing shape. Read it again every second for a while after DiveKey's
    // status changes, and every ten seconds after that.
    private static let settleTime = 8.0
    private static let settleInterval = 1.0
    private static let refreshInterval = 10.0
    private var settleUntil = -Double.infinity
    private var lastRead = -Double.infinity
    private var uptime: Double { ProcessInfo.processInfo.systemUptime }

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
        // While Skydive is closed nothing polls. Its launch wakes the check,
        // and so does any app coming to the front while squeezes dictate.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard let self else { return }
                let activated = note.name == NSWorkspace.didActivateApplicationNotification
                guard app?.bundleIdentifier == Sky.bundle || (activated && self.followsApps) else { return }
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
        settleUntil = uptime + Self.settleTime
        schedule(0.3)
    }

    private func retarget() {
        guard enabled else { return }
        stale = true
        misses = 0
        check()
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        location = nil
        anchor = nil
        stale = true
        misses = 0
        window.orderOut(nil)
    }

    /// The window server knows where the launcher window is without asking
    /// Skydive, so the check every two seconds is cheap. Accessibility reads
    /// happen when the window appears, moves or changes size, for a few
    /// seconds after DiveKey's status changes, and every ten seconds to catch
    /// a panel that changed shape inside an unchanged window. An app's window
    /// comes from the window server alone, so each check looks for it again:
    /// its front window can change.
    private func check() {
        guard enabled else { return }
        guard let target = wanted else {
            timer?.invalidate()
            location = nil
            anchor = nil
            window.orderOut(nil)
            return
        }
        if target != anchor {
            anchor = target
            location = nil
            stale = true
            window.orderOut(nil)
        }
        let settling = uptime < settleUntil
        if case .skydive = target, !stale, let location,
           SkydivePanel.bounds(of: location.window) == location.bounds,
           uptime - lastRead < (settling ? Self.settleInterval : Self.refreshInterval) * 0.9 {
            schedule(settling ? Self.settleInterval : 2)
            return
        }
        guard !searching else { return }
        searching = true
        queue.async { [weak self] in
            let found: SkydivePanel.Location?
            switch target {
            case .skydive(let pid): found = SkydivePanel.locate(pid)
            case .app(let pid): found = AppWindow.locate(pid)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.searching = false
                guard self.enabled else { return }
                // The target changed while this search ran.
                guard target == self.anchor else { self.check(); return }
                self.lastRead = self.uptime
                let moved = found != self.location
                self.location = found
                self.stale = moved
                self.misses = found == nil ? self.misses + 1 : 0
                self.place()
                // Follow a drag or an animation closely until it settles. Look
                // for a missing panel less and less often, up to every 10 s.
                // An app's window costs no Accessibility read, so keep to 2 s.
                var wait = min(10, Double(1 << min(self.misses, 4)))
                if case .app = target { wait = min(wait, 2) }
                let calm = self.uptime < self.settleUntil ? Self.settleInterval : 2
                self.schedule(found == nil ? wait : (moved ? 0.15 : calm))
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
        guard enabled, let anchor, let location, look != nil,
              let primary = NSScreen.screens.first?.frame.height else {
            window.orderOut(nil)
            return
        }
        let frame: NSRect
        switch anchor {
        case .skydive:
            frame = SkydivePanel.badgeFrame(beside: location.panel, primaryHeight: primary,
                                                screens: NSScreen.screens.map(\.frame))
        case .app:
            frame = AppWindow.badgeFrame(on: location.panel, primaryHeight: primary,
                                         screens: NSScreen.screens.map(\.visibleFrame))
        }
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
