import Foundation

/// The reverse-engineered Apple accessory stem report, opcode 0x0019.
/// See https://github.com/AlexAli29/auricle/blob/main/docs/PROTOCOL.md
struct StemReport: Equatable {
    enum Press: UInt8 { case single = 5, double, triple, long }
    enum Ear: UInt8 { case left = 1, right }
    let press: Press
    let ear: Ear

    init?(bytes: [UInt8]) {
        guard bytes.count == 8, bytes.starts(with: [4, 0, 4, 0, 0x19, 0]),
              let press = Press(rawValue: bytes[6]), let ear = Ear(rawValue: bytes[7]) else { return nil }
        self.press = press
        self.ear = ear
    }
}

enum Observation: Equatable {
    case report(StemReport)
    case media(String)
    case hint(String)
    case routed(String)
    case accessoryTraffic

    static func parse(process: String, message: String) -> Observation? {
        let m = message.lowercased()
        if process == "mediaremoted" {
            guard m.contains("sending command"), m.contains("nexttrack") else { return nil }
            let player = m.contains("app.divekey.divekey") ? "DiveKey" : "other or redacted"
            return .routed(player)
        }
        guard process == "bluetoothd" || process == "audioaccessoryd" else { return nil }
        if m.contains("received software mute") { return .media("Software mute") }
        if let prefix = m.range(of: "received avrcp ") {
            let command = m[prefix.upperBound...].components(separatedBy: " command from device")[0]
                .filter(\.isLetter)
            switch command {
            case "nexttrack", "next", "forward": return .media("Next")
            case "previoustrack", "previous", "backward": return .media("Previous")
            case "play", "pause", "playpause": return .media("Play/Pause")
            default: return .media("AVRCP")
            }
        }
        if m.contains("received xpc message") && m.contains("uarpdataoveraacp") { return .accessoryTraffic }

        // Only accept an isolated, complete hex payload. Do not search arbitrary
        // binary traffic for a matching substring or infer side from device names.
        if m.contains("04"), m.range(of: #"\b(sent|send|sending|outbound|tx)\b"#, options: .regularExpression) == nil {
            if let range = m.range(of: #"(?<![0-9a-f])04\s*00\s*04\s*00\s*19\s*00\s*0[5-8]\s*0[12](?=\s*[>\]\)]?\s*$)"#, options: .regularExpression),
               m[..<range.lowerBound].range(of: #"(?:^|[<:\[=(]|\b(?:aacp|aap|stem|rx|received|data|payload)\s+)\s*$"#, options: .regularExpression) != nil {
                let hex = m[range].filter { !$0.isWhitespace }
                let bytes = stride(from: 0, to: hex.count, by: 2).compactMap { UInt8(hex.dropFirst($0).prefix(2), radix: 16) }
                if let report = StemReport(bytes: bytes) { return .report(report) }
            }
        }
        if m.contains("stem press") || m.contains("stempress") || m.contains("double press") || m.contains("doublepress") {
            let words = Set(m.split { !$0.isLetter })
            let left = words.contains("left"), right = words.contains("right")
            return .hint(left == right ? "unknown" : left ? "left" : "right")
        }
        return nil
    }
}

struct Summary {
    var left = 0, right = 0, media = 0, routed = 0, hints = 0
    private var next = [Double]()
    private var messages = [Double]()
    var incomplete = false

    mutating func add(_ event: Observation, at time: Double? = nil) -> String {
        switch event {
        case .report(let report):
            if report.ear == .left { left += 1 } else { right += 1 }
            return "Candidate AAP 0x0019 · \(report.press) · \(report.ear)"
        case .media(let command):
            media += 1
            if command == "Next" {
                if let time { next.append(time) } else { incomplete = true }
            }
            return "Bluetooth · \(command) · side unknown"
        case .accessoryTraffic:
            if let time { messages.append(time) } else { incomplete = true }
            return "UARPDataOverAACP · unverified timing only"
        case .hint(let label):
            hints += 1
            return "Unverified press text · \(label)"
        case .routed(let player):
            routed += 1
            return "Next → \(player) · side unknown"
        }
    }

    var result: String {
        var counts = "AAP candidates left \(left), right \(right) · Bluetooth commands \(media) · Next routes \(routed) · text hints \(hints)"
        // Sort by event time. Separate processes can deliver log entries out of order.
        let presses = next.sorted()
        if incomplete || zip(presses, presses.dropFirst()).contains(where: { $1 - $0 <= 1 }) {
            counts += "\nTiming inconclusive. Incomplete records or overlapping one-second windows."
        } else if !presses.isEmpty {
            var nearby = Array(repeating: 0, count: presses.count)
            var index = 0
            for time in messages.sorted() {
                while index < presses.count && presses[index] + 1 < time { index += 1 }
                if index < presses.count && time >= presses[index] { nearby[index] += 1 }
            }
            let outside = messages.count - nearby.reduce(0, +)
            counts += "\nAccessory messages within 1s of each Next (not side labels) \(nearby), outside \(outside)"
            counts += "\nZero means no message observed. It cannot confirm a right squeeze."
        }
        if left + right > 0 { return counts + "\nCompare decoded reports with the actual squeeze order." }
        if media + routed + hints == 0 && !messages.isEmpty { return counts + "\nInconclusive. Accessory traffic alone." }
        if media + routed + hints == 0 { return counts + "\nInconclusive. No matching events." }
        return counts + "\nNo side-bearing AAP reports observed. Media commands alone cannot identify the earbud."
    }
}
