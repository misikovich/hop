import AVFoundation
import Foundation
import FreefallClient
import FreefallCore

enum WakeStatus: Equatable {
    case off, starting, armed, listening, paused, failed(String)
}

/// One run owns one detector. All model work is off the audio and UI threads.
/// The app checks run identity again on main before handling every event.
final class WakeRun {
    private let queue = DispatchQueue(label: "ai.hop.wake", qos: .userInitiated)
    private let capacity = DispatchSemaphore(value: 20)
    private var gate: WakeGate?
    private let lock = NSLock()
    private var lastPCM = ProcessInfo.processInfo.systemUptime
    var timer: Timer?
    var streaming = false  // main thread only

    func load(_ phrase: String, chimeHoldMS: Int = 0, factory: @escaping (String) throws -> WakeDetecting,
              completion: @escaping (String?) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            do {
                self.gate = WakeGate(try factory(phrase), chimeHoldMS: chimeHoldMS)
                DispatchQueue.main.async { completion(nil) }
            } catch {
                DispatchQueue.main.async { completion(error.localizedDescription) }
            }
        }
    }

    func markActive() {
        lock.withLock { lastPCM = ProcessInfo.processInfo.systemUptime }
    }

    func push(_ block: Data, event: @escaping (WakeGate.Event) -> Void) {
        // Never block the tap or let missing audio change the meaning of a request.
        guard capacity.wait(timeout: .now()) == .success else {
            DispatchQueue.main.async { event(.overrun) }
            return
        }
        queue.async { [weak self] in
            guard let self else { return }
            defer { self.capacity.signal() }
            self.lock.withLock { self.lastPCM = ProcessInfo.processInfo.systemUptime }
            self.gate?.feed(block) { e in DispatchQueue.main.async { event(e) } }
        }
    }

    var stalled: Bool { lock.withLock { ProcessInfo.processInfo.systemUptime - lastPCM > 4 } }

    func reset() { queue.async { [weak self] in self?.gate?.reset() } }

    /// Start a request turn on the gate, then call `opened` on main.
    func listen(opened: @escaping () -> Void) {
        queue.async { [weak self] in
            self?.gate?.listen()
            DispatchQueue.main.async(execute: opened)
        }
    }
    deinit { timer?.invalidate() }
}

/// Main-thread-only retry & transcript-safety timer state without adding stored
/// properties outside AppState.swift. Weak-keyed so tests never leak AppState.
private final class WakeLifecycleState {
    var retryAttempt = 0
    var retryWork: DispatchWorkItem?
    var transcriptTimer: DispatchWorkItem?
}

private let wakeLifecycleTable = NSMapTable<AppState, WakeLifecycleState>.weakToStrongObjects()

extension AppState {
    private var wakeLifecycle: WakeLifecycleState {
        if let state = wakeLifecycleTable.object(forKey: self) { return state }
        let state = WakeLifecycleState()
        wakeLifecycleTable.setObject(state, forKey: self)
        return state
    }

    private func updateTTSQuietWindow() {
        if session?.speaker?.isSpeaking == true || testVoice?.isSpeaking == true {
            ttsQuietUntil = ProcessInfo.processInfo.systemUptime + 0.5
        }
    }

    /// Automatic wake recovery on route change or macOS wake-from-sleep:
    /// up to 3 attempts with 0.8 s backoff before surfacing a failure.
    func retryWakeAfterRouteChange() {
        guard wakeEnabled, canArmWake else { return }
        let state = wakeLifecycle
        state.retryWork?.cancel()
        guard state.retryAttempt < 3 else {
            state.retryAttempt = 0
            wakeFailed("Microphone unavailable after route change.")
            return
        }
        state.retryAttempt += 1
        let attempt = state.retryAttempt
        NSLog("Hop wake route change; retry \(attempt)/3 in 0.8s")
        suspendWake(cancel: true, keepRetry: true)
        wakeStatus = .starting
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.wakeLifecycle.retryWork = nil
            guard self.wakeEnabled, self.canArmWake else { return }
            self.armWake()
        }
        state.retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    func setWake(_ on: Bool) {
        wakeEnabled = on
        defaults.set(on, forKey: "wakeEnabled")
        suspendWake()
        guard on, !quietSessions, !firstLook else { return }
        wakePhrase = wakePhrase.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        defaults.set(wakePhrase, forKey: "wakePhrase")
        if status != .connected, status != .connecting, wakeBlocked.isEmpty {
            connect()  // also handles first disclosure and retrying a failed connection
        } else {
            armWake()
        }
    }

