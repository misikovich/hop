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
    private let queue = DispatchQueue(label: "ai.freefall.wake", qos: .utility)
    private let capacity = DispatchSemaphore(value: 12)
    private var gate: WakeGate?
    private let lock = NSLock()
    private var lastPCM = ProcessInfo.processInfo.systemUptime
    var timer: Timer?
    var streaming = false  // main thread only

    func load(_ phrase: String, factory: @escaping (String) throws -> WakeDetecting,
              completion: @escaping (String?) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            do {
                self.gate = WakeGate(try factory(phrase))
                DispatchQueue.main.async { completion(nil) }
            } catch {
                DispatchQueue.main.async { completion(error.localizedDescription) }
            }
        }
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
    deinit { timer?.invalidate() }
}

extension AppState {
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
        run.load(wakePhrase, factory: wakeFactory) { [weak self, weak run] error in
            guard let self, let run, self.wakeRun === run else { return }
            guard self.canArmWake else { self.suspendWake(); return }
            if let error { self.wakeFailed(error); return }
            self.mic.deviceID = self.chosenMicrophone
            self.mic.onLevel = nil
            self.mic.onChunk = { [weak self, weak run] pcm in
                run?.push(pcm) { [weak self, weak run] event in
                    guard let self, let run, self.wakeRun === run else { return }
                    self.wakeEvent(event, run: run)
                }
            }
            do { try self.mic.start() } catch {
                self.wakeFailed("Microphone unavailable")
                return
            }
            self.wakeStatus = .armed
            NSLog("Freefall wake detector armed")
            run.timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self, weak run] _ in
                guard let self, let run, self.wakeRun === run else { return }
                if run.stalled { self.wakeFailed("No microphone audio. Check the input and try again.") }
            }
            run.timer?.tolerance = 0.5
        }
    }

    private func wakeFailed(_ problem: String) {
        suspendWake()
        wakeStatus = .failed(problem)
        NSLog("Freefall wake detector failed")
    }

    func suspendWake(cancel: Bool = true) {
        let run = wakeRun
        wakeRun = nil
        run?.timer?.invalidate()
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
        // A confirmation can arrive at any point, including after we've
        // started streaming. Leaving the waiting state would answer it.
        if wakeStatus == .listening && wakeInterrupted {
            finishWake(cancel: true)
            return
        }
        switch event {
        case .detected:
            guard canArmWake, !wakeInterrupted, runningUserTask == nil,
                  label != .thinking, label != .working else {
                run.reset()
                return
            }
            wakeStatus = .listening
            listening = true
            overlay.model.set(state: .listening)
        case .audio(let data):
            guard wakeStatus == .listening else { return }
            if !run.streaming {
                guard disclosureAccepted, runningUserTask == nil else {
                    finishWake()
                    return
                }
                // Local detection needs only the mic. Require all action
                // permissions before forwarding even the first audio frame.
                if let problem = checkReadiness(for: .spoken) {
                    finishWake(cancel: true)
                    overlay.model.showError(problem.short)
                    showProblem(problem.full)
                    return
                }
                session.beginTalk()
                run.streaming = true
            }
            audioSeq &+= 1
            let level = data.withUnsafeBytes { AudioLevel.level(Array($0.bindMemory(to: Int16.self))) }
            overlay.model.setMicLevel(level)
            session.sendAudio(data, seq: audioSeq)
        case .overrun:
            wakeFailed("The microphone fell behind. Try again.")
        case .tooLong:
            guard wakeStatus == .listening else { return }
            finishWake(cancel: true)
            overlay.model.showError("Over 30 seconds. Try a shorter request.")
        case .timeout, .end:
            finishWake()
        }
    }

    private var wakeInterrupted: Bool {
        label == .waiting || overlay.model.state == .waiting || overlay.model.confirm != nil ||
            session?.busy == true || session?.speaker?.isSpeaking == true || testVoice?.isSpeaking == true
    }

    func finishWake(cancel: Bool = false) {
        guard wakeStatus == .listening, let run = wakeRun else { return }
        run.reset()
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
            session?.endAudio()
            overlay.model.set(state: .thinking)
        } else if overlay.model.state == .listening {
            overlay.model.set(state: .idle)
        }
    }
}
