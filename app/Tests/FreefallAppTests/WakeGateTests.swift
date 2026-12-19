import CoreAudio
import Foundation
import Testing
@testable import FreefallApp

private let silence = Data(repeating: 0, count: 1920)
private let loud = Data(repeating: 12, count: 1920)

private func wakeBlock(_ db: Double, tag: Int16 = 0) -> Data {
    let amp = Int16(max(1, min(32767, pow(10, db / 20) * 32768)))
    var samples = [Int16](repeating: 0, count: 960)
    for i in samples.indices { samples[i] = i.isMultiple(of: 2) ? amp : -amp }
    if tag != 0 { samples[0] = tag }
    return samples.withUnsafeBufferPointer { Data(buffer: $0) }
}

private final class Spotter: WakeDetecting {
    var feeds = 0
    var hit: Double?
    var hitOnFeed: [Int: Double] = [:]
    func feed(_ data: Data) -> Double? {
        feeds += 1
        if let scheduled = hitOnFeed.removeValue(forKey: feeds) { return scheduled }
        defer { hit = nil }
        return hit
    }
    func reset() {}
}

@Test func wakeRoundedHopAllowsNaturalTimingWithoutLimitingCustomPhrases() {
    for span: Float in [0.12, 0.16, 0.20, 0.240001] {
        #expect(WakeModel.acceptsMatch(keyword: "rounded", phoneSpan: span))
    }
    #expect(WakeModel.acceptsMatch(keyword: "rounded", phoneSpan: 0.28))
    #expect(!WakeModel.acceptsMatch(keyword: "rounded", phoneSpan: 0.36))
    for span: Float in [0.12, 0.24, 0.36, 0.48] {
        #expect(WakeModel.acceptsMatch(keyword: "open", phoneSpan: span))
    }
    #expect(!WakeModel.acceptsMatch(keyword: "open", phoneSpan: 0.50))
    for span: Float in [0.12, 0.24, 0.34] {
        #expect(WakeModel.acceptsMatch(keyword: "short", phoneSpan: span))
    }
    #expect(!WakeModel.acceptsMatch(keyword: "short", phoneSpan: 0.36))
    #expect(WakeModel.acceptsMatch(keyword: "wake", phoneSpan: 1.2))
    #expect(WakeModel.acceptsMatch(keyword: "wake", phoneSpan: 0.48, singleWordHop: true))
    #expect(!WakeModel.acceptsMatch(keyword: "wake", phoneSpan: 0.50, singleWordHop: true))
}

@Test func wakeFloorRecoversDownwardQuicklyAfterNoiseStops() {
    let model = Spotter(), gate = WakeGate(model)
    let loudNoise = wakeBlock(-30)
    // Raise the floor briefly via steady noise, then verify normal speech opens the gate soon after silence.
    for _ in 0..<80 { gate.feed(loudNoise) { _ in } }
    let feedsBefore = model.feeds
    for _ in 0..<50 { gate.feed(silence) { _ in } }  // 2 s of silence lets floor recover downward
    let softSpeech = wakeBlock(-47)
    gate.feed(softSpeech) { _ in }
    #expect(model.feeds > feedsBefore)
}

@Test func wakeTokensMatchesFirstLineOfLexicon() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("wake-lex-\(UUID().uuidString).phone")
    defer { try? FileManager.default.removeItem(at: url) }
    try "HOP HH AA1 P\nTEST T EH1 S T\n".write(to: url, atomically: true, encoding: .utf8)
    #expect(try WakeModel.tokens("Hop", lexicon: url) == "HH AA1 P @wake")
    #expect(try WakeModel.tokens("Hop Test", lexicon: url) == "HH AA1 P T EH1 S T @wake")
}

@Test func wakePreRollReplayDetectionIsNotDiscarded() {
    let model = Spotter(), gate = WakeGate(model)
    model.hitOnFeed[1] = 0.0
    var events: [WakeGate.Event] = []
    let b0 = wakeBlock(-58, tag: 1)
    let b1 = wakeBlock(-56, tag: 2)
    gate.feed(b0) { events.append($0) }
    gate.feed(b1) { events.append($0) }
    #expect(model.feeds == 0)
    gate.feed(loud) { events.append($0) }
    #expect(events.first == .detected)
    #expect(model.feeds == 1)
}

