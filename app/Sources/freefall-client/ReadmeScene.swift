import AppKit
import FreefallClient
import FreefallCore
import SwiftUI

/// `freefall-client readme-scene [--scene work|ask] [--theme light|dark] [--lead S] [--seconds N] [--frame-file PATH]`
///
/// The README's pictures: the real overlay (Hop under the camera, its pill,
/// the steps card, the bubbles and the confirmation pill) acting on a made-up
/// mail app. The stage covers the whole main screen above the menu bar and
/// the Dock, and under the overlay, so a capture of the screen holds only
/// the scene, never the user's desktop. `work` finds train tickets, `ask`
/// stops before sending a reply. Writes the stage frame (Quartz x,y,w,h) to
/// --frame-file; the timeline starts `--lead` seconds later, so a recording
/// started meanwhile sees all of it. Injects no input, reads nothing.
enum ReadmeScene {
    static var keep: [AnyObject] = []

    struct Step {
        let id: String
        let doing: String
        let done: String
    }

    static func run(_ args: Args) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if let theme = args.options["theme"] {
            app.appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
        }
        let seconds = Double(args.options["seconds"] ?? "16") ?? 16
        let lead = Double(args.options["lead"] ?? "1.5") ?? 1.5
        let which = args.options["scene"] ?? "work"

        let screen = NSScreen.main!
        let rect = screen.frame
        let mail = MailScene()
        mail.menuBarHeight = max(26, screen.frame.maxY - screen.visibleFrame.maxY)
        if which == "ask" { mail.selected = "s1"; mail.composing = true }
        let stage = OverlayDemo.window(rect)
        // Over the menu bar and the Dock, under the overlay (.screenSaver).
        stage.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        stage.contentView = NSHostingView(rootView: MailStageView(scene: mail, size: rect.size))
        stage.orderFrontRegardless()
        keep.append(stage)
        OverlayDemo.writeFrame(stage, args)

        let overlay = OverlayController()
        overlay.show()
        overlay.setVisibleToCapture(true)  // the scene only: let screencapture see it
        keep.append(overlay)
        let m = overlay.model
        m.followPointer = false

        // Stage points (top-left origin) to global Quartz points.
        let top = CGDisplayBounds(CGMainDisplayID()).height - rect.maxY
        func q(_ p: CGPoint) -> CGPoint { CGPoint(x: rect.minX + p.x, y: top + p.y) }
        func target(_ name: String, dx: CGFloat = 0, dy: CGFloat = 0) -> CGPoint {
            let r = mail.targets[name] ?? .zero
            return q(CGPoint(x: r.midX + dx, y: r.midY + dy))
        }

        var level = Timer()
        level = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { _ in
            m.setMicLevel(0.4 + 0.35 * sin(CACurrentMediaTime() * 7) * sin(CACurrentMediaTime() * 2.3))
        }
        keep.append(level)

