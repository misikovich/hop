import AppKit
import FreefallClient
import FreefallCore
import SwiftUI

// Decorative art for the onboarding sky band.
// All of it is hidden from VoiceOver; every fact it shows is also in text.

private let paper = Color(nsColor: NSColor(hex: 0xFFFFFF))
private let paperInk = Color(nsColor: NSColor(hex: 0x15171C))
private let paperInk2 = Color(nsColor: NSColor(hex: 0x50555F))
private let paperLine = Color(nsColor: NSColor(hex: 0xD5D8DE))
private let orange = Color(nsColor: NSColor(hex: 0xC93C12))

/// White chip on the sky, with an optional selected ring and check.
private struct SkyChip: View {
    let text: String
    var icon: String?
    var on = false
    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.system(size: 12, weight: .semibold)) }
            Text(text).font(.system(size: 13, weight: .semibold))
            if on { Image(systemName: "checkmark.circle.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(orange) }
        }
        .foregroundStyle(paperInk)
        .padding(.horizontal, 13).frame(height: 32)
        .background(Capsule().fill(paper.opacity(on ? 1 : 0.88)))
        .overlay(Capsule().stroke(on ? orange : Color.clear, lineWidth: 2))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
        .fixedSize()
    }
}

/// A small app window on the sky.
private struct MiniWindow<Content: View>: View {
    var width: CGFloat
    var height: CGFloat
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                ForEach([0xFF5F57, 0xFEBC2E, 0x28C840] as [UInt32], id: \.self) {
                    Circle().fill(Color(nsColor: NSColor(hex: $0))).frame(width: 8, height: 8)
                }
            }
            .padding(.leading, 10).padding(.top, 9)
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: width, height: height)
        .background(RoundedRectangle(cornerRadius: 10).fill(paper))
        .shadow(color: .black.opacity(0.16), radius: 14, y: 8)
    }
}

private func lines(_ widths: [CGFloat]) -> some View {
    VStack(alignment: .leading, spacing: 7) {
        ForEach(widths.indices, id: \.self) { i in Capsule().fill(Color.black.opacity(0.10)).frame(width: widths[i], height: 5) }
    }
}

struct ShareArt: View {
    let recipients: [String]
    let privateApp: String?
    var body: some View {
        HStack(spacing: 22) {
            ZStack {
                if privateApp != nil {
                    // Every other window is blacked out before anything is sent.
                    RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.82))
                        .frame(width: 150, height: 96).offset(x: -46, y: -18)
                    RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.82))
                        .frame(width: 120, height: 80).offset(x: 62, y: 26)
                }
                MiniWindow(width: 190, height: 112) {
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.06)).frame(width: 56, height: 72)
                        lines([96, 80, 104, 60])
                    }
                    .padding(10)
                }
                Text(privateApp.map { "Only \($0)" } ?? "Your screen")
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(paperInk)
                    .padding(.horizontal, 9).frame(height: 22)
                    .background(Capsule().fill(paper)).overlay(Capsule().stroke(paperLine))
                    .offset(y: 64)
            }
            HStack(spacing: 6) {
                ForEach(0..<5) { _ in Circle().fill(Color.white.opacity(0.9)).frame(width: 5, height: 5) }
                Image(systemName: "arrowtriangle.right.fill").font(.system(size: 12)).foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 8) {
                if recipients.isEmpty {
                    SkyChip(text: "This Mac only", icon: "desktopcomputer", on: true)
                } else {
                    ForEach(recipients.prefix(3), id: \.self) { SkyChip(text: $0, icon: "building.2.fill") }
                }
            }
        }
        .environment(\.colorScheme, .light)
    }
}

struct PermissionsArt: View {
    let granted: [Bool]
    var body: some View {
        HStack(spacing: 26) {
            tile("hand.tap.fill", "Act", granted[0])
            tile("rectangle.dashed.badge.record", "See", granted[1])
            tile("mic.fill", "Hear", granted[2])
        }
        .environment(\.colorScheme, .light)
    }

    func tile(_ icon: String, _ word: String, _ on: Bool) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 30, weight: .semibold)).foregroundStyle(paperInk)
                .frame(width: 78, height: 78)
                .background(RoundedRectangle(cornerRadius: 20).fill(paper))
                .overlay(alignment: .topTrailing) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle.dashed")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(on ? Color(nsColor: NSColor(hex: 0x137A50)) : paperInk2)
                        .background(Circle().fill(paper))
                        .offset(x: 7, y: -7)
                }
                .shadow(color: .black.opacity(0.14), radius: 10, y: 5)
            Text(word).font(.system(size: 13, weight: .bold)).foregroundStyle(paperInk)
                .padding(.horizontal, 9).frame(height: 22).background(Capsule().fill(paper.opacity(0.9)))
        }
    }
}