@Test func wakeLookBackPreserves800msWithoutClipping() {
    let model = Spotter(), gate = WakeGate(model)
    var events: [WakeGate.Event] = []
    let ring = (0..<20).map { wakeBlock(-40, tag: Int16($0 + 1)) }
    for b in ring.dropLast() { gate.feed(b) { events.append($0) } }
    model.hit = 0.80
    gate.feed(ring.last!) { events.append($0) }
    let audio = events.compactMap { event -> Data? in
        if case .audio(let data) = event { return data }
        return nil
    }
    #expect(events.first == .detected)
    #expect(audio == ring)
}

@Test func wakeCommandAcceptsSoftSpeechBetweenMinus50AndMinus46() {
    let model = Spotter(), gate = WakeGate(model)
    var events: [WakeGate.Event] = []
    model.hit = 0.0
    gate.feed(loud) { events.append($0) }
    let soft = wakeBlock(-48)
    for _ in 0..<5 { gate.feed(soft) { events.append($0) } }
    #expect(events.first == .detected)
    #expect(events.contains(.audio(soft)))
}

@Test func wakeSteadyNoiseEscapeFinishesTurnInsteadOfTooLong() {
    let model = Spotter(), gate = WakeGate(model)
    var events: [WakeGate.Event] = []
    let speech = wakeBlock(-22)
    let fan = wakeBlock(-36)
    model.hit = 0.0
    gate.feed(speech) { events.append($0) }
    for _ in 0..<4 { gate.feed(speech) { events.append($0) } }
    for _ in 0..<55 { gate.feed(fan) { events.append($0) } }
    #expect(events.first == .detected)
    #expect(events.contains(.end))
    #expect(!events.contains(.tooLong))
    #expect(gate.didSelfReset)
    gate.reset()
    #expect(!gate.didSelfReset)
}

@Test func wakeTracksDidSelfResetOnTimeoutAndTooLong() {
    let model = Spotter(), gate = WakeGate(model)
    var events: [WakeGate.Event] = []
    model.hit = 0.0
    gate.feed(loud) { events.append($0) }
    for _ in 0..<90 { gate.feed(silence) { events.append($0) } }
    #expect(events == [.detected, .timeout])
    #expect(gate.didSelfReset)

    events.removeAll()
    gate.reset()
    #expect(!gate.didSelfReset)
    for _ in 0..<25 { gate.feed(silence) { events.append($0) } }
    model.hit = 0.0
    for _ in 0...750 { gate.feed(loud) { events.append($0) } }
    #expect(events.last == .tooLong)
    #expect(gate.didSelfReset)
}

@Test func wakeIdleSkipsInferenceAndAnEmptyWakeNeverSendsAudio() {
    let model = Spotter(), gate = WakeGate(model)
    var events: [WakeGate.Event] = []
    func push(_ data: Data) { gate.feed(data) { events.append($0) } }
    for _ in 0..<1500 { push(silence) }
    #expect(model.feeds == 0)
    push(loud)
    model.hit = 0.2
    push(silence)
    for _ in 0..<100 { push(silence) }
    #expect(events == [.detected, .timeout])
}

@Test func wakeKeepsTheFirstWordAndEndsExactlyOnce() {
    let model = Spotter(), gate = WakeGate(model)
    var events: [WakeGate.Event] = []
    func push(_ data: Data) { gate.feed(data) { events.append($0) } }
    push(Data(repeating: 72, count: 1920)) // wake phrase, not part of the request
    let first = Data(repeating: 10, count: 1920)
    push(first)
    push(loud)
    model.hit = 0.12
    push(loud)
    for _ in 0..<10 { push(silence) }
    #expect(events.prefix(4) == [.detected, .audio(first), .audio(loud), .audio(loud)])
    #expect(!events.contains(.end))
    push(loud)
    for _ in 0..<50 { push(silence) }
    #expect(events.last == .end)
    #expect(events.filter { $0 == .end }.count == 1)
}

@Test func wakeListenOpensATurnWithoutDetectionOrOldAudio() {
    let model = Spotter(), gate = WakeGate(model)
    var events: [WakeGate.Event] = []
    func push(_ data: Data) { gate.feed(data) { events.append($0) } }
    let before = wakeBlock(-30, tag: 7)  // an earlier "hop": never part of the request
    for _ in 0..<5 { push(before) }
    gate.listen()
    let request = wakeBlock(-30, tag: 9)
    for _ in 0..<5 { push(request) }
    for _ in 0..<20 { push(silence) }
    #expect(!events.contains(.detected))
    #expect(!events.contains(.audio(before)))
    #expect(events.contains(.audio(request)))
    #expect(events.last == .end)
}

