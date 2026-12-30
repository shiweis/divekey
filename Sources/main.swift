import AppKit
import ApplicationServices
import ServiceManagement
import Darwin

private func footprint() -> String {
    var data = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue:data) / 4)
    let result = withUnsafeMutablePointer(to:&data) { pointer in
        pointer.withMemoryRebound(to:integer_t.self,capacity:Int(count)) {
            task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&count)
        }
    }
    return result == KERN_SUCCESS ? String(format:"%.1f MiB",Double(data.phys_footprint)/1048576) : "unknown memory"
}

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let c = Controller()
    var item: NSStatusItem!
    let panel = NSWindow(contentRect: Dashboard.boundsRect,
                         styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
    private let ui = Dashboard(frame: Dashboard.boundsRect)
    private var stopDeviceUpdates: (() -> Void)?
    let cues = Cues()
    let updates = Updates()
    private let prompt = AirPodsPrompt()
    private var connections: AirPodsConnections?
    let floating = FloatingStatus()
    private let receiver = DJIReceiver()
    private var micAccessWatch = 0
    private var updateReminder: NSTitlebarAccessoryViewController?
    private var previewID = 0
    var measuring = false
    private var accessWatch = 0
    private var eventsWindow: NSWindow?
    private var eventsView: NSTextView?
    // Track actual closes. Hidden and minimized windows still belong in ⌘Tab.
    private var openWindows = Set<NSWindow>()
    var pendingQuit = false
    let prefs = UserDefaults.standard
    // Each pause ends with its own notification. Hands-free rearms only once
    // none is left, so it never comes back at the lock screen.
    private var pauses = Set<String>()
    private let pauseEvents: [String: (begin: Notification.Name, end: Notification.Name)] = [
        "sleep": (NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
        "display": (NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
        "session": (NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification),
        "lock": (Notification.Name("com.apple.screenIsLocked"), Notification.Name("com.apple.screenIsUnlocked"))
    ]

    func applicationDidFinishLaunching(_ notification: Notification) {
        let launchedAtLogin = NSAppleEventManager.shared().currentAppleEvent?
            .paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        installMenus()
        item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        item.button?.target = self
        item.button?.action = #selector(present)
        panel.title = "DiveKey"
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.contentView = ui
        // Defaults for a first launch. Saved choices always win.
        prefs.register(defaults: ["lowerAudio": true, "resumeOnReturn": true, "askOnConnect": true, "floatingStatus": true,
                                  "sendDictation": true,
                                  "dimmingStrength": DimmingStrength.medium.rawValue,
                                  "stemMode": StemMode.standard.rawValue])
        prefs.removeObject(forKey: "live") // Dry run is never remembered.
        c.setStemMode(StemMode.saved(prefs.string(forKey: "stemMode")))
        c.squeezeTarget = SqueezeTarget.saved(prefs.string(forKey: "squeezeTarget"))
        c.sendDictation = prefs.bool(forKey: "sendDictation")
        c.resumeOnReturn = prefs.bool(forKey: "resumeOnReturn")
        c.askOnConnect = prefs.bool(forKey: "askOnConnect")
        c.lowerAudio = prefs.bool(forKey: "lowerAudio")
        if let choice = prefs.string(forKey: "dimmingStrength").flatMap(DimmingStrength.init(rawValue:)) {
            c.dimmingStrength = choice
        }
        c.useMacMicrophone = prefs.bool(forKey: "useMacMicrophone")
        c.taskLimit = TaskLimit.load(from: prefs)
        ui.configure(self)
        ui.sound.state = prefs.bool(forKey: "silent") ? .off : .on
        ui.login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        ui.floating.state = prefs.bool(forKey: "floatingStatus") ? .on : .off
        floating.onClick = { [weak self] in self?.present() }
        floating.enabled = ui.floating.state == .on
        panel.center()
        c.update = { [weak self] in self?.render(); self?.reviewPrompt() }
        c.eventsChanged = { [weak self] in self?.refreshEvents() }
        c.show = { [weak self] in self?.present() }
        c.cuesEnabled = { [weak self] in self?.ui.sound.state == .on }
        c.sound = { [weak self] name in self?.play(name) ?? 0 }
        c.onExit = { [weak self] in if self?.pendingQuit == true { self?.finishQuit() } }
        c.handsFreeChoiceChanged = { [weak self] on in self?.prefs.set(on, forKey: "keepHandsFree") }
        c.setup()
        receiver.onEvent = { [weak self] line in self?.c.record(line) }
        receiver.onChange = { [weak self] in self?.render() }
        receiver.onPress = { [weak self] in self?.c.micButton() }
        receiver.onUnplug = { [weak self] in self?.c.micReceiverLost() }
        if prefs.bool(forKey: "djiMicButton") { receiver.start() }
        updates.busy = { [weak self] in self?.c.hasSession == true }
        updates.onReminder = { [weak self] version in self?.showUpdateReminder(version) }
        updates.onPresent = {
            if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
            NSApp.activate()
        }
        updates.start()
        if let preset = ShortcutPreset(rawValue: prefs.string(forKey: "shortcutPreset") ?? ""), preset != .automatic {
            chooseShortcuts(preset)
        }
        c.setTest(false)
        if prefs.bool(forKey: "keepHandsFree") { c.restoreHandsFree() }
        let nc = NSWorkspace.shared.notificationCenter
        for (begin, end) in pauseEvents.values {
            let center = begin.rawValue.hasPrefix("com.apple.") ? DistributedNotificationCenter.default() : nc
            center.addObserver(self, selector: #selector(pause), name: begin, object: nil)
            center.addObserver(self, selector: #selector(unpause), name: end, object: nil)
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didActivateApplicationNotification] {
            nc.addObserver(self, selector: #selector(skydiveChanged), name: name, object: nil)
        }
        pauses = currentPauses()
        if pauses.isEmpty { c.resume("Launch") } else { c.suspend("Sleeping or locked · AirPods controls off") }
        watchConnections()
        if !launchedAtLogin {
            present()
            if c.trusted && !panel.isKeyWindow { c.check() }
        }
    }
    @objc func pause(_ note: Notification) {
        guard let key = pauseEvents.first(where: { $0.value.begin == note.name })?.key else { return }
        pauses.insert(key)
        c.suspend("Sleeping or locked · AirPods controls off")
    }
    @objc func unpause(_ note: Notification) {
        guard let key = pauseEvents.first(where: { $0.value.end == note.name })?.key else { return }
        // Any of these means the system is awake. Trust this notification for
        // its own pause, and the login session for the others: a lock whose
        // notification is late or lost still counts, and a pause whose end
        // notification never arrived doesn't.
        pauses = currentPauses().subtracting([key])
        if pauses.isEmpty { c.resume("Mac in use") }
    }
    /// Someone is using the Mac, so it is awake. This also recovers from an
    /// end notification that never arrived.
    private func confirmInUse() {
        guard !pauses.isEmpty else { return }
        pauses = currentPauses()
        if pauses.isEmpty { c.resume("Mac in use") }
    }
    /// What the login session reports now. It can't show system sleep.
    private func currentPauses() -> Set<String> {
        var found = Set<String>()
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        if session?["CGSSessionScreenIsLocked"] as? Bool == true { found.insert("lock") }
        if session?[kCGSessionOnConsoleKey as String] as? Bool == false { found.insert("session") }
        // Display sleep pauses only when every screen is asleep, as
        // screensDidSleep does. A Mac with no display never pauses for it.
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        if CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success, count > 0,
           displays.prefix(Int(count)).allSatisfy({ CGDisplayIsAsleep($0) != 0 }) {
            found.insert("display")
        }
        return found
    }
    /// Skydive opening or coming to the front can unblock a hands-free rearm.
    @objc func skydiveChanged(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        guard app?.bundleIdentifier == Sky.bundle else { return }
        confirmInUse()
        c.retryHandsFree(note.name == NSWorkspace.didLaunchApplicationNotification ? "Skydive opened" : "Skydive active")
    }
    // MARK: Asking when AirPods connect

    /// Watch for AirPods connecting only while DiveKey may ask.
    private func watchConnections() {
        guard c.askOnConnect else { connections = nil; prompt.close(); return }
        guard connections == nil else { return }
        let watch = AirPodsConnections()
        watch.connected = { [weak self] in self?.airPodsConnected() }
        watch.away = { [weak self] in self?.prompt.close() }
        if watch.start() { connections = watch }
    }
    /// Ask, never turn the controls on silently: a squeeze meant for music
    /// would start voice instead.
    private func airPodsConnected() {
        guard c.offersControls else { return }
        let airPods = StemInput.outputSaysAirPods
        c.record((airPods ? "AirPods" : "Headphones") + " connected · Asked about AirPods controls")
        prompt.show(below: promptAnchor, airPods: airPods) { [weak self] answer in self?.answerPrompt(answer) }
    }
    /// Where the prompt appears: under the status badge beside Skydive's
    /// panel while it's shown, else under the menu bar icon while it's
    /// visible, otherwise in the top right corner.
    private var promptAnchor: NSRect? { floating.visibleFrame ?? AirPodsPrompt.visibleFrame(of: item) }
    private func answerPrompt(_ answer: AirPodsPrompt.Answer) {
        switch answer {
        case .turnOn:
            c.chooseHandsFree("AirPods connected")
            // Show what the controls wait for when the person has to act.
            if c.rearmPending && (!c.trusted || Sky.running == nil || c.externalVoice) { present() }
        case .notNow:
            c.record("AirPods controls prompt · Not now")
        case .never:
            c.record("AirPods controls prompt · Don’t ask again")
            c.askOnConnect = false
            prefs.set(false, forKey: "askOnConnect")
            watchConnections()
            render()
        }
    }
    /// Close the question once it no longer applies, for example after the
    /// switch turned the controls on or the Mac locked.
    private func reviewPrompt() {
        if prompt.isShown && !c.offersControls { prompt.close() }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        present()
        return false
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        guard !openWindows.isEmpty, !pendingQuit, NSApp.modalWindow == nil else { return }
        // Let a deliberate click into Events keep that window in front.
        if let event = NSApp.currentEvent, event.type == .leftMouseDown,
           let eventsWindow, event.window === eventsWindow { return }
        if openWindows.contains(panel) {
            showSettings()
        } else {
            eventsWindow?.makeKeyAndOrderFront(nil)
        }
    }
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === panel { stopDeviceUpdates?(); stopDeviceUpdates = nil }
        openWindows.remove(window)
        if openWindows.isEmpty {
            NSApp.setActivationPolicy(.accessory)
        }
    }
    func windowDidBecomeKey(_ n:Notification) {
        confirmInUse()
        refreshLogin()
        // Pick up a permission granted, or a receiver freed, meanwhile.
        if receiver.state == .needsPermission || receiver.state == .busy { receiver.start() }
        refresh()
        if !c.hasSession && c.trusted { c.check() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool { false }
    @objc func present() {
        ui.select(.controls)
        showSettings()
        NSApp.activate()
    }
    @objc func settings() {
        ui.select(.settings)
        showSettings()
        NSApp.activate()
    }
    private func showSettings() {
        guard panel.contentView === ui, !pendingQuit, NSApp.modalWindow == nil else { return }
        openWindows.insert(panel)
        if stopDeviceUpdates == nil {
            stopDeviceUpdates = StemInput.observeDevices { [weak self] in self?.refresh() }
        }
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        refresh()
        if panel.isMiniaturized { panel.deminiaturize(nil) }
        panel.makeKeyAndOrderFront(nil)
    }
    private func installMenus() {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let submenu = NSMenu(title: title)
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = submenu
            return submenu
        }
        let app = menu("DiveKey")
        app.addItem(withTitle: "Settings…", action: #selector(settings), keyEquivalent: ",").target = self
        if Updates.configured {
            app.addItem(withTitle: "Check for Updates…", action: #selector(Updates.checkForUpdates(_:)),
                        keyEquivalent: "").target = updates
        }
        app.addItem(.separator())
        app.addItem(withTitle: "Hide DiveKey", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit DiveKey", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = menu("Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = menu("Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = bar
        NSApp.windowsMenu = window
    }
    func refresh() {
        ui.refreshRoute()
        render()
    }
    // A gentle reminder for a scheduled update found in the background.
    private func showUpdateReminder(_ version: String?) {
        if let old = updateReminder, let index = panel.titlebarAccessoryViewControllers.firstIndex(of: old) {
            panel.removeTitlebarAccessoryViewController(at: index)
        }
        updateReminder = nil
        guard let version else {
            // The update session ended. Return to a menu bar app if no window is open.
            if openWindows.isEmpty { NSApp.setActivationPolicy(.accessory) }
            return
        }
        let button = NSButton(title: "Update \(version)…", target: updates, action: #selector(Updates.checkForUpdates(_:)))
        button.bezelStyle = .accessoryBarAction
        button.controlSize = .small
        button.sizeToFit()
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .trailing
        accessory.view = button
        panel.addTitlebarAccessoryViewController(accessory)
        updateReminder = accessory
    }
    @discardableResult
    func play(_ name:String) -> TimeInterval {
        previewID += 1
        guard ui.sound.state == .on else { return 0 }
        return cues.play(name)
    }
    func render() {
        guard panel.contentView === ui else { return }
        ui.micState = receiver.state
        ui.render(c, item: item)
        // The badge sits where a squeeze goes. A dry run never dictates.
        floating.followsApps = c.squeezeTarget == .activeApp && !c.testOnly
        floating.dictating = c.dictation?.pid
        if let badge = ui.badge { floating.show(badge) }
    }
    @objc func setPractice() {
        c.setTest(ui.dry.state == .on)
    }
    @objc func setShortcuts() {
        let i = ui.presets.indexOfSelectedItem
        guard !c.hasSession, ShortcutPreset.allCases.indices.contains(i) else { render(); return }
        chooseShortcuts(ShortcutPreset.allCases[i])
    }
    private func chooseShortcuts(_ preset: ShortcutPreset) {
        do {
            try c.keys.select(preset)
            prefs.set(preset.rawValue, forKey: "shortcutPreset")
            ui.shortcutError = nil
        } catch {
            ui.shortcutError = error.localizedDescription
        }
        render()
    }
    @objc func setGestures() {
        let index = ui.gestures.indexOfSelectedItem
        guard StemMode.allCases.indices.contains(index) else { render(); return }
        c.setStemMode(StemMode.allCases[index])
        prefs.set(c.stemMode.rawValue,forKey:"stemMode")
        render()
    }
    @objc func setSqueezeTarget() {
        let index = ui.targets.indexOfSelectedItem
        guard SqueezeTarget.allCases.indices.contains(index) else { render(); return }
        c.squeezeTarget = SqueezeTarget.allCases[index]
        prefs.set(c.squeezeTarget.rawValue, forKey: "squeezeTarget")
        c.record("Squeeze starts · " + c.squeezeTarget.title)
        render()
    }
    @objc func setSendDictation() {
        c.sendDictation = ui.sendDictation.state == .on
        prefs.set(c.sendDictation, forKey: "sendDictation")
        c.record("Send when dictation stops · " + (c.sendDictation ? "on" : "off"))
        render()
    }
    // MARK: The button on a DJI Mic

    @objc func setMicButton() {
        let on = ui.micButton.state == .on
        prefs.set(on, forKey: "djiMicButton")
        guard on else {
            micAccessWatch += 1
            receiver.stop()
            c.micReceiverLost() // Its button can't stop what it started now.
            render()
            return
        }
        receiver.start()
        if receiver.state == .needsPermission { allowMicButton() }
        render()
    }
    /// Asks for Input Monitoring. macOS shows its own request only once, so
    /// open the right page too, as for Accessibility.
    @objc func allowMicButton() {
        DJIReceiver.requestAccess()
        if !DJIReceiver.allowed,
           let page = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(page)
        }
        micAccessWatch += 1
        watchMicAccess(micAccessWatch, left: 120)
    }
    /// Notice the grant, once a second for two minutes at most.
    private func watchMicAccess(_ id: Int, left: Int) {
        guard id == micAccessWatch, left > 0, receiver.state == .needsPermission else { return }
        if DJIReceiver.allowed { receiver.start(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.watchMicAccess(id, left: left - 1)
        }
    }
    @objc func sounds() { prefs.set(ui.sound.state == .off,forKey:"silent"); render() }
    @objc func setFloatingStatus() {
        prefs.set(ui.floating.state == .on, forKey: "floatingStatus")
        floating.enabled = ui.floating.state == .on
    }
    @objc func setTaskLimit() {
        c.taskLimit.enabled = ui.taskLimit.state == .on
        c.taskLimit.save(to: prefs)
        render()
    }
    @objc func stepTaskMinutes() {
        ui.taskMinutes.integerValue = ui.taskStepper.integerValue
        setTaskMinutes()
    }
    @objc func setTaskMinutes() {
        guard c.taskLimit.enabled else { return }
        let value = ui.taskMinutes.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let minutes = Int(value), TaskLimit.range.contains(minutes) else {
            ui.taskMinutes.integerValue = c.taskLimit.minutes
            ui.showInvalidLimit(c.taskLimit.minutes)
            return
        }
        c.taskLimit.minutes = minutes
        c.taskLimit.save(to: prefs)
        render()
    }
    @objc func setArm() { c.arm(ui.arm.state == .on); refresh() }
    @objc func reclaimControls() { c.reclaimControls(); refresh() }
    @objc func setAskOnConnect() {
        c.askOnConnect = ui.askOnConnect.state == .on
        prefs.set(c.askOnConnect, forKey: "askOnConnect")
        watchConnections()
        refresh()
    }
    @objc func setResumeOnReturn() {
        c.resumeOnReturn = ui.resumeOnReturn.state == .on
        prefs.set(c.resumeOnReturn, forKey: "resumeOnReturn")
        refresh()
    }
    @objc func toggleAirPods() {
        if c.stems.isArmed && !c.exclusive {
            c.arm(false) // Basic controls from Diagnostics.
            refresh()
            return
        }
        toggleExclusive()
    }
    func toggleExclusive() {
        if !c.waitingForAirPods && !c.rearmPending && !c.exclusive && !c.testOnly && (Sky.running == nil || c.externalVoice) {
            inspect()
            return
        }
        c.toggleExclusive()
        refresh()
    }
    @objc func setMotion() { c.setMotion(ui.nod.state == .on) }
    @objc func setLowerAudio() {
        if !c.hasSession {
            c.lowerAudio = ui.lowerAudio.state == .on
            prefs.set(c.lowerAudio, forKey: "lowerAudio")
            if !c.lowerAudio { c.restoreAudio() }
        }
        render()
    }
    @objc func setDimmingStrength() {
        let index = ui.dimmingStrength.selectedSegment
        if c.lowerAudio, !c.hasSession, DimmingStrength.allCases.indices.contains(index) {
            c.dimmingStrength = DimmingStrength.allCases[index]
            prefs.set(c.dimmingStrength.rawValue, forKey: "dimmingStrength")
        }
        render()
    }
    @objc func setMacMicrophone() {
        if !c.hasSession && !c.externalVoice {
            c.useMacMicrophone = ui.macMicrophone.state == .on
            prefs.set(c.useMacMicrophone, forKey: "useMacMicrophone")
        }
        render()
    }
    @objc func showEvents() {
        if eventsWindow == nil {
            let window = NSWindow(contentRect:NSRect(x:0,y:0,width:560,height:344),
                                  styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
            window.title = "DiveKey Events"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentMinSize = NSSize(width:330,height:160)
            let scroll = NSTextView.scrollableTextView()
            scroll.frame = NSRect(x:0,y:48,width:560,height:296)
            scroll.autoresizingMask = [.width,.height]
            let view = scroll.documentView as! NSTextView
            view.isEditable = false
            view.isSelectable = true
            view.isRichText = false
            view.font = .monospacedSystemFont(ofSize:12,weight:.regular)
            view.textContainerInset = NSSize(width:10,height:10)
            view.setAccessibilityLabel("Recent events")
            window.contentView?.addSubview(scroll)
            let copy = NSButton(title:"Copy events",target:self,action:#selector(copyEvents))
            copy.frame = NSRect(x:428,y:8,width:124,height:32)
            copy.autoresizingMask = [.minXMargin]
            window.contentView?.addSubview(copy)
            if let frame = panel.screen?.visibleFrame {
                let room = max(frame.maxX - panel.frame.maxX, panel.frame.minX - frame.minX) - 10
                if room >= window.contentMinSize.width && room < window.frame.width {
                    window.setContentSize(NSSize(width:room,height:344))
                }
            }
            eventsView = view
            eventsWindow = window
        }
        guard let window = eventsWindow else { return }
        if !window.isVisible, let screen = panel.screen {
            // Place beside the controls if possible, otherwise below Stop Voice.
            let right = panel.frame.maxX + 10
            let left = panel.frame.minX - 10 - window.frame.width
            let fitsRight = right + window.frame.width <= screen.visibleFrame.maxX
            let fitsLeft = left >= screen.visibleFrame.minX
            let x = fitsRight ? right : (fitsLeft ? left : panel.frame.minX)
            let y = fitsRight || fitsLeft ? panel.frame.maxY : panel.frame.maxY - 165
            window.setFrameTopLeftPoint(NSPoint(x:x,y:y))
        }
        openWindows.insert(window)
        window.makeKeyAndOrderFront(nil)
        refreshEvents()
    }
    private func refreshEvents() {
        guard eventsWindow?.isVisible == true, let view = eventsView else { return }
        let follow = view.visibleRect.maxY >= view.bounds.maxY - 2
        let text = c.eventText
        view.string = text.isEmpty ? "No events yet." : text
        if follow { view.scrollToEndOfDocument(nil) }
    }
    @objc func copyEvents() {
        let text = c.eventText
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text,forType:.string)
    }
    @objc func begin() { c.start("Button") }
    @objc func end() { c.stop("Button",force:!c.testOnly || c.externalVoice) }
    @objc func preview() {
        guard !c.hasSession else { return }
        previewID += 1
        let id = previewID
        cues.play("Accepted")
        for (delay, name) in [(0.65, "Tink"), (1.75, "Pop"), (2.85, "Reminder")] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.previewID == id, !self.c.hasSession else { return }
                self.cues.play(name)
            }
        }
    }
    @objc func inspect() { refresh(); c.check() }
    @objc func test() { c.start("Live check",briefTest:true) }
    @objc func permission() {
        // The prompt adds DiveKey to the list, but macOS doesn't show it every
        // time. Open the right page too, so the click always leads somewhere.
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(prompt)
        if let page = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(page)
        }
        accessWatch += 1
        watchAccess(accessWatch, left: 120)
        render()
    }
    /// Notice the grant without a click back into DiveKey. Runs only after
    /// Enable Accessibility, once a second for two minutes at most.
    private func watchAccess(_ id: Int, left: Int) {
        guard id == accessWatch, left > 0 else { return }
        if c.trusted {
            refresh()
            c.check()
            c.retryHandsFree("Accessibility allowed")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.watchAccess(id, left: left - 1)
        }
    }
    @objc func setLogin() {
        ui.loginNote.stringValue = ""
        do {
            if ui.login.state == .on { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            if SMAppService.mainApp.status == .requiresApproval {
                ui.loginNote.stringValue = "Allow DiveKey in System Settings → General → Login Items & Extensions."
                SMAppService.openSystemSettingsLoginItems()
            }
        } catch { ui.loginNote.stringValue = error.localizedDescription; ui.loginNote.toolTip = error.localizedDescription }
        ui.login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        render()
    }
    /// Pick up an approval made in System Settings.
    private func refreshLogin() {
        guard SMAppService.mainApp.status == .enabled, ui.login.state == .off else { return }
        ui.login.state = .on
        ui.loginNote.stringValue = ""
    }
    @objc func measure() {
        guard !measuring else { return }
        measuring = true
        ui.measureButton.isEnabled = false
        ui.perf.stringValue = "Sampling this process for 10 seconds…"
        let t = ProcessInfo.processInfo.systemUptime, cpu = clock()
        DispatchQueue.main.asyncAfter(deadline:.now()+10) { [weak self] in
            guard let self else { return }
            let dt = ProcessInfo.processInfo.systemUptime - t
            let usage = Double(clock()-cpu) / Double(CLOCKS_PER_SEC) / dt * 100
            self.ui.perf.stringValue = String(format:"%.3f%% CPU   ·   %@   ·   %.1fs",usage,footprint(),dt)
            self.ui.measureButton.isEnabled = true; self.measuring = false
        }
    }
    @objc func quitNow() { NSApp.terminate(nil) }
    func finishQuit() { if pendingQuit { pendingQuit = false; NSApp.reply(toApplicationShouldTerminate:true) } }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        if c.waitingForAirPods { c.lost("Quitting · AirPods return canceled", rearm: true) }
        if c.phase == .uncertain {
            let confirm = NSAlert()
            confirm.messageText = "Check the microphone in Skydive first"
            confirm.informativeText = "DiveKey cannot confirm that voice is off. Quitting could leave Skydive listening."
            confirm.addButton(withTitle:"Keep open"); confirm.addButton(withTitle:"Quit anyway")
            return confirm.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
        }
        if c.voice.risk {
            pendingQuit = true; c.stop("Quit")
            if !c.hasSession { pendingQuit = false; return .terminateNow }
            DispatchQueue.main.asyncAfter(deadline:.now()+8) { [weak self] in
                if let self, self.pendingQuit { self.pendingQuit = false; NSApp.reply(toApplicationShouldTerminate:false); self.present() }
            }
            return .terminateLater
        }
        if c.hasSession { c.stop("Quit") }
        return .terminateNow
    }
    func applicationWillTerminate(_ note:Notification) {
        stopDeviceUpdates?()
        connections = nil
        receiver.stop()
        prompt.close()
        c.finishInput()
        c.restoreAudio()
        c.cancelObservers(); c.keys.unregister(); c.stems.disarm()
    }
}
let application = NSApplication.shared
let delegate = App()
application.delegate = delegate
application.run()
