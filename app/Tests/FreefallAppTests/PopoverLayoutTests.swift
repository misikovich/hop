import AppKit
import SwiftUI
import FreefallClient
import Testing
@testable import FreefallApp

/// Public #854, #1007: the real SwiftUI command box, laid out off screen with
/// the height limit of a 1920x1080 display (CommandBox.maxHeight). It has its
/// width before AppKit places it, keeps its size while a task runs (the steps
/// show next to Hop), grows to fit an answer, scrolls it inside the limit with
/// the footer still in place, and shrinks back when it is dismissed.
/// After the test in public PR #854.
@MainActor
@Test func commandBoxGrowsToFitThenScrollsWithinTheScreenAndShrinks() async throws {
    _ = NSApplication.shared
    let suite = "ai.hop.popover-layout-tests"
    let store = try #require(UserDefaults(suiteName: suite))
    store.removePersistentDomain(forName: suite)
    defer { store.removePersistentDomain(forName: suite) }
    let state = AppState(store: store)
    state.keyIsSaved = { _ in true }
    state.chatgptSignIn = .missing
    state.status = .connected
    state.tasks = []
    let limit: CGFloat = 937  // CommandBox.maxHeight on a 1920x1080 display with the Dock
    let host = PopoverView(state: state, maximumHeight: limit).makeController()
    // AppKit places the popover from this size, before the first window layout.
    #expect(host.preferredContentSize.width == 360)
    #expect(host.view.frame.width == 360)
    let window = NSWindow(contentViewController: host)
    defer { window.orderOut(nil) }

    func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let scroll = scrollView(in: child) { return scroll }
        }
        return nil
    }

    // SwiftUI reports the measured activity height on a later layout pass.
    func settle(_ host: NSHostingController<PopoverView>, _ limit: CGFloat, overflow: Bool) async throws -> CGSize {
        for _ in 0..<200 {
            host.view.layoutSubtreeIfNeeded()
            let size = host.sizeThatFits(in: CGSize(width: 360, height: limit))
            // No answer: nothing scrolls, the box is just its controls.
            if !overflow, host.rootView.state.answer == nil, scrollView(in: host.view) == nil, size.height < limit {
                return size
            }
            if let scroll = scrollView(in: host.view), let doc = scroll.documentView,
               scroll.contentSize.height > 0, doc.frame.height >= scroll.contentSize.height,
               (doc.frame.height > scroll.contentSize.height) == overflow,
               (size.height == limit) == overflow {
                return size
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("the command box did not settle with overflow = \(overflow)")
        return host.sizeThatFits(in: CGSize(width: 360, height: limit))
    }

    let idle = try await settle(host, limit, overflow: false)
    #expect(idle.width == 360 && idle.height < limit)
    var task = TaskRecord(id: "1", title: "Test", state: "active", started: Date(), mode: "background")
    task.steps = (1...60).map { Step(id: String($0), line: "test", text: "Step \($0)", status: .done) }
    state.tasks = [task]
    // A long run never grows the box: its steps are on the card under Hop.
    #expect(try await settle(host, limit, overflow: false) == idle)
    state.tasks = []

    state.answer = (1...5).map { "Line \($0) of a written answer that wraps across the box." }.joined(separator: "\n")
    let busy = try await settle(host, limit, overflow: false)
    #expect(busy.height > idle.height && busy.height < limit)

    // A screen too short even for that: the box stops at the limit and scrolls.
    let short = busy.height - 60
    let small = PopoverView(state: state, maximumHeight: short).makeController()
    let smallWindow = NSWindow(contentViewController: small)
    defer { smallWindow.orderOut(nil) }
    let tall = try await settle(small, short, overflow: true)
    #expect(tall.height == short, "never taller than the screen allows")
    let scroll = try #require(scrollView(in: small.view))
    let document = try #require(scroll.documentView)
    document.scrollToVisible(CGRect(x: 0, y: document.frame.maxY - 1, width: 1, height: 1))
    #expect(scroll.documentVisibleRect.maxY >= document.frame.maxY - 1, "the end of the answer is reachable")
    state.answer = nil
    #expect(try await settle(host, limit, overflow: false) == idle)
}

@MainActor
@Test func popoverHasPositiveInitialHeight() throws {
    _ = NSApplication.shared
    let suite = "ai.hop.popover-confirm-layout-tests"
    let store = try #require(UserDefaults(suiteName: suite))
    store.removePersistentDomain(forName: suite)
    defer { store.removePersistentDomain(forName: suite) }
    let state = AppState(store: store)
    state.keyIsSaved = { _ in true }
    state.chatgptSignIn = .missing
    state.status = .connected

    let host = PopoverView(state: state, maximumHeight: 900).makeController()
    #expect(host.preferredContentSize.width == 360)
    #expect(host.preferredContentSize.height > 120)
    let window = NSWindow(contentViewController: host)
    defer { window.orderOut(nil) }
    host.view.layoutSubtreeIfNeeded()
    #expect(host.view.frame.height > 120)
}

/// The steps moved from the popover to the card under Hop's pill: it follows
/// the running task, shows only its latest steps, and goes when it ends.
@MainActor
@Test func theCardUnderHopFollowsTheRunningTask() throws {
    let suite = "ai.hop.activity-card-tests"
    let store = try #require(UserDefaults(suiteName: suite))
    store.removePersistentDomain(forName: suite)
    defer { store.removePersistentDomain(forName: suite) }
    let state = AppState(store: store)
    state.brainSession = "s2"
    #expect(state.overlay.model.activity == nil)

    // An earlier session quit mid-task: its record stays "active" but never shows.
    var stale = TaskRecord(id: "old", run: "s1/1", title: "Оп.", state: "active", started: Date().addingTimeInterval(-14_700),
                           mode: "background")
    stale.steps = [Step(id: "x", line: "wait", text: "Waiting", status: .active)]
    state.tasks = [stale]
    #expect(state.overlay.model.activity == nil, "a stale run from an earlier session is not running")

    var task = TaskRecord(id: "w1", run: "s2/1", title: "Find my train tickets in Mail", state: "active", started: Date(),
                          mode: "background")
    state.tasks = [task, stale]
    #expect(state.overlay.model.activity == nil, "no card before the first step")

    task.steps = (1...6).map { Step(id: "s\($0)", line: "click", text: "Step \($0)", status: $0 == 6 ? .waiting : .done) }
    state.tasks = [task, stale]
    let card = try #require(state.overlay.model.activity)
    #expect(card.title == "Find my train tickets in Mail")
    #expect(card.rows.map(\.text) == ["Step 3", "Step 4", "Step 5", "Step 6"])
    #expect(card.rows.last?.mark == .waiting)
    #expect(card.faded.map(\.text) == ["Step 1", "Step 2"], "the two before fade above them")

    task.state = "done"
    state.tasks = [task, stale]
    #expect(state.overlay.model.activity == nil, "the card goes when the task ends")
    task.state = "active"
    state.tasks = [task, stale]
    state.brainSession = "s3"
    #expect(state.overlay.model.activity == nil, "a new brain session drops the old run's card")
    #expect(ActivityCard.elapsed(since: Date(timeIntervalSince1970: 0), now: Date(timeIntervalSince1970: 754)) == "12:34")
}
