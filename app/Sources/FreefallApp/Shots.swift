import AppKit
import FreefallClient
import FreefallCore
import SwiftUI

/// `FreefallApp --shot NAME`: render one window with sample data so the
/// design can be checked against the mock. No brain, no microphone, no prompts.
enum Shots {
    static var keep: [AnyObject] = []
    static let suite = "ai.hop.app.shots"

    /// Sample settings go to a throwaway suite. They used to go to the user's
    /// own settings: a shot of the dry-run page left the real install on the
    /// Demo model, which plans and never acts.
    static func isolateSettings(store given: UserDefaults? = nil) {
        guard let store = given ?? UserDefaults(suiteName: suite) else { exit(2) }
        if given == nil { store.removePersistentDomain(forName: suite) }
        AppState.store = store
        HistoryStore.enabled = false
    }

    static func run(name: String, argv: [String]) {
        isolateSettings()
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if let i = argv.firstIndex(of: "--theme"), i + 1 < argv.count {
            app.appearance = NSAppearance(named: argv[i + 1] == "dark" ? .darkAqua : .aqua)
        }
        let state = sample()
        let w: NSWindow
        var fallbackView: AnyView?
        switch name {
        case "popover", "popover-demo", "hop-ready", "hop-working":
            if name == "hop-ready" || name == "hop-working" {
                // Render the wake-enabled layout without starting the microphone.
                state.wakeEnabled = true
                state.wakeStatus = .armed
                state.brainReportsVoiceLocal = true
                state.tasks = Array(state.tasks.suffix(3))
                let request = "Find my train tickets in Mail"
                if name == "hop-ready" {
                    state.label = .idle
                    state.overlay.model.set(state: .idle)
                    state.draft = request
                } else {
                    state.label = .working
                    state.overlay.model.set(state: .working, text: "Working")
                    var task = TaskRecord(id: "10", title: request, state: "active",
                                          started: Date().addingTimeInterval(-2), mode: "background")
                    task.steps = [
                        Step(id: "1", line: "open \"Mail\"", text: "Opened Mail", status: .done),
                        Step(id: "2", line: "press cmd+option+f", text: "Focused the search field", status: .done),
                        Step(id: "3", line: "type \"train tickets\"", text: "Searching for “train tickets”", status: .active),
                    ]
                    state.tasks.insert(task, at: 0)
                }
            }
            if name == "popover-demo" {  // the Demo model with a Codex CLI signed in
                state.provider = "Demo"
                state.model = "demo"
                state.status = .off
                state.tasks = []
                state.chatgptSignIn = .chatgpt
                state.keyIsSaved = { _ in false }
            }
            let popoverRoot = PopoverView(state: state)
                .background(P.surface)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.popover))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.popover).stroke(P.hairline, lineWidth: 0.5))
            fallbackView = AnyView(popoverRoot)
            let host = NSHostingView(rootView: popoverRoot)
            let size = host.fittingSize
            w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.contentView = host
        case "hop-card":
            // The label pill under Hop with the running task's card, on a plain desktop.
            state.overlay.model.set(state: .working, text: "Working")
            state.tasks[0].steps.insert(Step(id: "c0", line: "click 640 880", text: "Clicked Mail in the Dock", status: .done), at: 0)
            let root = PillPreview(model: state.overlay.model)
                .padding(32)
                .background(Color(nsColor: .windowBackgroundColor))
            fallbackView = AnyView(root)
            let host = NSHostingView(rootView: root)
            w = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: [.borderless],
                         backing: .buffered, defer: false)
            w.contentView = host
        case _ where name == "onboarding" || name.hasPrefix("onboarding-"):
            // onboarding (agent), onboarding-share, -permissions, -voice (old names still work)
            let step = OnboardingRender.step(named: String(name.dropFirst("onboarding".count).drop { $0 == "-" }))
            let onboardingRoot = OnboardingView(state: state, flow: .walked(to: step))
            fallbackView = AnyView(onboardingRoot)
            w = AppWindows.make("onboarding", state: state)
            let onboardingHost = NSHostingController(rootView: onboardingRoot)
            onboardingHost.sizingOptions = []
            w.contentViewController = onboardingHost
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.setContentSize(OnboardingView.size)
        default:
            w = AppWindows.make(name, state: state)
        }
        w.level = .floating
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.center()
        w.orderFrontRegardless()
        keep.append(w)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            let mainH = CGDisplayBounds(CGMainDisplayID()).height
            let f = w.frame
            let s = String(format: "%.0f,%.0f,%.0f,%.0f", f.minX, mainH - f.maxY, f.width, f.height)
            // Window id for `screencapture -l` (captures only this window).
            if let i = argv.firstIndex(of: "--frame-file"), i + 1 < argv.count {
                try? String(w.windowNumber).write(toFile: argv[i + 1], atomically: true, encoding: .utf8)
            }
            if let i = argv.firstIndex(of: "--out"), i + 1 < argv.count {
                Self.writePNG(window: w, to: argv[i + 1], fallback: fallbackView)
            }
            print("window \(w.windowNumber) \(s)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { exit(0) }
        app.run()
    }

    @MainActor
    private static func writePNG(window: NSWindow, to path: String, fallback: AnyView?) {
        let url = URL(fileURLWithPath: path)
        if let view = window.contentView {
            view.layoutSubtreeIfNeeded()
            if view.bounds.width > 0, view.bounds.height > 0,
               let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                if let data = rep.representation(using: .png, properties: [:]) {
                    try? data.write(to: url, options: .atomic)
                    return
                }
            }
        }
        if let fallback {
            let renderer = ImageRenderer(content: fallback)
            renderer.scale = max(1, window.backingScaleFactor)
            if let cg = renderer.cgImage {
                let rep = NSBitmapImageRep(cgImage: cg)
                if let data = rep.representation(using: .png, properties: [:]) {
                    try? data.write(to: url, options: .atomic)
                }
            }
        }
    }

    /// Sample tasks shaped like the design mock. Never saved to disk.
    static func sample() -> AppState {
        let s = AppState.shared
        s.keyIsSaved = { _ in true }  // the sample has a working model: no Keychain read, no offer
        s.chatgptSignIn = .missing  // and the Codex CLI is never run for a shot
        s.status = .connected
        s.label = .waiting
        s.mode = .background
        let now = Date()
        func step(_ id: String, _ line: String, _ text: String, _ st: Step.Status, _ c: [Double], waited: Double? = nil) -> Step {
            var x = Step(id: id, line: line, text: text, status: st)
            if c.count == 6 { (x.see, x.send, x.think, x.act, x.app, x.check) = (c[0], c[1], c[2], c[3], c[4], c[5]) }
            x.waitedMs = waited
            return x
        }
        s.brainSession = "shot"
        var current = TaskRecord(id: "9", run: "shot/9", title: "Find my train tickets in Mail", state: "active",
                                 started: now.addingTimeInterval(-6), mode: "background")
        current.steps = [
            step("c1", "open \"Mail\"", "Opened Mail", .done, [110, 45, 420, 75, 190, 85]),
            step("c2", "press cmd+option+f", "Focused the search field", .done, [85, 40, 510, 60, 140, 95]),
            step("c3", "type \"train tickets\"", "Typed \"train tickets\"", .done, [80, 35, 390, 85, 110, 75]),
            step("c4", "click 852 116", "Open matching email", .waiting, []),
            step("c5", "done \"Show the ticket details\"", "Show the ticket details", .todo, []),
        ]
        var t1 = TaskRecord(id: "8", title: "Find my train tickets in Mail", state: "done", started: now.addingTimeInterval(-600), ended: now.addingTimeInterval(-591.4), mode: "background",
                            notes: ["Opened Mail, searched for \"train tickets\", and confirmed the latest booking after the 3 s check."])
        t1.steps = [
            step("a1", "open \"Mail\"", "Opened Mail", .done, [105, 40, 480, 110, 210, 90]),
            step("a2", "press cmd+option+f", "Focused the search field", .done, [80, 35, 420, 85, 125, 80]),
            step("a3", "type \"train tickets\"", "Typed \"train tickets\"", .done, [75, 35, 380, 95, 115, 75]),
            step("a4", "click 852 116", "Opened latest booking", .done, [90, 40, 410, 3260, 135, 110], waited: 3000),
            step("a5", "check \"Train ticket PDF\"", "Confirmed ticket details", .done, [65, 30, 290, 0, 40, 75]),
        ]
        let t2 = TaskRecord(id: "7", title: "Rename the Q4 deck in Finder", state: "done", started: now.addingTimeInterval(-7200), ended: now.addingTimeInterval(-7186), mode: "background")
        let t3 = TaskRecord(id: "6", title: "Summarize unread notes from Friday", state: "done", started: now.addingTimeInterval(-14400), ended: now.addingTimeInterval(-14378), mode: "dry-run")
        let t4 = TaskRecord(id: "5", title: "Book Thursday 3 pm with Sam", state: "stopped", started: now.addingTimeInterval(-90000), ended: now.addingTimeInterval(-89991), mode: "background")
        s.tasks = [current, t1, t2, t3, t4]
        return s
    }
}
