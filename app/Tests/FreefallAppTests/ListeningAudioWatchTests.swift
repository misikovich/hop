import Foundation
import FreefallClient
import FreefallCore
import Testing
@testable import FreefallApp

private struct MicFailure: Error {}

private final class FakeMic: MicrophoneStreaming {
    var onChunk: ((Data) -> Void)?
    var onLevel: ((Double) -> Void)?
    var deviceID: UInt32?
    var startError: Error?
    private(set) var starts = 0
    private(set) var stops = 0

    func start() throws {
        starts += 1
        if let startError { throw startError }
    }

    func stop() { stops += 1 }

    func emit(_ data: Data = Data([0, 0])) { onChunk?(data) }
}

@MainActor
private func watchState(_ mic: FakeMic) -> AppState {
    KeychainStore.service = "ai.hop.listening-watch-tests"
    let suite = "ai.hop.app.listening-watch-tests"
    let store = UserDefaults(suiteName: suite)!
    store.removePersistentDomain(forName: suite)
    let s = AppState(store: store, mic: mic)
    s.keyIsSaved = { _ in false }
    s.chatgptSignIn = .chatgpt
    s.agentAccounts = [.codex: .signedIn, .claude: .missing, .antigravity: .missing]
    s.speechModel = ""
    s.provider = "OpenAI"
    s.model = "gpt-6-luna"
    s.captureMode = .screen
    s.voiceOn = true
    s.consent = Disclosure.Consent(accepted: Set(s.recipients(includeLive: true)))
    s.startAudioWatch = { _ in { } }  // no timer in tests: tests call the check directly
    s.readPermissions = { .init(screenRecording: true, accessibility: true, microphone: .allowed) }
    s.recordReadiness = { _ in }
    s.session = ClientSession(config: SessionConfig())
    s.status = .connected
    return s
}

// MARK: - Pure watchdog

@Test func watchWarnsOnceAfterNoAudioAndRecoversWhenAudioReturns() {
    var watch = MicrophoneAudioWatch(timeout: 2)
    watch.start(now: 10)
    let beforeTimeout = watch.check(now: 11.9)
    #expect(!beforeTimeout)
    let first = watch.check(now: 12)
    #expect(first)
    let repeatTick = watch.check(now: 15)
    #expect(!repeatTick, "one warning per stall, not one per tick")
    let recovered = watch.pcm(now: 16)
    #expect(recovered, "audio ends the warned stall")
    let again = watch.pcm(now: 16.1)
    #expect(!again, "normal audio after recovery is not another recovery")
    let early = watch.check(now: 17.9)
    #expect(!early)
    let nextStall = watch.check(now: 18.1)
    #expect(nextStall, "a new stall warns again once")
}

@Test func watchIgnoresAudioAfterStopAndTracksQuietPCMAsAudio() {
    var watch = MicrophoneAudioWatch(timeout: 2)
    watch.start(now: 0)
    let quiet = watch.pcm(now: 1)
    #expect(!quiet, "silent PCM still counts: it is a callback")
    let quietTick = watch.check(now: 2.9)
    #expect(!quietTick)
    let stalled = watch.check(now: 3.0)
    #expect(stalled)
    watch.stop()
    let stopped = watch.check(now: 10)
    #expect(!stopped)
    let late = watch.pcm(now: 10.1)
    #expect(!late, "late PCM after stop is ignored")
    watch.start(now: 20)
    let freshTick = watch.check(now: 21.9)
    #expect(!freshTick)
    let stalledAgain = watch.check(now: 22)
    #expect(stalledAgain)
}

// MARK: - Push to talk

@MainActor @Test func pushToTalkWarnsWhenNoPCMArrivesAndClearsOnRecovery() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 100
    state.audioClock = { now }

    state.startListening()
    #expect(state.listening && mic.starts == 1)
    #expect(state.overlay.model.state == .listening)

    now += 2.1
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .error)
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)

    // Still stalled: no repeated warning.
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)

    // Silent PCM still counts and clears the warning back to Listening.
    mic.emit(Data(repeating: 0, count: 1920))
    #expect(state.overlay.model.state == .listening)
    now += 1
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .listening)

    state.stopListening()
    #expect(!state.listening && mic.stops == 1)
    #expect(state.overlay.model.state == .thinking)
}