    func blockWake(_ reason: String, _ blocked: Bool) {
        if blocked {
            wakeBlocked.insert(reason)
            suspendWake()
        } else {
            wakeBlocked.remove(reason)
            armWake()
        }
    }

    private var canArmWake: Bool {
        wakeEnabled && wakeBlocked.isEmpty && !firstLook && !quietSessions && forcedMode == nil &&
            !live && !listening && status == .connected && session?.stopped == false && disclosureAccepted
    }

    func armWake() {
        guard wakeEnabled, wakeRun == nil else { return }
        guard canArmWake else { wakeStatus = .paused; return }
        // An enabled installation can need fresh microphone permission after
        // a rebuild. Only request it with consent, while connected and unlocked.
        switch readPermissions().microphone {
        case .notAsked:
            guard !requestingWakeMic else { return }
            requestingWakeMic = true
            wakeStatus = .starting
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] allowed in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.requestingWakeMic = false
                    guard self.wakeEnabled else { return }
                    if allowed { self.armWake() }
                    else { self.wakeStatus = .failed("Allow microphone access in Settings → Privacy.") }
                }
            }
            return
        case .denied, .restricted:
            wakeStatus = .failed("Allow microphone access in Settings → Privacy.")
            return
        case .allowed: break
        }
        let run = WakeRun()
        wakeRun = run
        wakeStatus = .starting
        // The wake chime rings ~0.45 s and the microphone hears it.
        let chimeHold = earconsEnabled && !quietSessions ? 480 : 0
        run.load(wakePhrase, chimeHoldMS: chimeHold, factory: wakeFactory) { [weak self, weak run] error in
            guard let self, let run, self.wakeRun === run else { return }
            guard self.canArmWake else { self.suspendWake(); return }
            if let error { self.wakeFailed(error); return }
            self.mic.deviceID = self.chosenMicrophone
            if let streamer = self.mic as? MicStreamer {
                streamer.avoidBluetoothForAlwaysOn = true
                streamer.onRouteChange = { [weak self, weak run] in
                    DispatchQueue.main.async {
                        guard let self, let run, self.wakeRun === run else { return }
                        if let active = self.mic as? MicStreamer, active.running {
                            run.markActive()
                            run.reset()
                            self.wakeLifecycle.retryAttempt = 0
                            return
                        }
                        self.retryWakeAfterRouteChange()
                    }
                }
            }
            self.mic.onLevel = nil
            self.mic.onChunk = { [weak self, weak run] pcm in
                run?.push(pcm) { [weak self, weak run] event in
                    guard let self, let run, self.wakeRun === run else { return }
                    self.wakeEvent(event, run: run)
                }
            }
            do { try self.mic.start() } catch {
                if self.wakeLifecycle.retryAttempt > 0 && self.wakeLifecycle.retryAttempt < 3 {
                    self.retryWakeAfterRouteChange()
                } else {
                    self.wakeFailed("Microphone unavailable")
                }
                return
            }
            self.wakeLifecycle.retryAttempt = 0
            self.wakeLifecycle.retryWork?.cancel()
            self.wakeLifecycle.retryWork = nil
            run.markActive()
            self.wakeStatus = .armed
            NSLog("Hop wake detector armed")
            run.timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self, weak run] _ in
                guard let self, let run, self.wakeRun === run else { return }
                self.updateTTSQuietWindow()
                if run.stalled { self.wakeFailed("No microphone audio. Check the input and try again.") }
            }
            run.timer?.tolerance = 0.1
        }
    }

    private func wakeFailed(_ problem: String) {
        suspendWake()
        wakeStatus = .failed(problem)
        NSLog("Hop wake detector failed")
    }

    func suspendWake(cancel: Bool = true, keepRetry: Bool = false) {
        let state = wakeLifecycle
        if !keepRetry {
            state.retryWork?.cancel()
            state.retryWork = nil
            state.retryAttempt = 0
        }
        state.transcriptTimer?.cancel()
        state.transcriptTimer = nil
        wakeAwaitingTranscript = false
        let run = wakeRun
        wakeRun = nil
        run?.timer?.invalidate()
        if let streamer = mic as? MicStreamer {
            streamer.avoidBluetoothForAlwaysOn = false
            streamer.onRouteChange = nil
        }
        if wakeStatus == .armed || wakeStatus == .listening {
            mic.stop()
            mic.onChunk = nil
        }
        if wakeStatus == .listening {
            listening = false
            overlay.model.setMicLevel(0)
            if overlay.model.state == .listening { overlay.model.set(state: .idle) }
        }
        wakeStatus = wakeEnabled ? .paused : .off
        // Discard an incomplete turn on the brain too. Never endAudio here:
        // that would execute a partial command on lock or cancellation.
        if run?.streaming == true { session?.discardTalk(notify: cancel) }
    }

    private func wakeEvent(_ event: WakeGate.Event, run: WakeRun) {
        guard let session, !session.stopped, !live, status == .connected else {
            suspendWake(cancel: false)
            return
        }
        updateTTSQuietWindow()
        // A confirmation can arrive at any point, including after we've
        // started streaming. Leaving the waiting state would answer it.
        if wakeStatus == .listening && wakeInterrupted {
            finishWake(cancel: true)
            return
        }
        switch event {
        case .detected:
            guard canArmWake, !wakeInterrupted,
                  !wakeAwaitingTranscript,
                  ProcessInfo.processInfo.systemUptime >= ttsQuietUntil,
                  runningUserTask == nil,
                  label != .thinking, label != .working else {
                run.reset()
                return
            }
            wakeStatus = .listening
            listening = true
            overlay.model.set(state: .listening)
            Earcon.play(.wake, enabled: earconsEnabled && !quietSessions)
        case .audio(let data):
            guard wakeStatus == .listening else { return }
            if !run.streaming {
                guard disclosureAccepted, runningUserTask == nil else {
                    finishWake()
                    return
                }
                // Local detection needs only the mic. Avoid disk writes on the
                // hot onset path when permissions are already allowed.
                if !quietSessions {
                    let permissions = currentPermissions()
                    if let problem = InputReadiness.blocking(permissions, for: .spoken) {
                        recordStatus(permissions)
                        finishWake(cancel: true)
                        overlay.model.showError(problem.short)
                        showProblem(problem.full)
                        offerFix(for: problem)
                        return
                    }
                }
                session.beginTalk()
                run.streaming = true
            }
            let seq = nextAudioSeq()
            let level = data.withUnsafeBytes { AudioLevel.level(Array($0.bindMemory(to: Int16.self))) }
            overlay.model.setMicLevel(level)
            session.sendAudio(data, seq: seq)
        case .overrun:
            NSLog("Hop wake detector overrun; resetting gate")
            if wakeStatus == .listening {
                finishWake(cancel: true)
            } else {
                run.reset()
            }
        case .tooLong:
            guard wakeStatus == .listening else { return }
            Earcon.play(.error, enabled: earconsEnabled && !quietSessions)
            finishWake(cancel: true, fromGate: true)
            overlay.model.showError("Over 30 seconds. Try a shorter request.")
        case .timeout, .end:
            finishWake(fromGate: true)
        }
    }

    /// The brain heard only the wake phrase ("hop hop hop"): the user was
    /// calling Hop and had not asked yet. Listen again, with the wake sound,
    /// so the next thing they say is the request. False when the wake
    /// phrase is not being listened for.
    @discardableResult
    func wakeListenAgain() -> Bool {
        guard let run = wakeRun, wakeStatus == .armed, canArmWake else { return false }
        run.listen { [weak self, weak run] in
            guard let self, let run, self.wakeRun === run, self.wakeStatus == .armed else { return }
            self.wakeEvent(.detected, run: run)
        }
        return true
    }

    private var wakeInterrupted: Bool {
        label == .waiting || overlay.model.state == .waiting || overlay.model.confirm != nil ||
            session?.busy == true || session?.speaker?.isSpeaking == true || testVoice?.isSpeaking == true
    }

    func finishWake(cancel: Bool = false, fromGate: Bool = false) {
        guard wakeStatus == .listening, let run = wakeRun else { return }
        if !fromGate { run.reset() }
        wakeStatus = .armed
        listening = false
        overlay.model.setMicLevel(0)
        if run.streaming {
            run.streaming = false
            guard !cancel, !wakeInterrupted, disclosureAccepted else {
                session?.discardTalk(notify: true)
                if overlay.model.state == .listening { overlay.model.set(state: .idle) }
                return
            }
            wakeAwaitingTranscript = true
            let state = wakeLifecycle
            state.transcriptTimer?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.wakeLifecycle.transcriptTimer = nil
                self.wakeAwaitingTranscript = false
            }
            state.transcriptTimer = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
            Earcon.play(.submit, enabled: earconsEnabled && !quietSessions)
            session?.endAudio()
            overlay.model.set(state: .thinking)
        } else if overlay.model.state == .listening {
            overlay.model.set(state: .idle)
        }
    }
}
