import AppKit
import Foundation

/// Zero-asset synthesized earcons for hands-free voice feedback: a two-note
/// wooden chime that rises when Hop starts listening and falls when it
/// sends, and short blips for errors and confirmations. Cached WAV data is played off the main thread without touching
/// AVAudioEngine or hijacking the audio session.
public enum Earcon {
    public enum Cue: CaseIterable, Sendable {
        case wake, submit, error, confirm
    }

    private static let sampleRate = 24_000
    private static var sounds: [Cue: NSSound] = [:]

    private static let cache: [Cue: Data] = [
        // G5 then D6 (up a fifth); D6 then G5 (down a fifth).
        .wake: chime([(783.99, 0.0, 0.12), (1174.66, 0.085, 0.12)], length: 0.55),
        .submit: chime([(1174.66, 0.0, 0.09), (783.99, 0.08, 0.11)], length: 0.50),
        .error: synthesize([(329.63, 0.0, 0.038, 0.16), (220.0, 0.042, 0.048, 0.14)]),
        .confirm: synthesize([(523.25, 0.0, 0.036, 0.14), (783.99, 0.044, 0.052, 0.16)]),
    ]

    public static func play(_ cue: Cue, enabled: Bool) {
        guard enabled else { return }
        let data = wavData(for: cue)
        DispatchQueue.main.async {
            let sound: NSSound?
            if let existing = sounds[cue] {
                sound = existing
            } else if let created = NSSound(data: data) {
                created.volume = 0.35
                sounds[cue] = created
                sound = created
            } else {
                sound = nil
            }
            guard let sound else { return }
            sound.stop()
            sound.currentTime = 0
            sound.play()
        }
    }

    /// Cached mono 24 kHz PCM16 WAV bytes for `cue`.
    public static func wavData(for cue: Cue) -> Data {
        cache[cue] ?? Data()
    }

    /// Struck wooden bars: a sine with a quick 4th-harmonic knock at the
    /// start, a 2 ms attack and an exponential ring-out (`decay` seconds).
    private static func chime(_ notes: [(freq: Double, start: Double, decay: Double)], length: Double, peak: Double = 0.32) -> Data {
        let count = Int(length * Double(sampleRate))
        var buffer = [Double](repeating: 0, count: count)
        for note in notes {
            let first = Int(note.start * Double(sampleRate))
            for i in 0..<(count - first) {
                let t = Double(i) / Double(sampleRate)
                let env = min(1, t / 0.002) * exp(-t / note.decay)
                let wave = sin(2 * .pi * note.freq * t) + 0.25 * sin(2 * .pi * 4 * note.freq * t) * exp(-t / 0.03)
                buffer[first + i] += wave * env
            }
        }
        let fade = Int(0.008 * Double(sampleRate))
        for i in 0..<fade { buffer[count - 1 - i] *= Double(i) / Double(fade) }
        let top = buffer.map(abs).max() ?? 1
        let pcm = buffer.map { Int16(($0 / max(top, 1e-9) * peak * 32767).rounded()).littleEndian }
        return makeWAV(pcm: pcm, sampleRate: sampleRate)
    }

    private static func synthesize(_ notes: [(freq: Double, start: Double, duration: Double, amp: Double)]) -> Data {
        let endTime = notes.map { $0.start + $0.duration }.max() ?? 0.06
        let count = max(1, Int((endTime * Double(sampleRate)).rounded()))
        var buffer = [Double](repeating: 0, count: count)
        for note in notes {
            let first = max(0, Int((note.start * Double(sampleRate)).rounded()))
            let length = max(1, Int((note.duration * Double(sampleRate)).rounded()))
            for i in 0..<length {
                let idx = first + i
                guard idx < count else { break }
                let progress = Double(i) / Double(max(1, length - 1))
                // Raised-sine envelope avoids clicks at segment edges.
                let env = sin(.pi * progress)
                let t = Double(i) / Double(sampleRate)
                let wave = sin(2 * .pi * note.freq * t) + 0.18 * sin(4 * .pi * note.freq * t)
                buffer[idx] += wave * env * note.amp
            }
        }
        var pcm = [Int16](repeating: 0, count: count)
        for i in 0..<count {
            let clamped = max(-1.0, min(1.0, buffer[i]))
            pcm[i] = Int16((clamped * 32767.0).rounded()).littleEndian
        }
        return makeWAV(pcm: pcm, sampleRate: sampleRate)
    }

    private static func makeWAV(pcm: [Int16], sampleRate: Int) -> Data {
        let dataBytes = UInt32(pcm.count * 2)
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate = UInt32(sampleRate) * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        var data = Data()
        data.reserveCapacity(44 + Int(dataBytes))
        func appendLE<T: FixedWidthInteger>(_ value: T) {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        appendLE(36 + dataBytes)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendLE(UInt32(16))
        appendLE(UInt16(1))
        appendLE(channels)
        appendLE(UInt32(sampleRate))
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bitsPerSample)
        data.append(contentsOf: "data".utf8)
        appendLE(dataBytes)
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}
