import ApplicationServices
import AudioToolbox
import AVFoundation
import CoreGraphics
import Foundation
import Security
import Testing
@testable import FreefallClient
@testable import FreefallCore

/// Everything here is offline: no screen capture, no microphone, no posted events.
@Suite struct ClientTests {
    // MARK: Self-test session switches

    @Test func sessionsCaptureAndTapByDefaultAndBlankFramesHoldNoPixels() throws {
        let cfg = SessionConfig()
        #expect(cfg.captureEnabled && cfg.inputTap && !cfg.blankFrames && cfg.flyToTargets)
        #expect(!cfg.speakLive && cfg.speech == nil)  // spoken replies are opt-in
        #expect(!ClientSession(config: cfg).speakLive)
        let jpeg = try #require(ClientSession.grayJPEG(width: 64, height: 40))
        #expect(jpeg.prefix(2) == Data([0xFF, 0xD8]))
        #expect(ClientSession.grayJPEG(width: 0, height: 40) == nil)
    }

    @Test func frameMetaSaysWhenThePixelsWereCapturedNeverAfterTs() throws {
        let display = DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 64, heightPt: 40, scale: 1)
        func meta(_ captured: Double?) throws -> [String: Any] {
            let f = CapturedFrame(jpeg: Data(), seq: 3, ts: 2.0, width: 64, height: 40, display: display, changedRect: [],
                                  captured: captured)
            return try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(f.meta)) as? [String: Any])
        }
        #expect(try meta(1.75)["captured"] as? Double == 1.75)
        #expect(try meta(2.5)["captured"] as? Double == 2.0)  // clamped to ts
        #expect(try meta(nil)["captured"] == nil)  // older brains see the same meta as before
    }

    // MARK: Executor, dry-run

    @Test func wireModeCannotUpgradeInput() {
        var config = SessionConfig()
        config.mode = .background
        let s = ClientSession(config: config)
        func backend(_ mode: String?) -> InputMode? {
            s.backend(for: WireCommand(cmdID: "c", line: "press a", frameSeq: nil, mode: mode))?.mode
        }
        #expect(backend("dry-run") == .dryRun)
        #expect(backend("drive") == nil)
        #expect(backend("background") == .background)
        #expect(backend(nil) == nil)
        s.userStop()
        #expect(backend("dry-run") == nil)
        #expect(backend("background") == nil)
    }

    @Test func elementCommandsAreRefusedOutsideTheTargetApp() {
        let node = AXNode.application(pid: 1)  // launchd: never acted on, only its pid is read
        let snap = ElementSnapshot(role: "AXButton", name: "Send", frame: [0, 0, 10, 10], enabled: true, pid: 1)
        for mode in InputMode.allCases {
            let out = Executor(mode: mode).executeElement(.pressElement(n: 1), node: node, expected: snap, mapping: nil)
            #expect(!out.ok && out.error == "no_target_app" && out.planned.isEmpty)
        }
        // The element belongs to another process than the target: refused before any AX read or action.
        let finder = Executor(mode: .background, targetApp: "com.apple.finder")
        if Apps.find("com.apple.finder") != nil {
            let out = finder.executeElement(.pressElement(n: 1), node: node, expected: snap, mapping: nil)
            #expect(!out.ok && out.error == "off_target_element" && finder.postedCount == 0)
        }
        // Element lines never run through the pixel path.
        let out = Executor(mode: .dryRun).execute(.pressElement(n: 1), mapping: nil)
        #expect(!out.ok && out.error?.hasPrefix("bad_command") == true)
    }

    /// A line as the model writes it, through the parser: a chord only counts
    /// if its key names can be written at all.
    func line(_ text: String) -> Command {
        guard case .command(let c)? = CommandParser.parse(text)?.result else {
            Issue.record("did not parse: \(text)")
            return .wait(ms: 0)
        }
        return c
    }

    func executor(_ mode: InputMode) -> (Executor, RecordingPoster) {
        let poster = RecordingPoster()
        let e = Executor(mode: mode, targetApp: "FixtureApp", poster: poster)
        e.preferAX = false
        e.frontmostPID = { 42 }
        e.boundTarget = { ProcessIdentity(pid: 42, startSec: 1, startUsec: 0) }
        e.targetAlive = { _ in true }
        return (e, poster)
    }

    /// Lock, log out and Force Quit chords reach loginwindow even when posted
    /// to one process (control+cmd+q to a single pid locked a Mac): refused
    /// before anything is posted.
    @Test(arguments: ["press ctrl+cmd+q", "press cmd+option+escape", "press cmd+shift+q", "press cmd+option+shift+q",
                      "press rightcmd+ctrl+q", "press command+control+Q", "press cmd+opt+esc", "press fn+ctrl+cmd+q",
                      "press cmd+option+shift+escape"])
    func sessionChordsAreNeverPosted(text: String) {
        let (e, poster) = executor(.background)
        let out = e.execute(line(text), mapping: nil)
        #expect(!out.ok && out.error == Executor.sessionChordRefused, "\(text)")
        #expect(poster.log.isEmpty)
    }

    /// Where keys go only to the shared app, system shortcuts are refused too.
    @Test(arguments: ["press cmd+space", "press cmd+option+space", "press cmd+tab", "press cmd+shift+tab",
                      "press cmd+shift+3", "press cmd+shift+4", "press cmd+shift+5", "press cmd+ctrl+shift+3",
                      "press ctrl+shift+cmd+5", "press cmd+option+d", "press cmd+f5", "press option+cmd+f5",
                      "press ctrl+f2", "press ctrl+f3", "press ctrl+f8", "press fn+ctrl+f2", "press rightcmd+space"])
    func systemShortcutsStayOutOfTheSharedApp(text: String) {
        let (e, poster) = executor(.background)
        let out = e.execute(line(text), mapping: nil)
        #expect(!out.ok && out.error == Executor.appOnlyChordRefused, "\(text)")
        #expect(poster.log.isEmpty)
    }

    @Test func aSessionChordBuiltFromHeldKeysIsStoppedBeforeItsLastKey() {
        let (e, poster) = executor(.background)
        let out = e.execute(.press(keys: ["q"]), mapping: nil)
        _ = out
        #expect(throws: Executor.RefusedKeys.self) {
            try e.postAll([OSEvent(.keyDown, key: "control"), OSEvent(.keyDown, key: "cmd"), OSEvent(.keyDown, key: "q")],
                          to: .process(42))
        }
        #expect(!poster.log.contains { $0.0.kind == .keyDown && $0.0.key == "q" })
    }

    @Test func aTypedChunkWithShortcutFlagsIsNeverPosted() throws {
        let (e, poster) = executor(.background)
        for mods in [["control", "cmd"], ["cmd"], ["control"]] {
            #expect(throws: Executor.RefusedKeys.self) {
                try e.postAll([OSEvent(.unicode, flags: Keys.flags(for: mods), text: "q")], to: .process(42))
            }
        }
        #expect(poster.log.isEmpty)
        try e.postAll([OSEvent(.unicode, flags: Keys.flags(for: ["shift"]), text: "Q")], to: .process(42))
        #expect(poster.log.count == 1)
    }

    @Test func fastPathLineNeverFallsBackToAClickAtTheCentre() {
        let poster = RecordingPoster()
        let e = Executor(mode: .background, targetApp: "FixtureApp", poster: poster)
        e.frontmostPID = { 42 }
        let out = e.typeIntoElement("Jev", pid: 42, mapping: nil, focus: { false }, axOnly: true, axInsert: { nil },
                                    clickCenter: { Issue.record("no click on a fast line"); return ExecOutcome(ok: true, via: "x") })
        #expect(!out.ok && out.error == "ax_focus_failed")
        #expect(poster.log.isEmpty && e.postedCount == 0)
        var clicks = 0
        let normal = Executor(mode: .background, targetApp: "FixtureApp", poster: RecordingPoster())
        _ = normal.typeIntoElement("Jev", pid: 42, mapping: nil, focus: { false }, axInsert: { nil },
                                   clickCenter: { clicks += 1; return ExecOutcome(ok: false, error: "stub", via: "none") })
        #expect(clicks == 1)
        let wire = try? JSONDecoder().decode(WireCommand.self, from: Data(#"{"cmd_id":"c","line":"press #1","ax_only":true}"#.utf8))
        #expect(wire?.ax_only == true)
    }

    @Test func backgroundTypeIntoElementKeepsItsKeyFallback() {
        // Background mode posts keys to the target's pid, so frontmost does not matter.
        let poster = RecordingPoster()
        let e = Executor(mode: .background, targetApp: "FixtureApp", poster: poster)
        e.frontmostPID = { 999 }
        let out = e.typeIntoElement("Jev", pid: 42, mapping: nil, focus: { true }, axInsert: { nil },
                                    clickCenter: { Issue.record("no click in background"); return ExecOutcome(ok: true, via: "x") })
        // Not refused for frontmost; whatever it posts goes to one process, never the system stream.
        #expect(out.error != "off_target_element")
        #expect(poster.log.allSatisfy { $0.1 != .system })
    }

    @Test func dryRunSessionChecksElementsAgainstItsTarget() {
        var config = SessionConfig()
        config.targetApp = "FixtureApp"
        let s = ClientSession(config: config)
        #expect(s.backend(for: WireCommand(cmdID: "c", line: "press #1", mode: "dry-run"))?.targetApp == "FixtureApp")
    }

    @Test func failedChordReleasesPostedModifier() {
        final class FailingPoster: EventPoster {
            var sent = [OSEvent]()
            func post(_ e: OSEvent, to target: PostTarget) throws {
                if e.key == "a" { throw PostError.noPostAccess }
                sent.append(e)
            }
        }
        let poster = FailingPoster()
        let ex = Executor(mode: .background, poster: poster)
        #expect(throws: PostError.self) {
            try ex.postAll([OSEvent(.keyDown, key: "cmd"), OSEvent(.keyDown, key: "a")], to: .process(42))
        }
        #expect(poster.sent.map(\.kind) == [.keyDown, .keyUp])
        #expect(ex.held.isEmpty)
    }

    /// New defaults: Background (acting), the whole screen, confirmations on.
    @Test func sessionDefaultsAreBackgroundScreenAndConfirm() {
        let c = SessionConfig()
        #expect(c.mode == .background && c.captureMode == .screen && c.confirmations)
        #expect(!c.isPrivate && !c.interruptsOnInput)  // your own input does not stop Background
        var priv = SessionConfig()
        priv.targetApp = "FixtureApp"
        #expect(!priv.isPrivate)  // a target app alone is not Private mode
        priv.captureMode = .app
        #expect(priv.isPrivate)
        #expect(ClientSession(config: c).executor.restrictClicksToTarget == false)
        #expect(ClientSession(config: priv).executor.restrictClicksToTarget == true)
        var screenWithTarget = c
        screenWithTarget.targetApp = "FixtureApp"
        #expect(ClientSession(config: screenWithTarget).executor.restrictClicksToTarget == false)
        var dry = c
        dry.mode = .dryRun
        #expect(dry.interruptsOnInput)
    }

    /// One CGWindowListCopyWindowInfo row.
    func row(_ pid: Int32, layer: Int, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
             alpha: Double = 1, number: Int = 0, name: String? = nil) -> [String: Any] {
        var r: [String: Any] = [kCGWindowOwnerPID as String: NSNumber(value: pid), kCGWindowLayer as String: NSNumber(value: layer),
         kCGWindowAlpha as String: NSNumber(value: alpha), kCGWindowNumber as String: NSNumber(value: number),
         kCGWindowBounds as String: ["X": x, "Y": y, "Width": w, "Height": h] as [String: CGFloat]]
        if let name { r[kCGWindowOwnerName as String] = name }
        return r
    }

    /// Every layer counts: a floating panel, banner, Dock or menu from
    /// another app over the target takes the click, so the point is refused.
    @Test func clickStackCountsWindowsOnEveryLayer() {
        let target: Int32 = 500, other: Int32 = 600, own: Int32 = 700
        func refused(_ info: [[String: Any]], _ x: Double, _ y: Double,
                     clickThrough: Set<Int> = [], takingClicks: [CGRect] = []) -> Bool {
            let stack = Executor.clickStack(info, target: target, own: own, ownClickThrough: clickThrough, ownTakingClicks: takingClicks)
            return CaptureSource.offWindow([OSEvent(.mouseDown, x: x, y: y)], stack: stack, pointer: (0, 0)) != nil
        }
        let base = row(target, layer: 0, 100, 100, 400, 300)

        // Floating panel (layer 3) from another pid over the target.
        let panel = [row(other, layer: 3, 150, 150, 100, 80), base]
        #expect(refused(panel, 200, 200))
        #expect(!refused(panel, 400, 300))
        // Notification banner (layer 23), Dock (layer 20), another app's menu (layer 101).
        #expect(refused([row(other, layer: 23, 300, 100, 200, 60), base], 350, 120))
        #expect(refused([row(other, layer: 20, 0, 350, 800, 80), base], 200, 380))
        #expect(refused([row(other, layer: 101, 120, 120, 150, 200), base], 130, 130))
        // A transparent (alpha 0) window from another app does not block.
        #expect(!refused([row(other, layer: 3, 150, 150, 100, 80, alpha: 0), base], 200, 200))

        // The target's own menu or popover above its window passes, and so
        // does the part of it that hangs off the window.
        let menu = [row(target, layer: 101, 450, 150, 150, 200), base]
        #expect(!refused(menu, 470, 200))
        #expect(!refused(menu, 550, 300))
        // Below the target's menu, another app's window still refuses outside it.
        #expect(refused([row(target, layer: 101, 450, 150, 150, 200), row(other, layer: 0, 0, 0, 800, 600), base], 300, 300))

        // Freefall's own windows: skipped only when they ignore mouse events.
        let overlay = [row(own, layer: 1000, 0, 0, 800, 600, number: 42), base]
        #expect(!refused(overlay, 200, 200, clickThrough: [42]))
        #expect(refused(overlay, 200, 200))
        #expect(refused(overlay, 200, 200, clickThrough: [41]))
        // The pill on a click-through overlay still blocks.
        #expect(refused(overlay, 200, 200, clickThrough: [42], takingClicks: [CGRect(x: 180, y: 180, width: 60, height: 40)]))
        #expect(!refused(overlay, 300, 300, clickThrough: [42], takingClicks: [CGRect(x: 180, y: 180, width: 60, height: 40)]))
        // A window number in the click-through set but owned by another app still blocks.
        #expect(refused([row(other, layer: 3, 150, 150, 100, 80, number: 42), base], 200, 200, clickThrough: [42]))
        // Nothing under the point (desktop): refused.
        #expect(refused([base], 50, 50))
    }

    /// The blocker is the first window under the point, including
    /// Freefall's own pill, and a window without an owner name still reads.
    @Test func offTargetNamesTheFirstWindowUnderThePoint() {
        let info = [row(600, layer: 3, 150, 150, 100, 80, name: "Slack"), row(601, layer: 0, 120, 120, 300, 200, name: "Mail"),
                    row(602, layer: 0, 400, 380, 50, 50), row(500, layer: 0, 100, 100, 400, 300, name: "FixtureApp")]
        func blocker(_ x: Double, _ y: Double, pill: [CGRect] = []) -> String? {
            let stack = Executor.clickStack(info, target: 500, own: 700, ownClickThrough: [], ownTakingClicks: pill)
            return CaptureSource.offTarget([OSEvent(.mouseDown, x: x, y: y)], stack: stack, pointer: (0, 0))?.blocker?.owner
        }
        #expect(blocker(200, 200) == "Slack")  // Slack's panel is above Mail
        #expect(blocker(300, 300) == "Mail")
        #expect(blocker(200, 200, pill: [CGRect(x: 190, y: 190, width: 20, height: 20)]) == "Hop")
        #expect(blocker(410, 390) == nil)  // a window with no owner name
        for owner in [nil, ""] as [String?] {
            let msg = Executor.offTarget(app: "FixtureApp", blocker: StackedWindow(x: 0, y: 0, w: 1, h: 1, isTarget: false, owner: owner))
            #expect(msg.error == "off_target_window: blocked by another app's window")
            #expect(msg.localNote == "Blocked by another window")
        }
    }

    /// The session logs the local note and never puts it in the result it
    /// sends: the result carries only `error` and `observed`.
    @MainActor @Test func localNoteIsLoggedNotSent() {
        let s = ClientSession(config: SessionConfig())
        var logged = [String]()
        s.events.log = { logged.append($0) }
        let cmd = WireCommand(cmdID: "c1", line: "click 1 1", frameSeq: nil, mode: "drive")
        var out = ExecOutcome(ok: false, error: "off_target_window: blocked by another app's window", via: "none")
        out.localNote = "Blocked by Slack"
        let wire = String(decoding: try! JSONEncoder().encode(s.commandResult(cmd, out)), as: UTF8.self)
        #expect(wire.contains("blocked by another app") && !wire.contains("Slack"))
        s.inFlight = cmd
        s.finish(cmd, out)
        #expect(logged.contains("cmd c1: Blocked by Slack"))
    }

    @Test func keychainInsertOnlyWhenMissing() {
        var inserts = 0
        func insert() -> OSStatus { inserts += 1; return errSecSuccess }
        #expect(!KeychainWrite.save(update: { errSecAuthFailed }, insert: insert))
        #expect(KeychainWrite.save(update: { errSecSuccess }, insert: insert))
        #expect(inserts == 0)
        #expect(KeychainWrite.save(update: { errSecItemNotFound }, insert: insert))
        #expect(inserts == 1)
    }

    @MainActor @Test func stopCancelsWaitAndQueue() async throws {
        let s = ClientSession(config: SessionConfig())
        var results = [String]()
        s.events.commandDone = { cmd, _ in results.append(cmd.cmd_id) }
        s.queue = [
            WireCommand(cmdID: "before", line: "wait 10", frameSeq: nil, mode: "dry-run"),
            WireCommand(cmdID: "after", line: "press a", frameSeq: nil, mode: "dry-run")
        ]
        s.pump()
        #expect(s.busy)
        s.userStop()
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(results.isEmpty)
        #expect(!s.busy && s.queue.isEmpty && s.inFlight == nil)
    }

    @Test func dryRunPlansButPostsNothing() {
        let rec = RecordingPoster()
        let ex = Executor(mode: .dryRun, poster: rec)
        let m = Mapping(shotW: 1280, shotH: 831, display: DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 1512, heightPt: 982, scale: 2))
        let out = ex.execute(.click(x: 640, y: 415, button: .left, count: 1), mapping: m)
        #expect(out.ok)
        #expect(out.via == "dry-run")
        #expect(out.planned.map(\.kind) == [.mouseMove, .mouseDown, .mouseUp])
        #expect(ex.postedCount == 0)
        #expect(out.cursor != nil)
        // the recorder saw the plan, nothing went to the OS
        #expect(rec.log.count == 3)
    }

    @Test func dryRunTracksAndReleasesHeldInput() {
        let ex = Executor(mode: .dryRun, poster: RecordingPoster())
        _ = ex.execute(.hold(key: "shift"), mapping: nil)
        _ = ex.execute(.holdMouse(button: .left), mapping: nil)
        #expect(ex.held.names == ["shift", "mouse_left"])
        let released = ex.releaseAll()
        #expect(released == ["shift", "mouse_left"])
        #expect(ex.held.isEmpty)
        #expect(ex.releaseAll().isEmpty)
    }

    @Test func aStopLetsGoWhereTheButtonWentDown() throws {
        let rec = RecordingPoster()
        let ex = Executor(mode: .background, poster: rec)
        ex.preferAX = false
        let m = Mapping(shotW: 100, shotH: 100, display: DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 100, heightPt: 100, scale: 1))
        var held = HeldState()
        let move1 = try EventPlanner.plan(.move(x: 10, y: 72), mapping: m, held: &held)
        let down = move1.last!
        try ex.postAll(move1, to: .process(42))
        try ex.postAll(try EventPlanner.plan(.holdMouse(button: .left), mapping: m, held: &held), to: .process(42))
        try ex.postAll(try EventPlanner.plan(.move(x: 70, y: 74), mapping: m, held: &held), to: .process(42))
        #expect(rec.log.last!.0.x != down.x)
        #expect(ex.pressedAt == CGPoint(x: down.x!, y: down.y!))
        var plannedHeld = ex.held
        let tail = EventPlanner.releaseAll(&plannedHeld, at: (ex.pressedAt!.x, ex.pressedAt!.y))
        #expect(tail.map(\.kind) == [.mouseDrag, .mouseUp])
        #expect(tail.allSatisfy { $0.x == down.x && $0.y == down.y })
        #expect(ex.releaseAll() == ["mouse_left"])
        #expect(ex.held.isEmpty && ex.pressedAt == nil)
    }

    @Test func aReleaseLineStillLetsGoWhereThePointerIs() throws {
        let rec = RecordingPoster()
        let ex = Executor(mode: .background, poster: rec)
        ex.preferAX = false
        let m = Mapping(shotW: 100, shotH: 100, display: DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 100, heightPt: 100, scale: 1))
        var held = HeldState()
        try ex.postAll(try EventPlanner.plan(.move(x: 10, y: 72), mapping: m, held: &held), to: .process(42))
        try ex.postAll(try EventPlanner.plan(.holdMouse(button: .left), mapping: m, held: &held), to: .process(42))
        try ex.postAll(try EventPlanner.plan(.move(x: 70, y: 74), mapping: m, held: &held), to: .process(42))
        try ex.postAll(try EventPlanner.plan(.release(key: "all"), mapping: m, held: &held), to: .process(42))
        let last = rec.log.last?.0
        #expect(last?.kind == .mouseUp && last?.x == nil)
        #expect(ex.held.isEmpty && ex.pressedAt == nil)
        #expect(ex.releaseAll().isEmpty)
    }

    @Test func pointerCommandWithoutFrameFails() {
        let ex = Executor(mode: .dryRun, poster: RecordingPoster())
        let out = ex.execute(.click(x: 1, y: 1, button: .left, count: 1), mapping: nil)
        #expect(!out.ok)
        #expect(out.error == "no_frame_mapping")
    }

    @Test func nonInputCommandsAreAcknowledgedAsNoop() {
        let ex = Executor(mode: .dryRun, poster: RecordingPoster())
        #expect(ex.execute(.say(text: "hi"), mapping: nil).via == "noop")
        #expect(ex.execute(.note(text: "x"), mapping: nil).ok)
    }

    // MARK: Input tap with synthetic events

    func event(_ type: CGEventType, key: UInt16? = nil, tag: Int64 = 0) -> CGEvent {
        let ev: CGEvent
        if let key {
            ev = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: type == .keyDown)!
        } else {
            ev = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: 10, y: 10), mouseButton: .left)!
        }
        ev.setIntegerValueField(.eventSourceUserData, value: tag)
        return ev
    }

    @Test func tapReducesSyntheticEvents() {
        let k = UserInputTap.observe(.keyDown, event(.keyDown, key: 53), time: 1)
        #expect(k?.kind == .keyDown)
        #expect(k?.keyCode == 53)
        let m = UserInputTap.observe(.leftMouseDown, event(.leftMouseDown), time: 2)
        #expect(m?.kind == .mouseDown)
        #expect(m?.isOurs == false)
        let ours = UserInputTap.observe(.leftMouseDown, event(.leftMouseDown, tag: Freefall.eventTag), time: 3)
        #expect(ours?.isOurs == true)
        #expect(UserInputTap.observe(.tapDisabledByTimeout, event(.leftMouseDown), time: 4) == nil)
    }

    @Test func tapInterruptsWhileBusyAndEscTwiceKills() {
        let tap = UserInputTap(clock: SessionClock())
        var busy = true
        tap.agentBusy = { busy }
        var seen: [InputArbiter.Decision] = []
        tap.onDecision = { d, _ in seen.append(d) }
        // our own click: ignored
        tap.handle(UserInputTap.observe(.leftMouseDown, event(.leftMouseDown, tag: Freefall.eventTag), time: 1)!)
        // user's click while busy: interrupt
        tap.handle(UserInputTap.observe(.leftMouseDown, event(.leftMouseDown), time: 1.1)!)
        busy = false
        // Esc twice within 1 s while idle: kill
        tap.handle(UserInputTap.observe(.keyDown, event(.keyDown, key: 53), time: 2.0)!)
        tap.handle(UserInputTap.observe(.keyDown, event(.keyDown, key: 53), time: 2.5)!)
        #expect(seen == [.interrupt, .killAll])
    }

    func flagsEvent(_ flags: CGEventFlags) -> CGEvent {
        let ev = CGEvent(keyboardEventSource: nil, virtualKey: 56, keyDown: true)!
        ev.type = .flagsChanged
        ev.flags = flags
        return ev
    }

    @Test func tapIgnoresRepeatedModifierStateButNotARealPress() {
        let tap = UserInputTap(clock: SessionClock())
        tap.agentBusy = { true }
        var seen: [InputArbiter.Decision] = []
        tap.onDecision = { d, _ in seen.append(d) }
        // Karabiner-style sync with nothing held (#371), side and
        // non-coalesced bits set: not a change.
        let noise = flagsEvent(CGEventFlags(rawValue: CGEventFlags.maskNonCoalesced.rawValue | 0x2))
        #expect(UserInputTap.observe(.flagsChanged, noise, time: 1)?.flags == 0)
        tap.handle(UserInputTap.observe(.flagsChanged, noise, time: 1)!)
        #expect(seen.isEmpty)
        // The user presses shift during the run: takes over.
        tap.handle(UserInputTap.observe(.flagsChanged, flagsEvent(.maskShift), time: 2)!)
        #expect(seen == [.interrupt])
    }

    @Test @MainActor func firstMicrophoneClickRequestsAccessAndUpdatesStatus() async {
        for answer in [AVAuthorizationStatus.authorized, .denied] {
            var current = AVAuthorizationStatus.notDetermined
            var prompts = 0
            let mic = MicrophonePermission(readStatus: { current }, request: {
                prompts += 1
                current = answer
                return answer == .authorized
            })
            #expect(prompts == 0)
            await mic.resolve { Issue.record("Settings opened before the first request") }
            #expect(prompts == 1)
            #expect(mic.status == answer)
            #expect(!mic.requesting)
        }
    }

    @Test @MainActor func existingMicrophoneDecisionOpensSettingsAndRefreshes() async {
        for initial in [AVAuthorizationStatus.denied, .restricted, .authorized] {
            var current = initial
            var opened = false
            let mic = MicrophonePermission(readStatus: { current }, request: {
                Issue.record("macOS already has a microphone decision")
                return false
            })
            await mic.resolve { opened = true }
            #expect(opened)
            current = .authorized
            mic.refresh()
            #expect(mic.status == .authorized)
        }
    }

    // MARK: Audio with generated buffers

    func sine(_ freq: Double, rate: Double, seconds: Double, amp: Float) -> AVAudioPCMBuffer {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        let n = AVAudioFrameCount(rate * seconds)
        let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n)!
        b.frameLength = n
        for ch in 0..<2 {
            let p = b.floatChannelData![ch]
            for i in 0..<Int(n) { p[i] = amp * Float(sin(2 * .pi * freq * Double(i) / rate)) }
        }
        return b
    }

    @Test func convertsTo24kMonoPCM16() {
        let buf = sine(440, rate: 48_000, seconds: 0.5, amp: 0.5)
        let conv = PCMConverter(from: buf.format)!
        let out = conv.convert(buf)
        // 0.5 s at 24 kHz; the resampler keeps a short tail (< 80 ms) for the next buffer
        #expect(out.count > 12_000 - 1_920 && out.count <= 12_000)
        let next = conv.convert(buf)
        #expect(abs(out.count + next.count - 24_000) < 1_920)
        let peak = out.map { abs(Int($0)) }.max() ?? 0
        #expect(peak > 14_000 && peak < 18_000)  // 0.5 full scale ~ 16384
    }

    @Test func chunksAre40msLittleEndian() {
        var c = PCMChunker(chunkMs: 40)
        #expect(c.samplesPerChunk == 960)
        let chunks = c.push([Int16](repeating: 0x0102, count: 2000))
        #expect(chunks.count == 2)
        #expect(chunks[0].count == 1920)
        #expect(chunks[0][0] == 0x02 && chunks[0][1] == 0x01)
        #expect(c.flush()?.count == 160)
        #expect(c.flush() == nil)
    }

    @Test func levelFollowsLoudness() {
        #expect(AudioLevel.level([Int16](repeating: 0, count: 100)) == 0)
        let loud = (0..<480).map { Int16(16000 * sin(Double($0) / 3)) }
        let quiet = loud.map { $0 / 100 }
        #expect(AudioLevel.level(loud) > 0.8)
        #expect(AudioLevel.level(quiet) < AudioLevel.level(loud))
    }

    @Test func micStreamerHandlesGeneratedBuffersWithoutTheMic() {
        let mic = MicStreamer()
        var chunks = 0
        var level = 0.0
        mic.onChunk = { _ in chunks += 1 }
        mic.onLevel = { level = $0 }
        mic.handle(sine(220, rate: 44_100, seconds: 0.2, amp: 0.3))
        #expect(chunks == 4 || chunks == 5)  // 200 ms / 40 ms
        #expect(level > 0.5)
        #expect(!mic.running)
    }

    @Test func micStreamerEmitsSilentBuffersAsAudio() {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let n = AVAudioFrameCount(48_000 * 0.2)
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n)!
        buf.frameLength = n
        for ch in 0..<2 { for i in 0..<Int(n) { buf.floatChannelData![ch][i] = 0 } }
        let mic = MicStreamer()
        var chunks = 0
        var level = -1.0
        mic.onChunk = { _ in chunks += 1 }
        mic.onLevel = { level = $0 }
        mic.handle(buf)
        // Silence still arrives as PCM: only missing callbacks mean a dead mic.
        #expect(chunks == 4 || chunks == 5)
        #expect(level == 0)
    }

    // MARK: Frame gate

    @Test func frameGateFindsChangedRegion() {
        var gate = FrameGate()
        let w = 64, h = 40
        var pixels = [UInt8](repeating: 128, count: w * h * 4)
        func grid() -> [UInt8] { pixels.withUnsafeBytes { FrameGate.grid(bytes: $0.baseAddress!, width: w, height: h, bytesPerRow: w * 4) } }
        #expect(gate.feed(grid(), width: 1280, height: 800) == [0, 0, 1280, 800])  // first frame: all
        #expect(gate.feed(grid(), width: 1280, height: 800) == nil)  // unchanged
        // paint the bottom-right quarter white
        for y in 20..<40 { for x in 32..<64 { let o = (y * w + x) * 4; pixels[o] = 255; pixels[o + 1] = 255; pixels[o + 2] = 255 } }
        let r = gate.feed(grid(), width: 1280, height: 800)
        #expect(r != nil)
        #expect(r![0] >= 600 && r![1] >= 380)
    }

    @Test func frameGateSeesAFewTypedCharacters() {
        // An 872 x 576 crop; three dark 2 px strokes (about one typed word in
        // a field) must register, and only near where they were drawn.
        let w = 872, h = 576
        var gate = FrameGate()
        var pixels = [UInt8](repeating: 240, count: w * h * 4)
        func grid() -> [UInt8] { pixels.withUnsafeBytes { FrameGate.grid(bytes: $0.baseAddress!, width: w, height: h, bytesPerRow: w * 4) } }
        _ = gate.feed(grid(), width: w, height: h)
        #expect(gate.feed(grid(), width: w, height: h) == nil)
        for stroke in 0..<3 {
            for y in 130..<150 { for x in (60 + stroke * 8)..<(62 + stroke * 8) { let o = (y * w + x) * 4; pixels[o] = 20; pixels[o + 1] = 20; pixels[o + 2] = 20 } }
        }
        let r = gate.feed(grid(), width: w, height: h)
        #expect(r != nil)
        // Overlaps the strokes (some 2 px strokes fall between sample points) and stays small.
        if let r { #expect(r[0] <= 78 && r[0] + r[2] >= 60 && r[1] <= 150 && r[1] + r[3] >= 130 && r[2] < 60 && r[3] < 40) }
    }

    @Test func cropRegionMapsCommandsBackToTheScreen() {
        // A frame cropped to an app window at (1044, 662) pt, 436 x 288 pt, 2x.
        let region = DisplayGeometry(id: 1, x: 1044, y: 662, widthPt: 436, heightPt: 288, scale: 2)
        let m = Mapping(shotW: 872, shotH: 576, display: region)
        let g = m.toGlobal(361, 220)
        #expect(abs(g.x - 1224.75) < 0.2 && abs(g.y - 772.25) < 0.2)
        let s = m.toShot(1224.75, 772.25)
        #expect(s?.x == 361 && s?.y == 220)
        #expect(m.toShot(10, 10) == nil)  // outside the crop
    }

    // MARK: Overlay math

    @Test func flightArcsUpAndLandsOnTarget() {
        let s = CGPoint(x: 100, y: 500), t = CGPoint(x: 700, y: 500)
        let f = Flight.plan(from: s, to: t, at: 0)
        #expect(f.control.y < 500)  // over, never under
        #expect(f.duration >= 0.55 && f.duration <= 1.2)
        let end = f.pose(at: f.duration)
        #expect(abs(end.point.x - 700) < 0.01 && abs(end.point.y - 500) < 0.01)
        let mid = f.pose(at: f.duration / 2)
        #expect(mid.point.y < 500)
        let launch = f.pose(at: 0.08 * f.duration)
        #expect(abs(launch.scale - 1.12) < 0.01)
        #expect(mid.scale > 1 && mid.scale < launch.scale)
        #expect(launch.tilt < 0 && mid.tilt > 0)  // already descending by half time
        #expect(!f.trail(at: f.duration / 2).isEmpty)
        #expect(f.trail(at: f.duration + 0.1).isEmpty)
        // also arcs up when flying right-to-left
        #expect(Flight.plan(from: t, to: s, at: 0).control.y < 500)
    }

    @Test func flightAcceleratesBrieflyThenSlowsAllTheWayToTheTarget() {
        let f = Flight.plan(from: .zero, to: CGPoint(x: 220, y: 0), at: 3)
        let frames = (0...100).map { f.pose(at: f.startTime + f.duration * Double($0) / 100).point }
        let steps = zip(frames, frames.dropFirst()).map { a, b in hypot(b.x - a.x, b.y - a.y) }
        // Measure screen-space movement, including the curvature of the flight.
        #expect(steps[0] < steps[3] && steps[3] < steps[7])
        #expect(steps[7] > steps[10])
        for i in 10..<steps.count {
            #expect(steps[i] > 0 && steps[i] < steps[i - 1])
        }
        #expect((0.78...0.85).contains(frames[50].x / f.end.x))
        #expect(frames.last == f.end)
    }

    @Test func cursorMotionFollowsTravelAndSettlesAtTheHotspot() throws {
        let start = CGPoint(x: 20, y: 50)
        let end = CGPoint(x: 20, y: 4050)
        let flight = Flight.plan(from: start, to: end, at: 0)
        let mid = flight.pose(at: flight.duration / 2)
        #expect(mid.tilt < 90 && mid.tilt > 85)  // returning rightward from the leftward arc
        let trail = flight.trail(at: flight.duration / 2)
        let head = try #require(trail.first)
        let tail = try #require(trail.last)
        #expect(head.0 == mid.point)
        #expect(tail.0.y < head.0.y && head.0.y - tail.0.y <= Theme.Buddy.trailLength + 0.01)
        #expect(tail.1 == 0 && tail.2 == 0)
        let landed = flight.pose(at: flight.duration)
        #expect(landed.point == end && landed.scale == 1 && landed.tilt == 0)
        let stationary = Flight.plan(from: end, to: end, at: 0)
        #expect(stationary.pose(at: stationary.duration / 2).scale == 1)
        #expect(stationary.trail(at: stationary.duration / 2).isEmpty)
    }

    @Test func cursorFollowSettlesWithoutOvershoot() {
        let m = BuddyModel()
        let start = m.pose.tip
        let pointer = CGPoint(x: start.x + 300 - Theme.Buddy.restOffset.width, y: start.y - Theme.Buddy.restOffset.height)
        for i in 0..<60 {
            let previous = m.pose.tip
            m.advance(pointer: pointer, now: 1 + Double(i) / 60)
            #expect(m.pose.tip.x >= previous.x && m.pose.tip.x <= start.x + 300)
            #expect(m.pose.tip.y == start.y)
        }
        #expect(abs(m.pose.tip.x - start.x - 300) < 0.01)
        #expect(abs(m.pose.scale - 1) < 0.001)
    }

    @Test func labelsMapToBuddyStates() {
        #expect(BuddyState(label: "Listening") == .listening)
        #expect(BuddyState(label: "Waiting for you") == .waiting)
        #expect(BuddyState(label: "Paused") == .paused)
        #expect(BuddyState(label: "whatever") == .idle)
    }

    @Test func confirmationCountsDownPausesOnHoverAndTimesOutToNo() {
        let m = BuddyModel()
        var answer: Bool?
        m.onConfirm = { _, ok in answer = ok }
        m.requestConfirm(id: "c1", summary: "Press Search", countdown: 3)
        let start = m.confirm!.start
        #expect(abs(m.confirm!.remaining(at: start + 1) - 2) < 0.01)
        var c = m.confirm!
        c.hoverStart = start + 1
        #expect(abs(c.remaining(at: start + 2.5) - 2) < 0.01)  // paused while hovered
        m.advance(pointer: .zero, now: start + 3.5)
        #expect(answer == false)  // time-out means no
        #expect(m.confirm == nil)
    }

    @Test func confirmWaitUsesTheShorterOfBrainAndSettings() {
        #expect(ClientSession.confirmWait(requested: 60, limit: 3) == 3)
        #expect(ClientSession.confirmWait(requested: 60, limit: 10) == 10)
        #expect(ClientSession.confirmWait(requested: 5, limit: 10) == 5)
        #expect(ClientSession.confirmWait(requested: .nan, limit: 3) == 3)
        #expect(ClientSession.confirmWait(requested: 60, limit: 0) == 10)
        var cfg = SessionConfig()
        cfg.confirmCountdown = 3
        #expect(ClientSession(config: cfg).confirmCountdown == 3)
    }

    @Test func leavingTheWaitingStateAnswersNoOnce() {
        let m = BuddyModel()
        var t = 100.0
        m.clock = { t }
        m.injectedReason = { nil }  // no input from Freefall in this test
        var answers: [(String, Bool)] = []
        m.onConfirm = { id, ok in answers.append((id, ok)) }
        m.requestConfirm(id: "c1", summary: "Press Send", countdown: 10)
        m.showError("Brain disconnected")
        #expect(m.confirm == nil)
        #expect(answers.count == 1 && answers[0].0 == "c1" && answers[0].1 == false)
        // A user answer is sent once, not followed by a second "no".
        m.requestConfirm(id: "c2", summary: "Press Send", countdown: 10)
        t += 1  // past the first half second
        m.answerConfirm(true, source: .click)
        #expect(answers.count == 2 && answers[1].0 == "c2" && answers[1].1 == true)
    }

    @Test func bubbleTypesOnThenFades() {
        let b = BuddyModel.Bubble(text: "Found Jev. One result.", style: .say, start: 10)
        #expect(b.visible(at: 0) == 0)
        #expect(b.visible(at: 9.98) == 0)
        #expect(b.visible(at: 10.1) < b.text.count)
        #expect(b.visible(at: 11.0) == b.text.count)
        #expect(b.opacity(at: 11.0) == 1)
        #expect(b.expired(at: 20))
    }

    @Test func keyboardLayoutResolvesNamedKeysToFixedCodes() {
        #expect(KeyboardLayout.shared.resolve("return") == 36)
        #expect(KeyboardLayout.shared.resolve("escape") == 53)
        // character keys resolve through the live layout to some code that types them
        if let a = KeyboardLayout.shared.resolve("a") { #expect(a < 128) }
    }

    @Test func keyboardLayoutResolvesShiftedAndOptionPunctuationOverKeypad() async {
        let shiftMod = UInt32((0x0200 >> 8) & 0xff)
        let optionMod = UInt32((0x0800 >> 8) & 0xff)
        let shiftFlag = Keys.modifierFlags["shift"]!
        let optionFlag = Keys.modifierFlags["option"]!
        let table = KeyboardLayout.buildTable { code, ucMod in
            switch (code, ucMod) {
            case (0, 0): return "a"
            case (10, 0): return "\\"
            case (29, 0): return "0"
            case (30, 0): return "+"
            case (26, shiftMod): return "/"
            case (29, shiftMod): return "="
            case (43, shiftMod): return ";"
            case (10, optionMod): return "`"
            case (30, optionMod): return "]"
            case (33, optionMod): return "["
            case (75, 0): return "/"
            case (81, 0): return "="
            default: return nil
            }
        }
        #expect(table["\\"] == KeyStroke(code: 10, flags: 0))
        #expect(table["+"] == KeyStroke(code: 30, flags: 0))
        #expect(table["="] == KeyStroke(code: 29, flags: shiftFlag))
        #expect(table["/"] == KeyStroke(code: 26, flags: shiftFlag))
        #expect(table[";"] == KeyStroke(code: 43, flags: shiftFlag))
        #expect(table["["] == KeyStroke(code: 33, flags: optionFlag))
        #expect(table["]"] == KeyStroke(code: 30, flags: optionFlag))
        #expect(table["`"] == KeyStroke(code: 10, flags: optionFlag))

        // The live table is built on the main thread (TIS asserts that).
        await MainActor.run { KeyboardLayout.shared.warmUp() }
        for ch in ["=", "+", "-", "[", "]", ";", "\\", "/", "`", "'", ",", "."] {
            let stroke = KeyboardLayout.shared.resolveStroke(ch)
            #expect(stroke != nil)
            if let stroke { #expect(stroke.code <= 50) }
        }
    }

    @Test func keyboardLayoutResolvesFromBackgroundQueueWithoutCrash() async {
        await MainActor.run { KeyboardLayout.shared.warmUp() }
        let code: UInt16? = await withCheckedContinuation { c in
            DispatchQueue(label: "test.freefall.exec").async {
                c.resume(returning: KeyboardLayout.shared.resolve("a"))
            }
        }
        #expect(code != nil && code! < 128)
    }

    // MARK: Regression tests for axType duplicate insertion

    @Test func axTypeWaitsForAsyncChromiumSelectedTextInsteadOfDuplicating() {
        // Electron/Chromium `contenteditable` starts with `"\n"` and applies
        // `kAXSelectedTextAttribute` asynchronously across renderer IPC.
        // Without settling, `axType` saw stale `"\n"`, called `kAXValueAttribute`,
        // returned nil, and fell back to `pid-events`, inserting the text twice.
        let ex = Executor(mode: .background, poster: RecordingPoster())
        ex.axTypeSettleTimeout = 0.05
        var sleeps = 0
        ex.axTypeSleep = { _ in sleeps += 1 }

        var readsAfterSet = 0
        var setCalls: [(String, String)] = []
        let phrase = "Push-to-talk is working now."
        let field = Executor.AXTextField(
            readValue: {
                if setCalls.isEmpty { return "\n" }
                readsAfterSet += 1
                // Stale for the first 2 reads, then updated by renderer IPC.
                return readsAfterSet >= 3 ? "\(phrase)\n" : "\n"
            },
            isSettable: { $0 == kAXSelectedTextAttribute || $0 == kAXValueAttribute },
            set: { attr, value in
                setCalls.append((attr, value))
                return true
            }
        )

        let out = ex.axType(phrase, field: field, planned: [])
        #expect(out?.ok == true)
        #expect(out?.via == "ax-insert")
        #expect(setCalls.count == 1 && setCalls[0].0 == kAXSelectedTextAttribute)
        #expect(sleeps == 2)
    }

    @Test func axTypeAcceptsNormalizedContentEditableAXValue() {
        // When `AXSelectedText` is unsupported and `before` is the empty-block
        // sentinel `"\n"`, drop the sentinel instead of writing `"\n" + text`,
        // and accept normalized `text + "\n"` after settling instead of falling
        // through to `pid-events` and duplicating the text.
        let ex = Executor(mode: .background, poster: RecordingPoster())
        ex.axTypeSettleTimeout = 0.05
        ex.axTypeSleep = { _ in }

        var readsAfterSet = 0
        var setCalls: [(String, String)] = []
        let phrase = "Hello from dictation."
        let field = Executor.AXTextField(
            readValue: {
                if setCalls.isEmpty { return "\n" }
                readsAfterSet += 1
                return readsAfterSet >= 2 ? "\(phrase)\n" : "\n"
            },
            isSettable: { $0 == kAXValueAttribute },
            set: { attr, value in
                setCalls.append((attr, value))
                return true
            }
        )

        let out = ex.axType(phrase, field: field, planned: [])
        #expect(out?.ok == true)
        #expect(out?.via == "ax-value")
        #expect(setCalls.count == 1 && setCalls[0].0 == kAXValueAttribute)
        #expect(setCalls[0].1 == phrase)

        // Preserve real multi-line prefixes (non-empty draft ending in newline).
        var multiWritten: String?
        let multiField = Executor.AXTextField(
            readValue: { multiWritten ?? "line 1\n" },
            isSettable: { $0 == kAXValueAttribute },
            set: { _, value in multiWritten = value; return true }
        )
        let multiOut = ex.axType("line 2", field: multiField, planned: [])
        #expect(multiOut?.ok == true && multiOut?.via == "ax-value")
        #expect(multiWritten == "line 1\nline 2")
    }

    @Test func axTypeAcceptsNBSPNormalizationAndSecureFieldsWithoutFallback() {
        let ex = Executor(mode: .background, poster: RecordingPoster())
        ex.axTypeSettleTimeout = 0.03
        ex.axTypeSleep = { _ in }

        // Contenteditable normalizing spaces to NBSP (U+00A0).
        var wrote = false
        let nbspField = Executor.AXTextField(
            readValue: { wrote ? "hello\u{00A0}world\n" : "\n" },
            isSettable: { $0 == kAXSelectedTextAttribute || $0 == kAXSelectedTextRangeAttribute },
            set: { _, _ in wrote = true; return true }
        )
        let nbspOut = ex.axType("hello world", field: nbspField, planned: [])
        #expect(nbspOut?.ok == true && nbspOut?.via == "ax-insert")

        // Secure field never returns plaintext in AXValue; must not fall back and double-type.
        var secureSets = 0
        let secureField = Executor.AXTextField(
            isSecure: true,
            readValue: { "" },
            isSettable: { $0 == kAXSelectedTextAttribute || $0 == kAXValueAttribute },
            set: { _, _ in secureSets += 1; return true }
        )
        let secureOut = ex.axType("secret", field: secureField, planned: [])
        #expect(secureOut?.ok == true && secureOut?.via == "ax-insert")
        #expect(secureOut?.observed["value"] == nil)
        #expect(secureSets == 1)

        // Genuine AX no-op still returns nil so pid-events fallback remains available.
        var noopSets = 0
        let noopField = Executor.AXTextField(
            readValue: { "" },
            isSettable: { $0 == kAXSelectedTextAttribute || $0 == kAXValueAttribute },
            set: { _, _ in noopSets += 1; return true }
        )
        #expect(ex.axType("hello", field: noopField, planned: []) == nil)
        #expect(noopSets == 2)
    }

    @Test func axTypeRequiresCountIncreaseWhenAppendingDuplicateTextViaAXValue() {
        let ex = Executor(mode: .background, poster: RecordingPoster())
        ex.axTypeSettleTimeout = 0.02
        ex.axTypeSleep = { _ in }

        // Field already contains "hello"; if AXValue stays "hello!" without adding a second "hello", do not falsely accept.
        var changed = false
        let field = Executor.AXTextField(
            readValue: { changed ? "hello!" : "hello" },
            isSettable: { $0 == kAXValueAttribute },
            set: { _, _ in changed = true; return true }
        )
        #expect(ex.axType("hello", field: field, planned: []) == nil)

        // When it truly appends a second "hello", accept it.
        var appended = false
        let okField = Executor.AXTextField(
            readValue: { appended ? "hellohello" : "hello" },
            isSettable: { $0 == kAXValueAttribute },
            set: { _, _ in appended = true; return true }
        )
        let out = ex.axType("hello", field: okField, planned: [])
        #expect(out?.ok == true && out?.via == "ax-value")
    }

    @Test func currentTargetPIDNeverBlocksOnLaunchingPath() {
        let e = Executor(mode: .background, poster: RecordingPoster())
        e.resolveOpen = { _ in .app(path: "/System/Applications/Calculator.app") }
        e.performOpen = { _, _ in nil }
        e.runningPID = { _ in nil }
        e.launchWait = 2.0
        #expect(e.execute(.open(target: "Calculator"), mapping: nil).ok)
        let t0 = Date()
        #expect(e.currentTargetPID == nil)
        #expect(Date().timeIntervalSince(t0) < 0.1)
    }

    @Test func replaceSelectionAcceptsChromiumTrailingNewline() {
        let ex = Executor(mode: .background, poster: RecordingPoster())
        ex.axTypeSettleTimeout = 0
        var value = "old\n"
        var range = NSRange(location: 0, length: value.utf16.count)
        var field = Executor.AXTextField(
            readValue: { value },
            isSettable: { $0 == kAXSelectedTextAttribute || $0 == kAXSelectedTextRangeAttribute },
            set: { _, text in
                value = text + "\n"
                range = NSRange(location: value.utf16.count, length: 0)
                return true
            }
        )
        field.readRange = { range }
        field.setRange = { range = $0; return true }
        let out = ex.selectAll(field: field, pid: 42, planned: []) { _ in true }
        #expect(out.ok && ex.selectedAll != nil)
        let replaced = ex.replaceSelection(ex.selectedAll!, text: "hello", pid: 42, requested: nil, planned: [])
        #expect(replaced.ok && replaced.via == "ax-insert")
    }

    @MainActor @Test func escapeCancelsOpenConfirmationAndFinishOnDeviceHonorsStopAndTurn() {
        let overlay = OverlayController()
        let session = ClientSession(config: SessionConfig(), overlay: overlay)
        var answered: (String, Bool)?
        overlay.model.onConfirm = { id, ok in answered = (id, ok) }
        overlay.model.requestConfirm(id: "c1", summary: "Press Send", countdown: 10)
        session.escapePressed()
        #expect(overlay.model.confirm == nil)
        #expect(answered?.0 == "c1" && answered?.1 == false)

        // finishOnDevice must not clear `stopped` after userStop().
        session.userStop()
        #expect(session.stopped)
        session.finishOnDevice("hello", after: ErrorEvent(code: "audio", message: "fallback"))
        #expect(session.stopped)

        // Stale turnID must be ignored after a newer beginTalk().
        session.resumeInput()
        session.beginTalk()
        session.talk.keep(Data([1, 2, 3, 4]))
        let (_, oldTurn) = session.talk.takeWithTurn()
        session.beginTalk()
        var logged: [String] = []
        session.events.log = { logged.append($0) }
        session.finishOnDevice("stale", after: ErrorEvent(code: "audio", message: "fallback"), turnID: oldTurn)
        #expect(logged.isEmpty)
    }

    @Test func voicePlayerHandlesConfigChangeSafely() {
        let player = VoicePlayer()
        player.handleConfigurationChange()
        player.flush()
        player.stop()
        #expect(!player.hasPendingAudio)
    }

    @Test func canonicalBundleURLAndSameBundleMatchSymlinks() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("freefall-bundle-\(UUID().uuidString)")
        let realApp = tmp.appendingPathComponent("Real.app")
        let linkApp = tmp.appendingPathComponent("Link.app")
        try FileManager.default.createDirectory(at: realApp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try FileManager.default.createSymbolicLink(at: linkApp, withDestinationURL: realApp)
        #expect(Executor.sameBundle(realApp, linkApp))
    }

    @Test(arguments: [3, 9])
    func discreteMicKeepsTheFirstInputChannel(_ channels: Int) throws {
        let tag = kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels)
        let layout = try #require(AVAudioChannelLayout(layoutTag: tag))
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channelLayout: layout)
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_800))
        input.frameLength = input.frameCapacity
        let data = try #require(input.floatChannelData)
        for ch in 0..<channels {
            for i in 0..<Int(input.frameLength) {
                data[ch][i] = ch == 0 ? 0.25 * sin(2 * .pi * 440 * Float(i) / 48_000) : 0
            }
        }
        let converter = try #require(PCMConverter(from: format))
        let samples = converter.convert(input)
        #expect(samples.count >= 960)
        #expect(AudioLevel.rms(samples) > 0.1)

        for ch in 0..<channels {
            for i in 0..<Int(input.frameLength) { data[ch][i] = ch == 0 ? 0 : 0.25 }
        }
        let silent = try #require(PCMConverter(from: format)).convert(input)
        #expect(!silent.isEmpty && AudioLevel.rms(silent) < 0.001)
    }

    @Test func theTapUsesTheInputHardwareFormat() throws {
        let hardware = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let node = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let tap = MicStreamer.tapFormat(hardware: hardware, node: node)
        #expect(tap.sampleRate == 48_000)
        #expect(tap == hardware)
    }

    @Test func theNodeFormatIsTheFallbackWhenTheHardwareReportsNone() throws {
        let node = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        #expect(MicStreamer.tapFormat(hardware: AVAudioFormat(), node: node) == node)
    }

    @Test(arguments: [44_100.0, 48_000.0, 96_000.0])
    func theConverterTakesTheHardwareRate(_ rate: Double) throws {
        let hardware = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let tap = MicStreamer.tapFormat(hardware: hardware, node: try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)))
        let input = try #require(AVAudioPCMBuffer(pcmFormat: tap, frameCapacity: AVAudioFrameCount(rate / 10)))
        input.frameLength = input.frameCapacity
        let data = try #require(input.floatChannelData)
        for i in 0..<Int(input.frameLength) { data[0][i] = 0.25 * sin(2 * .pi * 440 * Float(i) / Float(rate)) }
        let samples = try #require(PCMConverter(from: tap)).convert(input)
        #expect(samples.count >= 960)
        #expect(AudioLevel.rms(samples) > 0.1)
    }

    @Test func pcmChunkerCursorCompactionPreservesExactOutput() {
        var chunker = PCMChunker(chunkMs: 20, sampleRate: 24_000) // 480 samples/chunk
        let step = chunker.samplesPerChunk
        let total = step * 7 + 123
        let input = (0..<total).map { Int16($0 % 30_000) }
        var emitted = Data()
        // Push uneven slices so readIndex passes 4 * samplesPerChunk before compaction.
        var offset = 0
        let sliceSizes = [step + 50, step + 50, step + 50, step + 50, step + 50, step + 50, total]
        for size in sliceSizes where offset < total {
            let end = min(total, offset + size)
            for chunk in chunker.push(Array(input[offset..<end])) {
                emitted.append(chunk)
            }
            offset = end
        }
        if let tail = chunker.flush() {
            emitted.append(tail)
        }
        #expect(chunker.flush() == nil)
        let expected = input.withUnsafeBufferPointer { Data(buffer: $0) }
        #expect(emitted == expected)
    }

    @Test func frameGateSampleGridAndReusedMaskHandleUnchangedChangedUnchanged() {
        let w = 64, h = 48, bpr = w * 4
        var pixels = [UInt8](repeating: 40, count: h * bpr)
        var gate = FrameGate(threshold: 6)
        var grid: [UInt8] = []

        pixels.withUnsafeBytes { raw in
            gate.sampleGrid(bytes: raw.baseAddress!, width: w, height: h, bytesPerRow: bpr, into: &grid)
        }
        let first = gate.feed(grid, width: w, height: h)
        #expect(first == [0, 0, w, h])
        #expect(gate.lastMask == nil)

        // Identical frame: unchanged, no mask.
        pixels.withUnsafeBytes { raw in
            gate.sampleGrid(bytes: raw.baseAddress!, width: w, height: h, bytesPerRow: bpr, into: &grid)
        }
        #expect(gate.feed(grid, width: w, height: h) == nil)
        #expect(gate.lastMask == nil)

        // Change a single block in the top-left corner.
        for y in 0..<6 {
            for x in 0..<6 {
                let o = y * bpr + x * 4
                pixels[o] = 200; pixels[o + 1] = 200; pixels[o + 2] = 200
            }
        }
        pixels.withUnsafeBytes { raw in
            gate.sampleGrid(bytes: raw.baseAddress!, width: w, height: h, bytesPerRow: bpr, into: &grid)
        }
        let changed = gate.feed(grid, width: w, height: h)
        #expect(changed != nil)
        let mask1 = gate.lastMask
        #expect(mask1 != nil && mask1!.contains(true))
        #expect(mask1!.first == true)

        // Identical to new baseline: unchanged again.
        pixels.withUnsafeBytes { raw in
            gate.sampleGrid(bytes: raw.baseAddress!, width: w, height: h, bytesPerRow: bpr, into: &grid)
        }
        #expect(gate.feed(grid, width: w, height: h) == nil)
        #expect(gate.lastMask == nil)

        // Change bottom-right cell only: old top-left cell must be cleared in reused maskBuf.
        for y in (h - 6)..<h {
            for x in (w - 6)..<w {
                let o = y * bpr + x * 4
                pixels[o] = 20; pixels[o + 1] = 20; pixels[o + 2] = 20
            }
        }
        pixels.withUnsafeBytes { raw in
            gate.sampleGrid(bytes: raw.baseAddress!, width: w, height: h, bytesPerRow: bpr, into: &grid)
        }
        #expect(gate.feed(grid, width: w, height: h) != nil)
        let mask2 = gate.lastMask
        #expect(mask2 != nil && mask2!.first == false && mask2!.last == true)
    }
}