/// The practice directory with Hop alive, flying an arc with trail, landing
/// with a ripple, and smiling when done.
struct PracticeStage: View {
    let phase: GuidePhase
    @ViewState private var fromPoint: CGPoint = Self.rest
    @ViewState private var toPoint: CGPoint = Self.rest
    @ViewState private var flightStart: Date = .now
    @ViewState private var doneAt: Date?
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.onboardingStatic) private var isStatic

    // Stage coordinates (720 x 168): the card's search field and button
    // (header 14 + 17, gap 10, field 28 high).
    static let card = CGRect(x: 150, y: 22, width: 380, height: 126)
    static let field = CGPoint(x: 150 + 16 + 150, y: 22 + 14 + 17 + 10 + 14)
    /// Near the button's right edge, so the cursor does not hide its label.
    static let search = CGPoint(x: 150 + 16 + 230 + 8 + 66, y: 22 + 14 + 17 + 10 + 20)
    static let rest = CGPoint(x: 610, y: 116)
    static let flightDuration: Double = 0.55

    var query: String { phase.rawValue >= GuidePhase.typing.rawValue ? "Jev" : "" }
    var result: String { phase == .done ? "Results for Jev: Jev Lindqvist" : "No search yet" }

    static func target(for phase: GuidePhase) -> CGPoint {
        switch phase {
        case .idle, .asked: return rest
        case .clickField, .typing: return field
        case .pressSearch, .done: return search
        }
    }

    var target: CGPoint { Self.target(for: phase) }

    var buddy: BuddyState {
        switch phase {
        case .idle: return .idle
        case .asked: return .thinking
        case .clickField, .typing, .pressSearch: return .working
        case .done: return .done
        }
    }

    static func arcPoint(from: CGPoint, to: CGPoint, progress raw: Double) -> CGPoint {
        let p = min(1, max(0, raw))
        let eased = 1 - pow(1 - p, 3)
        let dist = hypot(to.x - from.x, to.y - from.y)
        let lift = min(dist * 0.28, 42)
        let mid = CGPoint(x: (from.x + to.x) / 2, y: min(from.y, to.y) - lift)
        let u = 1 - eased
        return CGPoint(
            x: u * u * from.x + 2 * u * eased * mid.x + eased * eased * to.x,
            y: u * u * from.y + 2 * u * eased * mid.y + eased * eased * to.y
        )
    }

    var body: some View {
        let noMotion = isStatic || reduce || Theme.Motion.reduce
        ZStack(alignment: .topLeading) {
            Color.clear
            cardView
            if phase == .asked {
                Text("\u{201C}Search the directory for Jev\u{201D}")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(paperInk)
                    .padding(.horizontal, 12).frame(height: 32)
                    .background(Capsule().fill(paper))
                    .shadow(color: .black.opacity(0.14), radius: 8, y: 4)
                    .fixedSize()
                    .offset(x: 470, y: 64)
            }
            if noMotion {
                hopLayer(pos: target, progress: 1, elapsed: 0, burstAge: nil, animate: false)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 60)) { ctx in
                    let elapsed = max(0, ctx.date.timeIntervalSince(flightStart))
                    let moving = hypot(toPoint.x - fromPoint.x, toPoint.y - fromPoint.y) > 2
                    let progress = moving ? min(1, elapsed / Self.flightDuration) : 1
                    let pos = moving ? Self.arcPoint(from: fromPoint, to: toPoint, progress: progress) : toPoint
                    let breath = (1 - cos(2 * .pi * ctx.date.timeIntervalSinceReferenceDate / 3.6)) / 2
                    let bob = phase == .idle ? 3.5 * sin(2 * .pi * ctx.date.timeIntervalSinceReferenceDate / 3.2) : 0
                    let burstAge = doneAt.map { ctx.date.timeIntervalSince($0) }
                    hopLayer(
                        pos: CGPoint(x: pos.x, y: pos.y + bob),
                        progress: progress,
                        elapsed: elapsed,
                        burstAge: burstAge,
                        animate: true,
                        breath: breath,
                        time: ctx.date.timeIntervalSinceReferenceDate
                    )
                }
            }
        }
        .frame(width: 720, height: OnboardingView.practiceHeight)
        .environment(\.colorScheme, .light)
        .onAppear {
            fromPoint = target
            toPoint = target
            flightStart = .now
            doneAt = phase == .done ? .now : nil
        }
        .onChange(of: phase) { _, next in
            let now = Date.now
            let elapsed = max(0, now.timeIntervalSince(flightStart))
            let progress = min(1, elapsed / Self.flightDuration)
            fromPoint = Self.arcPoint(from: fromPoint, to: toPoint, progress: progress)
            toPoint = Self.target(for: next)
            flightStart = now
            doneAt = next == .done ? now.addingTimeInterval(hypot(toPoint.x - fromPoint.x, toPoint.y - fromPoint.y) > 2 ? Self.flightDuration : 0) : nil
        }
    }

    private var cardView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                ForEach([0xFF5F57, 0xFEBC2E, 0x28C840] as [UInt32], id: \.self) {
                    Circle().fill(Color(nsColor: NSColor(hex: $0))).frame(width: 9, height: 9)
                }
                Text("Practice: Directory").font(.system(size: 13, weight: .semibold)).foregroundStyle(paperInk).padding(.leading, 8)
            }
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(paperInk2)
                    Text(query.isEmpty ? "Search people" : query).font(.system(size: 13))
                        .foregroundStyle(query.isEmpty ? paperInk2 : paperInk)
                    Spacer()
                }
                .padding(.horizontal, 9).frame(width: 230, height: 28)
                .background(RoundedRectangle(cornerRadius: 7).fill(paper))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(phase == .clickField || phase == .typing ? orange : paperLine,
                                                                  lineWidth: phase == .clickField || phase == .typing ? 2 : 1))
                Text("Search").font(.system(size: 13, weight: .semibold)).foregroundStyle(paperInk)
                    .frame(width: 76, height: 28)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: NSColor(hex: 0xEEF0F3))))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(phase == .pressSearch ? orange : paperLine,
                                                                      lineWidth: phase == .pressSearch ? 2 : 1))
            }
            HStack(spacing: 6) {
                if phase == .done {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(nsColor: NSColor(hex: 0x137A50)))
                }
                Text(result).font(.system(size: 12, design: .monospaced)).foregroundStyle(paperInk2)
            }
        }
        .padding(.horizontal, 16).padding(.top, 14)
        .frame(width: Self.card.width, height: Self.card.height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(paper))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 10)
        .offset(x: Self.card.minX, y: Self.card.minY)
    }

    @ViewBuilder
    private func hopLayer(
        pos: CGPoint,
        progress: Double,
        elapsed: Double,
        burstAge: Double?,
        animate: Bool,
        breath: Double = 0,
        time: Double = 0
    ) -> some View {
        let gazeTarget = phase == .pressSearch || phase == .done ? Self.search : Self.field
        let dx = gazeTarget.x - pos.x
        let dy = gazeTarget.y - pos.y
        let dist = max(1, hypot(dx, dy))
        let nudgeX = animate ? (dx / dist) * 2.5 : 0
        let nudgeY = animate ? (dy / dist) * 1.5 : 0
        let liftY: CGFloat = buddy == .working ? -26 : 0

        if animate && progress > 0 && progress < 1 {
            ForEach(1..<6, id: \.self) { idx in
                let trailP = max(0, progress - Double(idx) * 0.085)
                let tp = Self.arcPoint(from: fromPoint, to: toPoint, progress: trailP)
                let alpha = (1 - Double(idx) / 6.0) * 0.42
                let d = max(3, CGFloat(10 - Double(idx) * 1.4))
                Circle()
                    .fill(Color(nsColor: NSColor(hex: 0x5266B0)).opacity(alpha))
                    .frame(width: d, height: d)
                    .position(x: tp.x, y: tp.y + liftY)
            }
        }

        if animate && phase != .idle && progress >= 1 {
            let rippleAge = elapsed - Self.flightDuration
            if rippleAge >= 0 && rippleAge < 0.55 {
                let k = rippleAge / 0.55
                Circle()
                    .stroke(phase == .done ? Color(nsColor: NSColor(hex: 0x137A50)) : Color(nsColor: NSColor(hex: 0x5266B0)), lineWidth: 1.8)
                    .frame(width: 22, height: 22)
                    .scaleEffect(1 + 1.4 * (1 - pow(1 - k, 3)))
                    .opacity(0.65 * (1 - k))
                    .position(x: toPoint.x, y: toPoint.y)
            }
        }

        BuddyView(state: buddy, time: time, breath: breath, burst: burstAge)
            .position(x: pos.x + nudgeX, y: pos.y + liftY + nudgeY)

        if phase.running && phase != .asked {
            Text(phase.caption).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 10).frame(height: 26)
                .background(Capsule().fill(orange))
                .fixedSize()
                .offset(x: pos.x + 28, y: pos.y + 18)
        }
    }
}
