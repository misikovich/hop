import AppKit
import Foundation
import FreefallClient
import FreefallCore
import Testing
@testable import FreefallApp

private func makeIsolatedState(_ suiteName: String) throws -> (AppState, UserDefaults, URL) {
    let suite = "ai.freefall.craft-tests.\(suiteName)"
    let store = try #require(UserDefaults(suiteName: suite))
    store.removePersistentDomain(forName: suite)
    let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("freefall-craft-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    let state = AppState(store: store, memory: MemoryStore(directory: tempDir))
    state.keyIsSaved = { _ in true }
    state.chatgptSignIn = .missing
    state.saveHistory = { _, _ in }
    state.recordReadiness = { _ in }
    return (state, store, tempDir)
}

private func renderStatusIcon(_ img: NSImage, appearanceName: NSAppearance.Name) -> NSBitmapImageRep? {
    let appearance = NSAppearance(named: appearanceName)
    let w = 36, h = 36
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: w,
        pixelsHigh: h,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    appearance?.performAsCurrentDrawingAppearance {
        img.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
    }
    return rep
}

private func meanOpaqueLuminance(_ rep: NSBitmapImageRep) -> Double {
    var sum = 0.0
    var count = 0
    for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.5 else { continue }
            sum += 0.2126 * Double(c.redComponent) + 0.7152 * Double(c.greenComponent) + 0.0722 * Double(c.blueComponent)
            count += 1
        }
    }
    return count > 0 ? sum / Double(count) : 0
}

private func hasPixel(in rep: NSBitmapImageRep, region: ClosedRange<Int>, yRange: ClosedRange<Int>, matching: (NSColor) -> Bool) -> Bool {
    for y in yRange {
        for x in region {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.5 else { continue }
            if matching(c) { return true }
        }
    }
    return false
}

// MARK: - StatusIcon

@Test func statusIconAdaptsOutlineToLightAndDarkAndKeepsDropMarkForWakeArmed() throws {
    let idle = StatusIcon.image(running: false, wakeArmed: false)
    #expect(idle.isTemplate)

    let running = StatusIcon.image(running: true, wakeArmed: false)
    #expect(!running.isTemplate)
    let runningLight = try #require(renderStatusIcon(running, appearanceName: .aqua))
    let runningDark = try #require(renderStatusIcon(running, appearanceName: .darkAqua))
    #expect(meanOpaqueLuminance(runningDark) > meanOpaqueLuminance(runningLight) + 0.2,
            "dark appearance must render a visibly lighter Drop outline")
    #expect(hasPixel(in: runningLight, region: 22...35, yRange: 22...35) { $0.redComponent > 0.85 && $0.blueComponent < 0.35 },
            "running icon must render the Canopy orange dot")

    let armed = StatusIcon.image(running: false, wakeArmed: true)
    #expect(!armed.isTemplate)
    let armedLight = try #require(renderStatusIcon(armed, appearanceName: .aqua))
    let armedDark = try #require(renderStatusIcon(armed, appearanceName: .darkAqua))
    #expect(meanOpaqueLuminance(armedDark) > meanOpaqueLuminance(armedLight) + 0.2,
            "wake-armed icon must adapt its outline luminance to dark mode")
    #expect(hasPixel(in: armedLight, region: 22...35, yRange: 22...35) { $0.blueComponent > $0.redComponent },
            "wake-armed icon must render the cool cloudAccent dot instead of orange")
}

// MARK: - HistoryView helpers & AppState deletion

@Test func historyBarWidthsNeverOverflowContainerWidth() {
    let values: [Double] = [12, 10, 400, 15, 18, 11]
    let widths = HistoryView.barWidths(values: values, scale: 466, availableWidth: 160, gap: 1)
    let activeGaps = CGFloat(max(0, widths.filter { $0 > 0 }.count - 1))
    #expect(widths.reduce(0, +) + activeGaps <= 160.001)

    let narrow = HistoryView.barWidths(values: [1, 1, 1, 1, 1, 1], scale: 6, availableWidth: 10, gap: 1)
    #expect(narrow.reduce(0, +) + 5 <= 10.001)
}

