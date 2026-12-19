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
    private static let historyLimit = 20  // 800 ms look-back / pre-roll ring
    private static let noiseEscapeMS = 1800
    private static let noiseEscapeDB = 10.0
    private static let noiseSteadyDB = 6.0
    private var history: [Data] = []
    private var tail = 0
    private var turn = false
    private var streaming = false
    private var elapsed = 0
    private var voiced = 0
    private var quiet = 0
    private var cooldown = 0
    private var floorDB = -65.0
    private var peakDB = -120.0
    private var steadyMS = 0
    private var steadyLo = 0.0
    private var steadyHi = 0.0
    private(set) var didSelfReset = false
    /// The wake chime rings for about this long right after a detection. The
    /// microphone hears it, so it never counts as the user starting to speak
    /// (their words are still kept and sent). 0 when no chime plays.
    let chimeHoldMS: Int
    private var chimeHold = 0

    init(_ detector: WakeDetecting, chimeHoldMS: Int = 0) {
        self.detector = detector
        self.chimeHoldMS = chimeHoldMS
    }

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
        reset(selfReset: false)
    }

    /// Open a request turn with no detection: the user said only the wake
    /// phrase ("hop hop"), so what they say next is the request. No audio
    /// from before this call is kept.
    func listen() {
        reset(selfReset: false)
        cooldown = 0
        turn = true
        chimeHold = chimeHoldMS
    }

    private func reset(selfReset: Bool) {
        detector.reset()
        history.removeAll()
        tail = 0
        turn = false
        streaming = false
        elapsed = 0
        voiced = 0
        quiet = 0
        cooldown = 800
        peakDB = -120.0
        steadyMS = 0
        steadyLo = 0.0
        steadyHi = 0.0
        chimeHold = 0
        didSelfReset = selfReset
    }

    private func adaptFloor(_ db: Double, rate: Double = 0.05, maxStep: Double = 0.2) {
        let effectiveRate = db < floorDB ? max(rate, 0.18) : rate
        let delta = min(maxStep, effectiveRate * (db - floorDB))
        // Allow faster downward recovery after audio stops; cap upward drift at -46 dB
        // unless steady-noise escape already lifted floorDB higher.
        if delta >= 0 {
            floorDB = max(-70, min(max(-46, floorDB), floorDB + delta))
        } else {
            floorDB = max(-70, floorDB + delta)
        }
    }

    func feed(_ data: Data, emit: (Event) -> Void) {
        // Ignore the short PCMChunker tail flushed on microphone shutdown.
        guard data.count == 1920 else { return }
        if cooldown > 0 { cooldown -= Self.blockMS; return }
        if turn { command(data, emit: emit); return }
        didSelfReset = false

        let db = Self.db(data)
        // Follow a rising room noise floor slowly, without chasing the loud
        // syllables of the wake phrase. Recover quickly when a fan turns off.
        adaptFloor(db)
        // Keep 800 ms locally so Zipformer's chunk latency never clips the first syllable.
        history.append(data)
        if history.count > Self.historyLimit { history.removeFirst() }
        let loud = db > max(-55, floorDB + 6)
        var hit: TimeInterval?
        if tail == 0 {
            guard loud else { return }
            // Feed the start of a soft consonant to the spotter as well.
            let priors = Array(history.dropLast())
            for (idx, prior) in priors.enumerated() {
                if let replayHit = detector.feed(prior) {
                    // Shift timestamp forward by the remaining buffered blocks including `data`.
                    let laterBlocks = priors.count - idx
                    hit = replayHit + Double(laterBlocks * Self.blockMS) / 1000
                    break
                }
            }
        }
        if loud { tail = 1600 } else { tail -= Self.blockMS }
        let behind: TimeInterval?
        if let hit {
            behind = hit
        } else {
            behind = detector.feed(data)
        }
        guard let behind else {
            if tail == 0 { detector.reset() }
            return
        }

        // The final phone may have been decoded several frames late. The
        // model's timestamps can also restart within a long utterance. Bound
        // the look-back to 800 ms regardless of what the decoder reports.
        let blocks = min(Self.historyLimit, max(0, Int((behind * 1000 / Double(Self.blockMS)).rounded())))
        let initial = history.suffix(blocks)
        history.removeAll()
        detector.reset()
        turn = true
        emit(.detected)
        // Recorded before the chime: these blocks count as they are.
        for part in initial { command(part, emit: emit) }
        chimeHold = chimeHoldMS
    }

    private func command(_ data: Data, emit: (Event) -> Void) {
        elapsed += Self.blockMS
        let db = Self.db(data)
        let speech = db > max(-52, floorDB + 7)
        if !speech {
            adaptFloor(db, maxStep: 0.1)
        }
        if !streaming {
            history.append(data)
            if history.count > Self.historyLimit { history.removeFirst() }
            if chimeHold > 0 {
                chimeHold -= Self.blockMS  // the chime, or the user over it: decided after
            } else if speech {
                voiced += Self.blockMS
                peakDB = max(peakDB, db)
            } else {
                voiced = 0
            }
            // A wake word followed by silence must never start transcription.
            if voiced >= 120 {
                streaming = true
                for part in history { emit(.audio(part)) }
                history.removeAll()
            } else if elapsed >= 3200 {
                reset(selfReset: true)
                emit(.timeout)
            }
            return
        }
        emit(.audio(data))
        if speech {
            peakDB = max(peakDB, db)
            quiet = 0
            if db > peakDB - Self.noiseEscapeDB {
                steadyMS = 0
            } else {
                let lo = steadyMS > 0 ? min(steadyLo, db) : db
                let hi = steadyMS > 0 ? max(steadyHi, db) : db
                if steadyMS > 0 && hi - lo <= Self.noiseSteadyDB {
                    steadyLo = lo
                    steadyHi = hi
                    steadyMS += Self.blockMS
                } else {
                    steadyLo = db
                    steadyHi = db
                    steadyMS = Self.blockMS
                }
            }
        } else {
            quiet += Self.blockMS
        }
        if quiet >= 640 {
            reset(selfReset: true)
            emit(.end)
        } else if steadyMS >= Self.noiseEscapeMS {
            // Flat non-speech energy below the utterance peak: raise floor and finish turn.
            floorDB = max(floorDB, min(-40, steadyHi))
            reset(selfReset: true)
            emit(.end)
        } else if elapsed >= 30000 {
            reset(selfReset: true)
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
