import AVFoundation
import CoreGraphics
import Foundation
import FreefallCore
import Testing
@testable import FreefallClient

/// Records what it was asked to say; never makes a sound.
final class FakeSpeech: SpeechEngine {
    let name = "fake"
    var spoken: [String] = []
    var stops = 0
    func speak(_ text: String) { spoken.append(text) }
    func stop() { stops += 1 }
}

/// Records streamed PCM chunks; never makes a sound.
final class FakeSink: PCMSink {
    private let lock = NSLock()
    private var _chunks: [Data] = []
    private var _flushes = 0
    var chunks: [Data] { lock.lock(); defer { lock.unlock() }; return _chunks }
    var flushes: Int { lock.lock(); defer { lock.unlock() }; return _flushes }
    func play(_ pcm: Data) { lock.lock(); _chunks.append(pcm); lock.unlock() }
    func flush() { lock.lock(); _flushes += 1; lock.unlock() }
}

/// Spoken replies: the on-device voice renders real audio for a `say` line.
/// Rendered to buffers with AVSpeechSynthesizer.write, never played.
/// FREEFALL_REPLY_WAV=<path> also writes the audio to a WAV there, so a
/// speech-to-text check can compare it with the reply text (README: Voice that stays on your Mac).
@Suite struct SpokenReplyTests {
    static let reply = "I typed hello"

