import Foundation

func testPacketLog() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pklg")
    defer { try? FileManager.default.removeItem(at: url) }

    // Two byte orders of the PacketLogger header. ACL and L2CAP stay little-endian.
    let big: [UInt8] = [0,0,0,25, 0,0,3,232, 0,3,208,144]      // 1000.250
    let little: [UInt8] = [25,0,0,0, 232,3,0,0, 144,208,3,0]
    let report: [UInt8] = [4,0,4,0,0x19,0,5,1]
    let acl: [UInt8] = [1,0x20,12,0, 8,0,0x40,0] + report
    for header in [big, little] {
        let incoming = header + [3] + acl
        let outgoing = header + [2] + acl
        let note = header + [0xfc] + acl
        var log = Data(outgoing + incoming + note)
        // Exact prefix inside a longer, well-framed payload must be ignored.
        var longer = incoming + [0]
        longer[header == big ? 3 : 0] = 26
        longer[15] = 13
        longer[17] = 9
        log.append(contentsOf: longer)
        // Inject one inconsistency per packet, leaving the marker in place
        // except for the wrong opcode case. No substring matches are valid.
        let changes: [(Int, UInt8)] = [
            (1,0x10), (1,0x60), (1,0x2f), (2,13), (4,7), (6,4), (12,0x18)
        ]
        for (index, byte) in changes {
            var invalid = acl
            invalid[index] = byte
            log.append(contentsOf: header + [3] + invalid)
        }
        var second = incoming
        second[header == big ? 7 : 4] += 1
        second[second.count - 1] = 2
        log.append(contentsOf: second)
        try log.write(to: url)
        var times = [Double]()
        var results = [StemReport]()
        let count = try readPacketLog(url) { time, result in
            times.append(time)
            results.append(result)
        }
        precondition(count == changes.count + 3)
        precondition(times == [1000.25, 1001.25])
        precondition(results == [StemReport(bytes: report)!, StemReport(bytes: Array(second.suffix(8)))!])
    }

    let frame = big + [3] + acl
    let badMicros = Array(big.prefix(8)) + [0,15,66,64] + [3] + acl
    let badLength = [UInt8](repeating: 0xff, count: 4) + Array(frame.dropFirst(4))
    for malformed in [[], [0], Array(frame.dropLast()), badMicros, badLength, [UInt8](repeating: 0, count: 12)] {
        try Data(malformed).write(to: url)
        do {
            _ = try readPacketLog(url) { _, _ in preconditionFailure("Report from malformed record") }
            preconditionFailure("Expected malformed input rejection")
        } catch {}
    }
}
