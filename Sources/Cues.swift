import AVFAudio
import Foundation

/// Synthesized locally. The most recent transition always replaces an older cue.
final class Cues: NSObject, AVAudioPlayerDelegate {
    private var current: AVAudioPlayer?

    static func waveform(_ name: String) -> Data? {
        switch name {
        case "Accepted": return Self.chime([523], beat: 0.045, peak: 0.15)
        case "Tink":    return Self.chime([784, 1175], beat: 0.155, peak: 0.32)
        case "Pop":     return Self.chime([587, 392], beat: 0.170, peak: 0.26)
        case "Timeout": return Self.chime([880, 659, 440], beat: 0.150, peak: 0.32)
        case "Basso":   return Self.chime([330, 466, 330, 466], beat: 0.135, peak: 0.38)
        case "Reminder": return Self.chime([880], beat: 0.11, peak: 0.065)
        default: return nil
        }
    }

    /// Actual playback duration for coordinating music restoration. A failed
    /// play must never hold other apps at reduced volume.
    @discardableResult
    func play(_ name: String) -> TimeInterval {
        current?.stop()
        current = nil
        guard let data = Self.waveform(name), let player = try? AVAudioPlayer(data: data) else { return 0 }
        player.delegate = self
        current = player
        guard player.play() else { current = nil; return 0 }
        return player.duration
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        if current === player { current = nil }
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        if current === player { current = nil }
    }

    private static func chime(_ notes: [Double], beat: Double, peak: Double) -> Data {
        let rate = 48_000
        let count = Int(Double(rate) * (beat * Double(notes.count) + 0.055))
        var data = Data(capacity: 44 + 2 * count)
        func write<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        write(UInt32(36 + 2 * count))
        data.append(contentsOf: "WAVEfmt ".utf8)
        write(UInt32(16))
        write(UInt16(1)) // PCM
        write(UInt16(1)) // mono
        write(UInt32(rate))
        write(UInt32(2 * rate))
        write(UInt16(2))
        write(UInt16(16))
        data.append(contentsOf: "data".utf8)
        write(UInt32(2 * count))
        var note = 0
        for frame in 0..<count {
            let time = Double(frame) / Double(rate)
            if note + 1 < notes.count, time >= beat * Double(note + 1) { note += 1 }
            let t = time - beat * Double(note)
            let duration = beat + (note == notes.count - 1 ? 0.055 : 0)
            let attack = min(1, t / 0.008)
            let release = min(1, (duration - t) / 0.042)
            let envelope = attack * release * exp(-5 * t)
            let phase = 2 * Double.pi * notes[note] * t
            let tone = 0.84 * sin(phase) + 0.16 * sin(2 * phase)
            write(Int16(peak * envelope * tone * Double(Int16.max)))
        }
        return data
    }
}
