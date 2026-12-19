import Foundation
import FreefallCore
import Testing

@Suite struct SpeechEndpointTests {
    /// One 40 ms block whose RMS is `db` dBFS.
    func block(_ db: Double) -> Data {
        let amplitude = Int16(max(1, min(32767, pow(10, db / 20) * 32768)))
        var samples = [Int16](repeating: 0, count: 960)
        for i in samples.indices { samples[i] = i.isMultiple(of: 2) ? amplitude : -amplitude }
        return samples.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// Feeds `seconds` of blocks at `db`; returns the first verdict that is
    /// not `.listening`, with the time it came, or nil.
    func run(_ e: inout SpeechEndpoint, _ db: Double, for seconds: Double, from start: inout Double) -> (SpeechEndpoint.Verdict, Double)? {
        for _ in 0..<Int((seconds / 0.04).rounded()) {
            start += 0.04
            let v = e.feed(block(db))
            if v != .listening { return (v, start) }
        }
        return nil
    }

    @Test func blockLevelsAreWhatTheTestsSay() {
        #expect(abs(SpeechEndpoint.decibels(block(-30)) - -30) < 0.1)
    }

    @Test func sendsAfterAPauseFollowingSpeech() {
        var e = SpeechEndpoint()
        var t = 0.0
        #expect(run(&e, -65, for: 0.5, from: &t) == nil)
        #expect(run(&e, -30, for: 1.5, from: &t) == nil)
        let end = t
        let got = run(&e, -65, for: 2, from: &t)
        #expect(got?.0 == .paused)
        #expect(abs((got?.1 ?? 0) - end - 0.9) < 0.05)
    }

    @Test func aShortThinkingPauseKeepsListening() {
        var e = SpeechEndpoint()
        var t = 0.0
        _ = run(&e, -65, for: 0.4, from: &t)
        #expect(run(&e, -30, for: 1, from: &t) == nil)
        #expect(run(&e, -65, for: 0.6, from: &t) == nil)
        #expect(run(&e, -30, for: 1, from: &t) == nil)
        #expect(run(&e, -65, for: 2, from: &t)?.0 == .paused)
    }

    @Test func aSteadyFanIsTheRoomNotSpeech() {
        var e = SpeechEndpoint()
        var t = 0.0
        #expect(run(&e, -46, for: 1, from: &t) == nil)
        #expect(!e.heardSpeech)
        #expect(run(&e, -25, for: 1, from: &t) == nil)
        #expect(e.heardSpeech)
        #expect(run(&e, -46, for: 2, from: &t)?.0 == .paused)
    }

    @Test func aClickIsNotSpeech() {
        var e = SpeechEndpoint()
        var t = 0.0
        _ = run(&e, -65, for: 0.4, from: &t)
        #expect(e.feed(block(-20)) == .listening)
        #expect(!e.heardSpeech)
        let got = run(&e, -65, for: 12, from: &t)
        #expect(got?.0 == .noSpeech)
    }

    @Test func silenceIsSentAfterTheWait() {
        var e = SpeechEndpoint()
        var t = 0.0
        let got = run(&e, -70, for: 12, from: &t)
        #expect(got?.0 == .noSpeech)
        #expect(abs((got?.1 ?? 0) - 10) < 0.05)
    }

    @Test func endlessSpeechStopsAtTheLimit() {
        var e = SpeechEndpoint()
        var t = 0.0
        _ = run(&e, -65, for: 0.4, from: &t)
        let got = run(&e, -30, for: 40, from: &t)
        #expect(got?.0 == .tooLong)
        #expect(abs((got?.1 ?? 0) - 30) < 0.05)
    }

    @Test func immediateSpeechDuringCalibrationDoesNotPoisonFloor() {
        var e = SpeechEndpoint()
        var t = 0.0
        #expect(run(&e, -28, for: 0.6, from: &t) == nil)
        #expect(e.heardSpeech)
        let end = t
        let got = run(&e, -65, for: 2, from: &t)
        #expect(got?.0 == .paused)
        #expect(abs((got?.1 ?? 0) - end - 0.9) < 0.05)
    }

    @Test func mixedSpeechAndQuietCalibrationUsesQuietBlocks() {
        var e = SpeechEndpoint()
        var t = 0.0
        for i in 0..<8 {
            t += 0.04
            #expect(e.feed(block(i.isMultiple(of: 2) ? -25 : -60)) == .listening)
        }
        #expect(run(&e, -35, for: 0.4, from: &t) == nil)
        #expect(e.heardSpeech)
        #expect(run(&e, -60, for: 1.5, from: &t)?.0 == .paused)
    }

    @Test func singleSilentGlitchDuringFanCalibrationDoesNotDropFloor() {
        var e = SpeechEndpoint()
        var t = 0.0
        _ = e.feed(block(-90))
        t += 0.04
        #expect(run(&e, -46, for: 1.0, from: &t) == nil)
        #expect(!e.heardSpeech)
    }
}
