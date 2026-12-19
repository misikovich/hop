import Foundation
import FreefallCore

/// One input stream, two consumers. Only .audio is eligible for push to talk.
/// Timings use PCM blocks, never wall time or the speed of the computer.
final class WakeGate {
    enum Event: Equatable {
        case detected, audio(Data), end, timeout, tooLong, overrun
    }

    private let detector: WakeDetecting
    private static let blockMS = 40
    private var history: [Data] = []
    private var tail = 0
    private var turn = false
    private var streaming = false
    private var elapsed = 0
    private var voiced = 0
    private var quiet = 0
    private var cooldown = 0
    private var floorDB = -65.0

    init(_ detector: WakeDetecting) { self.detector = detector }

    private static func db(_ data: Data) -> Double {
        let power = data.withUnsafeBytes { raw in
            raw.bindMemory(to: Int16.self).reduce(0.0) { sum, sample in
                let x = Double(Int16(littleEndian: sample)) / 32768
                return sum + x * x
            }
        }
        return 10 * log10(max(1e-9, power / Double(data.count / 2)))
    }

    /// No frames from the old stream survive cancellation.
    func reset() {
        detector.reset()
        history.removeAll()
        tail = 0
        turn = false
        streaming = false
        elapsed = 0
        voiced = 0
        quiet = 0
        cooldown = 800
    }

    func feed(_ data: Data, emit: (Event) -> Void) {
        // Ignore the short PCMChunker tail flushed on microphone shutdown.
        guard data.count == 1920 else { return }
        if cooldown > 0 { cooldown -= Self.blockMS; return }
        if turn { command(data, emit: emit); return }

        let db = Self.db(data)
        // Follow a rising room noise floor slowly, without chasing the loud
        // syllables of the wake phrase. Recover quickly when a fan turns off.
        floorDB = min(-46, max(-70, floorDB + min(0.2, 0.05 * (db - floorDB))))
        // Keep just 400 ms locally. A quiet room does no neural inference.
        history.append(data)
        if history.count > 10 { history.removeFirst() }
        let loud = db > max(-53, floorDB + 8)
        if tail == 0 {
            guard loud else { return }
            // Feed the start of a soft consonant to the spotter as well.
            for prior in history.dropLast() { _ = detector.feed(prior) }
        }
        if loud { tail = 680 } else { tail -= Self.blockMS }
        guard let behind = detector.feed(data) else {
            if tail == 0 { detector.reset() }
            return
        }

        // The final phone may have been decoded several frames late. The
        // model's timestamps can also restart within a long utterance. Bound
        // the look-back to 400 ms regardless of what the decoder reports.
        let blocks = min(10, max(0, Int((behind * 1000 / Double(Self.blockMS)).rounded())))
        let initial = history.suffix(blocks)
        history.removeAll()
        detector.reset()
        turn = true
        emit(.detected)
        for part in initial { command(part, emit: emit) }
    }

    private func command(_ data: Data, emit: (Event) -> Void) {
        elapsed += Self.blockMS
        let speech = Self.db(data) > max(-46, floorDB + 12)
        if !streaming {
            history.append(data)
            if history.count > 10 { history.removeFirst() }
            voiced = speech ? voiced + Self.blockMS : 0
            // A wake word followed by silence must never start transcription.
            if voiced >= 120 {
                streaming = true
                for part in history { emit(.audio(part)) }
                history.removeAll()
            } else if elapsed >= 3200 {
                reset()
                emit(.timeout)
            }
            return
        }
        emit(.audio(data))
        quiet = speech ? 0 : quiet + Self.blockMS
        if quiet >= 640 {
            reset()
            emit(.end)
        } else if elapsed >= 30000 {
            reset()
            emit(.tooLong)
        }
    }
}

/// `SpeechEndpoint` for one click-to-talk turn. Fed from the microphone's
/// thread (and its final flush on stop); answers once, with the reason.
final class TalkEndpoint: @unchecked Sendable {
    private let lock = NSLock()
    private var endpoint = SpeechEndpoint()
    private var done = false

    func feed(_ pcm: Data) -> SpeechEndpoint.Verdict? {
        lock.withLock {
            guard !done else { return nil }
            let verdict = endpoint.feed(pcm)
            guard verdict != .listening else { return nil }
            done = true
            return verdict
        }
    }
}