@Test func wakeChimeNeverStartsARequestButSpeechOverItIsKept() {
    let model = Spotter(), gate = WakeGate(model, chimeHoldMS: 480)
    var events: [WakeGate.Event] = []
    func push(_ data: Data) { gate.feed(data) { events.append($0) } }
    model.hit = 0
    push(wakeBlock(-30))
    let chime = wakeBlock(-40, tag: 3)
    for _ in 0..<8 { push(chime) }  // 320 ms of chime, then nothing
    for _ in 0..<90 { push(silence) }
    #expect(events == [.detected, .timeout])

    events.removeAll()
    gate.reset()
    for _ in 0..<25 { push(silence) }
    model.hit = 0
    push(wakeBlock(-30))
    let words = wakeBlock(-30, tag: 5)  // the user talks over the chime
    for _ in 0..<15 { push(words) }
    #expect(events.first == .detected)
    #expect(events.filter { $0 == .audio(words) }.count >= 12)  // the words under the chime are sent too
}

@Test func wakeResetDropsAllPendingSpeech() {
    let model = Spotter(), gate = WakeGate(model)
    var events: [WakeGate.Event] = []
    model.hit = 0
    gate.feed(loud) { events.append($0) }
    gate.feed(loud) { events.append($0) }
    gate.reset()
    for _ in 0..<100 { gate.feed(loud) { events.append($0) } }
    #expect(events == [.detected])
}

@Test func wakeNeverSubmitsATruncatedRequest() {
    let model = Spotter(), gate = WakeGate(model)
    model.hit = 0
    var events: [WakeGate.Event] = []
    for _ in 0...750 { gate.feed(loud) { events.append($0) } }
    #expect(events.first == .detected)
    #expect(events.last == .tooLong)
    #expect(!events.contains(.end))
}

@Test func wakeStopsRunningTheDetectorForSteadyRoomNoise() {
    let model = Spotter(), gate = WakeGate(model)
    // A steady fan around -49 dBFS initially opens the energy gate.
    let fan = Data(repeating: 0x78, count: 1) + Data([0])
    let block = Data((0..<960).flatMap { _ in fan })
    for _ in 0..<250 { gate.feed(block) { _ in Issue.record("Unexpected wake") } }
    let feeds = model.feeds
    #expect(feeds > 0)
    for _ in 0..<250 { gate.feed(block) { _ in Issue.record("Unexpected wake") } }
    #expect(model.feeds == feeds)
    gate.feed(loud) { _ in }
    #expect(model.feeds > feeds)
}

#if FREEFALL_WAKE
private let modelDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".build/wake/Wake")

@Test func wakeModelLoadsWithCustomPhrase() throws {
    let detector = try SherpaWakeDetector(directory: modelDir, phrase: "Hey Freefall")
    for _ in 0..<20 { #expect(detector.feed(silence) == nil) }
    #expect(throws: WakeModel.Failure.self) {
        _ = try SherpaWakeDetector(directory: modelDir, phrase: "Hop @evil")
    }
}

/// Optional local replay. No microphone, speech provider, session or network.
@Test(.enabled(if: ProcessInfo.processInfo.environment["FREEFALL_WAKE_PCM"] != nil))
func wakeReplay() throws {
    let path = try #require(ProcessInfo.processInfo.environment["FREEFALL_WAKE_PCM"])
    let pcm = try Data(contentsOf: URL(fileURLWithPath: path))
    let gate = WakeGate(try SherpaWakeDetector(directory: modelDir, phrase: "Hop"))
    var markers: [String] = []
    var sending = false
    for i in stride(from: 0, through: pcm.count - 1920, by: 1920) {
        gate.feed(pcm.subdata(in: i..<(i+1920))) { event in
            let ms = (i + 1920) / 48
            switch event {
            case .detected: markers.append("wake \(ms)")
            case .audio:
                if !sending { markers.append("speech \(ms)") }
                sending = true
            case .end: markers.append("end \(ms)"); sending = false
            case .timeout: markers.append("timeout \(ms)")
            case .tooLong, .overrun: Issue.record("Incomplete recording")
            }
        }
    }
    print("Local replay (ms)", markers)
    #expect(markers.map { $0.split(separator: " ")[0] } == ["wake", "speech", "end"])
}
#endif
