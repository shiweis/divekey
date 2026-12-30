import AppKit

/// One window with three pages. The header with Start and Stop is shared, so
/// the emergency Stop button never moves. Pages size to their content and the
/// window follows the selected page, keeping its top edge in place.
final class Dashboard: NSView {
    static let width: CGFloat = 464
    static let boundsRect = NSRect(x: 0, y: 0, width: width, height: 420)
    private static let inner = width - 48
    enum Page: Int, CaseIterable { case controls, settings, diagnostics }
    override var isFlipped: Bool { true }

    // Text roles, used the same way on every page.
    private enum Style { case title, section, body, caption, value }

    private let root = NSStackView()
    private var pages: [NSView] = []
    private let tabs = NSSegmentedControl(labels: ["Controls", "Settings", "Diagnostics"],
                                         trackingMode: .selectOne, target: nil, action: nil)
    private let icon = NSImageView()
    private let title = Dashboard.text("", .title, width: inner - 54)
    private let detail = Dashboard.text("", .caption, width: inner - 54, lines: 2, reserve: 2)
    private var start, stop, access, preview, reclaim, trial: NSButton!
    private var airPodsSelected = false

    // Controls
    let airPods = NSSwitch()
    private let airPodsState = Dashboard.text("", .caption)
    let gestures = NSPopUpButton(frame: .zero, pullsDown: false)
    let targets = NSPopUpButton(frame: .zero, pullsDown: false)
    private let targetHint = Dashboard.text("", .caption, width: inner, lines: 4)
    private let guidance = Dashboard.text("", .caption, width: inner, lines: 3, reserve: 2)
    let micButton = NSSwitch()
    // Leaves the switch its full width and a gap, so it lines up with the one above.
    private let micButtonHint = Dashboard.text("", .caption, width: inner - 72, lines: 3)
    private var micAccess: NSButton!
    /// What the DJI receiver reports. The app sets it before each render.
    var micState = DJIReceiver.State.off
    private let shortcuts = Dashboard.text("", .caption, width: inner, lines: 2)

    // Settings
    private static let field = inner - 100
    private(set) var sendDictation: NSButton!
    private(set) var lowerAudio, macMicrophone, resumeOnReturn, askOnConnect, sound, login, taskLimit, floating: NSButton!
    let dimmingStrength = NSSegmentedControl(labels: DimmingStrength.allCases.map { $0.title },
                                             trackingMode: .selectOne, target: nil, action: nil)
    private let micHint = Dashboard.text("", .caption, width: field - 20, lines: 3)
    private let reminder = Dashboard.text("", .caption, width: field - 20, lines: 3)
    let presets = NSPopUpButton(frame: .zero, pullsDown: false)
    private let shortcutHelp = Dashboard.text("", .caption, width: field, lines: 2)
    var shortcutError: String?
    let taskMinutes = NSTextField()
    let taskStepper = NSStepper()
    private let taskUnits = Dashboard.text("min", .body)
    private let taskHint = Dashboard.text("", .caption, width: field - 20, lines: 2)
    let loginNote = Dashboard.text("", .caption, width: field - 20, lines: 2)
    /// The status as the floating badge beside Skydive's panel shows it.
    private(set) var badge: FloatingStatus.Look?

    // Diagnostics
    private static let value = inner - 110
    private let permission = Dashboard.text("", .value)
    private let result = Dashboard.text("", .value, width: value, lines: 3)
    private let output = Dashboard.text("", .value, width: value)
    private let input = Dashboard.text("", .value, width: value)
    private let routing = Dashboard.text("", .value, width: value, lines: 2)
    private let event = Dashboard.text("", .value, width: value, lines: 2)
    private let testHint = Dashboard.text("", .caption, width: inner, lines: 2)
    private(set) var dry, arm, nod, measureButton: NSButton!
    private let stemHint = Dashboard.text("", .caption, width: inner - 20, lines: 3)
    let perf = Dashboard.text("Samples DiveKey for ten seconds.", .caption, width: inner)

