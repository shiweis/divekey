import AppKit

private final class PageView: NSView {
    override var isFlipped: Bool { true }
}

/// All pages share one fixed header so the emergency Stop button never moves.
final class Dashboard: NSView {
    static let boundsRect = NSRect(x: 0, y: 0, width: 464, height: 467)
    enum Page: Int, CaseIterable { case controls, settings, diagnostics }
    override var isFlipped: Bool { true }
    private let pages = Page.allCases.map { _ in PageView(frame: NSRect(x: 0, y: 179, width: 464, height: 288)) }
    private let tabs = NSSegmentedControl(labels: ["Controls", "Settings", "Diagnostics"],
                                         trackingMode: .selectOne, target: nil, action: nil)
    private let icon = NSImageView()
    private var title, detail, readiness, guidance, shortcuts: NSTextField!
    private var start, stop, exclusive, access, allow: NSButton!
    private var shortcutHelp, testHint, stemHint, reminder, permission, result, event, audio, routing, micHint: NSTextField!
    private var preview, beep, reclaim, trial: NSButton!
    private var airPods = false
    private(set) var dry, arm, bluetoothStop, lowerAudio, macMicrophone, nod, sound, login, measureButton: NSButton!
    private(set) var taskLimit, resumeOnReturn: NSButton!
    let taskMinutes = NSTextField()
    let taskStepper = NSStepper()
    private var taskHint, taskUnits: NSTextField!
    private(set) var loginNote, perf: NSTextField!
    let presets = NSPopUpButton(frame: .zero, pullsDown: false)
    var shortcutError: String?
    let gestures = NSPopUpButton(frame: .zero, pullsDown: false)
    let dimmingStrength = NSSegmentedControl(labels: DimmingStrength.allCases.map { $0.title },
                                             trackingMode: .selectOne, target: nil, action: nil)

    func configure(_ app: App) {
        var host: NSView = self
        @discardableResult
        func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 416, _ h: CGFloat = 19,
                   size: CGFloat = 13, weight: NSFont.Weight = .regular, lines: Int = 1) -> NSTextField {
            let field = NSTextField(labelWithString: text)
            field.frame = NSRect(x: x, y: y, width: w, height: h)
            field.font = .systemFont(ofSize: size, weight: weight)
            field.textColor = weight == .regular ? .secondaryLabelColor : .labelColor
            field.maximumNumberOfLines = lines
            field.lineBreakMode = lines > 1 ? .byWordWrapping : .byTruncatingTail
            host.addSubview(field)
            return field
        }
        @discardableResult
        func button(_ text: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ action: Selector,
                    check: Bool = false, large: Bool = false) -> NSButton {
            let b = check ? NSButton(checkboxWithTitle: text, target: app, action: action) :
                NSButton(title: text, target: app, action: action)
            b.controlSize = large ? .large : .regular
            b.frame = NSRect(x: x, y: y, width: w, height: check ? 24 : (large ? 39 : 32))
            host.addSubview(b)
            return b
        }
        func rule(_ y: CGFloat) {
            let bar = NSBox(frame: NSRect(x: 24, y: y, width: 416, height: 1))
            bar.boxType = .separator
            host.addSubview(bar)
        }