@MainActor @Test func shortPressStopsWithoutWarningAndLateCallbackIsIgnored() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 10
    state.audioClock = { now }

    state.startListening()
    let oldChunk = mic.onChunk
    now += 1
    state.stopListening()
    #expect(state.overlay.model.state == .thinking)

    now += 5
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .thinking, "a stopped short press never warns")

    state.startListening()
    now += 0.5
    oldChunk?(Data([0, 0]))  // late callback from the earlier capture run
    now += 1.6  // 2.1 s since the new run started, with no new-run PCM
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .error)
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)
    state.stopListening()
}

@MainActor @Test func failedMicStartDoesNotLeaveTheWatchRunning() {
    let mic = FakeMic()
    mic.startError = MicFailure()
    let state = watchState(mic)
    var now: TimeInterval = 0
    state.audioClock = { now }

    state.startListening()
    #expect(!state.listening)
    #expect(state.overlay.model.state == .error)
    #expect(state.overlay.model.labelText == "Microphone unavailable")

    now += 5
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.labelText == "Microphone unavailable")
}

// MARK: - Live

@MainActor @Test func liveWarnsRecoversAndWarnsAgainOnANewStall() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 50
    state.audioClock = { now }

    state.setLive(true)
    #expect(state.live && mic.starts == 1)

    now += 2.1
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .error)
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)

    mic.emit(Data(repeating: 0, count: 1920))
    #expect(state.overlay.model.state == .listening)

    // The stream stalls again after recovering: warn once more.
    now += 2.1
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .error)
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .error)

    state.endLive(notify: false)
    #expect(!state.live && mic.stops == 1)
    #expect(state.overlay.model.state == .idle)
    now += 5
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .idle, "ended Live never warns")
}

@MainActor @Test func modeChangeThatEndsLiveStopsTheWatch() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 100
    state.audioClock = { now }
    state.autoStartBrain = true
    state.brainURL = "ws://127.0.0.1:8765/v1/session"
    state.ensureBrain = { _, done in done(.failed("The brain could not start.")) }

    state.setLive(true)
    #expect(state.live && mic.starts == 1)

    state.mode = .dryRun  // closes the session and reconnects; the brain fails
    #expect(!state.live && mic.stops == 1)

    now += 5
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.labelText != AppState.noAudioWarning)
}

// MARK: - A stall that goes on (review round 2)

/// The overlay's own 4 s error reset, run through its real code path.
@MainActor
private func runOverlayErrorReset(_ state: AppState) {
    state.overlay.model.advance(pointer: .zero, now: BuddyModel.now + 5)
}

@MainActor @Test func liveStaysWarnedThroughTheOverlayResetAndThenStops() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 100
    state.audioClock = { now }
    state.setLive(true)

    now += 2.1
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)

    runOverlayErrorReset(state)
    #expect(state.overlay.model.state == .idle)  // the reset ran
    now += 0.25
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .error, "the warning stays while the stall goes on")
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)
    #expect(state.live && mic.stops == 0)

    now = 100 + AppState.micStopAfter - 0.1
    state.checkMicrophoneAudio()
    #expect(state.live, "not stopped before micStopAfter")

    now = 100 + AppState.micStopAfter
    state.checkMicrophoneAudio()
    #expect(!state.live && mic.stops == 1, "Live ends")
    #expect(state.overlay.model.state == .error)
    #expect(state.overlay.model.labelText == AppState.liveMicStopped)

    now += 30
    state.checkMicrophoneAudio()  // stopped: nothing more
    #expect(mic.stops == 1)
}

@MainActor @Test func pushToTalkStaysWarnedThroughTheOverlayResetAndThenStops() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 10
    state.audioClock = { now }
    state.startListening()

    now += 2.1
    state.checkMicrophoneAudio()
    runOverlayErrorReset(state)
    now += 0.25
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)

    now = 10 + AppState.micStopAfter
    state.checkMicrophoneAudio()
    #expect(!state.listening && mic.stops == 1, "push to talk stops listening")
    #expect(state.overlay.model.labelText == AppState.talkMicStopped)
}

@MainActor @Test func soundAfterTheOverlayResetShowsListeningAgain() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 50
    state.audioClock = { now }
    state.setLive(true)

    now += 2.1
    state.checkMicrophoneAudio()
    runOverlayErrorReset(state)
    #expect(state.overlay.model.state == .idle)

    mic.emit(Data(repeating: 0, count: 1920))
    #expect(state.overlay.model.state == .listening, "the mic is hearing again")
    now = 50 + AppState.micStopAfter + 1
    state.checkMicrophoneAudio()
    #expect(state.live, "sound came back: no stop")
    state.endLive(notify: false)
}

