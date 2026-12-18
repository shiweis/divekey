import Darwin
import Foundation

/// Only the direction of the handoff leaves the reader. macOS does not
/// document this diagnostic message, so ignore unknown or redacted formats.
struct HandoffReader {
    enum Change: Equatable { case lost, returned, unknown }
    static let marker = "NowPlayingClient changed from "
    private struct Record: Decodable {
        let processImagePath, eventMessage: String
        let machTimestamp: UInt64
    }
    private static let second: UInt64 = {
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        return 1_000_000_000 * UInt64(scale.denom) / UInt64(scale.numer)
    }()
    private let decoder = JSONDecoder()
    private var last: UInt64
    private var line = Data()
    private var overflow = false
    init(since: UInt64) { last = since }

    private static func direction(_ message: String) -> Change {
        guard let prefix = message.range(of: marker, options: .caseInsensitive) else { return .unknown }
        let owners = message[prefix.upperBound...].components(separatedBy: " to ")
        guard owners.count == 2 else { return .unknown }
        let ours = " app.divekey.DiveKey ("
        let wasOurs = owners[0].contains(ours)
        let isOurs = owners[1].contains(ours)
        if isOurs && !wasOurs { return .returned }
        guard wasOurs, !isOurs,
              owners[1].range(of: #" [a-zA-Z0-9_-]+(?:\.[a-zA-Z0-9_-]+)+ \("#,
                              options: .regularExpression) != nil else { return .unknown }
        return .lost
    }

    mutating func read(_ data: Data, now: UInt64) -> Change? {
        var latest: Change?
        for byte in data {
            if byte != 10 {
                if line.count < 16384 { line.append(byte) } else { overflow = true }
                continue
            }
            defer { line.removeAll(keepingCapacity: true); overflow = false }
            guard !overflow, let entry = try? decoder.decode(Record.self, from: line),
                  entry.processImagePath.hasSuffix("/mediaremoted"),
                  entry.machTimestamp > last, entry.machTimestamp <= now,
                  now - entry.machTimestamp < 2 * Self.second else { continue }
            last = entry.machTimestamp
            latest = Self.direction(entry.eventMessage)
        }
        return latest
    }
}

/// Never fight another player that repeatedly takes the controls.
struct ReclaimBudget {
    private var attempts = [Double]()

    mutating func take(at time: Double) -> Bool {
        attempts.removeAll { time - $0 >= 600 }
        guard time - (attempts.last ?? -.infinity) >= 3, attempts.count < 12 else { return false }
        attempts.append(time)
        return true
    }
}

/// One observer per arming. Only Practice has a fixed timeout.
final class AutoReclaim {
    enum Event { case request, returned, unavailable }
    private let task = Process()
    private var generation = 0
    private var active = false

    static func arguments(timeout: Int?) -> [String] {
        var args = ["stream", "--style", "ndjson"]
        if let timeout { args += ["--timeout", String(timeout + 5)] }
        return args + ["--predicate", "process == \"mediaremoted\" AND eventMessage CONTAINS[c] \"\(HandoffReader.marker)\""]
    }

    func start(timeout: Int?, _ receive: @escaping (Event) -> Void) throws {
        precondition(Thread.isMainThread)
        let pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        task.arguments = Self.arguments(timeout: timeout)
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        let since = mach_continuous_time()
        try task.run()
        active = true
        let handle = pipe.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var reader = HandoffReader(since: since)
            while true {
                let bytes = handle.availableData
                if bytes.isEmpty { break }
                guard let event = reader.read(bytes, now: mach_continuous_time()) else { continue }
                let received = ProcessInfo.processInfo.systemUptime
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.active else { return }
                    self.generation += 1
                    let ticket = self.generation
                    if event == .returned { receive(.returned) }
                    guard event == .lost else { return }
                    // Let the new player's state settle. A newer transition
                    // supersedes this request, including a spontaneous return.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                        guard let self, self.active, ticket == self.generation else { return }
                        let now = ProcessInfo.processInfo.systemUptime
                        guard now - received < 2 else { return }
                        receive(.request)
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                if self?.active == true { receive(.unavailable) }
            }
        }
    }

    func cancel() {
        active = false
        if task.isRunning { task.terminate() }
    }
    deinit { cancel() }
}