@Test func historyActionAccessibilityLabelIncludesOutcomeAndAllSixClocks() {
    var step = Step(id: "s1", line: "click 10 20", text: "Clicked button", status: .failed, ok: false)
    step.see = 90
    step.send = 35
    step.think = 420
    step.act = 3100
    step.app = 140
    step.check = 85
    step.waitedMs = 3000

    let label = HistoryView.actionAccessibilityLabel(2, step)
    #expect(label.contains("Action 2"))
    #expect(label.contains("failed"))
    #expect(label.contains("see 90 ms"))
    #expect(label.contains("send 35 ms"))
    #expect(label.contains("think 420 ms"))
    #expect(label.contains("act 3100 ms"))
    #expect(label.contains("app 140 ms"))
    #expect(label.contains("check 85 ms"))
    #expect(label.contains("waited 3000 ms for you"))
}

@MainActor
@Test func historySelectionDeleteAndClearPersistCleanly() throws {
    let (state, store, dir) = try makeIsolatedState("history-delete")
    defer {
        store.removePersistentDomain(forName: "ai.freefall.craft-tests.history-delete")
        try? FileManager.default.removeItem(at: dir)
    }
    var savedCount = 0
    state.saveHistory = { _, _ in savedCount += 1 }
    let now = Date()
    let t1 = TaskRecord(id: "t1", title: "Alpha", state: "done", started: now, mode: "background")
    let t2 = TaskRecord(id: "t2", title: "Beta", state: "done", started: now.addingTimeInterval(-60), mode: "dry-run")
    state.tasks = [t1, t2]

    state.selectHistoryTask("t2")
    #expect(state.openHistoryTaskID == "t2")

    state.deleteTask(id: "t2")
    #expect(state.tasks.map(\.id) == ["t1"])
    #expect(state.openHistoryTaskID == nil)
    #expect(savedCount == 1)

    state.clearHistory()
    #expect(state.tasks.isEmpty)
    #expect(savedCount == 2)
}

// MARK: - AppState live privacy, earcons, replay, and wake transcript clearing

@MainActor
@Test func letModelSeeFreefallPropagatesLiveToOverlay() throws {
    let (state, store, dir) = try makeIsolatedState("privacy-live")
    defer {
        store.removePersistentDomain(forName: "ai.freefall.craft-tests.privacy-live")
        try? FileManager.default.removeItem(at: dir)
    }
    #expect(!state.letModelSeeFreefall)
    #expect(!state.overlay.visibleToCapture)

    state.letModelSeeFreefall = true
    #expect(state.overlay.visibleToCapture)
    #expect(store.bool(forKey: "seeFreefall"))

    state.letModelSeeFreefall = false
    #expect(!state.overlay.visibleToCapture)
    #expect(!store.bool(forKey: "seeFreefall"))
}

@MainActor
@Test func earconsEnabledDefaultsTrueAndPersists() throws {
    let (state, store, dir) = try makeIsolatedState("earcons")
    defer {
        store.removePersistentDomain(forName: "ai.freefall.craft-tests.earcons")
        try? FileManager.default.removeItem(at: dir)
    }
    #expect(state.earconsEnabled)
    state.earconsEnabled = false
    #expect(store.object(forKey: "earconsEnabled") as? Bool == false)

    let reloaded = AppState(store: store, memory: MemoryStore(directory: dir))
    #expect(!reloaded.earconsEnabled)
}

