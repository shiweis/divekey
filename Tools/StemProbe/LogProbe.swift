import Foundation

/// Fixed scope and duration. The child has its own timeout even if the probe exits.
enum LogProbe {
    struct Entry: Decodable {
        let processImagePath, eventMessage, timestamp: String
        let machTimestamp: UInt64?
    }
    private struct Footer: Decodable { let count: Int }

    // log stream prints a plain-text header and both modes can end in a
    // count record. Other undecodable lines can hide a timing marker.
    static func decode(_ line: Data, with decoder: JSONDecoder) throws -> Entry? {
        if line.isEmpty || line.starts(with: "Filtering the log data".utf8) { return nil }
        if let event = try? decoder.decode(Entry.self, from: line) { return event }
        _ = try decoder.decode(Footer.self, from: line)
        return nil
    }
    static let predicate = """
    ((process == "bluetoothd" OR process == "audioaccessoryd") AND (
        eventMessage CONTAINS[c] "Received AVRCP" OR eventMessage CONTAINS[c] "Received Software Mute"
        OR eventMessage CONTAINS[c] "stem press" OR eventMessage CONTAINS[c] "stempress"
        OR eventMessage CONTAINS[c] "double press" OR eventMessage CONTAINS[c] "doublepress"
        OR eventMessage CONTAINS[c] "04000400" OR eventMessage CONTAINS[c] "04 00 04 00"
        OR eventMessage CONTAINS[c] "AACP" OR eventMessage CONTAINS[c] "AAP "
    )) OR (process == "mediaremoted" AND eventMessage CONTAINS[c] "Sending command"
        AND eventMessage CONTAINS[c] "NextTrack")
    """
    static func run(seconds: Int, start: Date?, summary: inout Summary) throws {
        let log = Process(), pipe = Pipe()
        let now = Date()
        let cutoff = (start ?? now).addingTimeInterval(Double(seconds))
        let end = start == nil ? cutoff : min(cutoff, now)
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZ"
        log.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        let options: [String]
        if let start {
            let local = DateFormatter()
            local.locale = Locale(identifier: "en_US_POSIX")
            local.dateFormat = "yyyy-MM-dd HH:mm:ss"
            options = ["show", "--info", "--debug", "--start", local.string(from: start),
                       "--end", local.string(from: cutoff)]
        } else {
            options = ["stream", "--level", "debug", "--timeout", String(seconds)]
        }
        log.arguments = options + ["--style", "ndjson", "--predicate", predicate]
        log.standardInput = FileHandle.nullDevice
        log.standardOutput = pipe
        try log.run()
        if start == nil { print("Observing for \(seconds)s. Physical controls retain their normal actions.") }
        let decoder = JSONDecoder()
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        let tick = Double(scale.numer) / Double(scale.denom) / 1e9
        var line = Data(), overflow = false
        let handle = pipe.fileHandleForReading
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            for byte in chunk {
                if byte != 10 {
                    if line.count < 32_768 { line.append(byte) } else { overflow = true }
                    continue
                }
                defer { line.removeAll(keepingCapacity: true); overflow = false }
                guard !overflow else { summary.incomplete = true; continue }
                let entry: Entry
                do {
                    guard let record = try decode(line, with: decoder) else { continue }
                    entry = record
                } catch {
                    summary.incomplete = true
                    continue
                }
                guard let process = entry.processImagePath.split(separator: "/").last,
                      let event = Observation.parse(process: String(process), message: entry.eventMessage) else { continue }
                if event == .media("Next"),
                   (clock.date(from: entry.timestamp)?.addingTimeInterval(1) ?? .distantFuture) >= end {
                    summary.incomplete = true
                }
                let time = entry.timestamp.dropFirst(11).prefix(12).filter { $0.isNumber || $0 == ":" || $0 == "." }
                print("\(time)  \(summary.add(event, at: entry.machTimestamp.map { Double($0) * tick }))")
            }
        }
        if !line.isEmpty { summary.incomplete = true }
        log.waitUntilExit()
        guard log.terminationStatus == 0 else { throw CocoaError(.fileReadNoPermission) }
    }
}
