import Foundation
import Testing
@testable import FreefallApp

private let silence = Data(repeating: 0, count: 1920)
private let loud = Data(repeating: 12, count: 1920)

private final class Spotter: WakeDetecting {
    var feeds = 0
    var hit: Double?
    func feed(_ data: Data) -> Double? {
        feeds += 1
        defer { hit = nil }
        return hit
    }
    func reset() {}
}

@Test func wakeRoundedHopAllowsNaturalTimingWithoutLimitingCustomPhrases() {
    for span: Float in [0.12, 0.16, 0.20, 0.240001] {
        #expect(WakeModel.acceptsMatch(keyword: "rounded", phoneSpan: span))
    }
    #expect(!WakeModel.acceptsMatch(keyword: "rounded", phoneSpan: 0.28))
    #expect(WakeModel.acceptsMatch(keyword: "wake", phoneSpan: 1.2))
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