@MainActor @Test func theFirstWarningNeverAnswersAPendingConfirmation() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 0
    state.audioClock = { now }
    state.setLive(true)
    var answers: [(String, Bool)] = []
    state.overlay.model.onConfirm = { answers.append(($0, $1)) }

    // The question is already up when the stall is first noticed.
    state.overlay.model.requestConfirm(id: "c1", summary: "Send the email", countdown: 30)
    now += 2.1
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.state == .waiting && state.overlay.model.confirm != nil)
    #expect(answers.isEmpty, "the warning did not answer it")

    // Once the user answers (here: no) and the pill is free, the warning shows.
    state.overlay.model.answerConfirm(false)
    #expect(state.overlay.model.confirm == nil)
    state.overlay.model.set(state: .idle)
    now += 0.25
    state.checkMicrophoneAudio()
    #expect(state.overlay.model.labelText == AppState.noAudioWarning)
    state.endLive(notify: false)
}

@MainActor @Test func aPendingConfirmationIsNeverOverriddenByTheMicState() {
    let mic = FakeMic()
    let state = watchState(mic)
    var now: TimeInterval = 0
    state.audioClock = { now }
    state.setLive(true)

    now += 2.1
    state.checkMicrophoneAudio()
    state.overlay.model.requestConfirm(id: "c1", summary: "Send the email", countdown: 30)
    #expect(state.overlay.model.state == .waiting)

    now += 0.25
    state.checkMicrophoneAudio()  // the warning does not cover the question
    #expect(state.overlay.model.state == .waiting && state.overlay.model.confirm != nil)
    mic.emit(Data(repeating: 0, count: 1920))  // nor does the recovery
    #expect(state.overlay.model.state == .waiting && state.overlay.model.confirm != nil)
    state.endLive(notify: false)
}

// MARK: - Opt-in voice activation. No microphone, network or real model.

private final class WakeOnce: WakeDetecting {
    private var fired = false
    func feed(_ block: Data) -> TimeInterval? {
        guard !fired else { return nil }
        fired = true
        return 0
    }
    func reset() {}
}