        func at(_ t: Double, _ f: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + lead + t, execute: f)
        }
        let started = Date().addingTimeInterval(lead + 2.6)
        var steps: [ActivityCard.Row] = []
        func show(_ title: String) {
            let shown = steps.suffix(ActivityCard.rowsShown)
            let faded = steps.dropLast(shown.count).suffix(ActivityCard.rowsFaded)
            m.activity = ActivityCard(title: title, started: started, rows: Array(shown), faded: Array(faded))
        }
        func begin(_ s: Step, _ title: String) {
            steps.append(.init(id: s.id, text: s.doing, mark: .active))
            show(title)
        }
        func finish(_ s: Step, _ title: String) {
            if let i = steps.firstIndex(where: { $0.id == s.id }) { steps[i] = .init(id: s.id, text: s.done, mark: .done) }
            show(title)
        }

        if which == "ask" {
            let title = "Tell Sam Thursday works"
            let open = Step(id: "a1", doing: "Opening Sam's email", done: "Opened Sam's email")
            let reply = Step(id: "a2", doing: "Writing the reply", done: "Wrote the reply")
            at(0.0) { m.setLabel("Working"); mail.hopRunning = true; begin(open, title) }
            at(0.6) { finish(open, title); begin(reply, title); m.fly(to: target("body")) }
            at(1.6) { finish(reply, title); m.fly(to: target("send")) }
            at(2.6) { m.requestConfirm(id: "send", summary: "Send the reply to Sam", countdown: 30) }
        } else {
            let title = "Find my train tickets in Mail"
            let s1 = Step(id: "1", doing: "Opening Mail", done: "Opened Mail")
            let s2 = Step(id: "2", doing: "Focusing the search field", done: "Focused the search field")
            let s3 = Step(id: "3", doing: "Typing \u{201C}train tickets\u{201D}", done: "Typed \u{201C}train tickets\u{201D}")
            let s4 = Step(id: "4", doing: "Reading the results", done: "Found 3 matching emails")
            let s5 = Step(id: "5", doing: "Opening the latest ticket", done: "Opened the Paris \u{2192} Lyon ticket")
            let s6 = Step(id: "6", doing: "Reading the ticket", done: "Read coach 7, seat 42")
            // "Hop, find my train tickets in Mail"
            at(0.0) { m.setLabel("Listening"); m.transcript("Find my") }
            at(0.5) { m.transcript("Find my train tickets") }
            at(1.0) { m.transcript("Find my train tickets in Mail", final: true) }
            at(1.9) { m.setLabel("Thinking") }
            at(2.6) { m.setLabel("Working"); mail.hopRunning = true; begin(s1, title) }
            at(3.2) { finish(s1, title); begin(s2, title); m.fly(to: target("search", dx: -60)) }
            at(4.0) { mail.searchFocused = true; finish(s2, title); begin(s3, title) }
            let typed = "train tickets"
            for (i, _) in typed.enumerated() {
                at(4.2 + Double(i) * 0.06) { mail.query = String(typed.prefix(i + 1)) }
            }
            at(5.1) { finish(s3, title); begin(s4, title); mail.searching = true; mail.selected = nil }
            at(5.9) { finish(s4, title); begin(s5, title); m.fly(to: target("row-t1", dx: 40)) }
            at(6.7) { mail.selected = "t1"; finish(s5, title); begin(s6, title) }
            at(7.1) { m.fly(to: target("ticket", dx: 60, dy: 10)) }
            at(8.6) {
                finish(s6, title)
                m.activity = nil  // the task is done: the card goes with it
                m.set(state: .done)
                m.say("Friday 9:14 from Gare de Lyon. Coach 7, seat 42.")
                mail.hopRunning = false
            }
            // Hop leaves at 12.6 (Done rests after 4 s); the app goes back to
            // the inbox, so a looping recording starts where it ends.
            at(13.0) {
                withAnimation(.easeOut(duration: 0.3)) {
                    mail.query = ""; mail.searchFocused = false; mail.searching = false; mail.selected = "m1"
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { exit(0) }
        app.run()
    }
}

// MARK: - The made-up mail app

final class MailScene: ObservableObject {
    @Published var query = ""
    @Published var searchFocused = false
    @Published var searching = false
    @Published var selected: String? = "m1"
    @Published var composing = false
    @Published var hopRunning = false
    var menuBarHeight: CGFloat = 38
    /// Where things are on the stage (top-left points), for Hop to fly to.
    var targets: [String: CGRect] = [:]
}

struct MailMessage: Identifiable {
    let id: String
    let sender: String
    let subject: String
    let preview: String
    let date: String
    var unread = false
}

private let inbox: [MailMessage] = [
    MailMessage(id: "m1", sender: "Mira Chen", subject: "Saturday market", preview: "Still on for 10? I can bring coffee and the big bags.", date: "9:12", unread: true),
    MailMessage(id: "t1", sender: "Rail Booking", subject: "Your e-ticket: Paris \u{2192} Lyon", preview: "Friday 22 December, 09:14. Coach 7, seat 42.", date: "8:47", unread: true),
    MailMessage(id: "t2", sender: "Rail Booking", subject: "Your e-ticket: Lyon \u{2192} Paris", preview: "Sunday 24 December, 18:02. Coach 3, seat 18.", date: "8:47", unread: true),
    MailMessage(id: "d1", sender: "Studio Notes", subject: "Three comments on the Q4 deck", preview: "Ana left notes on slides 4, 9 and 12.", date: "Yesterday"),
    MailMessage(id: "s1", sender: "Sam Okafor", subject: "Thursday 3 pm?", preview: "Does Thursday at 3 work for the review? I can book the room.", date: "Yesterday"),
    MailMessage(id: "t3", sender: "Rail Booking", subject: "Receipt: Paris \u{2192} Marseille", preview: "Thanks for travelling with us on 3 November.", date: "3 Nov"),
    MailMessage(id: "l1", sender: "Lena Park", subject: "Photos from the coast", preview: "The good ones are at the end, as usual.", date: "1 Nov"),
]
private let results = ["t1", "t2", "t3"]

private struct TargetKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

private extension View {
    func target(_ name: String) -> some View {
        background(GeometryReader { g in
            Color.clear.preference(key: TargetKey.self, value: [name: g.frame(in: .named("stage"))])
        })
    }
}

/// Colours of the made-up apps and desktop: plain macOS-like neutrals, so
/// Hop's own surfaces stand out on top of them.
private struct Ink {
    let dark: Bool
    var desktopTop: Color { dark ? Color(white: 0.115) : Color(red: 0.89, green: 0.88, blue: 0.86) }
    var desktopBottom: Color { dark ? Color(white: 0.075) : Color(red: 0.82, green: 0.81, blue: 0.79) }
    var menuBar: Color { dark ? Color.black.opacity(0.28) : Color.white.opacity(0.5) }
    var window: Color { dark ? Color(white: 0.125) : .white }
    var sidebar: Color { dark ? Color(white: 0.16) : Color(white: 0.955) }
    var field: Color { dark ? Color(white: 0.2) : Color(white: 0.93) }
    var line: Color { dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08) }
    var text: Color { dark ? Color(white: 0.93) : Color(white: 0.1) }
    var text2: Color { dark ? Color(white: 0.62) : Color(white: 0.42) }
    var text3: Color { dark ? Color(white: 0.45) : Color(white: 0.58) }
    var selected: Color { dark ? Color.white.opacity(0.09) : Color.black.opacity(0.055) }
    var blue: Color { dark ? Color(red: 0.29, green: 0.56, blue: 1.0) : Color(red: 0.0, green: 0.42, blue: 0.95) }
    var hopDot: Color { Color(red: 1, green: 0.384, blue: 0.2) }
}

