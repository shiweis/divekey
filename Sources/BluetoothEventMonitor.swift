import Darwin
import Foundation

/// Only the time of a matching Bluetooth event leaves the reader.
struct BluetoothEventReader {
    enum Kind { case squeeze, callStart }

    private static let pause = "Received AVRCP Pause command from device "
    private static let toggle = "Received AVRCP PlayPause command from device "
    private static let callStart = "HFP Stream State: Start Advanced Transport: "
    private static let subsystem = "com.apple.bluetooth"
    private static let category = "Server.Audio"

    fileprivate static func predicate(_ kind: Kind) -> String {
        switch kind {
        case .squeeze:
            return """
            process == "bluetoothd" AND (eventMessage BEGINSWITH "\(pause)" OR eventMessage BEGINSWITH "\(toggle)")
            """
        case .callStart:
            return """
            process == "bluetoothd" AND subsystem == "\(subsystem)" AND category == "\(category)" AND eventMessage BEGINSWITH "\(callStart)"
            """
        }
    }

    private struct Record: Decodable {
        let processImagePath, eventMessage: String
        let subsystem, category: String?
        let machTimestamp: UInt64
    }
    private func matches(_ entry: Record) -> Bool {
        guard entry.processImagePath == "/usr/sbin/bluetoothd" else { return false }
        switch kind {
        case .squeeze:
            return entry.eventMessage.hasPrefix(Self.pause) || entry.eventMessage.hasPrefix(Self.toggle)
        case .callStart:
            return entry.subsystem == Self.subsystem && entry.category == Self.category
                && entry.eventMessage.hasPrefix(Self.callStart)
        }
    }

    private static let scale: mach_timebase_info_data_t = {
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        return scale
    }()
    private static let lifetime = 750_000_000 * UInt64(scale.denom) / UInt64(scale.numer)
    fileprivate static let secondsPerTick = Double(scale.numer) / Double(scale.denom) / 1e9
    fileprivate static func fresh(_ time: UInt64, now: UInt64) -> Bool {
        time <= now && now - time <= lifetime
    }

    private let kind: Kind
    private let decoder = JSONDecoder()
    private var line = Data()
    private var overflow = false
    private var last: UInt64

    init(_ kind: Kind, since: UInt64) {
        self.kind = kind
        last = since
    }

    mutating func read(_ data: Data, now: UInt64) -> [UInt64] {
        var times = [UInt64]()
        for byte in data {
            if byte != 10 {
                if line.count < 16_384 { line.append(byte) } else { overflow = true }
                continue
            }
            defer { line.removeAll(keepingCapacity: true); overflow = false }
            guard !overflow, let entry = try? decoder.decode(Record.self, from: line),
                  entry.machTimestamp > last, Self.fresh(entry.machTimestamp, now: now), matches(entry)
            else { continue }
            last = entry.machTimestamp
            times.append(last)
        }
        return times
    }
}

/// These system-wide hints cannot identify a headset or confirm voice.
final class BluetoothEventMonitor {
    private var current: Process?

    static func arguments(for kind: BluetoothEventReader.Kind) -> [String] {
        var args = ["stream", "--style", "ndjson"]
        if kind == .callStart { args += ["--timeout", "30"] }
        return args + ["--predicate", BluetoothEventReader.predicate(kind)]
    }

    func start(_ kind: BluetoothEventReader.Kind, receive: @escaping (Double) -> Void,
               unavailable: @escaping () -> Void) throws {
        precondition(Thread.isMainThread)
        cancel()
        let task = Process(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        task.arguments = Self.arguments(for: kind)
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        let since = mach_continuous_time()
        try task.run()
        current = task
        let handle = output.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var reader = BluetoothEventReader(kind, since: since)
            // On Darwin read(upToCount:) can wait for a full buffer or EOF.
            // A sparse gesture stream must deliver even one line immediately.
            while true {
                let data = handle.availableData
                if data.isEmpty { break }
                let times = reader.read(data, now: mach_continuous_time())
                guard !times.isEmpty else { continue }
                DispatchQueue.main.async { [weak self] in
                    for time in times {
                        guard self?.current === task, task.isRunning else { return }
                        // Convert the record's age into the controller's uptime clock.
                        let uptime = ProcessInfo.processInfo.systemUptime
                        let now = mach_continuous_time()
                        guard BluetoothEventReader.fresh(time, now: now) else { continue }
                        receive(uptime - Double(now - time) * BluetoothEventReader.secondsPerTick)
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.current === task else { return }
                self.cancel()
                unavailable()
            }
        }
    }

    func cancel() {
        let task = current
        current = nil
        if let task, task.isRunning { task.terminate() }
    }

    deinit { cancel() }
}
