import Foundation

let prefix: [UInt8] = [4, 0, 4, 0, 0x19, 0]
func record(_ press: UInt8, _ ear: UInt8) -> StemReport? {
    StemReport(bytes: prefix + [press, ear])
}
for press: UInt8 in 5...8 {
    precondition(record(press, 1)?.ear == .left)
    precondition(record(press, 2)?.ear == .right)
    precondition(record(press, 2)?.press.rawValue == press)
}
precondition(record(4, 2) == nil && record(9, 2) == nil)
precondition(record(6, 0) == nil && record(6, 3) == nil)
precondition(StemReport(bytes: prefix) == nil && StemReport(bytes: prefix + [6, 1, 0]) == nil)

func parse(_ message: String, _ source: String = "bluetoothd") -> Observation? {
    Observation.parse(process: source, message: message)
}
precondition(parse("AAP received: <0400040019000601>") == .report(record(6, 1)!))
precondition(parse("AACP RX 04 00 04 00 19 00 05 02") == .report(record(5, 2)!))
for invalid in ["04 00 04 00 19 00 06 01 ff", "ff 04 00 04 00 19 00 06 01",
                "0400040019000601FF", "0400040019000603", "0400040009000601"] {
    precondition(parse("AAP: " + invalid) == nil)
}
precondition(parse("AAP: 0400040019000601", "other") == nil)
precondition(parse("AAP sent: <0400040019000601>") == nil)
precondition(parse("Received AVRCP NEXT_TRACK command from device Left") == .media("Next"))
precondition(parse("Received AVRCP Next Track command from device Right Stem Press") == .media("Next"))
precondition(parse("Received AVRCP Fast Forward command from device Next") == .media("AVRCP"))
precondition(parse("Received AVRCP PAUSE command from device Right") == .media("Play/Pause"))
precondition(parse("Received Software Mute (control cmd 0x27)") == .media("Software mute"))
precondition(parse("Received XPC message UARPDataOverAACP") == .accessoryTraffic)
precondition(parse("Sending XPC message UARPDataOverAACP") == nil)
precondition(parse("stem press from right") == .hint("right"))
precondition(parse("Sending command NextTrack to com.example.Music", "mediaremoted") == .routed("other or redacted"))
precondition(parse("Sending command NextTrack to app.divekey.DiveKey", "mediaremoted") == .routed("DiveKey"))
var summary = Summary()
precondition(summary.result.contains("Inconclusive"))
_ = summary.add(.media("Next"), at: 1)
_ = summary.add(.accessoryTraffic, at: 1.2)
_ = summary.add(.accessoryTraffic, at: 2.1)
_ = summary.add(.media("Next"), at: 4)
_ = summary.add(.hint("left"))
precondition(summary.result.contains("[1, 0], outside 1"))
precondition(summary.left == 0 && summary.right == 0 && summary.hints == 1)
for pattern in [[6, 0, 0, 6], [0, 0, 0, 6, 0, 6]] {
    var trial = Summary()
    // Replay events out of order, including markers at the window's edges.
    for (index, count) in pattern.enumerated().reversed() {
        let time = Double(index * 3)
        for message in 0..<count { _ = trial.add(.accessoryTraffic, at: time + Double(message) / 5) }
        _ = trial.add(.media("Next"), at: time)
    }
    precondition(trial.result.contains("\(pattern), outside 0"))
    precondition(trial.left + trial.right == 0)
}
for time: Double? in [nil, 4.5, 5] {
    var invalid = Summary()
    _ = invalid.add(.media("Next"), at: 4)
    _ = invalid.add(.media("Next"), at: time)
    precondition(invalid.result.contains("Timing inconclusive"))
    precondition(!invalid.result.contains("[0"))
}
_ = summary.add(.accessoryTraffic)
precondition(summary.result.contains("Timing inconclusive"))

let decoder = JSONDecoder()
for status in ["Filtering the log data using a predicate", #"{"count":0,"finished":1}"#] {
    let event = try LogProbe.decode(Data(status.utf8), with: decoder)
    precondition(event == nil)
}
let sample = #"{"processImagePath":"/usr/sbin/bluetoothd","eventMessage":"Received AVRCP Next Track","machTimestamp":123,"timestamp":"2026-01-01 10:00:00.123456-0800"}"#
let event = try LogProbe.decode(Data(sample.utf8), with: decoder)
precondition(event?.machTimestamp == 123)
do {
    _ = try LogProbe.decode(Data(sample.utf8.dropLast()), with: decoder)
    preconditionFailure("Truncated log record accepted")
} catch is DecodingError {}
try testPacketLog()
print("Passed passive stem probe and PacketLogger tests.")