@MainActor
private func wakeTestState(_ mic: FakeMic) throws -> AppState {
    let state = watchState(mic)
    state.wire(try #require(state.session))
    state.wakeFactory = { _ in WakeOnce() }
    // The fake mic feeds the request right after the match; with the wake
    // chime on, the gate would hold those frames (WakeGateTests covers that).
    state.earconsEnabled = false
    return state
}

@MainActor
private func waitForWake(_ state: AppState, _ status: WakeStatus) async throws {
    for _ in 0..<100 where state.wakeStatus != status { try await Task.sleep(for: .milliseconds(10)) }
    try #require(state.wakeStatus == status)
}

@MainActor @Test func wakeStreamOnlyForwardsTheRequestAndClosesItOnce() async throws {
    let mic = FakeMic(), state = try wakeTestState(mic)
    let connection = try #require(state.session?.connection)
    #expect(!state.wakeEnabled && mic.starts == 0)
    state.setWake(true)
    defer { state.setWake(false) }
    try await waitForWake(state, .armed)
    let speech = Data(repeating: 13, count: 1920)
    mic.emit(speech)
    try await waitForWake(state, .listening)
    #expect(state.listening && connection.sentFrames == 0 && connection.sentEvents == 0)
    #expect(state.overlay.model.state == .listening)
    for _ in 0..<4 { mic.emit(speech) }
    for _ in 0..<16 {
        mic.emit(Data(repeating: 0, count: 1920))
        try await Task.sleep(for: .milliseconds(2))
    }
    try await waitForWake(state, .armed)
    #expect(!state.listening && connection.sentFrames == 20 && connection.sentEvents == 1)
    #expect(mic.starts == 1 && mic.stops == 0)
}

@MainActor @Test func wakePausesOnLockAndDoesNotOverrideStopOrPermissionDenial() async throws {
    let mic = FakeMic(), state = try wakeTestState(mic)
    let connection = try #require(state.session?.connection)
    state.setWake(true)
    defer { state.setWake(false) }
    try await waitForWake(state, .armed)
    let late = mic.onChunk
    state.blockWake("lock", true)
    #expect(state.wakeStatus == .paused && mic.stops == 1)
    late?(Data(repeating: 13, count: 1920))
    state.blockWake("sleep", true)
    state.blockWake("lock", false)
    #expect(state.wakeStatus == .paused && mic.starts == 1)
    state.blockWake("sleep", false)
    try await waitForWake(state, .armed)
    #expect(connection.sentFrames == 0 && connection.sentEvents == 0)
    state.stop()
    state.armWake()
    #expect(mic.stops == 2 && state.wakeStatus == .paused)
    state.session?.resumeInput()
    state.readPermissions = { .init(screenRecording: true, accessibility: true, microphone: .denied) }
    state.armWake()
    #expect(mic.starts == 2 && state.wakeRun == nil)
}

@MainActor @Test func wakeSharesTheMicWithTalkAndLive() async throws {
    let mic = FakeMic(), state = try wakeTestState(mic)
    state.setWake(true)
    try await waitForWake(state, .armed)
    state.startListening()
    #expect(state.listening && state.wakeStatus == .paused && mic.starts == 2 && mic.stops == 1)
    state.stopListening()
    try await waitForWake(state, .armed)
    state.setLive(true)
    #expect(state.live && state.wakeStatus == .paused && mic.starts == 4 && mic.stops == 3)
    state.setLive(false)
    try await waitForWake(state, .armed)
    state.setWake(false)
    #expect(mic.starts == 5 && mic.stops == 5)
}

@MainActor @Test func wakeNeverStartsDuringSelfTestOrWithoutDisclosure() throws {
    let mic = FakeMic(), state = try wakeTestState(mic)
    state.quietSessions = true
    state.setWake(true)
    #expect(state.wakeRun == nil)
    state.quietSessions = false
    state.consent = Disclosure.Consent(accepted: [])
    state.armWake()
    #expect(state.wakeRun == nil && mic.starts == 0)
    state.setWake(false)
}

@MainActor @Test(arguments: [false, true])
func wakeCannotAnswerOrDismissAConfirmation(alreadyStreaming: Bool) async throws {
    let mic = FakeMic(), state = try wakeTestState(mic)
    state.setWake(true)
    defer { state.setWake(false) }
    try await waitForWake(state, .armed)
    let speech = Data(repeating: 13, count: 1920)
    mic.emit(speech)
    try await waitForWake(state, .listening)
    if alreadyStreaming {
        for _ in 0..<4 { mic.emit(speech) }
        for _ in 0..<100 where state.session?.connection.sentFrames != 4 {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(state.session?.connection.sentFrames == 4)
    }
    state.overlay.model.requestConfirm(id: "c1", summary: "Send the email", countdown: 30)
    for _ in 0..<4 { mic.emit(speech) }
    try await waitForWake(state, .armed)
    #expect(state.overlay.model.confirm != nil && state.overlay.model.state == .waiting)
    #expect(state.session?.connection.sentFrames == (alreadyStreaming ? 4 : 0))
    #expect(state.session?.connection.sentEvents == (alreadyStreaming ? 1 : 0))
}

@MainActor @Test func wakeCancelsPartialSpeechOnLockAndRearmsOnUnlock() async throws {
    let mic = FakeMic(), state = try wakeTestState(mic)
    let session = try #require(state.session)
    state.setWake(true)
    defer { state.setWake(false) }
    try await waitForWake(state, .armed)
    let speech = Data(repeating: 13, count: 1920)
    mic.emit(speech)
    try await waitForWake(state, .listening)
    for _ in 0..<4 { mic.emit(speech) }
    for _ in 0..<100 where session.connection.sentFrames < 4 { try await Task.sleep(for: .milliseconds(10)) }
    try #require(session.connection.sentFrames == 4)
    let stale = mic.onChunk
    state.blockWake("lock", true)
    #expect(!state.listening && !session.stopped && session.connection.sentEvents == 1)
    state.blockWake("lock", false)
    try await waitForWake(state, .armed)
    for _ in 0..<5 { stale?(speech) }
    #expect(session.connection.sentFrames == 4)
    #expect(state.wakeStatus == .armed)
}

@MainActor @Test func wakeShowsHopButDoesNotForwardAudioWithoutScreenPermission() async throws {
    let mic = FakeMic(), state = try wakeTestState(mic)
    let connection = try #require(state.session?.connection)
    state.readPermissions = { .init(screenRecording: false, accessibility: true, microphone: .allowed) }
    state.setWake(true)
    defer { state.setWake(false) }
    try await waitForWake(state, .armed)
    let speech = Data(repeating: 13, count: 1920)
    mic.emit(speech)
    try await waitForWake(state, .listening)
    #expect(state.overlay.model.state == .listening)
    for _ in 0..<4 { mic.emit(speech) }
    try await waitForWake(state, .armed)
    #expect(connection.sentFrames == 0 && connection.sentEvents == 0)
    #expect(state.overlay.model.state == .error)
}
