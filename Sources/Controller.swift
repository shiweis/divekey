import AppKit
import ApplicationServices

final class Controller {
    private let access: () -> Bool
    private let ducking: AudioDucking
    private let voiceInput: VoiceInput
    private var selectingInput = false
    private var selectedInput: String?
    /// The microphone this Skydive session borrows, if any.
    private var sessionMic: BorrowedMic?
    /// The DJI Mic's button started what runs now. Losing its receiver then
    /// stops it, or another microphone would take over.
    private(set) var startedByMicButton = false
    private(set) var inputWarning: String?
    var useMacMicrophone = false {
        didSet { inputWarning = nil }
    }
    var lowerAudio = false
    var dimmingStrength: DimmingStrength = .medium

    init(access: @escaping () -> Bool = { AXIsProcessTrusted() }, ducking: AudioDucking = AudioDucking(),
         microphone: MicrophoneRouting = MacMicrophone()) {
        self.access = access
        self.ducking = ducking
        voiceInput = VoiceInput(microphone)
    }

    let keys = Keys(), stems = StemInput(), nod = NodStop()
    var update: () -> Void = {}
    var show: () -> Void = {}
    var sound: (String) -> TimeInterval = { _ in 0 }
    private var audioGeneration = 0
    private var airPodsFade: AirPodsFade?
    private(set) var voice = Voice()
    private(set) var state = "Ready"
    private(set) var info = ""
    private(set) var action = "No input yet"
    private(set) var shortcutInfo = ""
    private(set) var testOnly = true
    private(set) var lastCheck = ""
    private(set) var taskWarning = false
    private(set) var taskNote: String?
    var taskLimit = TaskLimit() {
        didSet { if taskLimit != oldValue { clearTaskCheck() } }
    }
    private final class TaskCheck {
        let pid: pid_t
        let due: Double
        init(pid: pid_t, due: Double) { self.pid = pid; self.due = due }
    }
    private enum TaskStep { case observe, confirm, verify }
    private var taskCheck: TaskCheck?
    enum IdleStatus { case unchecked, quiet, closed, external, unavailable, failed }
    private(set) var idleStatus: IdleStatus = .unchecked
    var externalVoice: Bool { !hasSession && idleStatus == .external }
    private(set) var armIssue: String?
    var motion = false
    private(set) var stemMode: StemMode = .standard
    private var stemRouter = StemRouter()
    /// What a squeeze starts. Buttons and keyboard shortcuts always use Skydive.
    var squeezeTarget: SqueezeTarget = .standard
    /// Dictation that a squeeze started in the app in front.
    private(set) var dictation: DictationSession?
    var dictating: Bool { dictation != nil }
    private var dictationTag = 0
    /// Dictation switched the default input to this microphone and owes the
    /// previous one back. The tag cancels a pending restore.
    private var dictationInput: BorrowedMic?
    private var dictationInputTag = 0
    /// Times the start chime when dictation records from the AirPods, which
    /// drop sound while they switch to call audio.
    private var dictationCue: CallAudioCue?
    /// Controls → Send when dictation stops: after a squeeze stops dictation,
    /// press Return once the app has had time to transcribe. The app turns
    /// it on at first launch, so dictating and sending need no keyboard.
    var sendDictation = false {
        didSet { if !sendDictation { cancelSend("Send when dictation stops off") } }
    }
    /// A stopped dictation waiting for the app to transcribe before Return.
    private(set) var sending: DictationSend?
    private var sendTag = 0
    private var pendingReturn: AirPodsReturn?
    var waitingForAirPods: Bool { pendingReturn != nil }
    var resumeOnReturn = false {
        didSet {
            if !resumeOnReturn && waitingForAirPods { lost("AirPods return canceled · AirPods controls off") }
        }
    }
    // Hands-free is a standing choice. Sleep, lock and quit release the
    // controls but keep the choice, so a later squeeze can't fall through to
    // a music player. Disarming, Practice, a cancel and every safety disarm
    // clear it.
    private(set) var keepHandsFree = false {
        didSet {
            guard keepHandsFree != oldValue else { return }
            if !keepHandsFree { endRearmWatch() }
            handsFreeChoiceChanged(keepHandsFree)
        }
    }
    var handsFreeChoiceChanged: (Bool) -> Void = { _ in }
    private(set) var suspended = false
    private var rearmWatch: AirPodsReturn?
    private var rearmRevision = 0
    /// Hands-free is off for now and comes back by itself.
    var rearmPending: Bool { keepHandsFree && !handsFree && !waitingForAirPods }
    /// Ask to turn on AirPods controls when AirPods connect. Don't ask again
    /// turns it off, and Settings turns it back on.
    var askOnConnect = true
    /// AirPods controls are off and nothing will bring them back by itself,
    /// so connecting AirPods may ask about them. Never asleep or locked, and
    /// never during a dry run.
    var offersControls: Bool {
        askOnConnect && !suspended && !testOnly && !stems.isArmed && !keepHandsFree && !waitingForAirPods
    }
    private var controlsChangedAt = 0.0
    var onExit: (() -> Void)?
    private var version = 0
    private var startedAt = 0.0
    var cuesEnabled: () -> Bool = { true }
    private var airPodsAtStart: UInt32?
    private var callCue: CallAudioCue?
    private var lastReadingLive = false
    // The key can remain down across a timeout, another stop, or a mode change.
    private enum HoldTarget: Equatable { case practice(Int), voice(Int) }
    private var held: HoldTarget?
    private var currentHoldTarget: HoldTarget? {
        if simulated { return .practice(simulateID) }
        return voice.acceptsAutomaticStop ? .voice(version) : nil
    }
    private var lastSignal = ""
    private var warned = false
    // Set when sleep, lock, quit or a watched AirPods loss stops voice. A start
    // canceled before voice came on then keeps the hands-free choice.
    private var stopKeepsChoice = false
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private let worker = DispatchQueue(label:"app.divekey.menu",qos:.userInitiated)
    private var brief = false
    private var history = [String]()
    private var simulated = false
    private var simulateID = 0
    private var activation = ""
    private var sawInput = false
    private var recording = false
    private var lostControlSince: Double?
    // A single sample can miss a running Skydive. During live voice, a closed
    // reading counts only once it persists for this long.
    static let closedConfirmation = 1.0
    private var closedSince: Double?
    private(set) var micUnverified = false
    // A mute press on the AirPods stops voice. AirPods controls require it.
    var bluetoothStop = true {
        didSet { if !bluetoothStop { keepHandsFree = false } } // Hands-free requires it.
    }
    private let bluetooth = BluetoothMute()
    var eventsChanged: () -> Void = {}
    private let origin = ProcessInfo.processInfo.systemUptime
    private var events = [String]()
    var eventText: String { events.joined(separator: "\n") }
    private var lastRoute = ""
    private var lastReading = ""
    private func trace(_ event: String) {
        if events.count >= 120 { events.removeFirst() }
        events.append(String(format: "%8.3f  ", now - origin) + event)
        eventsChanged()
    }
    private func route() {
        let line = stems.routeSummary
        if line != lastRoute { trace(line); lastRoute = line }
    }
    private func captureMediaLevel(borrowing mic: BorrowedMic?) {
        // During a quick restart the slider can still be showing call volume.
        // Keep the original reference and cancel the pending release.
        let previous = airPodsFade
        airPodsFade = nil
        if ducking.canFade { audioGeneration += 1 }
        guard lowerAudio, mic == nil, let device = stems.armedOutput,
              stems.airPodsInputSelected else { return }
        if let previous, previous.device == device, ducking.canFade {
            airPodsFade = previous
        } else {
            airPodsFade = AirPodsFade(device: device, initial: stems.outputLevel(device))
        }
        trace(airPodsFade?.initial == nil ? "AirPods · media level unavailable" : "AirPods · media level saved")
    }

    private func watchCallAudio(afterSqueeze: Bool = false) {
        guard callCue == nil, let output = airPodsAtStart, cuesEnabled() else { return }
        callCue = CallAudioCue(output: output,
                               patience: afterSqueeze ? CallAudioCue.squeezePatience : CallAudioCue.patience)
    }

