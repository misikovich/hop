import Foundation
#if FREEFALL_WAKE
import SherpaWake
#endif

/// The microphone already supplies mono PCM16 in 40 ms blocks. The native
/// spotter resamples internally, leaving the original 24 kHz audio for STT.
protocol WakeDetecting: AnyObject {
    /// Seconds of speech already buffered past the last keyword token.
    func feed(_ block: Data) -> TimeInterval?
    func reset()
}

enum WakeModel {
    static let defaultPhrase = "Hop"

    // The spotter timestamps phones in 40 ms steps. A short "Hop" can
    // span six steps depending on where it lands in the audio stream.
    // Put the cutoff between steps to tolerate Float timestamp rounding.
    // A rounded "Hop" (close to "hope") often spans 0.28 s in real speech:
    // 0.26 rejected those without stopping any false wake.
    static func acceptsMatch(keyword: String, phoneSpan: Float, singleWordHop: Bool = false) -> Bool {
        if keyword == "rounded" { return phoneSpan <= 0.34 }
        if keyword == "short" { return phoneSpan <= 0.34 }
        if keyword == "open" { return phoneSpan <= 0.48 }
        if singleWordHop && keyword == "wake" { return phoneSpan <= 0.48 }
        return true
    }

    static var directory: URL? {
        #if FREEFALL_WAKE
        Bundle.main.url(forResource: "Wake", withExtension: nil)
        #else
        nil
        #endif
    }

    enum Failure: LocalizedError {
        case missing, unknownWord(String), invalid
        var errorDescription: String? {
            switch self {
            case .missing: return "The local wake model is unavailable. Rebuild with make app-wake."
            case .unknownWord(let word): return "The wake model doesn’t know “\(word)”. Try another English word."
            case .invalid: return "Choose one to four English words."
            }
        }
    }

    static func open(_ phrase: String) throws -> WakeDetecting {
        #if FREEFALL_WAKE
        guard let directory else { throw Failure.missing }
        return try SherpaWakeDetector(directory: directory, phrase: phrase)
        #else
        throw Failure.missing
        #endif
    }

    /// Translate locally. User input never becomes part of a path, a command
    /// line, or the spotter’s control syntax.
    static func tokens(_ phrase: String, lexicon: URL) throws -> String {
        let words = phrase.uppercased().split(whereSeparator: \.isWhitespace)
        guard (1...4).contains(words.count), phrase.count <= 60 else { throw Failure.invalid }
        let data = try String(contentsOf: lexicon, encoding: .utf8)
        let searchable = "\n" + data
        return try words.map { word in
            guard word.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "'") }),
                  let match = searchable.range(of: "\n" + word + " ") else {
                throw Failure.unknownWord(String(word))
            }
            let end = searchable[match.upperBound...].firstIndex(of: "\n") ?? searchable.endIndex
            return String(searchable[match.upperBound..<end])
        }.joined(separator: " ") + " @wake"
    }
}

#if FREEFALL_WAKE
/// All access, including stream resets, is serialized by the microphone worker.
final class SherpaWakeDetector: WakeDetecting {
    private let detector: OpaquePointer
    private let singleWordHop: Bool
    private var stream: OpaquePointer?
    private var samples = 0

    init(directory: URL, phrase: String) throws {
        var words = try WakeModel.tokens(phrase, lexicon: directory.appendingPathComponent("en.phone"))
        // A short, rounded "Hop" can decode with OW instead of AA. Only
        // allow that alternate vowel in a brief standalone wake word.
        singleWordHop = phrase.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "hop"
        if singleWordHop {
            words += "\nHH AO1 P @open"
            words += "\nHH AH1 P @short"
            words += "\nHH OW1 P @rounded"
        }
        let suffix = "-epoch-13-avg-2-chunk-8-left-64"
        var config = SherpaOnnxKeywordSpotterConfig()
        config.feat_config.sample_rate = 16000
        config.feat_config.feature_dim = 80
        config.model_config.num_threads = 1
        config.max_active_paths = 8
        config.num_trailing_blanks = 1
        config.keywords_score = singleWordHop ? 1.4 : 1.25
        // Replayed against a recording of real "Hop"s and 106 s of speech full
        // of near words ("shop", "hope", "hip hop"): 0.06 woke on 17 where
        // 0.16 woke on 12, with the same false wakes. A higher score or more
        // active paths added false wakes quickly.
        config.keywords_threshold = singleWordHop ? 0.06 : 0.20

        // The C API copies the strings during creation.
        var strings: [UnsafeMutablePointer<CChar>] = []
        defer { strings.forEach { free($0) } }
        func copy(_ value: String) throws -> UnsafePointer<CChar> {
            guard let ptr = strdup(value) else { throw WakeModel.Failure.missing }
            strings.append(ptr)
            return UnsafePointer(ptr)
        }
        func file(_ name: String) throws -> UnsafePointer<CChar> {
            let path = directory.appendingPathComponent(name).path
            guard FileManager.default.isReadableFile(atPath: path) else { throw WakeModel.Failure.missing }
            return try copy(path)
        }
        config.model_config.transducer.encoder = try file("encoder" + suffix + ".int8.onnx")
        config.model_config.transducer.decoder = try file("decoder" + suffix + ".onnx")
        config.model_config.transducer.joiner = try file("joiner" + suffix + ".int8.onnx")
        config.model_config.tokens = try file("tokens.txt")
        config.model_config.provider = try copy("cpu")
        config.keywords_buf = try copy(words)
        config.keywords_buf_size = Int32(words.utf8.count)
        guard let model = SherpaOnnxCreateKeywordSpotter(&config) else { throw WakeModel.Failure.missing }
        detector = model
    }

    deinit {
        reset()
        SherpaOnnxDestroyKeywordSpotter(detector)
    }

    func reset() {
        if let stream { SherpaOnnxDestroyOnlineStream(stream) }
        stream = nil
        samples = 0
    }

    func feed(_ block: Data) -> TimeInterval? {
        if stream == nil { stream = SherpaOnnxCreateKeywordStream(detector) }
        guard let stream else { return nil }
        let pcm = block.withUnsafeBytes { raw in
            raw.bindMemory(to: Int16.self).map { Float(Int16(littleEndian: $0)) / 32768 }
        }
        samples += pcm.count
        SherpaOnnxOnlineStreamAcceptWaveform(stream, 24000, pcm, Int32(pcm.count))
        while SherpaOnnxIsKeywordStreamReady(detector, stream) != 0 {
            SherpaOnnxDecodeKeywordStream(detector, stream)
            guard let r = SherpaOnnxGetKeywordResult(detector, stream) else { continue }
            defer { SherpaOnnxDestroyKeywordResult(r) }
            guard r.pointee.count > 0, let keyword = r.pointee.keyword, keyword.pointee != 0,
                  let times = r.pointee.timestamps else { continue }
            let finalPhone = times[Int(r.pointee.count) - 1]
            if !WakeModel.acceptsMatch(keyword: String(cString: keyword), phoneSpan: finalPhone - times[0],
                                       singleWordHop: singleWordHop) {
                reset()
                return nil
            }
            // Trim ~40 ms after finalPhone so the wake plosive release stays out of the command.
            let last = r.pointee.start_time + finalPhone + 0.04
            return max(0, Double(samples) / 24000 - Double(last))
        }
        return nil
    }
}
#endif
