import AVFAudio
import AudioToolbox
import CoreAudio
import Foundation
import MediaPlayer

/// Experimental, explicitly armed input. MediaPlayer reports a *command*, not
/// its source. Keyboard and Control Center commands can also trigger voice while armed.
/// Neither this class nor its output player opens an audio input.
final class StemInput: NSObject, AVAudioPlayerDelegate {
    var onCommand: ((StemCommand, TimeInterval) -> Void)?
    /// Only a verified output loss can qualify for automatic rearming.
    /// Player and monitor failures use the ordinary disarm path.
    var onOutputLoss: ((String, ExclusiveControls?) -> Void)?
    var onDisarm: ((String) -> Void)?
    var onEvent: ((String) -> Void)?
    var onReclaim: ((String) -> Void)?

    var isArmed: Bool { player != nil }
    var armedOutput: AudioDeviceID? { player?.isPlaying == true && validRoute ? output : nil }
    private(set) var controls: ExclusiveControls?
    private(set) var squeeze: SingleSqueeze?
    // "AirPods" in these names means the selected Bluetooth headphones:
    // AirPods or any other Bluetooth audio device.
    static var airPodsOutputID: AudioDeviceID? {
        let device = defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
        return isHeadphones(device) ? device : nil
    }
    /// Whether the selected headphones say AirPods, for wording only.
    static var outputSaysAirPods: Bool {
        guard let device = airPodsOutputID else { return false }
        return looksLikeAirPods(name: name(device), model: name(device, kAudioObjectPropertyModelName))
    }
    static var airPodsSelected: Bool { airPodsOutputID != nil }
    static var airPodsRoute: AirPodsRoute? {
        guard let device = airPodsOutputID, let uid = deviceUID(device) else { return nil }
        return AirPodsRoute(device: device, uid: uid)
    }
    static var outputName: String { name(defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)) }
    static var inputName: String { name(defaultDevice(kAudioHardwarePropertyDefaultInputDevice)) }
    var airPodsInputSelected: Bool { Self.isHeadphones(Self.defaultDevice(kAudioHardwarePropertyDefaultInputDevice)) }

    /// Treat the output control as a hint about the Bluetooth mode. It does
    /// not measure sound at the ear. Never set the call or media volume.
    func outputLevel(_ device: AudioDeviceID) -> Float? {
        for selector in [kAudioDevicePropertyVolumeScalar, kAudioHardwareServiceDeviceProperty_VirtualMainVolume] {
            var addr = Self.address(selector)
            addr.mScope = kAudioDevicePropertyScopeOutput
            var value: Float32 = 0
            var size = UInt32(MemoryLayout.size(ofValue: value))
            if AudioObjectHasProperty(device, &addr),
               AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr,
               size == MemoryLayout<Float32>.size, (0...1).contains(value) {
                return value
            }
        }
        return nil
    }

    // The panel, the armed player and a pending return have separate lifetimes.
    static func observeDevices(_ changed: @escaping () -> Void) -> () -> Void {
        let keys = [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice]
        return observe(keys, changed) ?? {}
    }

    static func observeOutputs(_ changed: @escaping () -> Void) -> (() -> Void)? {
        observe([kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices], changed)
    }

    private static func observe(_ keys: [AudioObjectPropertySelector],
                                _ changed: @escaping () -> Void) -> (() -> Void)? {
        let block: AudioObjectPropertyListenerBlock = { _, _ in changed() }
        let installed = keys.filter { key in
            var addr = address(key)
            return AudioObjectAddPropertyListenerBlock(system, &addr, .main, block) == noErr
        }
        let remove = {
            for key in installed {
                var addr = address(key)
                AudioObjectRemovePropertyListenerBlock(system, &addr, .main, block)
            }
        }
        guard installed.contains(kAudioHardwarePropertyDefaultOutputDevice) else { remove(); return nil }
        return remove
    }
    var routeSummary: String {
        let input = Self.defaultDevice(kAudioHardwarePropertyDefaultInputDevice)
        let kind = input == kAudioObjectUnknown ? "unknown" : (Self.isHeadphones(input) ? "Bluetooth" : "other")
        let route = !isArmed ? "disarmed" : (validRoute ? "AirPods" : "lost")
        return "Output \(route) · default input \(kind) · player \(player?.isPlaying == true ? "on" : "off")"
    }

    private var player: AVAudioPlayer?
    private var cleanup: [() -> Void] = []
    private var output = AudioDeviceID(kAudioObjectUnknown)
    private var outputUID: String?
    private var budget = ReclaimBudget()

    private struct Failure: LocalizedError {
        var errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    /// `keepBudget` carries the reclaim history across a return of the same
    /// AirPods. Every other arming, including a rearm after sleep, starts fresh.
    func arm(mode: StemMode, controls: ExclusiveControls? = nil, returningTo expected: AirPodsRoute? = nil,
             keepBudget: Bool = false) throws {
        precondition(Thread.isMainThread)
        guard !isArmed else { return }
        guard let device = Self.airPodsOutputID else {
            throw Failure("Select your AirPods or other Bluetooth headphones as the Mac’s sound output first.")
        }
        let uid = Self.deviceUID(device)
        if let expected, device != expected.device || uid != expected.uid {
            throw Failure("AirPods changed while rearming. Check your output.")
        }
        if !keepBudget { budget = ReclaimBudget() }
        let silence = try Self.silentPlayer()
        output = device
        outputUID = uid
        player = silence
        self.controls = controls
        silence.delegate = self
        do {
            try watch(Self.system, kAudioHardwarePropertyDefaultOutputDevice, silence)
            try watch(device, kAudioDevicePropertyDeviceIsAlive, silence)
            if mode == .toggle { try watchSqueezes() }
            func beginPlayback() throws {
                guard validRoute, silence.play(), validRoute else {
                    throw Failure("Couldn’t start media controls on the selected AirPods.")
                }
            }
            if controls == nil { try beginPlayback() }

            let center = MPRemoteCommandCenter.shared()
            bind(center.nextTrackCommand, silence, .next)
            bind(center.pauseCommand, silence, .pause)
            bind(center.togglePlayPauseCommand, silence, .playPause)
            bind(center.playCommand, silence, .play)
            bind(center.stopCommand, silence, .stop)
            let info = MPNowPlayingInfoCenter.default()
            cleanup.append {
                info.playbackState = .stopped
                info.nowPlayingInfo = nil
            }
            if let controls {
                let observer = AutoReclaim()
                try observer.start(timeout: controls.armSeconds) { [weak self, weak controls, weak silence] event in
                    guard let self, let controls, let silence, self.controls === controls, self.player === silence else { return }
                    switch event {
                    case .request:
                        guard self.budget.take(at: ProcessInfo.processInfo.systemUptime) else {
                            self.fail("Too many media changes · AirPods controls off")
                            return
                        }
                        self.reassert(silence, mode: mode)
                    case .returned:
                        self.onReclaim?("DiveKey received Now Playing")
                    case .unavailable:
                        self.fail("Media monitoring unavailable · AirPods controls off")
                    }
                }
                cleanup.append { observer.cancel() }
                updateMediaInfo(mode, playing: false)
                try beginPlayback()
            }
            updateMediaInfo(mode)
        } catch {
            disarm()
            throw error
        }
    }

    private func watchSqueezes() throws {
        let monitor = BluetoothEventMonitor(), filter = SingleSqueeze()
        squeeze = filter
        cleanup.append { monitor.cancel() }
        try monitor.start(.squeeze, receive: { [weak filter] time in
            filter?.note(at: time)
        }, unavailable: { [weak self, weak filter] in
            guard let self, let filter, self.squeeze === filter else { return }
            filter.disable()
            self.onEvent?("Bluetooth detection unavailable · Single-squeeze starts blocked")
        })
    }

    private func reassert(_ silence: AVAudioPlayer, mode: StemMode) {
        guard validRoute, silence.isPlaying else {
            playbackFailed("AirPods playback unavailable · AirPods controls off")
            return
        }
        // Transition only our loop. Keep the same handlers, session identity
        // and Practice timeout, even if a squeeze arrives during the claim.
        silence.pause()
        updateMediaInfo(mode, playing: false)
        guard silence.play(), validRoute else {
            playbackFailed("Couldn't resume silent player · AirPods controls off")
            return
        }
        updateMediaInfo(mode)
        onReclaim?("Requested Now Playing after handoff")
    }

    private func updateMediaInfo(_ mode: StemMode, playing: Bool = true) {
        guard isArmed else { return }
        let info = MPNowPlayingInfoCenter.default()
        let title = controls.map { $0.live ? "DiveKey · AirPods controls" : "DiveKey · Dry run" }
        let artist = controls.map { $0.live ? mode.instruction + " · Stays on" : mode.instruction + " · Voice stays off" }
        var metadata: [String: Any] = [
            MPMediaItemPropertyTitle: title ?? "DiveKey · AirPods controls",
            MPMediaItemPropertyArtist: artist ?? mode.mediaHint,
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0
        ]
        if controls != nil { metadata[MPNowPlayingInfoPropertyElapsedPlaybackTime] = player?.currentTime ?? 0 }
        info.nowPlayingInfo = metadata
        info.playbackState = playing ? .playing : .paused
    }

    func disarm() {
        precondition(Thread.isMainThread)
        guard let silence = player else { return }
        squeeze?.cancel()
        squeeze = nil
        controls?.end()
        controls = nil
        player = nil
        output = AudioDeviceID(kAudioObjectUnknown)
        outputUID = nil
        for undo in cleanup.reversed() { undo() }
        cleanup.removeAll()
        silence.delegate = nil
        silence.stop()
    }

    deinit { disarm() }

    private func fail(_ message: String) {
        disarm()
        onDisarm?(message)
    }

    private func playbackFailed(_ message: String) {
        if !validRoute { outputLost() } else { fail(message) }
    }

    private func outputLost() {
        guard let uid = outputUID, let onOutputLoss else {
            fail("AirPods output lost. Check the output, then turn AirPods controls back on.")
            return
        }
        let previous = controls
        disarm()
        onOutputLoss(uid, previous)
    }

    private var validRoute: Bool {
        Self.defaultDevice(kAudioHardwarePropertyDefaultOutputDevice) == output
            && Self.isHeadphones(output)
            && (outputUID == nil || Self.deviceUID(output) == outputUID)
    }

    private func bind(_ command: MPRemoteCommand, _ session: AVAudioPlayer, _ event: StemCommand) {
        let oldEnabled = command.isEnabled
        command.isEnabled = true
        let token = command.addTarget { [weak self, weak session, controls] _ in
            let received = ProcessInfo.processInfo.systemUptime
            if let controls, !controls.consumes(event) {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.controls === controls else { return }
                    self.onEvent?("Exclusive · declined \(event.rawValue) · forwarding unverified")
                }
                return .noSuchContent
            }
            // A queued command for a previous arm must never start the mic.
            DispatchQueue.main.async { [weak self, weak session] in
                guard let self, let session, self.player === session else { return }
                guard self.validRoute, session.isPlaying else {
                    self.onEvent?("Media \(event.rawValue) · \(self.routeSummary)")
                    self.playbackFailed("AirPods controls stopped. Check the output, then turn them back on.")
                    return
                }
                self.onCommand?(event, received)
            }
            return .success
        }
        cleanup.append {
            command.removeTarget(token)
            command.isEnabled = oldEnabled
        }
    }

    private func watch(_ id: AudioObjectID, _ key: AudioObjectPropertySelector,
                       _ session: AVAudioPlayer) throws {
        var address = Self.address(key)
        let block: AudioObjectPropertyListenerBlock = { [weak self, weak session] _, _ in
            guard let self, let session, self.player === session else { return }
            self.onEvent?("Route notification · \(self.routeSummary)")
            if !self.validRoute {
                self.outputLost()
            }
        }
        let status = AudioObjectAddPropertyListenerBlock(id, &address, .main, block)
        guard status == noErr else {
            throw Failure("Can’t monitor the AirPods connection (Core Audio \(status)).")
        }
        cleanup.append {
            AudioObjectRemovePropertyListenerBlock(id, &address, .main, block)
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        playbackEnded(player)
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        playbackEnded(player)
    }

    private func playbackEnded(_ player: AVAudioPlayer) {
        DispatchQueue.main.async { [weak self, weak player] in
            guard let self, let player, self.player === player else { return }
            self.playbackFailed("AirPods controls stopped. Check the output, then turn them back on.")
        }
    }

    // A one-second, zero-valued PCM WAV, looped by AVFAudio. This keeps
    // Now Playing eligible without a user-space render callback or a timer.
    // It *does* keep the output route active while armed, at a battery cost.
    private static func silentPlayer() throws -> AVAudioPlayer {
        let player = try AVAudioPlayer(data: silentWAV())
        player.numberOfLoops = -1
        return player
    }

    static func silentWAV(rate: UInt32 = 48_000) -> Data {
        let size = rate * 2
        var wav = Data()
        func word<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { wav.append(contentsOf: $0) }
        }
        wav.append(contentsOf: "RIFF".utf8)
        word(36 + size)
        wav.append(contentsOf: "WAVEfmt ".utf8)
        word(UInt32(16))
        word(UInt16(1)) // PCM
        word(UInt16(1)) // mono
        word(rate)
        word(rate * 2)
        word(UInt16(2))
        word(UInt16(16))
        wav.append(contentsOf: "data".utf8)
        word(size)
        wav.append(Data(count: Int(size)))
        return wav
    }

    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func address(_ key: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: key, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func read(_ id: AudioObjectID, _ key: AudioObjectPropertySelector) -> UInt32 {
        var addr = address(key), value: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr else { return 0 }
        return value
    }

    private static func defaultDevice(_ key: AudioObjectPropertySelector) -> AudioDeviceID {
        read(system, key)
    }

    private static func name(_ device: AudioDeviceID,
                             _ key: AudioObjectPropertySelector = kAudioObjectPropertyName) -> String {
        stringProperty(device, key) ?? "Unavailable"
    }

    private static func deviceUID(_ device: AudioDeviceID) -> String? {
        guard let uid = stringProperty(device, kAudioDevicePropertyDeviceUID), !uid.isEmpty else { return nil }
        return uid
    }

    private static func stringProperty(_ device: AudioDeviceID, _ key: AudioObjectPropertySelector) -> String? {
        var addr = address(key), value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard device != kAudioObjectUnknown,
              AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr,
              let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func isHeadphones(_ id: AudioDeviceID) -> Bool {
        guard id != kAudioObjectUnknown, read(id, kAudioDevicePropertyDeviceIsAlive) == 1 else { return false }
        return isHeadphones(transport: read(id, kAudioDevicePropertyTransportType))
    }

    // Any live Bluetooth audio device. AirPods, Beats and other Bluetooth
    // headphones send the same media commands. Wired, USB, built-in and
    // AirPlay outputs never match: the controls are for a headset's own
    // buttons, and single-squeeze starts need a Bluetooth command.
    static func isHeadphones(transport: UInt32) -> Bool {
        transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    // Renamed AirPods still match by model.
    static func looksLikeAirPods(name: String, model: String) -> Bool {
        name.localizedCaseInsensitiveContains("AirPods") || model.localizedCaseInsensitiveContains("AirPods")
    }
}