@MainActor
@Test func reasoningEffortTogglesRemembersLevelAndPersists() throws {
    let (state, store, dir) = try makeIsolatedState("reasoning")
    defer {
        store.removePersistentDomain(forName: "ai.freefall.craft-tests.reasoning")
        try? FileManager.default.removeItem(at: dir)
    }
    #expect(state.reasoningEffort == .off)
    #expect(!state.brainArguments.contains("--reasoning-effort"))

    state.setReasoningEnabled(true)
    #expect(state.reasoningEffort == .medium)
    #expect(state.brainArguments.suffix(2) == ["--reasoning-effort", "medium"])

    state.setReasoningEffort(.high)
    #expect(state.reasoningEffort == .high)
    #expect(state.lastReasoningEffort == .high)
    #expect(state.brainArguments.suffix(2) == ["--reasoning-effort", "high"])

    state.setReasoningEnabled(false)
    #expect(state.reasoningEffort == .off)
    #expect(!state.brainArguments.contains("--reasoning-effort"))

    state.setReasoningEnabled(true)
    #expect(state.reasoningEffort == .high)

    let reloaded = AppState(store: store, memory: MemoryStore(directory: dir))
    #expect(reloaded.reasoningEffort == .high)
    #expect(reloaded.lastReasoningEffort == .high)
    #expect(reloaded.brainArguments.suffix(2) == ["--reasoning-effort", "high"])
}

@MainActor
@Test func pendingTalkChunksCapsAt125FlushesOnConnectedAndClearsOnStop() throws {
    let (state, store, dir) = try makeIsolatedState("pending-audio")
    defer {
        store.removePersistentDomain(forName: "ai.freefall.craft-tests.pending-audio")
        try? FileManager.default.removeItem(at: dir)
    }
    for i in 0..<150 {
        state.enqueuePendingTalkChunk(Data([UInt8(i)]))
    }
    #expect(state.pendingTalkChunks.count == AppState.maxPendingTalkChunks)
    #expect(state.pendingTalkChunks.first == Data([25]))
    #expect(state.pendingTalkChunks.last == Data([149]))

    state.stop()
    #expect(state.pendingTalkChunks.isEmpty)

    // Verify flush on .connected sends buffered chunks in order.
    state.provider = "Demo"
    state.model = "demo"
    state.consent = Disclosure.Consent(accepted: Set(state.recipients(includeLive: false)))
    let session = ClientSession(config: SessionConfig())
    state.session = session
    state.wire(session)
    state.enqueuePendingTalkChunk(Data([1, 2]))
    state.enqueuePendingTalkChunk(Data([3, 4]))
    let created = try JSONDecoder().decode(SessionCreated.self, from: Data(#"{"session":"s1"}"#.utf8))
    session.events.connected(created)
    #expect(state.pendingTalkChunks.isEmpty)
    #expect(session.connection.sentFrames == 2)
}

@MainActor
@Test func replayDryRunPreservesPreferredModeAndWakeTranscriptClearsOnSettle() throws {
    let (state, store, dir) = try makeIsolatedState("replay-wake")
    defer {
        store.removePersistentDomain(forName: "ai.freefall.craft-tests.replay-wake")
        try? FileManager.default.removeItem(at: dir)
    }
    state.mode = .background
    state.autoStartBrain = true
    state.brainURL = "ws://127.0.0.1:8765/v1/session"
    state.consent = Disclosure.Consent(accepted: Set(state.recipients(includeLive: false)))
    state.ensureBrain = { _, done in done(.failed("offline")) }

    state.replayDryRun("Open Notes")
    #expect(state.mode == .background, "replayDryRun must not permanently mutate user's preferred mode")

    state.wakeAwaitingTranscript = true
    state.showAnswer("Hello")
    #expect(!state.wakeAwaitingTranscript)

    state.wakeAwaitingTranscript = true
    state.showProblem("Oops")
    #expect(!state.wakeAwaitingTranscript)

    state.wakeAwaitingTranscript = true
    state.stop()
    #expect(!state.wakeAwaitingTranscript)

    state.wakeAwaitingTranscript = true
    state.taskUpdated(TaskUpdated(taskID: "1", state: "done", title: "Done"))
    #expect(!state.wakeAwaitingTranscript)
}