    private func startCue() {
        // Take over any unfinished fade without a full-volume spike.
        audioGeneration += 1
        var dimmed = false
        if lowerAudio, let device = stems.armedOutput,
           let message = ducking.lower(on: device, strength: dimmingStrength) {
            trace(message)
            dimmed = ducking.canFade
        }
        if !dimmed { restoreAudio() }

        let delay = dimmed ? AudioDucking.attenuationRamp + 0.02 : 0
        let generation = audioGeneration
        if let cue = callCue {
            cue.voiceReady(after: delay) { [weak self, weak cue] signaled in
                guard let self, let cue, self.callCue === cue else { return }
                self.callCue = nil
                guard StemInput.airPodsOutputID == cue.output else {
                    self.trace("Start cue skipped · AirPods output changed")
                    return
                }
                self.playStartCue(generation, signaled ? "Bluetooth call audio" : "AirPods timeout")
            }
        } else if dimmed {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.playStartCue(generation, "after dimming")
            }
        } else {
            playStartCue(generation, "immediate")
        }
    }

    private func playStartCue(_ generation: Int, _ reason: String) {
        guard generation == audioGeneration, simulated || phase == .live else { return }
        // A quiet sample can arrive while the phase is still live.
        guard simulated || lastReadingLive else {
            trace("Start cue skipped · Voice no longer confirmed")
            return
        }
        if sound("Tink") > 0 { trace("Start cue · " + reason) }
    }

    private func stopCue(_ name: String, afterVoice: Bool = false) {
        let duration = sound(name)
        guard ducking.canFade, name != "Basso" else { restoreAudio(); return }
        // The output can still be in call mode even with sound cues disabled.
        let cueDelay = duration > 0 ? duration + 0.05 : 0
        let delay = max(cueDelay, afterVoice ? AudioDucking.voiceReleaseDelay : 0)
        audioGeneration += 1
        let generation = audioGeneration
        trace(afterVoice ? "Voice off · waiting for media audio" : "Dry run ended · restoring audio")
        if afterVoice, let transition = airPodsFade {
            let stopped = now
            DispatchQueue.main.asyncAfter(deadline: .now() + max(cueDelay, AirPodsFade.firstCheck)) { [weak self] in
                self?.waitForMedia(transition, stopped: stopped, generation: generation)
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, generation == self.audioGeneration else { return }
            self.trace("Music fade started")
            self.fadeAudio(step: 1, generation: generation)
        }
    }

    private func waitForMedia(_ transition: AirPodsFade, stopped: Double, generation: Int) {
        guard generation == audioGeneration else { return }
        // The player can be temporarily unavailable at the mode switch.
        // A real disconnect cancels this generation through lost().
        let output = stems.armedOutput
        if let output, output != transition.device { restoreAudio(); return }
        var next = transition
        let decision = next.observe(output.flatMap(stems.outputLevel), elapsed: now - stopped)
        if decision == .wait {
            DispatchQueue.main.asyncAfter(deadline: .now() + AirPodsFade.checkInterval) { [weak self] in
                self?.waitForMedia(next, stopped: stopped, generation: generation)
            }
            return
        }
        guard output != nil else { restoreAudio(); return }
        trace(decision == .settled ? "AirPods · media level settled" : "AirPods · media wait timed out")
        // Renew the low gain on the returning media path before increasing it.
        guard let message = ducking.refresh(on: transition.device), ducking.canFade else {
            trace("AirPods · couldn’t refresh dimming")
            restoreAudio()
            return
        }
        trace(message)
        DispatchQueue.main.asyncAfter(deadline: .now() + AirPodsFade.dimHold) { [weak self] in
            guard let self, generation == self.audioGeneration else { return }
            self.trace("Music fade started")
            self.fadeAudio(step: 1, generation: generation, duration: AudioDucking.airPodsStepDuration)
        }
    }

    private func fadeAudio(step: Int, generation: Int, duration: Double = AudioDucking.stepDuration) {
        guard generation == audioGeneration else { return }
        if let transition = airPodsFade, stems.armedOutput != transition.device { restoreAudio(); return }
        guard step < AudioDucking.fadeSteps else { restoreAudio(); return }
        guard ducking.fadeStep(step, duration: duration) else {
            trace("Music fade unavailable · releasing dimming")
            restoreAudio()
            return
        }
        // One outstanding callback. A busy main queue can stretch the fade
        // slightly, but cannot bunch several gain changes together.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            self?.fadeAudio(step: step + 1, generation: generation, duration: duration)
        }
    }

    func restoreAudio() {
        audioGeneration += 1
        airPodsFade = nil
        if let message = ducking.restore() { trace(message) }
    }
    func cancelObservers() {
        callCue = nil
        AccessoryMute.shared.cancel()
        bluetooth.cancel()
        nod.stop()
    }
    private func observeStops(_ tag: Int) {
        if stems.isArmed {
            trace("Accessory mute observer on")
            AccessoryMute.shared.listen { [weak self] in
                guard let self, self.version == tag, self.phase == .live, self.stems.isArmed else { return }
                self.stop("Accessory mute")
            }
            if bluetoothStop {
                trace("Bluetooth mute stream requested")
                bluetooth.listen(onPress: { [weak self] in
                    guard let self, self.version == tag, self.phase == .live, self.stems.isArmed else { return }
                    self.stop("Bluetooth mute")
                }, unavailable: { [weak self] in
                    guard let self, self.version == tag, self.phase == .live else { return }
                    self.trace("Bluetooth mute stream unavailable")
                    if self.handsFree {
                        self.lost("Bluetooth mute unavailable · AirPods controls off")
                        return
                    }
                    self.action = "Bluetooth mute unavailable · Use Stop Voice"
                    self.update()
                })
            }
        }
        if motion && version == tag && phase == .live { nod.start() }
    }
    var phase: Voice.Phase { voice.phase }
    var hasSession: Bool { phase != .idle || simulated }
    var exclusive: Bool { stems.controls != nil }
    var handsFree: Bool { stems.controls?.live == true }
    private(set) var reclaimStatus = ""
    var canArmExclusive: Bool {
        ExclusiveControls.allowed(practice: testOnly, busy: hasSession)
        || ExclusiveControls.liveAllowed(practice: testOnly, busy: hasSession,
                                      trusted: trusted, muteStop: bluetoothStop)
    }
    var trusted: Bool { access() }

    func setup() {
        keys.onToggle = { [weak self] in
            guard let self else { return }
            self.toggle(self.keys.toggleLabel)
        }
        keys.onHold = { [weak self] down in
            guard let self else { return }
            if down {
                guard !self.hasSession else { return }
                self.start("Hold")
                self.held = self.currentHoldTarget
            } else if let target = self.held {
                self.held = nil
                if target == self.currentHoldTarget { self.stop("Release") }
            }
        }
        stems.onCommand = { [weak self] command, time in self?.handleStem(command, received: time) }
        stems.onOutputLoss = { [weak self] uid, previous in self?.outputLost(uid, previous) }
        stems.onDisarm = { [weak self] reason in self?.lost(reason, issue: true) }
        stems.onEvent = { [weak self] line in self?.trace(line); self?.update() }
        stems.onReclaim = { [weak self] status in
            guard let self, self.exclusive else { return }
            self.reclaimStatus = status
            self.trace("Auto reclaim · " + status)
            self.update()
        }
        nod.onStop = { [weak self] in self?.stop("Double nod") }
        nod.onStatus = { [weak self] msg in self?.trace(msg); self?.action = msg; self?.update() }
        do { try keys.register(); shortcutInfo = "Shortcuts ready" }
        catch { shortcutInfo = error.localizedDescription }
        lastCheck = trusted ? "Click Check Skydive to read its Session menu." : "Accessibility needed to start and stop voice."
        update()
    }
    /// Pass `rearm` only when the controls should come back by themselves:
    /// sleep, lock, quit or an opted-in wait for the same AirPods.
    func lost(_ why: String, issue: Bool = false, rearm: Bool = false) {
        pendingReturn = nil
        if !rearm { keepHandsFree = false }
        trace(why)
        if dictating { stopDictation("Safety stop") }
        cancelSend("Safety stop")
        armIssue = issue ? why : nil
        stems.disarm()
        route()
        if simulated || voice.acceptsAutomaticStop {
            stopKeepsChoice = rearm
            stop("Safety stop")
        } else if !hasSession {
            action = why
        }
        restoreAudio()
        update()
    }
    func setTest(_ value: Bool) {
        guard !hasSession, !stems.isArmed, !waitingForAirPods else { return }
        controlsChangedAt = now
        testOnly = value
        if value { clearTaskCheck(); keepHandsFree = false }
        update()
        if !value { rearmHandsFree("Practice off") }
    }
    func setMotion(_ value: Bool) {
        motion = value
        if !value { nod.stop() }
        else if phase == .live || simulated { nod.start() }
    }
    /// The gesture decides which media commands DiveKey takes and whether it
    /// listens for Bluetooth squeezes, so changing it while the controls are
    /// on restarts them. Squeezes then wait a second, as after any arming.
    func setStemMode(_ mode: StemMode) {
        guard !hasSession, !dictating, !waitingForAirPods, mode != stemMode else { return }
        controlsChangedAt = now
        guard stems.isArmed else { stemMode = mode; update(); return }
        let previous = stems.controls
        stems.disarm()
        stemMode = mode
        if let previous {
            // The same AirPods and the same dry-run deadline carry over, under
            // the same conditions as turning the controls on by hand.
            if canArmExclusive {
                let controls = ExclusiveControls(live: previous.live, mode: mode,
                                                 practiceDeadline: previous.practiceDeadline)
                requestControls(controls, keepBudget: true, reason: "Gesture changed")
            }
        } else {
            arm(true)
            stemRouter.blockRestarts(at: controlsChangedAt)
        }
        if !stems.isArmed {
            lost(armIssue ?? "Gesture changed. Turn AirPods controls back on.", issue: true)
        }
    }

    private func handleStem(_ command: StemCommand, received: Double) {
        guard stems.isArmed, received >= controlsChangedAt else {
            trace("Media \(command.rawValue) · ignored after control change")
            return
        }
        // Don't commit a start's debounce until Bluetooth confirms the squeeze.
        var next = stemRouter
        let result = next.handle(command, mode: stemMode, busy: hasSession || dictating, received: received, now: now)
        if result == .start && stemMode == .toggle {
            guard let filter = stems.squeeze else {
                trace("Media \(command.rawValue) → ignored · Bluetooth detection unavailable")
                return
            }
            filter.verify(received) { [weak self, weak filter] matched in
                guard let self, let filter, self.stems.squeeze === filter else { return }
                guard matched else {
                    self.trace("Media \(command.rawValue) → ignored · No matching Bluetooth squeeze")
                    return
                }
                guard !self.hasSession, !self.dictating, self.stemMode == .toggle, received >= self.controlsChangedAt,
                      self.stems.armedOutput != nil else { return }
                self.stemRouter = next
                self.trace("Media \(command.rawValue) → start · Bluetooth squeeze matched")
                self.squeezeStart(command)
            }
            return
        }
        stemRouter = next
        trace("Media \(command.rawValue) → \(result)")
        switch result {
        case .start: squeezeStart(command)
        case .stop: if dictating { stopDictation(on: command, received: received) } else { stop(command.rawValue) }
        case .ignore: break
        }
    }

    /// A media Pause is a squeeze or an earbud coming out. Either one stops
    /// dictation, but only a squeeze may send the message. With the single
    /// squeeze gesture Bluetooth confirms it, as it does for a start. Without
    /// that check, a Pause while the AirPods record can only be a removal,
    /// because a squeeze arrives there as a mute press.
    private func stopDictation(on command: StemCommand, received: Double) {
        let via = command.rawValue
        guard sendDictation, dictation?.heard == true else { stopDictation(via); return }
        guard let filter = stems.squeeze else {
            let removal = dictationInput == nil && stems.airPodsInputSelected
            if removal { trace("Media \(via) while the AirPods record · stopping without sending") }
            stopDictation(via, send: !removal)
            if removal { noteUnsent() }
            return
        }
        let tag = dictationTag
        filter.verify(received) { [weak self] matched in
            guard let self, self.dictationTag == tag, self.dictating else { return }
            if !matched { self.trace("Media \(via) · no matching Bluetooth squeeze · stopping without sending") }
            self.stopDictation(via, send: matched)
            if !matched { self.noteUnsent() }
        }
    }

    private func noteUnsent() {
        info = "Stopped without sending: that wasn’t a squeeze. \(startedByMicButton ? "Press" : "Squeeze") again to dictate."
        update()
    }

    // MARK: Dictation in the app in front

    /// A squeeze goes to the app in front when the person chose that and the
    /// app has its own dictation shortcut. A dry run never presses keys.
    private func squeezeStart(_ command: StemCommand) {
        if stems.controls?.permitsStart(practice: testOnly, command: command, brief: false) != false,
           let (app, pid) = dictationInFront {
            startDictation(app, pid: pid, via: command.rawValue, mic: useMacMicrophone ? .mac : nil)
        } else {
            start(command.rawValue, command: command)
        }
    }

    /// The app in front, when a squeeze or a press of the DJI Mic's button
    /// should dictate into it.
    private var dictationInFront: (DictationApp, pid_t)? {
        guard squeezeTarget == .activeApp, !testOnly, let front = ActiveApp.front,
              let app = DictationApp.matching(front.bundle) else { return nil }
        return (app, front.pid)
    }

    // MARK: The button on a DJI Mic

    /// One press. It starts what a squeeze starts, recording from the DJI mic,
    /// and stops whatever DiveKey started. It needs no AirPods.
    func micButton() {
        let via = "DJI Mic button"
        guard !suspended else {
            trace("\(via) · ignored · Mac asleep or locked")
            return
        }
        if dictating { stopDictation(via, send: true); return }
        if hasSession { stop(via); return }
        if waitingForAirPods {
            // The wait blocks every start. AirPods controls still come back
            // with the AirPods, once this session is over.
            lost("\(via) · AirPods controls paused", rearm: true)
            rearmHandsFree(via)
        }
        if let (app, pid) = dictationInFront {
            startDictation(app, pid: pid, via: via, mic: .dji)
        } else {
            start(via, mic: .dji)
        }
    }

    /// The receiver was unplugged, or its button turned off. Unplugged, macOS
    /// falls back to another microphone, so stop what the mic's button started
    /// instead of listening through that. Turned off, the button can't stop it.
    func micReceiverLost(turnedOff: Bool = false) {
        guard startedByMicButton else { return }
        let via = turnedOff ? "DJI Mic button turned off" : "DJI receiver unplugged"
        if dictating {
            stopDictation(via)
            info = "Stopped without sending: " + (turnedOff ? "the DJI Mic button was turned off." : "the DJI receiver was unplugged.")
            update()
        } else if hasSession {
            stop(via)
        }
    }

    private func startDictation(_ found: DictationApp, pid: pid_t, via: String, mic: BorrowedMic?) {
        guard !hasSession, !dictating, !waitingForAirPods else { return }
        stems.squeeze?.cancel()
        // Another squeeze before the text arrived means more to say.
        cancelSend("\(via) · dictating again")
        guard trusted else {
            state = "Accessibility needed"
            info = "Enable DiveKey in System Settings so it can press \(found.name)’s dictation shortcut."
            _ = sound("Basso"); show(); update(); return
        }
        guard let app = pressable(found) else { return }
        dictationTag += 1
        let tag = dictationTag
        dictation = DictationSession(app: app, pid: pid, started: now)
        startedByMicButton = mic == .dji
        stems.controls?.setBusy(true)
        trace("\(app.name) dictation start · \(via)")
        if sound("Accepted") > 0 { trace("Squeeze cue · starting \(app.name) dictation") }
        action = "\(via) · \(app.name) dictation"
        state = "Starting dictation…"
        info = "Wait for the rising chime before speaking."
        update()
        // The shortcut is a toggle. Pressed while the app records, it stops.
        readDictation(app, pid: pid) { [weak self] recording, running in
            guard let self, self.dictationTag == tag, self.dictating else { return }
            guard running else {
                self.endDictation("\(app.name) closed", cue: "Basso", info: "Nothing was pressed.")
                return
            }
            if recording == true {
                self.trace("\(app.name) already dictating · this squeeze stops it")
                self.stopDictation(via, send: true)
                return
            }
            self.selectDictationInput(mic, tag: tag) { [weak self] in
                self?.pressStart(app, pid: pid, tag: tag, mic: mic)
            }
        }
    }

    /// With Use the Mac's microphone on, dictation borrows it too. AirPods
    /// that record switch to call audio, where a squeeze arrives as a mute
    /// press that macOS also tries on an app that can't be muted from AirPods,
    /// showing "Cannot control mic". The Mac's microphone keeps the AirPods in
    /// media audio. The DJI Mic's button borrows the DJI mic the same way. If
    /// it can't be selected, dictation uses the current input.
    private func selectDictationInput(_ mic: BorrowedMic?, tag: Int, then press: @escaping () -> Void) {
        guard let mic, mic != dictationInput else {
            dictationInputTag += 1 // Keeps an input still held from the last dictation.
            press()
            return
        }
        releaseDictationInput()
        dictationInput = mic
        trace("\(mic.name) · selecting input for dictation")
        voiceInput.select(mic) { [weak self] uid in
            guard let self else { return }
            if let uid, self.voiceInput.isCurrent(uid) {
                self.trace("\(mic.name) · default input confirmed")
            } else {
                self.trace("\(mic.name) · unavailable · dictating with the current input")
                self.releaseDictationInput()
            }
            guard self.dictationTag == tag, self.dictating else { self.releaseDictationInput(); return }
            press()
        }
    }

    private func pressStart(_ app: DictationApp, pid: pid_t, tag: Int, mic: BorrowedMic?) {
        // Read the route before the app can start switching Bluetooth modes.
        dictationCue = nil
        if dictationInput == nil, stems.airPodsInputSelected, let output = StemInput.airPodsOutputID, cuesEnabled() {
            dictationCue = CallAudioCue(output: output, patience: CallAudioCue.squeezePatience)
        }
        captureMediaLevel(borrowing: mic)
        guard ActiveApp.press(app.shortcut, pid: pid) else {
            endDictation("Check \(app.name)", cue: "Basso", info: "DiveKey couldn’t press \(app.label) in \(app.name).")
            return
        }
        trace("\(app.name) · pressed \(app.label)")
        watchDictation(tag, after: 0.25)
    }

    /// The app with the dictation shortcut its settings name, or nil, with a
    /// warning, when there is none DiveKey can press.
    private func pressable(_ app: DictationApp) -> DictationApp? {
        let problem: String
        switch ActiveApp.savedShortcut(app) {
        case .chord(let chord):
            if chord != app.shortcut { trace("\(app.name) · dictation shortcut from its settings: \(chord.label)") }
            return app.pressing(chord)
        case .off:
            problem = "\(app.name)’s dictation shortcut is off. Set one in \(app.name)’s settings, then squeeze again."
        case .unsupported(let saved):
            problem = "DiveKey can’t press \(app.name)’s dictation shortcut, \(saved). Choose one with modifiers and a single key."
        }
        trace("\(app.name) · no dictation shortcut to press · \(problem)")
        state = "Check \(app.name)"
        info = problem
        _ = sound("Basso"); show(); update()
        return nil
    }

    /// Core Audio reads run on the worker queue, like the Skydive checks.
    private func readDictation(_ app: DictationApp, pid: pid_t, _ done: @escaping (Bool?, Bool) -> Void) {
        worker.async {
            let recording = ActiveApp.recording(app)
            let running = ActiveApp.isRunning(pid)
            DispatchQueue.main.async { done(recording, running) }
        }
    }

    private func watchDictation(_ tag: Int, after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.dictationTag == tag, let session = self.dictation else { return }
            self.readDictation(session.app, pid: session.pid) { [weak self] recording, running in
                guard let self, self.dictationTag == tag, var session = self.dictation else { return }
                let name = session.app.name
                guard running else {
                    self.endDictation("\(name) closed", cue: "Pop", info: "Dictation ended with the app.")
                    return
                }
                switch session.observe(recording, at: self.now) {
                case .confirmed:
                    self.dictation = session
                    self.trace("\(name) dictation · microphone on")
                    self.state = "Dictating in \(name)"
                    self.info = "\(self.startedByMicButton ? "Press the mic’s button" : "Squeeze once") to stop. The text goes into \(name)’s message box."
                    self.dictationStartCue(name, tag: tag)
                    self.observeDictationStops(tag)
                    self.update()
                case .endedInApp:
                    self.endDictation("Dictation off", cue: "Pop", info: "Dictation stopped in \(name).")
                    return
                case .unconfirmed:
                    self.endDictation("Check \(name)", cue: "Basso",
                        info: "\(name) didn’t start dictation. Click in its message box, then squeeze again.")
                    return
                case .none:
                    self.dictation = session
                }
                self.watchDictation(tag, after: session.heard ? 1 : 0.25)
            }
        }
    }

    /// Lower other audio, then the rising chime, as a Skydive start does.
    /// With the AirPods as the microphone the chime also waits for Bluetooth
    /// call audio, so the switch doesn't swallow it.
    private func dictationStartCue(_ name: String, tag: Int) {
        // Take over any unfinished fade without a full-volume spike.
        audioGeneration += 1
        var dimmed = false
        if lowerAudio, let device = stems.armedOutput,
           let message = ducking.lower(on: device, strength: dimmingStrength) {
            trace(message)
            dimmed = ducking.canFade
        }
        if !dimmed { restoreAudio() }
        let delay = dimmed ? AudioDucking.attenuationRamp + 0.02 : 0
        let play: (String) -> Void = { [weak self] reason in
            guard let self, self.dictationTag == tag, self.dictating else { return }
            if self.sound("Tink") > 0 { self.trace("Start cue · \(name) · " + reason) }
        }
        if let cue = dictationCue {
            cue.voiceReady(after: delay) { [weak self, weak cue] signaled in
                guard let self, let cue, self.dictationCue === cue else { return }
                self.dictationCue = nil
                guard StemInput.airPodsOutputID == cue.output else { return }
                play(signaled ? "Bluetooth call audio" : "AirPods timeout")
            }
        } else if dimmed {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { play("after dimming") }
        } else {
            play("microphone on")
        }
    }

    /// AirPods that record switch to call audio, where a squeeze arrives as a
    /// mute press instead of a media command. Either one stops dictation.
    private func observeDictationStops(_ tag: Int) {
        guard stems.isArmed, !hasSession else { return }
        AccessoryMute.shared.listen { [weak self] in
            guard let self, self.dictationTag == tag, self.dictating else { return }
            self.stopDictation("Accessory mute", send: true)
        }
        guard bluetoothStop else { return }
        bluetooth.listen(onPress: { [weak self] in
            guard let self, self.dictationTag == tag, self.dictating else { return }
            self.stopDictation("Bluetooth mute", send: true)
        }, unavailable: { [weak self] in
            guard let self, self.dictationTag == tag, self.dictating else { return }
            self.trace("Bluetooth mute stream unavailable")
        })
    }

    /// Forget the dictation. Only `stopDictation` presses the shortcut.
    private func closeDictation() -> DictationSession? {
        guard let session = dictation else { return nil }
        dictation = nil
        dictationTag += 1
        dictationCue = nil
        stems.squeeze?.cancel()
        if !hasSession { cancelObservers() }
        stems.controls?.setBusy(hasSession)
        stemRouter.blockRestarts(at: now)
        return session
    }

    private func endDictation(_ title: String, cue: String, info: String) {
        guard let session = closeDictation() else { return }
        restoreDictationInput(session)
        trace("\(session.app.name) dictation ended · \(info)")
        state = title
        self.info = info
        stopCue(cue, afterVoice: true)
        update()
    }

    /// `send` is for a squeeze: with Send when dictation stops on, the
    /// message goes too. An app that sends while dictating gets Return in
    /// place of its shortcut. Otherwise Return follows once the app has had
    /// time to transcribe.
    private func stopDictation(_ via: String, send: Bool = false) {
        guard let session = closeDictation() else { return }
        let tag = dictationTag
        let app = session.app
        let sends = send && sendDictation && session.heard
        let native = sends && app.sendsWhileDictating
        trace("\(app.name) dictation stop · \(via)")
        state = "Dictation off"
        info = "Stopped in \(app.name). \(startedByMicButton ? "Press" : "Squeeze") again to dictate."
        stopCue("Pop", afterVoice: true)
        if sends && !native { beginSend(session) }
        update()
        restoreDictationInput(session)
        readDictation(app, pid: session.pid) { [weak self] recording, running in
            guard let self else { return }
            guard running else { self.trace("\(app.name) closed · nothing pressed"); return }
            if DictationSession.shouldPress(recording: recording) {
                if native { self.pressSendWhileDictating(session, tag: tag) } else { self.pressStop(app, pid: session.pid, "") }
            } else if session.watchesLateStart(recording: recording) {
                self.trace("\(app.name) microphone not on yet · watching for a late start")
                self.watchLateStart(session, tag: tag)
            } else {
                self.trace("\(app.name) already stopped · nothing pressed")
                // Stopped in the app just before the squeeze: send after the wait.
                if native { self.beginSend(session); self.update() }
            }
        }
    }

    /// Return while the app dictates: the app stops and sends once the text
    /// is in. If its microphone is still on after a moment, Return didn't
    /// reach the message box or doesn't send there, so stop with the
    /// shortcut and leave the text for the person to send.
    private func pressSendWhileDictating(_ session: DictationSession, tag: Int) {
        let app = session.app, pid = session.pid
        guard ActiveApp.press(DictationSend.key, pid: pid) else {
            trace("\(app.name) · couldn’t press \(DictationSend.key.label)")
            pressStop(app, pid: pid, " · Return not pressed")
            return
        }
        trace("\(app.name) · pressed \(DictationSend.key.label) to stop and send")
        info = "\(app.name) sends once it has the text. \(startedByMicButton ? "Press" : "Squeeze") again to dictate."
        update()
        DispatchQueue.main.asyncAfter(deadline: .now() + DictationSend.returnStopLimit) { [weak self] in
            guard let self, self.dictationTag == tag else { return }
            self.readDictation(app, pid: pid) { [weak self] recording, running in
                guard let self, self.dictationTag == tag, running else { return }
                guard recording == true else {
                    self.trace("\(app.name) microphone off after \(DictationSend.key.label)")
                    return
                }
                self.trace("\(app.name) still dictating after \(DictationSend.key.label)")
                self.pressStop(app, pid: pid, " · Return didn’t stop dictation")
                self.info = "\(app.name) didn’t send on Return, so DiveKey stopped dictation. Send the message in \(app.name)."
                self.update()
            }
        }
    }

    private func pressStop(_ app: DictationApp, pid: pid_t, _ note: String) {
        if ActiveApp.press(app.shortcut, pid: pid) {
            trace("\(app.name) · pressed \(app.label) to stop" + note)
            return
        }
        trace("\(app.name) · couldn’t press \(app.label)")
        cancelSend("stop not pressed")
        state = "Check \(app.name)"
        info = "DiveKey couldn’t press \(app.label). Stop dictation in \(app.name)."
        _ = sound("Basso")
        update()
    }

    /// The app can open the microphone after a quick stop. Shut that start
    /// down once, until the start would have been called unconfirmed.
    private func watchLateStart(_ session: DictationSession, tag: Int) {
        guard now - session.started < DictationSession.confirmLimit else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.dictationTag == tag, !self.dictating else { return }
            self.readDictation(session.app, pid: session.pid) { [weak self] recording, running in
                guard let self, self.dictationTag == tag, !self.dictating, running else { return }
                if recording == true { self.pressStop(session.app, pid: session.pid, " · late start") }
                else { self.watchLateStart(session, tag: tag) }
            }
        }
    }

    /// Give the previous input back once the app has closed the Mac's
    /// microphone, so a recording still running doesn't follow the default
    /// input to the AirPods. A stop before the start was confirmed waits out
    /// a late start too.
    private func restoreDictationInput(_ session: DictationSession) {
        guard dictationInput != nil else { return }
        let notBefore = session.heard ? now : session.started + DictationSession.confirmLimit
        restoreDictationInput(session, tag: dictationInputTag, notBefore: notBefore, giveUpAt: now + 8)
    }

    private func restoreDictationInput(_ session: DictationSession, tag: Int, notBefore: Double, giveUpAt: Double) {
        readDictation(session.app, pid: session.pid) { [weak self] recording, running in
            guard let self, self.dictationInput != nil, self.dictationInputTag == tag else { return }
            if !running || self.now >= giveUpAt || (recording == false && self.now >= notBefore) {
                self.releaseDictationInput()
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.restoreDictationInput(session, tag: tag, notBefore: notBefore, giveUpAt: giveUpAt)
            }
        }
    }

    // MARK: Sending after a stop

    private func beginSend(_ session: DictationSession) {
        guard session.heard else { return } // Nothing was dictated.
        let app = session.app
        sendTag += 1
        sending = DictationSend(app: app, pid: session.pid, spoke: now - session.started, stopped: now)
        trace("\(app.name) · sending after the microphone is off")
        info = "Stopped in \(app.name). Sends once \(app.name) has the text."
        watchSend(sendTag)
    }

    private func watchSend(_ tag: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.sendTag == tag, let send = self.sending else { return }
            self.readDictation(send.app, pid: send.pid) { [weak self] recording, running in
                guard let self, self.sendTag == tag, var send = self.sending else { return }
                let name = send.app.name
                guard running else { self.endSend(); self.trace("\(name) closed · not sending"); return }
                let step = send.observe(recording: recording, at: self.now)
                self.sending = send
                switch step {
                case .wait:
                    self.watchSend(tag)
                case .send:
                    self.endSend()
                    self.pressSend(send)
                case .micStillOn:
                    self.endSend()
                    self.trace("\(name) microphone still on · not sending")
                    self.info = "Not sent: \(name)’s microphone stayed on."
                    self.update()
                }
            }
        }
    }

    private func pressSend(_ send: DictationSend) {
        let name = send.app.name
        guard ActiveApp.press(DictationSend.key, pid: send.pid) else {
            trace("\(name) · couldn’t press \(DictationSend.key.label)")
            info = "DiveKey couldn’t press Return. Send the message in \(name)."
            update()
            return
        }
        trace("\(name) · pressed \(DictationSend.key.label) to send · waited \(String(format: "%.1f", send.wait)) s")
        info = "Pressed Return in \(name) to send. \(startedByMicButton ? "Press" : "Squeeze") again to dictate."
        update()
    }

    private func cancelSend(_ why: String) {
        guard let send = sending else { return }
        trace("\(send.app.name) · send canceled · \(why)")
        endSend()
    }

    private func endSend() {
        sending = nil
        sendTag += 1
    }

    private func releaseDictationInput() {
        guard let mic = dictationInput else { return }
        dictationInput = nil
        dictationInputTag += 1
        voiceInput.release { [weak self] in self?.reportRelease($0, mic) }
    }

    func arm(_ value: Bool) {
        if !value { lost("AirPods controls off"); return }
        guard !exclusive, !waitingForAirPods else { return }
        keepHandsFree = false
        armIssue = nil
        do { try stems.arm(mode: stemMode); action = "AirPods controls without auto-reclaim on · " + stemMode.instruction }
        catch { action = error.localizedDescription; armIssue = action }
        trace(stems.isArmed ? action : "Could not arm")
        route()
        update()
    }
    func toggleExclusive() {
        if rearmPending {
            keepHandsFree = false
            action = "AirPods controls stay off"
            trace("Hands-free rearm canceled")
            update()
            return
        }
        if waitingForAirPods {
            lost("AirPods return canceled · AirPods controls off")
            return
        }
        if exclusive {
            lost("Auto reclaim ended · AirPods controls off")
            return
        }
        guard canArmExclusive else { return }
        stems.disarm()
        let controls = ExclusiveControls(live: !testOnly, mode: stemMode)
        requestControls(controls)
    }

    /// `keepBudget` only for the same AirPods coming back: a player that kept
    /// taking the controls before they left still counts against the budget.
    private func requestControls(_ controls: ExclusiveControls?, returningTo output: AirPodsRoute? = nil,
                                 keepBudget: Bool = false, reason: String? = nil) {
        armIssue = nil
        let name = controls.map { $0.live ? "AirPods controls" : "Dry run controls" } ?? "AirPods controls without auto-reclaim"
        do {
            try stems.arm(mode: stemMode, controls: controls, returningTo: output, keepBudget: keepBudget)
            controlsChangedAt = now
            stemRouter.blockRestarts(at: controlsChangedAt)
            if handsFree {
                keepHandsFree = true
                endRearmWatch()
            }
            reclaimStatus = handsFree ? "AirPods controls on · Auto-reclaim on" : "Dry run controls on · Voice stays off"
            action = name + " on · " + stemMode.instruction
            if let reason { trace(reason + " · " + name + " rearmed · Wait 1s") }
            trace(name + " · requested Now Playing")
            if let controls, let deadline = controls.practiceDeadline {
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline - now)) { [weak self, weak controls] in
                    guard let self, let controls,
                          self.stems.controls === controls || self.pendingReturn?.controls === controls else { return }
                    self.lost("Dry run controls ended after 10 min · AirPods controls off")
                }
            }
        } catch {
            action = error.localizedDescription
            armIssue = action
            trace(name + " unavailable · AirPods controls off")
        }
        route()
        update()
    }

    private func outputLost(_ uid: String, _ previous: ExclusiveControls?) {
        // Always stop first. A launch, failed start or ambiguous mic state
        // needs a manual check even if the device immediately comes back.
        let safe = !externalVoice && idleStatus != .failed &&
            (phase == .idle || (phase == .live && !micUnverified))
        guard resumeOnReturn, safe, !uid.isEmpty else {
            lost("Sound output changed. Check voice, then turn AirPods controls back on.", issue: true)
            return
        }
        lost("AirPods away · AirPods controls off", rearm: true)
        pendingReturn = AirPodsReturn(uid: uid, controls: previous)
        if !hasSession { watchForReturn() }
        update()
    }

    private func watchForReturn() {
        guard let wait = pendingReturn else { return }
        trace("Waiting for the same AirPods as Mac output")
        let watching = wait.watch { [weak self, weak wait] output in
            guard let self, let wait, self.pendingReturn === wait else { return }
            if self.testOnly || (wait.controls == nil && Sky.running == nil) {
                self.resumeControls(wait, output)
                return
            }
            // Inspect only. Reconnecting must never launch Skydive, issue a
            // voice command or adopt a session that started on another device.
            let revision = wait.revision
            self.worker.async { [weak self, weak wait] in
                let reading = Sky.inspect().reading
                DispatchQueue.main.async { [weak self, weak wait] in
                    guard let self, let wait, self.pendingReturn === wait, wait.revision == revision else { return }
                    guard reading.quiet else {
                        self.idleStatus = Self.idleStatus(for: reading)
                        self.lost(reading.open ? "Check Skydive before rearming." :
                            "Skydive closed · Open it, then turn AirPods controls back on.", issue: true)
                        return
                    }
                    self.idleStatus = .quiet
                    self.resumeControls(wait, output)
                }
            }
        }
        if !watching { lost("Can’t watch the AirPods output. Turn AirPods controls back on yourself.", issue: true) }
    }

    private func resumeControls(_ wait: AirPodsReturn, _ output: AirPodsRoute) {
        guard pendingReturn === wait, StemInput.airPodsRoute == output else { return }
        let previous = wait.controls
        guard resumeOnReturn, !hasSession, !stems.isArmed, !externalVoice, testOnly || trusted,
              previous == nil || (canArmExclusive && previous?.live == !testOnly && previous?.mode == stemMode),
              previous?.live != true || Sky.running != nil,
              (previous?.practiceDeadline ?? .infinity) > now else {
            lost("AirPods are back, but the controls couldn’t turn back on. Turn them on again.", issue: true)
            return
        }
        pendingReturn = nil
        // Use fresh handlers, squeeze evidence and player identity. The
        // original Practice deadline includes time spent away from the Mac.
        let next = previous.map {
            ExclusiveControls(live: $0.live, mode: $0.mode, practiceDeadline: $0.practiceDeadline)
        }
        requestControls(next, returningTo: output, keepBudget: true, reason: "AirPods returned")
    }

    // MARK: Hands-free across sleep, lock and relaunch

    /// Sleep, display sleep, screen lock, a switch to another user or quit.
    /// Voice stops and the controls are released, but hands-free stays chosen.
    func suspend(_ why: String) {
        let quiet = suspended && !stems.isArmed && !waitingForAirPods && !hasSession && !dictating
        suspended = true
        endRearmWatch()
        guard !quiet else { return }
        lost(why, rearm: true)
        if keepHandsFree { trace("Hands-free paused · Rearms when the Mac is in use") }
    }

    /// The Mac is awake, unlocked and in use again, or DiveKey just launched.
    func resume(_ why: String) {
        suspended = false
        rearmHandsFree(why)
    }

    /// Hands-free was chosen when DiveKey last quit. It requires Stop on mute press.
    func restoreHandsFree() {
        guard !keepHandsFree, !handsFree else { return }
        bluetoothStop = true
        keepHandsFree = true
        trace("Hands-free on at last quit · Rearms when ready")
        update()
    }

    /// The person chose AirPods controls when asked as AirPods connected. They
    /// come on through the same checks as a rearm: AirPods as the output,
    /// Skydive open with voice off, Accessibility. Never opens Skydive.
    func chooseHandsFree(_ why: String) {
        guard !suspended, !testOnly, !stems.isArmed, !keepHandsFree, !waitingForAirPods else { return }
        armIssue = nil
        bluetoothStop = true
        keepHandsFree = true
        action = "Turning on AirPods controls"
        trace(why + " · AirPods controls chosen · Turns on when ready")
        rearmHandsFree(why)
        update()
    }

    /// Adds a line to the event log.
    func record(_ event: String) { trace(event) }

    /// An event that can unblock a pending rearm, such as Skydive opening.
    func retryHandsFree(_ why: String) { rearmHandsFree(why) }

    private func endRearmWatch() {
        rearmWatch = nil
        rearmRevision += 1
    }

    // Rearm only what a person could arm by hand right now: AirPods as the
    // output, Skydive open with voice off, Accessibility and Stop on mute
    // press. Never launch Skydive or send it a command. Waiting uses Core
    // Audio and app notifications. While Skydive loads it also rechecks after
    // 2, 4, 8, 16, 32 and 60 seconds, then waits for the next event.
    static let rearmRetries = 6
    private func rearmHandsFree(_ why: String, retries: Int = rearmRetries) {
        guard rearmPending, !suspended else { return }
        if rearmWatch == nil {
            let watch = AirPodsReturn(uid: nil, controls: nil)
            // The first sample reports AirPods that are already the output
            // once the route has held for a second.
            let watching = watch.watch { [weak self, weak watch] _ in
                guard let self, let watch, self.rearmWatch === watch else { return }
                self.rearmHandsFree("AirPods ready")
            }
            if watching {
                rearmWatch = watch
                update()
                return
            }
            trace("Can’t watch AirPods output · Hands-free rearm needs another event")
        }
        guard !hasSession, !stems.isArmed, !testOnly, canArmExclusive, Sky.running != nil,
              let output = StemInput.airPodsRoute else { update(); return }
        rearmRevision += 1
        let revision = rearmRevision
        worker.async { [weak self] in
            let reading = Sky.inspect().reading
            DispatchQueue.main.async { [weak self] in
                guard let self, self.rearmRevision == revision, self.rearmPending, !self.suspended,
                      !self.hasSession, !self.stems.isArmed, !self.testOnly, self.canArmExclusive,
                      StemInput.airPodsRoute == output else { return }
                self.lastCheck = reading.diagnostics
                guard reading.quiet else {
                    if !self.externalVoice { self.idleStatus = Self.idleStatus(for: reading) }
                    // Skydive can still be loading after login. Voice belongs to
                    // someone else and waits for a quiet status check instead.
                    let retry = !reading.hasVoiceActivity && retries > 0
                    if retries == Self.rearmRetries {
                        self.trace("Hands-free rearm waiting · Check Skydive")
                    } else if !retry {
                        self.trace("Hands-free rearm waiting · Switch to Skydive or open DiveKey to retry")
                    }
                    if retry {
                        let delay = min(60, Double(1 << (Self.rearmRetries + 1 - retries)))
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                            guard let self, self.rearmRevision == revision else { return }
                            self.rearmHandsFree(why, retries: retries - 1)
                        }
                    }
                    self.update()
                    return
                }
                self.idleStatus = .quiet
                self.requestControls(ExclusiveControls(live: true, mode: self.stemMode), returningTo: output,
                                     reason: why)
            }
        }
    }
    // Another player can take Now Playing while the silent stream is healthy.
    // Only a user request can restart it. Never claim ownership on playback alone.
    func reclaimControls() {
        guard !hasSession, stems.isArmed, !exclusive else { return }
        trace("Reclaim requested · restarting player")
        armIssue = nil
        stems.disarm()
        do {
            try stems.arm(mode: stemMode)
            controlsChangedAt = now
            stemRouter.blockRestarts(at: controlsChangedAt)
            action = "Player restarted · Wait 1s, then check DiveKey in Now Playing."
            trace("Player restarted · media routing unverified")
        } catch {
            action = error.localizedDescription
            armIssue = action
            trace("Reclaim failed · disarmed")
        }
        route()
        update()
    }
    private func clearTaskCheck() {
        taskCheck = nil
        taskNote = nil
        taskWarning = false
    }
    // Only an observed, stoppable task at voice-off can get a cutoff. Skydive
    // offers no task ID. Drop the timer as soon as we observe it end.
    private func beginTaskCheck(_ snap: Sky.Snapshot) {
        let minutes = taskLimit.minutes
        guard taskLimit.enabled, TaskLimit.range.contains(minutes), snap.pid > 0, !testOnly else { return }
        guard snap.reading.taskStopEnabled == true else {
            trace("Auto-stop skipped · " + snap.reading.taskSummary)
            if snap.reading.taskStopEnabled == nil {
                taskWarning = true
                taskNote = "Couldn’t check Stop Skydive when voice stopped. No timer was set."
            }
            return
        }
        let check = TaskCheck(pid: snap.pid, due: now + Double(minutes * 60))
        taskCheck = check
        taskNote = "Task limit · \(minutes) min after voice stopped, even if Skydive is still working."
        trace("Task time limit · \(minutes) min after voice")
        schedule(check, .observe, after: 30)
    }

    private func schedule(_ check: TaskCheck, _ step: TaskStep, after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak check] in
            guard let self, let check, self.taskCheck === check, !self.hasSession, !self.externalVoice else { return }
            self.worker.async {
                let sampled = ProcessInfo.processInfo.systemUptime
                let snap = Sky.inspect()
                DispatchQueue.main.async {
                    guard self.taskCheck === check, !self.hasSession, !self.externalVoice, !self.testOnly else { return }
                    self.handleTaskCheck(check, step, snap, sampled: sampled)
                }
            }
        }
    }

    private func handleTaskCheck(_ check: TaskCheck, _ step: TaskStep, _ snap: Sky.Snapshot, sampled: Double) {
        defer { update() }
        let s = snap.reading
        lastCheck = s.diagnostics
        guard snap.pid == check.pid, trusted else {
            clearTaskCheck()
            trace("Task check canceled · Skydive changed or access lost")
            return
        }
        if s.hasVoiceActivity {
            receivePostStop(snap)
            return
        }
        if step == .verify {
            clearTaskCheck()
            if s.taskStopEnabled == false && s.quiet && s.indicator != "Task running" &&
                s.activity != .working && s.activity != .thinking {
                action = "Auto-stop · Stop Skydive is now disabled"
            } else {
                action = "Task stop unconfirmed · Check Skydive"
                taskWarning = true
                taskNote = "Task stop unconfirmed. Check Skydive. DiveKey won’t retry the command."
            }
            trace(action)
            return
        }
        observeTaskChange(snap)
        guard taskCheck === check else { return }
        let remaining = check.due - now
        if remaining > 0 {
            schedule(check, .observe, after: min(30, remaining))
            return
        }
        guard s.canStopTask, now - sampled < 1 else {
            let note = "Auto-stop deferred · Status unclear. Rechecking in 30s."
            if taskNote != note { trace(note) }
            taskNote = note
            schedule(check, .observe, after: 30)
            return
        }
        if step == .observe {
            trace("Task check · Voice off · Stop Skydive available · " + s.activity.rawValue)
            schedule(check, .confirm, after: 1)
            return
        }
        // One explicit menu press. Even a timeout can mean it was accepted.
        let result = snap.pressTaskStop()
        trace("AX Stop Skydive · " + result.rawValue)
        taskNote = "Checking whether Skydive stopped the task…"
        schedule(check, .verify, after: 2)
    }

    private func observeTaskChange(_ snap: Sky.Snapshot) {
        guard let check = taskCheck else { return }
        if snap.pid != check.pid || snap.reading.taskStopEnabled == false ||
            ["Connecting", "Listening UI", "Mic muted"].contains(snap.reading.indicator) {
            clearTaskCheck()
            trace("Auto-stop canceled · Task, voice or Skydive changed")
        }
    }
    // A delayed reconnect or an external restart must not leave a stale green light.
    // These checks can only warn. They never end a session the user started elsewhere.
    private func checkAfterStop(_ tag: Int) {
        for seconds in [2, 6, 15] {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(seconds)) { [weak self] in
                guard let self, self.version == tag, !self.hasSession else { return }
                self.worker.async {
                    let snap = Sky.inspect()
                    DispatchQueue.main.async {
                        guard self.version == tag, !self.hasSession else { return }
                        self.receivePostStop(snap)
                    }
                }
            }
        }
    }
    private func receivePostStop(_ snap: Sky.Snapshot) {
        let s = snap.reading
        observeTaskChange(snap)
        lastCheck = s.diagnostics
        if s.hasVoiceActivity {
            version += 1
            clearTaskCheck()
            disarmHandsFree()
            trace("Late voice activity detected")
            idleStatus = .external
            state = "Voice on again"
            info = "Skydive reports voice after a stop. Check its microphone now."
            _ = sound("Basso")
            show()
        }
        update()
    }
    func check(retry: Bool = true) {
        guard !hasSession else { return }
        let tag = version
        worker.async { [weak self] in
            let snap = Sky.inspect()
            let x = snap.reading
            DispatchQueue.main.async { [weak self] in
                guard let self, self.version == tag, !self.hasSession else { return }
                self.lastCheck = x.diagnostics
                self.observeTaskChange(snap)
                if x.hasVoiceActivity || (self.taskWarning && x.taskStopEnabled == false) { self.clearTaskCheck() }
                // One retry for a transiently inaccessible menu. No recurring idle polling.
                if retry && x.open && !x.start && !x.stop && x.input != true && self.trusted {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                        guard let self, self.version == tag, !self.hasSession else { return }
                        self.check(retry: false)
                    }
                }
                if !self.externalVoice || x.quiet {
                    self.idleStatus = Self.idleStatus(for: x)
                }
                if self.externalVoice && self.waitingForAirPods {
                    self.lost("Voice outside DiveKey · AirPods return canceled", issue: true)
                }
                if x.quiet { self.rearmHandsFree("Skydive quiet") }
                self.update()
            }
        }
    }

    // External voice stays flagged until Skydive reports a quiet menu. A closed
    // Skydive is a normal idle state: Start Voice opens it.
    private static func idleStatus(for reading: Reading) -> IdleStatus {
        if reading.quiet { return .quiet }
        if reading.hasVoiceActivity { return .external }
        return reading.open ? .unavailable : .closed
    }

    func toggle(_ via: String) {
        if hasSession { stop(via) } else { start(via) }
    }
    private func disarmHandsFree(keepChoice: Bool = false) {
        pendingReturn = nil
        if !keepChoice { keepHandsFree = false }
        guard handsFree else { return }
        restoreAudio()
        stems.disarm()
        trace("AirPods controls off")
        route()
    }
    /// `mic` is the microphone to borrow, instead of the choice in Settings.
    func start(_ via: String, briefTest: Bool = false, command: StemCommand? = nil, mic: BorrowedMic? = nil) {
        guard !hasSession, !waitingForAirPods, !(testOnly && briefTest) else { return }
        if externalVoice { check(); show(); return }
        // Skydive and an app's dictation never listen at once, and Skydive
        // starts from the input the person chose.
        if dictating { stopDictation("\(via) · Skydive start") }
        cancelSend("\(via) · Skydive start")
        releaseDictationInput()
        if let controls = stems.controls {
            guard controls.permitsStart(practice: testOnly, command: command, brief: briefTest) else { return }
            guard canArmExclusive else {
                lost("Check Accessibility · AirPods controls off")
                return
            }
            if controls.live {
                guard Sky.running != nil else {
                    lost("Open Skydive with voice off, then turn AirPods controls on.")
                    return
                }
                controls.setBusy(true)
            }
        }
        stems.squeeze?.cancel()
        sessionMic = mic ?? (useMacMicrophone ? .mac : nil)
        startedByMicButton = mic == .dji
        history = [via]
        let kind = handsFree ? "AirPods controls" : (briefTest ? "2s test" : (testOnly ? "Dry run" : "Live"))
        trace("\(kind) start · \(via) · \(stemMode.rawValue) · Bluetooth option \(bluetoothStop) · motion \(motion)")
        lastRoute = ""
        lastReading = ""
        route()
        action = "\(via) · Start"
        if testOnly {
            airPodsFade = nil
            simulated = true
            stems.controls?.setBusy(true)
            let practiceLimit = 15
            state = "Dry run · talking"
            info = "Mic off · Ends in \(practiceLimit)s. Squeeze once or click Stop dry run."
            startCue()
            if motion { nod.start() }
            simulateID += 1
            let ticket = simulateID
            DispatchQueue.main.asyncAfter(deadline:.now()+Double(practiceLimit)) { [weak self] in
                if let self, self.simulateID == ticket && self.simulated { self.stop("Practice timeout") }
            }
            update()
            return
        }
        guard trusted else {
            disarmHandsFree()
            state = "Accessibility needed"
            info = "Enable DiveKey in System Settings, then try again."
            _ = sound("Basso"); show(); return
        }
        state = "Starting voice…"
        clearTaskCheck()
        idleStatus = .unchecked
        info = "Wait for the rising chime."
        startedAt = now
        brief = briefTest
        lastSignal = ""
        warned = false
        stopKeepsChoice = false
        recording = false
        lostControlSince = nil
        closedSince = nil
        sawInput = false
        let cold = !handsFree && Sky.running == nil
        voice.begin(now, launching: cold)
        version += 1
        let tag = version
        if command != nil || startedByMicButton, sound("Accepted") > 0 { trace("Squeeze cue · starting voice") }
        // Read the route before Skydive can start switching Bluetooth modes.
        airPodsAtStart = sessionMic == nil && stems.airPodsInputSelected ? StemInput.airPodsOutputID : nil
        // A squeeze start always has the switch to call audio ahead of it,
        // whether or not Skydive shows Connecting on the way.
        if cold || command != nil { watchCallAudio(afterSqueeze: command != nil) }
        captureMediaLevel(borrowing: sessionMic)
        update()
        if brief {
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(12)) { [weak self] in
                guard let self, self.version == tag, self.voice.acceptsAutomaticStop else { return }
                self.stop("Test limit")
            }
        }
        // A cold launch can activate voice by itself. For a running Skydive
        // wait for a quiet menu before touching the system microphone.
        if sessionMic != nil {
            inputWarning = nil
            if cold { prepareInput(tag, launch: true) }
            else { tick(tag) }
        } else if handsFree { tick(tag) }
        else { launchSkydive(tag) }
    }
    private func prepareInput(_ tag: Int, launch: Bool) {
        guard let mic = sessionMic else { return }
        selectingInput = true
        trace("\(mic.name) · selecting input")
        voiceInput.select(mic) { [weak self] uid in
            guard let self, tag == self.version, self.phase == .opening else { return }
            guard let uid, self.voiceInput.isCurrent(uid) else {
                self.voice = Voice()
                if mic == .mac {
                    self.inputWarning = "Mac mic unavailable. Check Sound → Input or turn this off."
                    self.fail("Check Sound → Input or turn off Use Mac microphone and retry.")
                } else {
                    self.fail("The DJI mic isn’t available as a sound input. Check Sound → Input and replug its receiver.")
                }
                return
            }
            self.selectingInput = false
            self.selectedInput = uid
            self.trace("\(mic.name) · default input confirmed")
            // Never reuse an AX snapshot from before the switch.
            if launch && Sky.running == nil {
                self.launchSkydive(tag)
            } else {
                // If someone opened Skydive during selection, its voice
                // belongs to them. Apply the normal warm-start guard.
                if launch {
                    self.voice = Voice()
                    self.voice.begin(self.now)
                }
                self.tick(tag)
            }
        }
    }
    private func releaseInput() {
        guard selectingInput || selectedInput != nil else { return }
        selectingInput = false
        selectedInput = nil
        let mic = sessionMic ?? .mac
        voiceInput.release { [weak self] in self?.reportRelease($0, mic) }
    }
    private func reportRelease(_ result: VoiceInput.Result, _ mic: BorrowedMic) {
        switch result {
        case .restored: trace("\(mic.name) · previous input restored")
        case .changed: trace("\(mic.name) · keeping changed input")
        case .unavailable:
            inputWarning = "Couldn’t restore the previous mic. Check Sound → Input."
            trace("\(mic.name) · restore unavailable")
            update()
        }
    }
    /// On quit, give back an input that dictation still holds, then wait for
    /// the queued writes.
    func finishInput() {
        cancelSend("Quit")
        releaseDictationInput()
        voiceInput.finish()
    }

    private func launchSkydive(_ tag: Int) {
        // A delayed launch completion cannot restart a canceled request.
        Sky.launch { [weak self] error in
            guard let self, tag == self.version, self.phase == .opening else { return }
            if let error { self.voice = Voice(); self.fail(error); return }
            self.tick(tag)
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+11) { [weak self] in
            guard let self, self.version == tag, self.phase == .opening else { return }
            self.stop("Launch timeout")
        }
    }
    func stop(_ via: String, force: Bool = false) {
        if dictating {
            stopDictation(via)
            if !hasSession { return }
        }
        stems.squeeze?.cancel()
        if simulated {
            trace("Dry run stop · \(via)")
            stemRouter.blockRestarts(at: now)
            stems.controls?.setBusy(false)
            simulated = false; nod.stop(); simulateID += 1
            state = "Dry run · stopped"; action = "Dry run · " + (history + [via]).joined(separator:" → ")
            info = "No voice command was sent."
            stopCue(via == "Practice timeout" ? "Timeout" : "Pop"); update(); return
        }
        if phase == .closing { return }
        if !hasSession && !force { return }
        clearTaskCheck()
        if !hasSession { disarmHandsFree() }
        trace("Stop requested · \(via)")
        route()
        cancelObservers()
        action = "\(via) · Stop"
        if !hasSession && !trusted { fail("Check Skydive manually. DiveKey needs Accessibility access."); return }
        version += 1
        // Even a cold start is safe to cancel before we try to launch the app.
        if selectingInput { voice = Voice() }
        else { voice.stop(now) }
        micUnverified = false
        if phase == .idle {
            releaseInput()
            restoreAudio()
            disarmHandsFree(keepChoice: stopKeepsChoice)
            stemRouter.blockRestarts(at: now)
            state = "Start canceled"; info = "Released before Start Voice was sent."; update(); return
        }
        state = "Stopping voice…"; info = "Checking the menu and microphone."
        update(); tick(version)
    }
    private func fail(_ reason: String) {
        if phase == .idle { releaseInput() }
        restoreAudio()
        disarmHandsFree()
        cancelObservers()
        trace("Failed · \(phase.rawValue) · check Skydive")
        if !externalVoice { idleStatus = .failed }
        state = phase == .uncertain ? "Check mic in Skydive now" : "Couldn’t start voice"
        info = reason
        _ = sound("Basso"); show()
    }
    private func tick(_ tag: Int) {
        guard tag == version, voice.monitoring else { return }
        worker.async { [weak self] in
            let snap = Sky.inspect()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.version == tag else { return }
                self.consume(snap, tag)
            }
        }
    }
    private func consume(_ snap: Sky.Snapshot, _ tag: Int) {
        // Skydive may record through macOS screen capture. Voice decides
        // whether that microphone belongs to this session.
        let s = voice.attributed(snap.reading)
        // Treat one closed reading during live voice as a missed sample. Keep
        // the state and check again. A real quit is confirmed a second later.
        if phase == .live && !s.open {
            let since = closedSince ?? now
            if closedSince == nil { trace("Skydive not found · Rechecking") }
            closedSince = since
            if now - since < Self.closedConfirmation {
                scheduleTick(tag)
                return
            }
        } else { closedSince = nil }
        let before = phase
        lastReadingLive = s.live
        if (before == .opening || before == .starting) && s.indicator == "Connecting" {
            watchCallAudio()
        }
        if before == .opening, sessionMic != nil, selectedInput == nil, s.quiet {
            prepareInput(tag, launch: false)
            return
        }
        if s.input == true { sawInput = true }
        let timestamp = now
        let startedHere = voice.sentStart || recording
        let effect = voice.step(s, timestamp)
        if phase == .idle {
            releaseInput()
            if s.quiet { idleStatus = .quiet }
            else if s.hasVoiceActivity { idleStatus = .external }
        }
        let viaCapture = s.input == true && snap.reading.input != true ? " via screen capture" : ""
        let observation = "AX start \(s.start) stop \(s.stop) · \(s.indicator) · input \(s.input.map { $0 ? "active" : "idle" } ?? "unknown")\(viaCapture) · \(s.taskSummary)"
        if observation != lastReading { trace(observation); lastReading = observation }
        if effect != .wait { trace("\(effect) · \(phase.rawValue)") }
        if stems.isArmed { route() }
        if phase == .idle && before != .idle { stemRouter.blockRestarts(at: timestamp) }
        let changed = lastCheck != s.diagnostics
        lastCheck = s.diagnostics
        // Losing the listening badge alone is common. Only loss of control or
        // a conflicting indication starts the hands-free safety deadline.
        // A closed reading gets here only after it persisted (see above).
        if handsFree && phase == .live && !s.canContinue && !s.quiet {
            let since = lostControlSince ?? timestamp
            lostControlSince = since
            if !s.open || timestamp - since >= 5 {
                lost("Lost Skydive voice status · Check microphone")
                return
            }
        } else { lostControlSince = nil }
        let wasUnverified = micUnverified
        // A quiet sample has its own short debounce in Voice.step.
        micUnverified = phase == .live && (s.quiet ? wasUnverified : !s.live)
        if phase == .live && wasUnverified != micUnverified {
            if micUnverified {
                trace("Mic unverified · Monitoring continues")
                state = "Mic unverified"
                info = handsFree ? "Skydive may still hear you. Squeeze once or use Stop Voice." :
                    "Skydive may still hear you. Use Stop Voice when done."
            } else {
                trace("Voice confirmed again")
                showListening(s)
            }
        }
        if s.stop && !s.indicator.isEmpty && s.indicator != "Voice available" { lastSignal = s.indicator }
        if (before == .opening || before == .starting) && s.stop && s.input != true {
            state = "Waiting for mic…"
            info = (lastSignal.isEmpty ? "Voice mode requested" : lastSignal) + " · Waiting for active audio input."
        }
        if phase == .closing && before != .closing {
            cancelObservers()
            warned = before != .live
            if before == .live {
                trace("Stop requested · Skydive mute")
                action = "Skydive mute · Stop"
                state = "Stopping voice…"
                info = "Mute detected. Confirming voice is off."
            } else {
                state = "Safety stop…"
                info = "Couldn’t verify input. Closing voice."
            }
        }
        switch effect {
        case .pressStart, .pressStop:
            let inputChanged = effect == .pressStart && selectedInput.map { !voiceInput.isCurrent($0) } == true
            let result: Sky.Snapshot.Press = inputChanged ? .notSent : snap.press(effect == .pressStart)
            trace("AX \(effect) · \(result.rawValue)")
            if result == .notSent {
                voice.pressNotDispatched(effect)
                if phase == .idle {
                    stemRouter.blockRestarts(at: now)
                    fail(inputChanged ? "Input changed. Check Sound → Input and retry." :
                        "Start Voice changed before the press. Check Skydive and retry.")
                } else if effect == .pressStart {
                    warned = true
                    state = "Checking launch…"
                    info = "Start Voice changed. Checking for automatic voice."
                }
            }
        case .ready:
            recording = true
            let latency = String(format:"%.2fs",now-startedAt)
            activation = latency
            showListening(s)
            action += " · \(latency)"
            if brief {
                DispatchQueue.main.asyncAfter(deadline:.now() + .seconds(2)) { [weak self] in
                    guard let self, self.version == tag, self.phase == .live else { return }
                    self.stop("2-second test")
                }
            }
            observeStops(tag)
            guard version == tag, phase == .live else { return }
            startCue()
        case .reminder:
            if !brief {
                if !micUnverified { info = "Voice still on after one minute · Use Stop Voice when you’re done." }
                _ = sound("Reminder")
            }
        case .ended:
            cancelObservers()
            if recording && !warned {
                if handsFree {
                    stems.controls?.setBusy(false)
                    trace("Hands-free ready · Voice off · Still armed")
                }
            } else if handsFree {
                disarmHandsFree()
                armIssue = "Turned off because Skydive didn’t confirm it was listening. Check Skydive, then turn AirPods controls back on."
            } else {
                // Sleep or lock already released the controls. An unverified
                // start still needs a manual check before hands-free returns.
                keepHandsFree = false
            }
            checkAfterStop(tag)
            if startedHere && s.quiet { beginTaskCheck(snap) }
            state = "Voice stopped"
            info = warned ? "Start was unverified. Voice is now off." : "Voice off · Skydive can finish its task."
            if handsFree { info = "Voice off · Wait 1s · " + stemMode.instruction }
            if brief && recording {
                let source = before == .live ? "Skydive stopped" : action
                action = source + " → off · " + activation + (sawInput ? " · input seen" : " · input unverified")
            } else if !recording {
                action = "Start unverified · Stop Voice confirmed"
                info = (lastSignal.isEmpty ? "Menu changed" : lastSignal) + " · No active microphone detected."
            } else {
                action = (history + [(before == .live ? "Skydive stopped" : action)]).joined(separator:" → ") + " · " + activation
            }
            stopCue((warned || !recording) ? "Basso" : "Pop", afterVoice: true)
            recording = false
            if s.quiet { watchForReturn() }
        case .failed:
            if phase != .uncertain && !s.indicator.isEmpty {
                fail("Skydive reports " + s.indicator + ". Check Skydive directly.")
                break
            }
            fail(phase == .uncertain ? "Off is unconfirmed. Use Session → Stop Voice and retry Stop here." : "No enabled Start Voice. Check Skydive setup and its English Session menu.")
        case .canceled:
            restoreAudio()
            disarmHandsFree(keepChoice: stopKeepsChoice)
            cancelObservers()
            if s.quiet { checkAfterStop(tag) }
            if externalVoice {
                trace("Start canceled · Voice activity outside DiveKey")
                action = "Start canceled · Check Skydive"
                state = "Check Skydive"
                info = "Skydive may already be listening. No voice command was sent."
            } else {
                state = "No change"
                info = "Input is off."
            }
        case .wait: break
        }
        if before != phase || changed || wasUnverified != micUnverified || effect != .wait { update() }
        if voice.monitoring { scheduleTick(tag) }
        else if phase == .idle {
            rearmHandsFree("Voice off")
            onExit?()
        }
    }

    private func scheduleTick(_ tag: Int) {
        DispatchQueue.main.asyncAfter(deadline:.now() + (phase == .live ? 0.6 : 0.15)) { [weak self] in self?.tick(tag) }
    }

    private func showListening(_ s: Reading) {
        state = s.input == true ? "Listening" : "Voice on"
        info = startedByMicButton ? "Voice on · Press the mic’s button to stop." :
            handsFree ? "Squeeze once to stop · AirPods controls stay on." :
            (brief ? "Voice test · Stopping in 2 seconds." : "Voice on · Use Stop Voice when you’re done.")
    }
}
