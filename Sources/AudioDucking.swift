import CoreAudio
import Darwin
import Foundation

enum DimmingStrength: String, CaseIterable {
    case light, medium, strong

    var title: String { rawValue.capitalized }

    // Requested gain only. The effective change depends on the audio route.
    var gain: Float {
        switch self {
        case .light: return sqrtf(0.5)
        case .medium: return 0.5
        case .strong: return 0.25
        }
    }
}

/// The media slider can return before Bluetooth finishes switching modes.
/// Wait for a stable reading and allow time even when both levels are equal.
struct AirPodsFade {
    enum Decision { case wait, settled, timeout }
    static let firstCheck = 0.6
    static let checkInterval = 0.1
    static let dimHold = 0.35
    let device: AudioDeviceID
    let initial: Float?
    private var stable: (level: Float, since: Double)?
    private static let tolerance: Float = 1 / 127

    init(device: AudioDeviceID, initial: Float?) {
        self.device = device
        self.initial = initial
    }

    mutating func observe(_ level: Float?, elapsed: Double) -> Decision {
        // A manual volume change or an unreadable control must not leave
        // other apps dimmed indefinitely.
        if elapsed >= 4 { return .timeout }
        guard let initial, let level, level <= initial + Self.tolerance else {
            stable = nil
            return .wait
        }
        if let stable, abs(stable.level - level) <= Self.tolerance {
            return elapsed >= 2.1 && elapsed - stable.since >= 1 ? .settled : .wait
        }
        stable = (level, elapsed)
        return .wait
    }
}

/// Optional attenuation for other clients of one output.
/// A gain of 1 releases this client's attenuation request.
final class AudioDucking {
    static let attenuationRamp = 0.2
    // On AirPods Pro 2 the media level returned 0.95–1.50 s after voice ended.
    static let voiceReleaseDelay = 1.6
    static let fadeSteps = 24
    static let stepDuration = 0.06
    static let airPodsStepDuration = 0.085
    typealias Apply = (AudioDeviceID, Float32, Float32) -> OSStatus
    private let apply: Apply?
    private var target: AudioDeviceID?
    // A failed release retains its original target for cleanup, but only a
    // successful dimming request can start a fade.
    private var activeStrength: DimmingStrength?
    var canFade: Bool { activeStrength != nil }

    // Undocumented Core Audio interface. Resolve only on opt-in and leave the
    // feature unavailable if this OS doesn't export the function.
    private typealias Duck = @convention(c) (AudioDeviceID, Float32, UnsafePointer<AudioTimeStamp>?, Float32) -> OSStatus
    private static let system: Apply? = {
        guard let framework = dlopen("/System/Library/Frameworks/CoreAudio.framework/CoreAudio", RTLD_LAZY | RTLD_LOCAL),
              let address = dlsym(framework, "AudioDeviceDuck") else { return nil }
        let duck = unsafeBitCast(address, to: Duck.self)
        return { device, gain, duration in duck(device, gain, nil, duration) }
    }()

    init(apply: Apply? = nil) { self.apply = apply }

    func lower(on device: AudioDeviceID, strength: DimmingStrength = .strong) -> String? {
        // A new session can take over a fade on this device without first
        // restoring full volume. Never abandon a different, unreleased output.
        activeStrength = nil
        guard target == nil || target == device else { return nil }
        guard device != kAudioObjectUnknown, let change = apply ?? Self.system else {
            return "Audio dimming unavailable"
        }
        let result = change(device, strength.gain, Float32(Self.attenuationRamp))
        guard result == noErr else { return "Audio dimming failed · Core Audio \(result)" }
        activeStrength = strength
        target = device
        return "Audio dimming requested · \(strength.title)"
    }

    // The user can change the next session's setting while Bluetooth recovers.
    func refresh(on device: AudioDeviceID) -> String? {
        guard target == device, let strength = activeStrength else { return nil }
        return lower(on: device, strength: strength)
    }

    // Use equal dB steps from the session's gain, with a distinct final release.
    func fadeStep(_ step: Int, duration: Double = AudioDucking.stepDuration) -> Bool {
        guard let strength = activeStrength, let device = target, let change = apply ?? Self.system,
              (1..<Self.fadeSteps).contains(step) else { return false }
        let progress = Float(step) / Float(Self.fadeSteps)
        let gain = powf(strength.gain, 1 - progress)
        return change(device, gain, Float32(duration)) == noErr
    }

    // Release on the original output even after an AirPods disconnect. Retain
    // failed releases for a retry on the next cleanup or quit.
    func restore() -> String? {
        activeStrength = nil
        guard let device = target, let change = apply ?? Self.system else { return nil }
        let result = change(device, 1, 0.5)
        guard result == noErr else { return "Audio restore failed · Core Audio \(result)" }
        target = nil
        return "Audio restore requested"
    }
}
