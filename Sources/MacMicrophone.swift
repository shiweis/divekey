import CoreAudio
import Foundation
import IOKit.audio

protocol MicrophoneRouting {
    var defaultInputUID: String? { get }
    var builtInInputUID: String? { get }
    /// The DJI receiver's input while it's plugged in.
    var receiverInputUID: String? { get }

    /// Call off the main thread. Returns true only after verifying the new input.
    func setDefaultInput(_ uid: String, replacing expected: String) -> Bool
}

/// Reads hardware metadata and changes only the system default input.
struct MacMicrophone: MicrophoneRouting {
    private let system = AudioHardwareSystem.shared

    var defaultInputUID: String? {
        guard let device = try? system.defaultInputDevice else { return nil }
        return inputUID(device)
    }

    var builtInInputUID: String? {
        guard let devices = try? system.devices else { return nil }
        let candidates = devices.compactMap { device -> String? in
            guard (try? device.transportType) == kAudioDeviceTransportTypeBuiltIn,
                  let uid = inputUID(device), let streams = try? device.streams,
                  streams.contains(where: isMicrophone) else { return nil }
            return uid
        }
        return candidates.count == 1 ? candidates.first : nil
    }

    var receiverInputUID: String? {
        guard let devices = try? system.devices else { return nil }
        let candidates = devices.compactMap { device -> String? in
            guard (try? device.transportType) == kAudioDeviceTransportTypeUSB,
                  MicButton.isReceiver(name: (try? device.name) ?? "", model: (try? device.modelUID) ?? "")
            else { return nil }
            return inputUID(device)
        }
        return candidates.count == 1 ? candidates.first : nil
    }

    func setDefaultInput(_ uid: String, replacing expected: String) -> Bool {
        guard !uid.isEmpty, let device = try? system.device(forUID: uid),
              inputUID(device) == uid, let original = defaultInputUID else { return false }
        if original == uid { return true }
        guard original == expected else { return false }
        do {
            try system.setDefaultInputDevice(device)
        } catch {
            return false
        }

        // Core Audio may publish the new route asynchronously. Never repeat
        // the write or override a third device selected while switching.
        for attempt in 0...40 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.025) }
            guard let current = defaultInputUID else { continue }
            if current == uid { return true }
            if current != original { return false }
        }
        return false
    }

    private func inputUID(_ device: AudioHardwareDevice) -> String? {
        guard (try? device.isAlive) == true, (try? device.canBeDefaultInputDevice) == true,
              let buffers = try? device.inputStreamConfiguration,
              buffers.contains(where: { $0.mNumberChannels > 0 }),
              let uid = try? device.uid, !uid.isEmpty else { return nil }
        return uid
    }

    // Built-in transport also covers line inputs. Some Macs identify their
    // microphone with an IOAudio terminal code instead of Core Audio's code.
    private func isMicrophone(_ stream: AudioHardwareStream) -> Bool {
        guard (try? stream.direction) == .input, let type = try? stream.terminalType else { return false }
        return type == kAudioStreamTerminalTypeMicrophone
            || (UInt32(INPUT_MICROPHONE)...UInt32(INPUT_PROCESSING_MICROPHONE_ARRAY)).contains(type)
    }
}
