import Darwin
import Foundation

private enum PacketLogError: LocalizedError {
    case unreadable, malformed

    var errorDescription: String? {
        switch self {
        case .unreadable: return "Choose a readable, regular PacketLogger file."
        case .malformed: return "Invalid, truncated or unsupported PacketLogger file."
        }
    }
}

/// Reads an existing file only. Counts all received ACL records, emitting only
/// complete report-shaped payloads. The file alone doesn't establish peer identity.
func readPacketLog(_ url: URL, onReport: (Double, StemReport) -> Void) throws -> Int {
    guard url.isFileURL,
          (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    else { throw PacketLogError.unreadable }
    let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { throw PacketLogError.unreadable }
    defer { close(fd) }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
        throw PacketLogError.unreadable
    }
    guard info.st_size > 0 else { throw PacketLogError.malformed }

    // Only header fields and 16-byte candidates are read. Never allocate a
    // buffer based on the file's declared lengths or search arbitrary payloads.
    func read(_ count: Int, at position: off_t) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        let n = bytes.withUnsafeMutableBytes { pread(fd, $0.baseAddress, count, position) }
        guard n == count else { throw PacketLogError.malformed }
        return bytes
    }

    // PacketLogger framing: github.com/wireshark/wireshark/blob/master/wiretap/packetlogger.c
    // Length excludes its own four bytes but includes seconds and microseconds.
    var bigEndian = false
    var position: off_t = 0
    var received = 0
    while position < info.st_size {
        let header = try read(12, at: position)
        if position == 0 { bigEndian = header[0] == 0 && header[1] == 0 }
        func field(_ index: Int) -> UInt32 {
            let raw = header.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: index, as: UInt32.self) }
            return bigEndian ? UInt32(bigEndian: raw) : UInt32(littleEndian: raw)
        }
        let length = off_t(field(0)), micros = field(8)
        guard (8...65535).contains(length), micros < 1_000_000,
              length + 4 <= info.st_size - position else { throw PacketLogError.malformed }
        defer { position += length + 4 }
        guard length > 8, try read(1, at: position + 12)[0] == 0x03 else { continue }
        received += 1
        guard length == 8 + 1 + 16 else { continue }
        let acl = try read(16, at: position + 13)
        // Bluetooth Core, Vol 4 E §5.4.2 and Vol 3 A §2.1. Inbound unicast
        // start, valid handle, exact little-endian lengths, dynamic L2CAP CID.
        guard (0x20...0x2e).contains(acl[1]),
              acl[2...5].elementsEqual([12, 0, 8, 0]),
              acl[7] != 0 || acl[6] >= 0x40,
              let report = StemReport(bytes: Array(acl[8...])) else { continue }
        onReport(Double(field(4)) + Double(micros) / 1_000_000, report)
    }
    return received
}