    func configure(_ app: App) {
        func push(_ text: String, _ action: Selector, large: Bool = false) -> NSButton {
            let b = NSButton(title: text, target: app, action: action)
            b.controlSize = large ? .large : .regular
            return b
        }
        func check(_ text: String, _ action: Selector) -> NSButton {
            NSButton(checkboxWithTitle: text, target: app, action: action)
        }

        // Header
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.symbolConfiguration = .init(pointSize: 30, weight: .medium)
        Self.size(icon, 40, 40)
        let top = Self.row([icon, Self.column([title, detail], spacing: 3)], spacing: 14, align: .top)
        start = push("Start Voice", #selector(App.begin), large: true)
        access = push("Enable Accessibility…", #selector(App.permission), large: true)
        access.bezelColor = .controlAccentColor
        stop = push("Stop Voice", #selector(App.end), large: true)
        let buttons = Self.row([start, access, stop], spacing: 12)
        buttons.distribution = .fillEqually
        Self.size(buttons, Self.inner)
        tabs.segmentDistribution = .fillEqually
        tabs.target = self
        tabs.action = #selector(changePage)
        tabs.setAccessibilityLabel("DiveKey pages")
        Self.size(tabs, Self.inner)

        // Controls
        airPods.target = app
        airPods.action = #selector(App.toggleAirPods)
        airPods.setAccessibilityLabel("AirPods controls")
        gestures.addItems(withTitles: StemMode.allCases.map { $0.title })
        gestures.setAccessibilityLabel("Squeeze gesture")
        gestures.target = app
        gestures.action = #selector(App.setGestures)
        targets.addItems(withTitles: SqueezeTarget.allCases.map { $0.title })
        targets.setAccessibilityLabel("What a squeeze starts")
        targets.target = app
        targets.action = #selector(App.setSqueezeTarget)
        sendDictation = check("Send when dictation stops", #selector(App.setSendDictation))
        sendDictation.toolTip = "The stop squeeze sends the message too. ChatGPT gets Return while it dictates and sends once it has the text. Claude gets Return half a second after its microphone turns off. Stopping in the app or with a button never sends."
        micButton.target = app
        micButton.action = #selector(App.setMicButton)
        micButton.setAccessibilityLabel("DJI Mic button")
        micButton.toolTip = "Listens to the button on a DJI Mic Mini through its USB receiver. While on, the button doesn’t change the Mac’s volume."
        micAccess = push("Allow Input Monitoring…", #selector(App.allowMicButton))
        micAccess.toolTip = "macOS needs this permission before an app can read the receiver’s button. DiveKey opens only the receiver, never a keyboard."
        let choices = NSGridView(views: [
            [Self.text("Gesture", .body), gestures],
            [Self.text("Squeeze starts", .body), targets],
            [NSGridCell.emptyContentView, sendDictation]
        ])
        choices.rowSpacing = 8
        choices.columnSpacing = 10
        choices.rowAlignment = .firstBaseline
        let controls = Self.column([
            Self.full(Self.row([Self.column([Self.text("AirPods controls", .section), airPodsState], spacing: 1),
                                Self.spacer(), airPods])),
            choices, targetHint, guidance, Self.rule(),
            Self.full(Self.row([Self.column([Self.text("DJI Mic button", .section), micButtonHint, micAccess], spacing: 4),
                                Self.spacer(), micButton], align: .top)),
            Self.rule(), shortcuts
        ], spacing: 10)

        // Settings: the standard macOS form, group labels on the left.
        lowerAudio = check("Lower other audio while talking", #selector(App.setLowerAudio))
        dimmingStrength.segmentDistribution = .fillEqually
        dimmingStrength.setAccessibilityLabel("How much to lower other audio")
        dimmingStrength.toolTip = "Light keeps more of the music. Strong makes it quietest."
        dimmingStrength.target = app
        dimmingStrength.action = #selector(App.setDimmingStrength)
        Self.size(dimmingStrength, 240)
        macMicrophone = check("Use the Mac’s microphone", #selector(App.setMacMicrophone))
        macMicrophone.toolTip = "Switches the Mac’s default input to the built-in microphone for each live session or dictation, then switches it back."
        resumeOnReturn = check("Turn controls back on when AirPods return", #selector(App.setResumeOnReturn))
        resumeOnReturn.toolTip = "Works when the same AirPods are the Mac’s sound output again. Locking or sleeping the Mac ends the wait."
        askOnConnect = check("Ask to turn on controls when AirPods connect", #selector(App.setAskOnConnect))
        askOnConnect.toolTip = "Shows a small prompt under DiveKey’s status beside Skydive’s panel or under the menu bar icon, or in the top right corner when neither is shown. DiveKey never turns them on without asking."
        sound = check("Play sounds", #selector(App.sounds))
        preview = push("Preview", #selector(App.preview))
        preview.toolTip = "Plays the tap, the rising and falling chimes and the one-minute beep."
        presets.addItems(withTitles: ShortcutPreset.allCases.map { $0.title })
        presets.setAccessibilityLabel("Keyboard shortcuts")
        presets.target = app
        presets.action = #selector(App.setShortcuts)
        taskLimit = check("Stop the Skydive task after", #selector(App.setTaskLimit))
        taskLimit.toolTip = "After voice stops, ask Skydive to stop the task at the limit, even if it’s still working."
        taskMinutes.alignment = .right
        taskMinutes.setAccessibilityLabel("Task limit in minutes")
        taskMinutes.toolTip = "Enter 1–240 whole minutes. Changing the limit cancels the current timer."
        taskMinutes.cell?.sendsActionOnEndEditing = true
        taskMinutes.target = app
        taskMinutes.action = #selector(App.setTaskMinutes)
        Self.size(taskMinutes, 40)
        taskStepper.minValue = Double(TaskLimit.range.lowerBound)
        taskStepper.maxValue = Double(TaskLimit.range.upperBound)
        taskStepper.valueWraps = false
        taskStepper.setAccessibilityLabel("Adjust the task limit in minutes")
        taskStepper.target = app
        taskStepper.action = #selector(App.stepTaskMinutes)
        login = check("Open DiveKey at login", #selector(App.setLogin))
        floating = check("Show status beside Skydive’s panel", #selector(App.setFloatingStatus))
        func key(_ text: String) -> NSTextField { Self.text(text, .body) }
        let settings = NSGridView(views: [
            [key("Audio:"), Self.column([lowerAudio, Self.indent(dimmingStrength)], spacing: 6)],
            [NSGridCell.emptyContentView, Self.column([macMicrophone, Self.indent(micHint)], spacing: 2)],
            [key("AirPods:"), Self.column([resumeOnReturn, Self.indent(Self.text(
                "After your AirPods switch to iPhone and back. Voice stays off until you squeeze.",
                .caption, width: Self.field - 20, lines: 2))], spacing: 2)],
            [NSGridCell.emptyContentView, askOnConnect],
            [key("Sounds:"), Self.column([Self.row([sound, preview], spacing: 12), Self.indent(reminder)], spacing: 2)],
            [key("Shortcuts:"), Self.column([presets, shortcutHelp], spacing: 4)],
            [key("Task limit:"), Self.column([Self.row([taskLimit, taskMinutes, taskStepper, taskUnits], spacing: 4),
                                              Self.indent(taskHint)], spacing: 2)],
            [key("General:"), Self.column([login, Self.indent(loginNote), floating, Self.indent(Self.text(
                "A small D next to Skydive’s floating panel, or on the window of the app you dictate into, for when the menu bar icon is hidden. Click it to open DiveKey.",
                .caption, width: Self.field - 20, lines: 3))], spacing: 2)]
        ])
        settings.column(at: 0).xPlacement = .trailing
        settings.column(at: 0).width = 92
        settings.rowSpacing = 12
        settings.columnSpacing = 8
        settings.rowAlignment = .firstBaseline

        // Diagnostics: what DiveKey sees, two tests, then debugging tools.
        func name(_ text: String) -> NSTextField {
            let field = Self.text(text, .caption)
            field.alignment = .right
            return field
        }
        let status = NSGridView(views: [
            [name("Accessibility"), permission],
            [name("Skydive"), result],
            [name("Sound output"), output],
            [name("Microphone"), input],
            [name("AirPods controls"), routing],
            [name("Last action"), event]
        ])
        status.column(at: 0).xPlacement = .trailing
        status.column(at: 0).width = 100
        status.rowSpacing = 4
        status.columnSpacing = 10
        status.rowAlignment = .firstBaseline
        trial = push("Test voice (2 s)", #selector(App.test))
        trial.toolTip = "Asks Skydive to start voice and stops it two seconds after it’s listening."
        dry = check("Dry run", #selector(App.setPractice))
        dry.toolTip = "For testing. Each session lasts up to 15 seconds. AirPods controls turn off after 10 minutes."
        arm = check("AirPods controls without auto-reclaim", #selector(App.setArm))
        reclaim = push("Restart player", #selector(App.reclaimControls))
        reclaim.toolTip = "Pause the music first. Restarts DiveKey’s silent player so the next squeeze reaches DiveKey."
        nod = check("Double nod to stop (experimental)", #selector(App.setMotion))
        nod.toolTip = "Reads AirPods motion only during voice or a dry run. Nod twice to stop."
        measureButton = push("Measure CPU and memory", #selector(App.measure))
        let diagnostics = Self.column([
            status,
            Self.full(Self.row([push("Check Skydive", #selector(App.inspect)),
                                push("Event log…", #selector(App.showEvents)), Self.spacer(), trial], spacing: 12)),
            testHint, Self.rule(), Self.text("Advanced", .section),
            Self.column([dry, Self.indent(Self.text(
                "Squeezes, shortcuts and buttons play the chimes but never touch Skydive or the mic. Turns off when DiveKey quits.",
                .caption, width: Self.inner - 20, lines: 3))], spacing: 2),
            Self.column([Self.full(Self.row([arm, Self.spacer(), reclaim])), Self.indent(stemHint)], spacing: 2),
            nod,
            Self.full(Self.row([measureButton, Self.spacer(), push("Quit DiveKey", #selector(App.quitNow))], spacing: 12)),
            perf
        ], spacing: 10)

        pages = [controls, settings, diagnostics]
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 16
        root.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 22, right: 24)
        for view in [top, buttons, tabs, Self.rule()] + pages { root.addArrangedSubview(view) }
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: topAnchor),
            root.leadingAnchor.constraint(equalTo: leadingAnchor),
            root.widthAnchor.constraint(equalToConstant: Self.width)
        ])
        refreshRoute()
        select(.controls)
    }

    @objc private func changePage() {
        if let page = Page(rawValue: tabs.selectedSegment) { select(page) }
    }

    func select(_ page: Page) {
        tabs.selectedSegment = page.rawValue
        for (i, view) in pages.enumerated() { view.isHidden = i != page.rawValue }
        window?.recalculateKeyViewLoop()
        fitWindow(animate: true)
    }

    /// Size the window to the visible page and keep its top edge where it is.
    private func fitWindow(animate: Bool = false) {
        guard let window else { return }
        root.layoutSubtreeIfNeeded()
        let height = ceil(root.fittingSize.height)
        let current = window.contentRect(forFrameRect: window.frame)
        guard abs(current.height - height) > 0.5 else { return }
        var frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: Self.width, height: height))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(frame, display: true, animate: animate && window.isVisible)
    }

    func refreshRoute() {
        airPodsSelected = StemInput.airPodsSelected
        output.stringValue = StemInput.outputName
        input.stringValue = StemInput.inputName
        output.toolTip = output.stringValue
        input.toolTip = input.stringValue
    }

    func showInvalidLimit(_ minutes: Int) {
        taskHint.stringValue = "Enter 1–240 whole minutes. The limit is still \(minutes) min."
        taskHint.textColor = .systemRed
    }

    func render(_ c: Controller, item: NSStatusItem) {
        let trusted = c.trusted
        let busy = c.hasSession
        let waiting = c.waitingForAirPods
        let simulated = busy && c.phase == .idle
        let dryRun = c.testOnly
        let canPractice = dryRun && c.phase == .idle && !c.externalVoice
        let status = PanelStatus(c, trusted: trusted, sound: sound.state == .on)
        title.stringValue = status.title
        detail.stringValue = status.detail
        detail.toolTip = status.detail
        let needsAccess = !trusted && !busy && (!dryRun || c.externalVoice)
        access.isHidden = !needsAccess
        start.isHidden = needsAccess
        start.title = canPractice ? "Start dry run" : "Start Voice"
        start.isEnabled = !busy && !waiting && !c.externalVoice && (trusted || dryRun)
        start.bezelColor = start.isEnabled ? .controlAccentColor : nil
        stop.title = c.phase == .uncertain ? "Retry Stop" : (canPractice ? "Stop dry run" : "Stop Voice")
        stop.isEnabled = c.phase != .closing && (busy || (!canPractice && trusted))
        stop.bezelColor = (busy || c.externalVoice) && !simulated ? .systemRed : nil

        renderControls(c, trusted: trusted)
        renderMicButton(c)
        renderSettings(c, busy: busy)
        renderDiagnostics(c, trusted: trusted, busy: busy, waiting: waiting)
        // A filled D means a squeeze or the mic's button reaches DiveKey.
        drawStatus(status, item: item, armed: c.stems.isArmed || micState == .ready, paused: c.waitingForAirPods || c.rearmPending)
        fitWindow()
    }

    private func renderControls(_ c: Controller, trusted: Bool) {
        let dryRun = c.testOnly
        let busy = c.hasSession
        let basic = c.stems.isArmed && !c.exclusive
        let on = c.exclusive || basic || c.waitingForAirPods || c.rearmPending
        let closed = !dryRun && !busy && Sky.running == nil
        airPods.state = on ? .on : .off
        airPods.isEnabled = on || (airPodsSelected && c.canArmExclusive && !closed && !c.externalVoice)
        let toggle = c.stemMode == .toggle
        airPods.toolTip = (toggle ? "While on, another Bluetooth remote could also start voice. " :
            "While on, any Next command can start voice, including a keyboard media key. ") +
            "DiveKey plays silence so the AirPods controls reach it, and takes them back when another player claims them."
        airPodsState.stringValue = c.handsFree ? "On" : c.exclusive ? "On for a dry run" : basic ? "On without auto-reclaim" :
            c.waitingForAirPods ? "Waiting for your AirPods" : c.rearmPending ? "Paused" : "Off"
        gestures.isEnabled = !busy && !c.dictating && !c.waitingForAirPods
        gestures.toolTip = busy || c.dictating ? "Stop voice to change the gesture." :
            c.waitingForAirPods ? "Wait for your AirPods to come back to change the gesture." :
            c.stems.isArmed ? "Changing the gesture restarts AirPods controls. Wait a second before you squeeze." : nil
        gestures.selectItem(withTitle: c.stemMode.title)
        targets.selectItem(withTitle: c.squeezeTarget.title)
        sendDictation.state = c.sendDictation ? .on : .off
        sendDictation.isEnabled = c.squeezeTarget == .activeApp
        let apps = DictationApp.known.map { $0.name }.joined(separator: " or ")
        let defaults = DictationApp.known.map { "\($0.label) in \($0.name)" }.joined(separator: " and ")
        // With the AirPods' microphone, macOS answers each stop squeeze with
        // its own banner. Say so before it looks like something went wrong.
        let banner = c.useMacMicrophone ? "" :
            " When you squeeze to stop, macOS may show “Cannot control mic with AirPods”. That’s expected, and dictation still stops."
        targetHint.stringValue = c.squeezeTarget == .activeApp ?
            "In \(apps), a squeeze starts and stops the app’s own dictation. Elsewhere it starts Skydive." + banner :
            "Or choose dictation to use Claude’s or ChatGPT’s own dictation when one of them is in front."
        targetHint.toolTip = "DiveKey reads each app’s dictation shortcut from its settings, \(defaults) unless you changed it. Dictation records from the Mac’s microphone when Settings → Use the Mac’s microphone is on, which also avoids the macOS banner. Buttons and keyboard shortcuts always control Skydive."

        var warning = false
        let hint: String
        if c.waitingForAirPods {
            hint = "Turns back on when these AirPods are the Mac’s sound output again. " +
                (dryRun ? "A dry run keeps voice off." : "Voice stays off until you squeeze.")
        } else if c.rearmPending {
            if !trusted {
                hint = "Allow Accessibility to turn AirPods controls back on."
            } else if dryRun {
                hint = "Turn off Dry run in Diagnostics to turn AirPods controls back on."
            } else if busy {
                hint = "Turns back on when this session ends."
            } else if !airPodsSelected {
                hint = "Turns back on when AirPods or other headphones are the Mac’s sound output. Buttons and shortcuts still work."
            } else if closed {
                hint = "Turns back on when Skydive is open with voice off. DiveKey won’t open it."
            } else if c.idleStatus == .closed {
                hint = "Turns back on when Skydive finishes opening. Switching to Skydive checks again."
            } else if c.externalVoice || c.idleStatus == .unavailable {
                hint = "Turns back on once Skydive is quiet. Click Check Skydive in Diagnostics."
            } else {
                hint = c.armIssue ?? "Turning back on. Wait for the filled D before squeezing."
            }
        } else if c.stems.squeeze?.available == false {
            hint = "Single-squeeze starts aren’t available right now. Stops still work. Turn off and choose double squeeze."
            warning = true
        } else if c.handsFree {
            hint = toggle ? "Squeeze once to talk and once to stop. Taking out an earbud won’t start voice." :
                "Double-squeeze either AirPod to talk. Squeeze once to stop. Skydive keeps working on your task."
        } else if c.exclusive {
            hint = (toggle ? "Dry run: squeeze once to start and once to stop." :
                "Dry run: double-squeeze to start, squeeze once to stop.") + " Voice stays off. Turns off after 10 minutes."
        } else if basic {
            hint = "On without auto-reclaim, from Diagnostics. Turn it off there or here to change the gesture."
        } else if let issue = c.armIssue {
            hint = issue
            warning = true
        } else if c.externalVoice {
            hint = "Skydive may be listening. Stop it, then turn on AirPods controls."
            warning = true
        } else if !trusted && !dryRun {
            hint = "Click Enable Accessibility and turn on DiveKey in Privacy & Security. If it’s on there already, remove it with − and click again."
        } else if !airPodsSelected {
            hint = "Choose your AirPods or other Bluetooth headphones as the Mac’s sound output. The buttons and keyboard shortcuts work without them."
        } else if closed {
            hint = "Open Skydive first, then turn on AirPods controls."
        } else if dryRun {
            hint = "Dry run: try the gesture for up to 10 minutes. Voice stays off."
        } else {
            hint = toggle ? "Turn on to squeeze once to talk and once to stop." :
                "Turn on to double-squeeze your AirPods to talk and squeeze once to stop."
        }
        guidance.stringValue = hint
        guidance.toolTip = hint
        guidance.textColor = warning ? .systemOrange : .secondaryLabelColor

        if c.motion && busy {
            shortcuts.stringValue = c.action
        } else if c.keys.isRegistered {
            shortcuts.stringValue = "Keyboard: hold \(c.keys.holdLabel) to talk, or press \(c.keys.toggleLabel) to start and stop."
        } else {
            shortcuts.stringValue = c.shortcutInfo
        }
    }

    private func renderMicButton(_ c: Controller) {
        micButton.state = micState == .off ? .off : .on
        micAccess.isHidden = micState != .needsPermission
        let starts = c.testOnly ? "a dry run" : c.squeezeTarget == .activeApp ?
            "dictation in Claude or ChatGPT, or Skydive voice elsewhere" : "Skydive voice"
        switch micState {
        case .off:
            micButtonHint.stringValue = "Talk and stop with the button on a DJI Mic Mini instead of a squeeze."
        case .needsPermission:
            micButtonHint.stringValue = "Turn on DiveKey in Privacy & Security → Input Monitoring. If it stays off here, quit and reopen DiveKey."
        case .unplugged:
            micButtonHint.stringValue = "Plug the mic’s USB receiver into this Mac. The button can’t reach DiveKey over Bluetooth."
        case .busy:
            micButtonHint.stringValue = "Another app is using the receiver’s button. Quit it, then turn this off and on."
        case .ready:
            micButtonHint.stringValue = "Press once to start \(starts). Press again to stop. Records from the DJI mic."
        }
        micButtonHint.textColor = micState == .needsPermission || micState == .busy ? .systemOrange : .secondaryLabelColor
    }

    private func renderSettings(_ c: Controller, busy: Bool) {
        lowerAudio.state = c.lowerAudio ? .on : .off
        lowerAudio.isEnabled = !busy
        dimmingStrength.selectedSegment = DimmingStrength.allCases.firstIndex(of: c.dimmingStrength)!
        dimmingStrength.isEnabled = c.lowerAudio && !busy
        macMicrophone.state = c.useMacMicrophone ? .on : .off
        macMicrophone.isEnabled = !busy && !c.externalVoice
        micHint.stringValue = c.inputWarning ??
            "Keeps AirPods music at full quality while you talk. Skydive and dictation hear you through the Mac, so stay near it."
        micHint.textColor = c.inputWarning == nil ? .secondaryLabelColor : .systemOrange
        resumeOnReturn.state = c.resumeOnReturn ? .on : .off
        askOnConnect.state = c.askOnConnect ? .on : .off
        preview.isEnabled = !busy
        reminder.stringValue = sound.state == .on
            ? "A tap when DiveKey hears a squeeze, a rising chime when Skydive listens and a falling chime when it stops. A soft beep after one minute."
            : "Voice stays on until you stop it. Watch the window or the menu bar icon instead."
        presets.isEnabled = !busy
        presets.selectItem(withTitle: c.keys.preset.title)
        shortcutHelp.stringValue = shortcutError ?? (c.keys.isRegistered ?
            "Hold \(c.keys.holdLabel) to talk. Press \(c.keys.toggleLabel) to start or stop." : c.shortcutInfo)
        shortcutHelp.toolTip = shortcutHelp.stringValue
        shortcutHelp.textColor = shortcutError == nil ? .secondaryLabelColor : .systemOrange
        taskLimit.state = c.taskLimit.enabled ? .on : .off
        taskMinutes.isEnabled = c.taskLimit.enabled
        taskStepper.isEnabled = c.taskLimit.enabled
        taskUnits.textColor = c.taskLimit.enabled ? .labelColor : .disabledControlTextColor
        if taskMinutes.currentEditor() == nil { taskMinutes.integerValue = c.taskLimit.minutes }
        taskStepper.integerValue = c.taskLimit.minutes
        taskHint.textColor = .secondaryLabelColor
        taskHint.stringValue = "Counts from when you stop talking. It can cut off unfinished work."
        loginNote.isHidden = loginNote.stringValue.isEmpty
    }

    private func renderDiagnostics(_ c: Controller, trusted: Bool, busy: Bool, waiting: Bool) {
        permission.stringValue = trusted ? "Allowed" : "Needed"
        permission.textColor = trusted ? .labelColor : .systemOrange
        result.stringValue = c.lastCheck
        routing.stringValue = waiting ? "Waiting for the same AirPods" : c.exclusive ? c.reclaimStatus :
            (c.stems.isArmed ? "On without auto-reclaim" : (c.rearmPending ? "Off · Turns back on when ready" : "Off"))
        event.stringValue = c.action
        for label in [result, routing, event] { label.toolTip = label.stringValue }
        trial.isEnabled = !busy && !waiting && !c.externalVoice && trusted && !c.exclusive && !c.testOnly
        testHint.stringValue = c.testOnly ? "Turn off Dry run to test real voice." :
            "Test voice starts real voice for two seconds. Skydive can hear you and see the screen."
        dry.state = c.testOnly ? .on : .off
        dry.isEnabled = !busy && !waiting && !c.stems.isArmed
        let basic = c.stems.isArmed && !c.exclusive
        arm.state = basic ? .on : .off
        arm.isEnabled = !waiting && !c.exclusive && (c.stems.isArmed || (airPodsSelected && !busy && !c.externalVoice))
        reclaim.isEnabled = basic && !busy
        stemHint.stringValue = c.stemMode == .toggle
            ? "Same gestures, but DiveKey won’t take the controls back. Single-squeeze starts need a Bluetooth match."
            : "Same gestures, but DiveKey won’t take the controls back. If a squeeze skips music, pause it and click Restart player."
        nod.state = c.motion ? .on : .off
    }

    private func drawStatus(_ status: PanelStatus, item: NSStatusItem, armed: Bool, paused: Bool) {
        // The menu bar keeps the plain D mark in calm states. Color means
        // Skydive is listening (red) or something needs a look (orange, red).
        let symbol: String?
        let tint: NSColor
        switch status.kind {
        case .idle:
            symbol = nil
            tint = armed ? .systemGreen : .secondaryLabelColor
        case .practice, .working:
            symbol = nil
            tint = .controlAccentColor
        case .listening:
            symbol = "mic.fill"
            tint = .systemRed
        case .caution, .danger:
            symbol = "exclamationmark.triangle.fill"
            tint = status.kind == .danger ? .systemRed : .systemOrange
        }
        let filled = armed || status.kind == .practice || status.kind == .working
        let image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        icon.image = image ?? (filled ? DiveKeyIcon.largeArmed : DiveKeyIcon.largeIdle)
        icon.contentTintColor = tint
        item.button?.image = image ?? (filled ? DiveKeyIcon.armed : DiveKeyIcon.idle)
        item.button?.contentTintColor = symbol == nil ? nil : tint
        let warning = status.kind == .caution || status.kind == .danger
        let summary = "DiveKey · \(status.title) · " + (warning ? status.detail :
            "AirPods controls " + airPodsState.stringValue.lowercased() + (micState == .ready ? " · DJI Mic button on" : ""))
        item.button?.toolTip = summary
        item.button?.setAccessibilityLabel(summary)
        // The badge sits on a dark circle and is too small for shape alone, so
        // calm states get a color too: green on, yellow paused, gray off.
        let calm: NSColor = armed ? .systemGreen : (paused ? .systemYellow : .white.withAlphaComponent(0.7))
        badge = FloatingStatus.Look(symbol: symbol, filled: filled, tint: status.kind == .idle ? calm : tint,
                                    summary: summary)
    }

    // MARK: Layout helpers

    private static func text(_ string: String, _ style: Style, width: CGFloat? = nil,
                             lines: Int = 1, reserve: Int = 0) -> NSTextField {
        let field = width == nil ? NSTextField(labelWithString: string) : NSTextField(wrappingLabelWithString: string)
        switch style {
        case .title: field.font = .systemFont(ofSize: 22, weight: .semibold)
        case .section: field.font = .systemFont(ofSize: 13, weight: .semibold)
        case .body: field.font = .systemFont(ofSize: 13)
        case .caption, .value: field.font = .systemFont(ofSize: 12)
        }
        field.textColor = style == .caption ? .secondaryLabelColor : .labelColor
        field.maximumNumberOfLines = lines
        field.lineBreakMode = lines > 1 ? .byWordWrapping : .byTruncatingTail
        field.cell?.truncatesLastVisibleLine = true
        field.isSelectable = style == .value
        if let width {
            field.preferredMaxLayoutWidth = width
            size(field, width)
        }
        if reserve > 1, let font = field.font {
            // Keep the window from jumping when a hint grows by a line.
            let line = ceil(font.ascender - font.descender + font.leading)
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: line * CGFloat(reserve)).isActive = true
        }
        return field
    }

    private static func size(_ view: NSView, _ width: CGFloat, _ height: CGFloat? = nil) {
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalToConstant: width).isActive = true
        if let height { view.heightAnchor.constraint(equalToConstant: height).isActive = true }
    }

    private static func row(_ views: [NSView], spacing: CGFloat = 8,
                            align: NSLayoutConstraint.Attribute = .centerY) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = align
        stack.spacing = spacing
        return stack
    }

    private static func column(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        return stack
    }

    private static func full(_ view: NSView) -> NSView {
        size(view, inner)
        return view
    }

    private static func indent(_ view: NSView) -> NSView {
        let stack = row([view])
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 0)
        return stack
    }

    private static func spacer() -> NSView {
        let view = NSView()
        view.setContentHuggingPriority(.init(1), for: .horizontal)
        return view
    }

    private static func rule() -> NSView {
        let line = NSBox()
        line.boxType = .separator
        size(line, inner)
        return line
    }
}
