import Foundation
import Darwin

// Undocumented macOS signal also observed by MeetPods and QuickVoice.
// No microphone, log archive, device identifiers, or mute-state writes.
// Only accept a fresh bluetoothd command generated during this live session.
struct MuteLineReader {
    static let marker = "Received Software Mute (control cmd 0x27)"
    private struct Record: Decodable {
        let processImagePath, eventMessage: String
        let machTimestamp: UInt64
    }
    private var line = Data()
    private var overflow = false
    private let since: UInt64

    init(since: UInt64) { self.since = since }

    mutating func received(_ bytes: Data, at now: UInt64) -> Bool {
        for byte in bytes {
            if byte != 10 {
                if line.count < 16384 { line.append(byte) } else { overflow = true }
                continue
            }
            defer { line.removeAll(keepingCapacity: true); overflow = false }
            guard !overflow, let event = try? JSONDecoder().decode(Record.self, from: line),
                  event.processImagePath.hasSuffix("/bluetoothd"),
                  event.eventMessage.contains(Self.marker),
                  event.machTimestamp >= since, event.machTimestamp <= now,
                  now - event.machTimestamp < Self.second else { continue }
            return true
        }
        return false
    }

    private static let second: UInt64 = {
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        return 1_000_000_000 * UInt64(scale.denom) / UInt64(scale.numer)
    }()
}

final class BluetoothMute {
    private var current: Process?

    func listen(onPress: @escaping () -> Void, unavailable: @escaping () -> Void) {
        precondition(Thread.isMainThread)
        cancel()
        let task = Process()
        let output = Pipe()
        let since = mach_continuous_time()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        task.arguments = ["stream", "--style", "ndjson", "--predicate",
            "process == \"bluetoothd\" AND eventMessage CONTAINS \"\(MuteLineReader.marker)\""]
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        task.standardInput = FileHandle.nullDevice
        do { try task.run() } catch { unavailable(); return }
        current = task
        // Blocking pipe read on a worker, no polling. EOF also covers denied access.
        let handle = output.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var reader = MuteLineReader(since: since)
            while true {
                let data = handle.availableData
                guard data.isEmpty || reader.received(data, at: mach_continuous_time()) else { continue }
                let ended = data.isEmpty
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.current === task else { return }
                    self.cancel()
                    if ended { unavailable() } else { onPress() }
                }
                return
            }
        }
    }

    func cancel() {
        let old = current
        current = nil
        if let old, old.isRunning { old.terminate() }
    }
    deinit { cancel() }
}