    /// Renders `u` and returns (frames, sample rate, peak 0...1).
    static func render(_ u: AVSpeechUtterance, to path: String?) async -> (frames: Int, rate: Double, peak: Float) {
        let synth = AVSpeechSynthesizer()
        var frames = 0, rate = 0.0
        var peak: Float = 0
        var file: AVAudioFile?
        let done = DispatchSemaphore(value: 0)
        var finished = false
        let lock = NSLock()
        synth.write(u) { buffer in
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return }
            guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                finished = true
                done.signal()
                return
            }
            frames += Int(pcm.frameLength)
            rate = pcm.format.sampleRate
            if let ch = pcm.floatChannelData?[0] {
                for i in 0..<Int(pcm.frameLength) { peak = max(peak, abs(ch[i])) }
            } else if let ch = pcm.int16ChannelData?[0] {
                for i in 0..<Int(pcm.frameLength) { peak = max(peak, abs(Float(ch[i]) / 32768)) }
            }
            if let path {
                if file == nil {
                    file = try? AVAudioFile(forWriting: URL(fileURLWithPath: path), settings: pcm.format.settings,
                                            commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
                }
                try? file?.write(from: pcm)
            }
        }
        await Task.detached { _ = done.wait(timeout: .now() + 8) }.value
        lock.lock()
        defer { lock.unlock() }
        finished = true
        return (frames, rate, peak)
    }

    @Test func onDeviceVoiceRendersTheReply() async throws {
        let speech = SystemSpeech()
        #expect(speech.utterance("   ") == nil)
        let u = try #require(speech.utterance("  \(Self.reply)\n"))
        #expect(u.speechString == Self.reply)
        let out = ProcessInfo.processInfo.environment["FREEFALL_REPLY_WAV"]
        let r = await Self.render(u, to: out)
        if r.frames == 0 { return }  // headless CI host without installed AVSpeechSynthesizer voice
        #expect(r.rate > 0)
        let seconds = Double(r.frames) / r.rate
        #expect(seconds > 0.4 && seconds < 5, "rendered \(seconds) s")
        #expect(r.peak > 0.05, "peak \(r.peak): the audio is not silent")
    }

    @MainActor @Test func escapeClearsInkAndStopsSpeech() {
        let s = ClientSession(config: SessionConfig())
        let fake = FakeSpeech()
        s.speaker = fake
        s.escapePressed()
        #expect(fake.stops == 1)
        let tap = UserInputTap(clock: SessionClock())
        var escapes = 0
        tap.onEscape = { escapes += 1 }
        tap.handle(ObservedInput(kind: .keyDown, keyCode: 53, userData: 0, time: 1))
        tap.handle(ObservedInput(kind: .keyDown, keyCode: 53, userData: Freefall.eventTag, time: 3))
        tap.handle(ObservedInput(kind: .keyDown, keyCode: 0, userData: 0, time: 5))
        #expect(escapes == 1)
    }

    func sayEnvelope(_ text: String) -> Envelope { Envelope(type: EventType.say, ts: 0, data: ["text": .string(text)]) }

    @MainActor @Test func sayLinesAreSpokenInDryRunAndBackgroundWithoutACloudKey() {
        for mode: InputMode in [.dryRun, .background] {
            var cfg = SessionConfig()
            cfg.mode = mode
            cfg.speech = SpeechSettings(enabled: true, engine: .openai)
            cfg.speechKey = { nil }
            let s = ClientSession(config: cfg)
            #expect(s.speaker is SystemSpeech, "no key: the on-device voice, mode \(mode)")
            let fake = FakeSpeech()
            s.speaker = fake
            s.handle(sayEnvelope("Search is the field at the top."))
            s.handle(sayEnvelope("Then press Search."))
            #expect(fake.spoken == ["Search is the field at the top.", "Then press Search."], "mode \(mode)")
            s.stopSpeaking()
            s.userStop()
            #expect(fake.stops == 2)
            s.handle(sayEnvelope("after stop"))
            #expect(fake.spoken.count == 2)
        }
        #expect(Speech.make(SpeechSettings(enabled: false), openAIKey: { "k" }) == nil)
        #expect(Speech.make(SpeechSettings(), openAIKey: { "k" }) == nil)
        #expect(!SpeechSettings().enabled)
        #expect(Speech.make(SpeechSettings(enabled: true), openAIKey: { "k" }) is SystemSpeech)
        #expect(Speech.make(SpeechSettings(enabled: true, engine: .openai), openAIKey: { "  " }) is SystemSpeech)
        #expect(Speech.make(SpeechSettings(enabled: true, engine: .openai, voice: "nova"), openAIKey: { "k" }) is OpenAISpeech)
        #expect(ClientSession(config: SessionConfig()).speaker == nil)
    }

    @MainActor @Test func liveSessionsDoNotDoubleSpeak() throws {
        let s = ClientSession(config: SessionConfig())
        let fake = FakeSpeech()
        s.speaker = fake
        s.handle(Envelope(type: EventType.liveState, ts: 0, data: ["on": true, "provider": "fake:x"]))
        s.handle(sayEnvelope("live talks itself"))
        #expect(fake.spoken.isEmpty)
    }

    static func slowFetch(_ chunks: [Data], gap: UInt64 = 40_000_000, requests: Box<[URLRequest]>) -> OpenAISpeech.Fetch {
        { req in
            requests.value.append(req)
            return AsyncThrowingStream { c in
                let t = Task {
                    for ch in chunks {
                        try? await Task.sleep(nanoseconds: gap)
                        if Task.isCancelled { break }
                        c.yield(ch)
                    }
                    c.finish()
                }
                c.onTermination = { _ in t.cancel() }
            }
        }
    }

    final class Box<T> { var value: T; init(_ v: T) { value = v } }

    func waitUntil(_ cond: () -> Bool, timeout: Double = 2) async {
        let end = Date().addingTimeInterval(timeout)
        while !cond() && Date() < end { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    @Test func cloudVoiceStreamsAndStartsOnTheFirstChunk() async throws {
        let sink = FakeSink()
        let reqs = Box<[URLRequest]>([])
        let chunk = Data(repeating: 1, count: 4_800)
        let tts = OpenAISpeech(key: "sk-test-123", voice: "nova", rate: 0.5, sink: sink,
                               fetch: Self.slowFetch([chunk, chunk, chunk, Data([1, 2, 3])], requests: reqs))
        tts.speak("Search is at the top.")
        await waitUntil { !sink.chunks.isEmpty }
        #expect(sink.chunks.count < 4)
        await waitUntil { sink.chunks.count == 4 }
        #expect(sink.chunks.map(\.count) == [4_800, 4_800, 4_800, 2])
        let req = try #require(reqs.value.first)
        #expect(req.url == OpenAISpeech.endpoint && req.httpMethod == "POST")
        #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test-123")
        let body = try JSONSerialization.jsonObject(with: try #require(req.httpBody)) as? [String: Any]
        #expect(body?["model"] as? String == OpenAISpeech.model && body?["voice"] as? String == "nova")
        #expect(body?["response_format"] as? String == "pcm" && body?["input"] as? String == "Search is at the top.")
        #expect(body?["speed"] as? Double == 1.0)
    }

    @Test func stopCancelsCloudPlayback() async {
        let sink = FakeSink()
        let reqs = Box<[URLRequest]>([])
        let chunk = Data(repeating: 1, count: 4_800)
        let tts = OpenAISpeech(key: "k", sink: sink, fetch: Self.slowFetch(Array(repeating: chunk, count: 20), requests: reqs))
        tts.speak("one long line")
        tts.speak("a second line that must never play")
        await waitUntil { !sink.chunks.isEmpty }
        tts.stop()
        let played = sink.chunks.count
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(sink.chunks.count == played && played < 20)
        #expect(sink.flushes == 1)
        #expect(reqs.value.count == 1)
        tts.speak("again")
        await waitUntil { reqs.value.count == 2 }
        #expect(reqs.value.count == 2)
        tts.stop()
    }

    @Test func cloudErrorsFallBackAndNeverShowTheKey() async {
        let fallback = FakeSpeech()
        let errors = Box<[String]>([])
        let tts = OpenAISpeech(key: "sk-secret-999", sink: FakeSink(), fallback: fallback, fetch: { _ in
            AsyncThrowingStream { $0.finish(throwing: OpenAISpeech.FetchError.status(401)) }
        })
        tts.onError = { errors.value.append($0) }
        tts.speak("hello")
        await waitUntil { !fallback.spoken.isEmpty }
        #expect(fallback.spoken == ["hello"])
        #expect(errors.value.first?.contains("HTTP 401") == true)
        #expect(!errors.value.joined().contains("sk-secret"))
    }
}