        icon.frame = NSRect(x: 22, y: 17, width: 45, height: 54)
        icon.symbolConfiguration = .init(pointSize: 31, weight: .medium)
        addSubview(icon)
        title = label("", 80, 11, 225, 32, size: 22, weight: .semibold)
        dry = button("Practice only", 320, 14, 127, #selector(App.setPractice), check: true)
        dry.toolTip = "Try buttons, keyboard shortcuts and squeezes for 15 seconds. DiveKey sends no voice commands."
        detail = label("", 81, 44, 360, 39, lines: 2)
        start = button("Start Voice", 18, 86, 211, #selector(App.begin), large: true)
        stop = button("Stop Voice", 235, 86, 211, #selector(App.end), large: true)
        access = button("Enable Accessibility…", 18, 86, 211, #selector(App.permission), large: true)
        tabs.frame = NSRect(x: 20, y: 138, width: 424, height: 30)
        tabs.segmentDistribution = .fillEqually
        tabs.target = self
        tabs.action = #selector(changePage)
        tabs.setAccessibilityLabel("DiveKey pages")
        addSubview(tabs)
        for page in pages { addSubview(page) }

        host = pages[Page.controls.rawValue]
        readiness = label("", 24, 12, 228, 24, size: 16, weight: .semibold)
        exclusive = button("", 257, 6, 189, #selector(App.toggleExclusive))
        label("AirPods gesture", 24, 47, 130, 22, weight: .medium)
        gestures.frame = NSRect(x: 153, y: 40, width: 293, height: 32)
        gestures.addItems(withTitles: StemMode.allCases.map { $0.title })
        gestures.setAccessibilityLabel("AirPods gesture")
        gestures.target = app
        gestures.action = #selector(App.setGestures)
        host.addSubview(gestures)
        guidance = label("", 24, 72, 416, 35, lines: 2)
        rule(109)
        resumeOnReturn = button("Resume on return", 22, 117, 175, #selector(App.setResumeOnReturn), check: true)
        resumeOnReturn.toolTip = "Resume armed controls when the same AirPods return. Voice stays off until a new start command. Lock or sleep ends the wait, but hands-free still rearms afterwards."
        label("Restore controls when the same AirPods return to this Mac.", 201, 113, 239, 32, size: 12, lines: 2)
        bluetoothStop = button("Stop on mute press", 22, 151, 175, #selector(App.setBluetoothStop), check: true)
        bluetoothStop.toolTip = "Required for hands-free. Uses filtered Bluetooth logs only while voice is active and stem controls are armed. Resets on quit unless hands-free is armed."
        label("Detect call mute in the Bluetooth log. Required for hands-free.", 201, 147, 239, 32, size: 12, lines: 2)
        lowerAudio = button("Dim other audio", 22, 185, 175, #selector(App.setLowerAudio), check: true)
        lowerAudio.toolTip = "Soften music, videos and alerts on the armed AirPods. Fade them back in after you stop. Resets on quit."
        dimmingStrength.frame = NSRect(x: 198, y: 182, width: 246, height: 30)
        dimmingStrength.segmentDistribution = .fillEqually
        dimmingStrength.setAccessibilityLabel("Dimming strength")
        dimmingStrength.toolTip = "Light keeps more music audible. Strong makes it quietest. DiveKey remembers this choice."
        dimmingStrength.target = app
        dimmingStrength.action = #selector(App.setDimmingStrength)
        host.addSubview(dimmingStrength)
        macMicrophone = button("Use Mac microphone", 22, 219, 175, #selector(App.setMacMicrophone), check: true)
        macMicrophone.toolTip = "Keep music smooth on AirPods. Temporarily use the built-in mic for apps that follow the Mac’s default input. Practice leaves it alone."
        micHint = label("", 201, 215, 239, 32, size: 12, lines: 2)
        rule(249)
        shortcuts = label("", 24, 259, 416, 28, size: 12, weight: .medium, lines: 2)
        allow = button("Enable Accessibility…", 18, 252, 203, #selector(App.permission))

        host = pages[Page.settings.rawValue]
        label("Keyboard shortcuts", 24, 13, 158, 22, weight: .medium)
        presets.frame = NSRect(x: 188, y: 6, width: 258, height: 32)
        presets.addItems(withTitles: ShortcutPreset.allCases.map { $0.title })
        presets.setAccessibilityLabel("Hold and toggle shortcuts")
        presets.target = app
        presets.action = #selector(App.setShortcuts)
        host.addSubview(presets)
        shortcutHelp = label("", 24, 37, 416, 32, size: 12, lines: 2)
        rule(70)
        sound = button("Sound cues", 22, 79, 125, #selector(App.sounds), check: true)
        preview = button("Preview cues", 165, 75, 138, #selector(App.preview))
        preview.toolTip = "A tap confirms your squeeze. Rising notes mean voice is ready. Falling notes mean it stopped."
        beep = button("Preview beep", 307, 75, 139, #selector(App.previewReminder))
        reminder = label("", 24, 108, 416, 20, size: 12)
        rule(131)
        arm = button("Basic stem controls", 22, 135, 199, #selector(App.setArm), check: true)
        nod = button("Double nod to stop", 249, 135, 197, #selector(App.setMotion), check: true)
        nod.toolTip = "Experimental. Reads headphone motion only while practicing or during voice."
        stemHint = label("", 24, 159, 416, 32, size: 12, lines: 2)
        rule(193)
        taskLimit = button("Task time limit", 22, 199, 260, #selector(App.setTaskLimit), check: true)
        taskLimit.toolTip = "After voice stops, ask Skydive to stop the task at the limit, even if it’s still working."
        taskMinutes.frame = NSRect(x: 341, y: 200, width: 43, height: 22)
        taskMinutes.alignment = .right
        taskMinutes.setAccessibilityLabel("Task time limit in minutes")
        taskMinutes.toolTip = "Enter 1–240 whole minutes. Changing the limit cancels the current timer."
        taskMinutes.cell?.sendsActionOnEndEditing = true
        taskMinutes.target = app
        taskMinutes.action = #selector(App.setTaskMinutes)
        host.addSubview(taskMinutes)
        taskStepper.frame = NSRect(x: 386, y: 197, width: 19, height: 28)
        taskStepper.minValue = Double(TaskLimit.range.lowerBound)
        taskStepper.maxValue = Double(TaskLimit.range.upperBound)
        taskStepper.valueWraps = false
        taskStepper.setAccessibilityLabel("Adjust task time limit in minutes")
        taskStepper.target = app
        taskStepper.action = #selector(App.stepTaskMinutes)
        host.addSubview(taskStepper)
        taskUnits = label("min", 410, 202, 34, 22)
        taskHint = label("", 24, 227, 416, 20, size: 12)
        rule(249)
        login = button("Open at login", 22, 254, 142, #selector(App.setLogin), check: true)
        loginNote = label("Minimize for ⌘Tab. Close all windows for menu bar only.", 178, 250, 264, 36, size: 12, lines: 2)

        host = pages[Page.diagnostics.rawValue]
        permission = label("", 24, 13, 179, 22, weight: .medium)
        button("Check status", 196, 6, 135, #selector(App.inspect))
        button("Events…", 332, 6, 114, #selector(App.showEvents))
        result = label("", 24, 44, 416, 36, size: 12, lines: 2)
        audio = label("", 24, 81, size: 12)
        routing = label("", 24, 103, size: 12)
        event = label("", 24, 125, 416, 36, size: 12, lines: 2)
        reclaim = button("Reclaim controls", 18, 171, 154, #selector(App.reclaimControls))
        reclaim.toolTip = "Pause playback first. Restart the silent player while using basic stem controls."
        measureButton = button("Measure idle · 10s", 173, 171, 158, #selector(App.measure))
        button("Quit DiveKey", 332, 171, 114, #selector(App.quitNow))
        perf = label("Measure DiveKey’s CPU and memory use.", 24, 208, size: 12)
        rule(238)
        trial = button("Voice test · 2s", 18, 248, 144, #selector(App.test))
        testHint = label("", 173, 246, 272, 39, size: 12, lines: 2)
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
    }

    func refreshRoute() {
        airPods = StemInput.airPodsSelected
        audio.stringValue = "Output  \(StemInput.outputName)    ·    Input  \(StemInput.inputName)"
        audio.toolTip = audio.stringValue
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
        let canPractice = c.testOnly && c.phase == .idle && !c.externalVoice
        let status = PanelStatus(c, trusted: trusted, sound: sound.state == .on)
        title.stringValue = status.title
        detail.stringValue = status.detail
        detail.toolTip = status.detail
        dry.state = c.testOnly ? .on : .off
        dry.isEnabled = !busy && !waiting && !c.stems.isArmed
        let needsAccess = !trusted && !busy && (!c.testOnly || c.externalVoice)
        access.isHidden = !needsAccess
        start.isHidden = needsAccess
        start.title = canPractice ? "Start practice" : "Start Voice"
        start.isEnabled = !busy && !waiting && !c.externalVoice && !c.handsFree && (trusted || c.testOnly)
        start.bezelColor = start.isEnabled && !needsAccess && !c.handsFree ? .controlAccentColor : nil
        stop.title = c.phase == .uncertain ? "Retry Stop" : (canPractice ? "Stop practice" : "Stop Voice")
        stop.isEnabled = c.phase != .closing && (busy || (!canPractice && trusted))
        stop.bezelColor = (busy || c.externalVoice) && !simulated ? .systemRed : nil

        resumeOnReturn.state = c.resumeOnReturn ? .on : .off
        lowerAudio.state = c.lowerAudio ? .on : .off
        lowerAudio.isEnabled = !busy
        dimmingStrength.selectedSegment = DimmingStrength.allCases.firstIndex(of: c.dimmingStrength)!
        dimmingStrength.isEnabled = c.lowerAudio && !busy
        macMicrophone.state = c.useMacMicrophone ? .on : .off
        macMicrophone.isEnabled = !busy && !c.externalVoice
        micHint.stringValue = c.inputWarning ?? "Switch the system input during live voice for smoother AirPods playback."
        micHint.textColor = c.inputWarning == nil ? .secondaryLabelColor : .systemOrange
        micHint.toolTip = micHint.stringValue
        bluetoothStop.state = c.bluetoothStop ? .on : .off
        bluetoothStop.isEnabled = !busy && !waiting && !c.exclusive
        nod.state = c.motion ? .on : .off
        arm.state = c.stems.isArmed && !c.exclusive ? .on : .off
        arm.isEnabled = !waiting && !c.exclusive && (c.stems.isArmed || (airPods && !busy && !c.externalVoice))
        gestures.isEnabled = !busy && !waiting && !c.stems.isArmed
        presets.isEnabled = !busy
        taskLimit.state = c.taskLimit.enabled ? .on : .off
        taskMinutes.isEnabled = c.taskLimit.enabled
        taskStepper.isEnabled = c.taskLimit.enabled
        taskUnits.textColor = c.taskLimit.enabled ? .labelColor : .disabledControlTextColor
        if taskMinutes.currentEditor() == nil { taskMinutes.integerValue = c.taskLimit.minutes }
        taskStepper.integerValue = c.taskLimit.minutes
        taskHint.textColor = .secondaryLabelColor
        taskHint.stringValue = "Starts when voice stops. The limit can interrupt unfinished work."
        presets.selectItem(withTitle: c.keys.preset.title)
        let pair = "Hold  \(c.keys.holdLabel)  to talk        Press  \(c.keys.toggleLabel)  to toggle"
        shortcutHelp.stringValue = shortcutError ?? (c.keys.isRegistered ? pair : c.shortcutInfo)
        shortcutHelp.toolTip = shortcutHelp.stringValue
        shortcutHelp.textColor = shortcutError == nil ? .secondaryLabelColor : .systemOrange
        gestures.selectItem(withTitle: c.stemMode.title)
        preview.isEnabled = !busy
        beep.isEnabled = !busy
        reminder.stringValue = sound.state == .on
            ? "A soft beep after one minute reminds you that voice is still on."
            : "Live voice stays on until you stop it. All sound cues are off."
        let toggle = c.stemMode == .toggle
        stemHint.stringValue = toggle
            ? "Basic mode skips automatic reclaim. Starts need a Bluetooth log match. Double nod uses headphone motion."
            : "Basic mode uses a silent player without automatic reclaim. Any Next can start a session. Double nod uses headphone motion."
        if waiting { stemHint.stringValue = "Waiting for your AirPods. Choose Cancel rearming in Controls to change modes." }
        else if c.exclusive { stemHint.stringValue = "Hands-free manages the stems. Disarm in Controls to use basic mode. Double nod uses headphone motion." }
        else if c.rearmPending { stemHint.stringValue = "Hands-free will rearm by itself. Arming basic controls cancels that." }
        else if !airPods { stemHint.stringValue = "Select AirPods as output to use basic controls without automatic reclaim. Double nod uses headphone motion." }
        if let issue = c.armIssue { stemHint.stringValue = issue }
        stemHint.textColor = toggle || c.armIssue != nil ? .systemOrange : .secondaryLabelColor

        renderControls(c, trusted: trusted)
        permission.stringValue = trusted ? "Accessibility granted" : "Access needed"
        result.stringValue = c.lastCheck
        event.stringValue = "Last action   " + c.action
        routing.stringValue = waiting ? "Waiting for the same AirPods as Mac output" : c.exclusive ? c.reclaimStatus :
            (c.stems.isArmed ? "Stem controls on · Automatic reclaim off" :
                (c.rearmPending ? "Stem controls off · Hands-free rearms when ready" : "Stem controls off"))
        for label in [result!, event!, routing!] { label.toolTip = label.stringValue }
        trial.isEnabled = !busy && !waiting && !c.externalVoice && trusted && !c.exclusive && !c.testOnly
        testHint.stringValue = c.testOnly ? "Turn off Practice only to test real voice. Skydive can hear you, see and act." :
            "Starts real voice. Skydive can hear you, see the screen and take actions."
        reclaim.isEnabled = c.stems.isArmed && !busy && !c.exclusive
        drawStatus(status, item: item, armed: c.stems.isArmed)
    }

    private func renderControls(_ c: Controller, trusted: Bool) {
        let practice = c.testOnly
        readiness.stringValue = c.handsFree ? "Hands-free armed" : (c.exclusive ? "Practice armed" :
            (c.stems.isArmed ? "Stem controls on" : "Hands-free off"))
        exclusive.title = c.handsFree ? "Disarm hands-free" : (c.exclusive ? "End AirPods test" :
            (practice ? ExclusiveControls.title : ExclusiveControls.liveTitle))
        let closed = !practice && !c.hasSession && Sky.running == nil
        exclusive.isEnabled = c.exclusive || (airPods && c.canArmExclusive && !closed && !c.externalVoice)
        exclusive.bezelColor = c.handsFree ? .controlAccentColor : nil
        exclusive.toolTip = "Uses a silent player and filtered macOS media logs to request Now Playing again. Music may still skip."
        let toggle = c.stemMode == .toggle
        let risk = toggle ? "Another Bluetooth remote can also start voice." :
            "Any Next command can start voice, even a media key."
        let hint: String
        if c.waitingForAirPods {
            readiness.stringValue = "Waiting for AirPods"
            exclusive.title = "Cancel rearming"
            exclusive.toolTip = "Keep controls off when the AirPods return. This leaves your preference on for next time."
            exclusive.isEnabled = true
            hint = practice ? "Gestures will work again when these AirPods return to Mac output. Practice keeps voice off." :
                "Controls will resume when these AirPods return. " + risk
        } else if c.rearmPending {
            readiness.stringValue = "Hands-free paused"
            exclusive.title = "Cancel rearming"
            exclusive.toolTip = "Keep hands-free off until you arm it again."
            exclusive.isEnabled = true
            if !trusted {
                hint = "Allow Accessibility to rearm hands-free."
            } else if practice {
                hint = "Turn off Practice only to rearm hands-free."
            } else if c.hasSession {
                hint = "Hands-free rearms when this session ends."
            } else if !airPods {
                hint = "Hands-free rearms when AirPods are the Mac’s sound output. Buttons and shortcuts still work."
            } else if closed {
                hint = "Hands-free rearms when Skydive is open with voice off. DiveKey won’t open it."
            } else if c.idleStatus == .closed {
                hint = "Hands-free rearms when Skydive finishes opening. Switching to Skydive checks again."
            } else if c.externalVoice || c.idleStatus == .unavailable {
                hint = "Hands-free rearms once Skydive is quiet. Use Check status in Diagnostics."
            } else {
                hint = c.armIssue ?? "Rearming hands-free. Wait for the filled D before squeezing."
            }
        } else if c.stems.squeeze?.available == false {
            hint = "Single-squeeze starts unavailable. Stops still work. Disarm and try double squeeze."
        } else if c.handsFree {
            hint = risk + " No time limit. Disarming stops voice."
        } else if c.exclusive {
            hint = toggle ? "Squeeze once to start, once to stop. Starts need a Bluetooth log match. Voice stays off." :
                "Try the selected gesture. End the AirPods test to change modes. The test disarms after ten minutes."
        } else if c.externalVoice {
            hint = "Confirm Skydive is quiet before arming. Use Check status in Diagnostics."
        } else if !airPods {
            hint = "Choose AirPods as your Mac’s sound output. You can still use the buttons or keyboard shortcuts."
        } else if c.stems.isArmed {
            hint = "Disarm in Settings to change modes. " + (practice ? "Only Practice can start." : risk)
        } else if let issue = c.armIssue {
            hint = issue
        } else if practice {
            hint = "Try AirPods for ten minutes. Each Practice session lasts up to 15 seconds. Voice stays off."
        } else if !trusted {
            hint = "Allow Accessibility to enable live voice."
        } else if closed {
            hint = "Open Skydive and confirm voice is off. Return here to arm your AirPods."
        } else if !c.bluetoothStop {
            hint = "Enable Stop on mute press to arm hands-free. " + risk
        } else {
            hint = risk + " Hands-free stays on across sessions, sleep and restarts."
        }
        guidance.stringValue = hint
        guidance.textColor = toggle && !practice && airPods ? .systemOrange : .secondaryLabelColor
        guidance.toolTip = hint
        allow.isHidden = trusted || !practice || c.hasSession || c.externalVoice
        shortcuts.frame = allow.isHidden ? NSRect(x: 24, y: 259, width: 416, height: 28) :
            NSRect(x: 231, y: 252, width: 210, height: 34)
        if !allow.isHidden {
            shortcuts.stringValue = "Required for live voice. Practice works without it."
        } else if c.waitingForAirPods {
            shortcuts.stringValue = c.keepHandsFree ? "Hands-free also rearms after sleep, lock or a restart." :
                "Locking or sleeping the Mac cancels rearming."
        } else if c.handsFree {
            shortcuts.stringValue = "Automatic reclaim on   ·   Start with either AirPod"
        } else if c.motion && c.hasSession {
            shortcuts.stringValue = c.action
        } else if c.keys.holdLabel != "—" {
            shortcuts.stringValue = "Hold  \(c.keys.holdLabel)  to talk        Press  \(c.keys.toggleLabel)  to toggle"
        } else {
            shortcuts.stringValue = c.shortcutInfo
        }
    }

    private func drawStatus(_ status: PanelStatus, item: NSStatusItem, armed: Bool) {
        let tint: NSColor
        let symbol: String
        let menuSymbol: String?
        switch status.kind {
        case .idle:
            tint = armed ? .systemGreen : .secondaryLabelColor
            symbol = armed ? "waveform.circle.fill" : "mic.slash"
            menuSymbol = nil
        case .practice:
            tint = .controlAccentColor
            symbol = "speaker.wave.2.fill"
            menuSymbol = symbol
        case .working:
            tint = .controlAccentColor
            symbol = "waveform"
            menuSymbol = symbol
        case .listening:
            tint = .systemRed
            symbol = "mic.fill"
            menuSymbol = symbol
        case .caution, .danger:
            tint = status.kind == .danger ? .systemRed : .systemOrange
            symbol = "exclamationmark.triangle.fill"
            menuSymbol = symbol
        }
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.contentTintColor = tint
        let mark = armed ? DiveKeyIcon.armed : DiveKeyIcon.idle
        item.button?.image = menuSymbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) } ?? mark
        item.button?.contentTintColor = menuSymbol == nil ? nil : tint
        let warning = status.kind == .caution || status.kind == .danger
        let summary = "DiveKey · \(status.title) · " + (warning ? status.detail : readiness.stringValue)
        item.button?.toolTip = summary
        item.button?.setAccessibilityLabel(summary)
    }
}