struct MailStageView: View {
    @ObservedObject var scene: MailScene
    let size: CGSize
    @Environment(\.colorScheme) private var scheme
    private var ink: Ink { Ink(dark: scheme == .dark) }

    /// The mail window sits under Hop, just clear of its card (which ends
    /// about 300 pt down), centred, so the README crops around both.
    static func windowFrame(in size: CGSize) -> CGRect {
        let w = min(1000, size.width - 120), h = min(520, size.height - 372)
        return CGRect(x: ((size.width - w) / 2).rounded(), y: 340, width: w, height: h)
    }
    var windowFrame: CGRect { Self.windowFrame(in: size) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [ink.desktopTop, ink.desktopBottom], startPoint: .top, endPoint: .bottom)
            menuBar
            window
                .frame(width: windowFrame.width, height: windowFrame.height)
                .offset(x: windowFrame.minX, y: windowFrame.minY)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .coordinateSpace(name: "stage")
        .onPreferenceChange(TargetKey.self) { scene.targets = $0 }
    }

    // MARK: Menu bar

    var menuBar: some View {
        HStack(spacing: 18) {
            Text("Mail").font(.system(size: 13, weight: .bold))
            ForEach(["File", "Edit", "View", "Mailbox"], id: \.self) {
                Text($0).font(.system(size: 13))
            }
            Spacer()
            HopMenuIcon(running: scene.hopRunning, color: ink.text, dot: ink.hopDot)
                .frame(width: 18, height: 18)
            Image(systemName: "wifi").font(.system(size: 13, weight: .medium))
            Image(systemName: "battery.75percent").font(.system(size: 15))
            Text("Fri 22 Dec  9:41").font(.system(size: 13)).monospacedDigit()
        }
        .foregroundStyle(ink.text)
        .padding(.leading, 18).padding(.trailing, 34)  // the system's microphone dot sits at the far right
        .frame(width: size.width, height: scene.menuBarHeight)
        .background(ink.menuBar)
    }

    // MARK: Window

    var window: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 200)
            Rectangle().fill(ink.line).frame(width: 1)
            VStack(spacing: 0) {
                toolbar.frame(height: 52)
                Rectangle().fill(ink.line).frame(height: 1)
                HStack(spacing: 0) {
                    // A long inbox runs off the bottom, as in a real list.
                    list.frame(width: 330, height: windowFrame.height - 53, alignment: .top).clipped()
                    Rectangle().fill(ink.line).frame(width: 1)
                    reader
                }
            }
        }
        .background(ink.window)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(ink.line, lineWidth: 1))
        .shadow(color: .black.opacity(ink.dark ? 0.5 : 0.18), radius: 30, y: 18)
    }

    var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                ForEach([0xFF5F57, 0xFEBC2E, 0x28C840], id: \.self) { (c: Int) in
                    Circle().fill(Color(red: Double(c >> 16 & 0xFF) / 255, green: Double(c >> 8 & 0xFF) / 255,
                                        blue: Double(c & 0xFF) / 255))
                        .frame(width: 12, height: 12)
                }
            }
            .padding(.leading, 6).padding(.top, 18).padding(.bottom, 22)
            section("Favorites")
            item("tray", "Inbox", count: "12", on: !scene.searching)
            item("flag", "Flagged")
            item("doc", "Drafts", count: scene.composing ? "1" : nil)
            item("paperplane", "Sent")
            item("archivebox", "Archive")
            section("Mailboxes").padding(.top, 14)
            item("folder", "Travel")
            item("folder", "Receipts")
            item("folder", "Work")
            Spacer()
        }
        .padding(.horizontal, 10)
        .background(ink.sidebar)
    }

    func section(_ s: String) -> some View {
        Text(s).font(.system(size: 11, weight: .semibold)).foregroundStyle(ink.text3)
            .padding(.leading, 8).padding(.bottom, 4)
    }

    func item(_ icon: String, _ name: String, count: String? = nil, on: Bool = false) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 13)).foregroundStyle(ink.blue).frame(width: 18)
            Text(name).font(.system(size: 13)).foregroundStyle(ink.text)
            Spacer()
            if let count { Text(count).font(.system(size: 12)).foregroundStyle(ink.text2) }
        }
        .padding(.horizontal, 8).frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 6).fill(on ? ink.selected : .clear))
    }

    var toolbar: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                Text(scene.searching ? "Search" : "Inbox").font(.system(size: 15, weight: .semibold)).foregroundStyle(ink.text)
                Text(scene.searching ? "3 results" : "12 unread").font(.system(size: 11)).foregroundStyle(ink.text2)
            }
            .padding(.leading, 18)
            Spacer()
            HStack(spacing: 18) {
                Image(systemName: "square.and.pencil")
                Image(systemName: "arrowshape.turn.up.left")
                Image(systemName: "trash")
            }
            .font(.system(size: 14)).foregroundStyle(ink.text2)
            .padding(.trailing, 18)
            searchField.padding(.trailing, 14)
        }
    }

    var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(ink.text2)
            Text(scene.query.isEmpty ? "Search" : scene.query)
                .font(.system(size: 13)).foregroundStyle(scene.query.isEmpty ? ink.text3 : ink.text)
            if scene.searchFocused && scene.query.count < 13 {
                Rectangle().fill(ink.blue).frame(width: 1.5, height: 15)
            }
            Spacer()
        }
        .padding(.horizontal, 9)
        .frame(width: 220, height: 30)
        .background(RoundedRectangle(cornerRadius: 8).fill(ink.field))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(ink.blue.opacity(scene.searchFocused ? 0.55 : 0), lineWidth: 3))
        .target("search")
    }

    var list: some View {
        let shown = scene.searching ? inbox.filter { results.contains($0.id) } : inbox
        return VStack(spacing: 0) {
            ForEach(shown) { m in
                row(m)
                Rectangle().fill(ink.line).frame(height: 1).padding(.leading, 30)
            }
            Spacer(minLength: 0)
        }
        .animation(.easeOut(duration: 0.25), value: scene.searching)
    }

    func row(_ m: MailMessage) -> some View {
        let on = scene.selected == m.id
        return HStack(alignment: .top, spacing: 8) {
            Circle().fill(m.unread && !on ? ink.blue : .clear).frame(width: 8, height: 8).padding(.top, 5)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(m.sender).font(.system(size: 13, weight: .semibold)).foregroundStyle(ink.text)
                    Spacer()
                    Text(m.date).font(.system(size: 11)).foregroundStyle(ink.text2)
                }
                Text(m.subject).font(.system(size: 12.5)).foregroundStyle(ink.text).lineLimit(1)
                Text(m.preview).font(.system(size: 12)).foregroundStyle(ink.text2).lineLimit(1)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .frame(height: 76)
        .background(Rectangle().fill(on ? ink.selected : .clear).padding(.horizontal, 6).clipShape(RoundedRectangle(cornerRadius: 8)))
        .target("row-\(m.id)")
    }

    // MARK: Reading pane

    @ViewBuilder var reader: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch scene.selected {
            case "t1": ticketMail
            case "s1": samMail
            case "m1": miraMail
            default:
                Spacer()
                Text("No message selected").font(.system(size: 13)).foregroundStyle(ink.text3)
                    .frame(maxWidth: .infinity)
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    func header(_ initials: String, _ who: String, _ date: String, _ subject: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Circle().fill(tint.opacity(0.18)).frame(width: 34, height: 34)
                    .overlay(Text(initials).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint))
                VStack(alignment: .leading, spacing: 2) {
                    Text(who).font(.system(size: 13, weight: .semibold)).foregroundStyle(ink.text)
                    Text("To: me").font(.system(size: 11)).foregroundStyle(ink.text2)
                }
                Spacer()
                Text(date).font(.system(size: 11)).foregroundStyle(ink.text2)
            }
            Text(subject).font(.system(size: 18, weight: .semibold)).foregroundStyle(ink.text)
            Rectangle().fill(ink.line).frame(height: 1)
        }
        .padding(.horizontal, 22).padding(.top, 20)
    }

    var miraMail: some View {
        VStack(alignment: .leading, spacing: 14) {
            header("MC", "Mira Chen", "Today 9:12", "Saturday market", tint: .green)
            Text("Still on for 10? I can bring coffee and the big bags. The flower stall is back, so we should get there early.\n\nMira")
                .font(.system(size: 13)).foregroundStyle(ink.text).lineSpacing(3)
                .padding(.horizontal, 22)
        }
    }

    var ticketMail: some View {
        VStack(alignment: .leading, spacing: 16) {
            header("RB", "Rail Booking", "Today 8:47", "Your e-ticket: Paris \u{2192} Lyon", tint: ink.blue)
            Text("Your booking is confirmed. Show this ticket on board.")
                .font(.system(size: 13)).foregroundStyle(ink.text).padding(.horizontal, 22)
            ticket.padding(.horizontal, 22).target("ticket")
            HStack(spacing: 8) {
                Image(systemName: "doc.richtext").font(.system(size: 15)).foregroundStyle(.red.opacity(0.8))
                VStack(alignment: .leading, spacing: 1) {
                    Text("e-ticket.pdf").font(.system(size: 12, weight: .medium)).foregroundStyle(ink.text)
                    Text("142 KB").font(.system(size: 11)).foregroundStyle(ink.text2)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8).stroke(ink.line, lineWidth: 1))
            .padding(.horizontal, 22)
        }
    }

    var ticket: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("FRIDAY 22 DECEMBER").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(ink.text2)
                Spacer()
                Text("Train 6611").font(.system(size: 11)).foregroundStyle(ink.text2)
            }
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("09:14").font(.system(size: 22, weight: .semibold)).monospacedDigit().foregroundStyle(ink.text)
                    Text("Paris Gare de Lyon").font(.system(size: 12)).foregroundStyle(ink.text2)
                }
                Spacer()
                Image(systemName: "arrow.right").font(.system(size: 13)).foregroundStyle(ink.text3)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("11:12").font(.system(size: 22, weight: .semibold)).monospacedDigit().foregroundStyle(ink.text)
                    Text("Lyon Part-Dieu").font(.system(size: 12)).foregroundStyle(ink.text2)
                }
            }
            Rectangle().fill(ink.line).frame(height: 1)
            HStack(spacing: 18) {
                field("Coach", "7")
                field("Seat", "42")
                field("Class", "2nd")
                Spacer()
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(ink.sidebar))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(ink.line, lineWidth: 1))
    }

    func field(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(k).font(.system(size: 10.5)).foregroundStyle(ink.text2)
            Text(v).font(.system(size: 14, weight: .semibold)).foregroundStyle(ink.text)
        }
    }

    var samMail: some View {
        VStack(alignment: .leading, spacing: 14) {
            header("SO", "Sam Okafor", "Yesterday 17:20", "Thursday 3 pm?", tint: .orange)
            Text("Does Thursday at 3 work for the review? I can book the room.\n\nSam")
                .font(.system(size: 13)).foregroundStyle(ink.text).lineSpacing(3)
                .padding(.horizontal, 22)
            if scene.composing { composer.padding(.horizontal, 22).padding(.top, 6) }
        }
    }

    var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("To: Sam Okafor").font(.system(size: 12)).foregroundStyle(ink.text2)
                Spacer()
                Text("Send")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 14).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(ink.blue))
                    .target("send")
            }
            Rectangle().fill(ink.line).frame(height: 1)
            Text("Thursday at 3 works. See you in the room.\n\nThanks for booking it.")
                .font(.system(size: 13)).foregroundStyle(ink.text).lineSpacing(3)
                .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
                .target("body")
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).stroke(ink.line, lineWidth: 1))
    }
}

/// Hop's menu bar icon (StatusIcon in the app), drawn for the stage's menu bar.
struct HopMenuIcon: View {
    let running: Bool
    let color: Color
    let dot: Color

    var body: some View {
        Canvas { ctx, _ in
            let k: CGFloat = 14 / 28
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: 2 + x * k, y: 2 + y * k) }
            var p = Path()
            p.move(to: pt(3, 3))
            p.addLine(to: pt(18.43, 7.34))
            let a1 = atan2(7.34 - 16, 18.43 - 16), a2 = atan2(18.43 - 16, 7.34 - 16)
            for i in 0...40 {
                let a = a1 + (a2 - a1) * Double(i) / 40
                p.addLine(to: pt(16 + 9 * cos(a), 16 + 9 * sin(a)))
            }
            p.closeSubpath()
            ctx.stroke(p, with: .color(color), lineWidth: 1.4)
            if running { ctx.fill(Path(ellipseIn: CGRect(x: 13, y: 13, width: 4, height: 4)), with: .color(dot)) }
        }
    }
}
