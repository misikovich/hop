import Foundation

/// Click-to-talk ends by itself: click the mic once, speak, and the request
/// is sent after a pause, like a wake-phrase turn. Holding the talk shortcut
/// still ends on release and never uses this.
///
/// Fed the microphone's mono 24 kHz PCM16 blocks. Timing counts samples,
/// never wall time, so a slow Mac cannot cut a sentence short.
public struct SpeechEndpoint: Equatable {
    public enum Verdict: Equatable {
        case listening
        /// Speech, then `quietToSend` of quiet.
        case paused
        /// Nothing that sounded like speech for `waitForSpeech`: sent anyway,
        /// so a quiet microphone never leaves the box listening forever.
        case noSpeech
        case tooLong
    }

    public static let sampleRate = 24_000

    public var quietToSend: TimeInterval = 0.9
    public var waitForSpeech: TimeInterval = 10
    public var longest: TimeInterval = 30
    /// Speech must last this long before a pause can send.
    public var minSpeech: TimeInterval = 0.16
    /// Right after the click nobody speaks yet: these blocks only measure the
    /// room, so a steady fan is not taken for speech that never pauses.
    public var calibration: TimeInterval = 0.3

    public private(set) var heardSpeech = false
    private var samples = 0
    private var voicedRun = 0
    private var quietRun = 0
    /// The room: follows quiet blocks only, so a long sentence never raises
    /// it and turns the end of that sentence into "quiet".
    private var floorDB = -65.0
    private var calibrationQuiet: [Double] = []
    private var calibrationMinDB: Double?

    public init() {}

    public static func decibels(_ pcm: Data) -> Double {
        let count = pcm.count / 2
        guard count > 0 else { return -90 }
        let power = pcm.withUnsafeBytes { raw in
            raw.bindMemory(to: Int16.self).prefix(count).reduce(0.0) { sum, sample in
                let x = Double(Int16(littleEndian: sample)) / 32768
                return sum + x * x
            }
        }
        return 10 * log10(max(1e-9, power / Double(count)))
    }

    public mutating func feed(_ pcm: Data) -> Verdict {
        let n = pcm.count / 2
        guard n > 0 else { return .listening }
        samples += n
        let db = Self.decibels(pcm)
        if Double(samples) <= calibration * Double(Self.sampleRate) {
            calibrationMinDB = min(calibrationMinDB ?? db, db)
            // Ignore speech-level blocks so immediate talking on click-to-talk never poisons floorDB.
            if db <= -38 {
                calibrationQuiet.append(db)
                let sorted = calibrationQuiet.sorted()
                let q = sorted[sorted.count / 4]
                floorDB = min(-40, max(-75, q))
            }
            return .listening
        }
        if calibrationQuiet.isEmpty, let quietest = calibrationMinDB {
            floorDB = min(-40, max(-75, quietest))
            calibrationMinDB = nil
        }
        let speech = db > max(-52, floorDB + 10)
        if speech {
            voicedRun += n
            quietRun = 0
            if Double(voicedRun) >= minSpeech * Double(Self.sampleRate) { heardSpeech = true }
        } else {
            voicedRun = 0
            quietRun += n
            floorDB = min(-40, max(-75, floorDB + 0.1 * (db - floorDB)))
        }
        let t = Double(samples) / Double(Self.sampleRate)
        if heardSpeech, Double(quietRun) >= quietToSend * Double(Self.sampleRate) { return .paused }
        if !heardSpeech, t >= waitForSpeech { return .noSpeech }
        if t >= longest { return .tooLong }
        return .listening
    }
}
