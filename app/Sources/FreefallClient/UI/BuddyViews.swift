import AppKit
import SwiftUI

/// The original Drop brand mark, used in the app chrome.
public struct DropShape: Shape {
    public init() {}
    public func path(in rect: CGRect) -> Path {
        let k = rect.width / 28
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        var path = Path()
        path.move(to: p(3, 3))
        path.addLine(to: p(18.43, 7.34))
        let c = p(16, 16)
        let a0 = atan2(7.34 - 16, 18.43 - 16)
        let a1 = atan2(18.43 - 16, 7.34 - 16)
        path.addArc(center: c, radius: 9 * k, startAngle: .radians(a0), endAngle: .radians(a1), clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// Hop is the only companion in previews and on the desktop.
public struct BuddyView: View {
    public let state: BuddyState
    public var micLevel: Double
    public var time: Double
    public var breath: Double
    public var burst: Double?
    public var errorFlash: Double
    public var statePop: Double
    fileprivate var motion: CloudMotion?
    private var size: CGFloat = 36

    public init(state: BuddyState, micLevel: Double = 0, time: Double = 0, breath: Double = 0,
                burst: Double? = nil, errorFlash: Double = 0, statePop: Double = 0) {
        self.state = state
        self.micLevel = micLevel
        self.time = time
        self.breath = breath
        self.burst = burst
        self.errorFlash = errorFlash
        self.statePop = statePop
    }

    init(pose: BuddyModel.Pose, motion: CloudMotion, state: BuddyState, micLevel: Double, burst: Double?,
         atCamera: Bool? = nil) {
        self.init(state: state, micLevel: micLevel, time: pose.time, breath: pose.breath,
                  burst: burst, errorFlash: pose.errorFlash, statePop: pose.statePop)
        self.motion = motion
        if atCamera ?? pose.atCamera { size = 44 }
    }

    public var body: some View {
        let reduce = Theme.Motion.reduce
        CloudBuddy(
            size: size,
            motion: motion ?? CloudMotion(age: time + 1, pointer: .zero, state: state, reduce: reduce),
            voice: state == .listening ? micLevel : 0,
            state: state,
            errorFlash: errorFlash,
            doneBurst: burst
        )
        .scaleEffect((1 + (reduce ? 0 : 0.035 * breath)) * (1 + (reduce ? 0 : 0.08 * statePop)))
        .accessibilityHidden(true)
    }
}

/// Shared by the live overlay and the offscreen renderer.
struct CursorLayer: View {
    let pose: BuddyModel.Pose
    let center: CGPoint
    let state: BuddyState
    var micLevel: Double = 0
    var burst: Double?
    var ripple: (point: CGPoint, age: Double)?
    var boundsSize: CGSize?

    var body: some View {
        let reduce = Theme.Motion.reduce
        ZStack {
            if !reduce, !pose.trail.isEmpty {
                trail
            }
            if !reduce, let ripple {
                let k = min(1, max(0, ripple.age / 0.6))
                Circle().stroke(Theme.Palette.cloudAccent, lineWidth: 1.5)
                    .frame(width: Theme.Buddy.diameter, height: Theme.Buddy.diameter)
                    .scaleEffect(1 + 1.35 * (1 - pow(1 - k, 3)))
                    .opacity(0.6 * (1 - k) * (1 - k))
                    .position(ripple.point)
            }
            if pose.pointing {
                // A hollow sight keeps the exact target visible.
                Circle().stroke(Theme.Palette.cloudAccent, lineWidth: 2)
                    .background(Circle().stroke(.white, lineWidth: 4))
                    .frame(width: 10, height: 10)
                    .shadow(color: .black.opacity(0.3), radius: 1, y: 1)
                    .position(center)
            }
            if !pose.atCamera, let cloud = pose.cloud {
                let cloudPos: CGPoint = {
                    let rawX = center.x + pose.shake
                    let rawY = center.y + pose.cloudOffset
                    guard let boundsSize else { return CGPoint(x: rawX, y: rawY) }
                    return OverlayPlacement.clampCenter(
                        CGPoint(x: rawX, y: rawY),
                        itemSize: CGSize(width: 36, height: 36),
                        in: boundsSize,
                        margin: OverlayPlacement.margin,
                        topInset: 24
                    )
                }()
                BuddyView(pose: pose, motion: cloud, state: state, micLevel: micLevel, burst: burst)
                    .scaleEffect(reduce ? 1 : landingScale)
                    .position(cloudPos)
            } else if pose.cloud == nil, !pose.exitAtCamera, pose.exitProgress > 0.01, let exitCloud = pose.exitCloud {
                let cloudPos: CGPoint = {
                    let rawX = center.x + pose.shake
                    let rawY = center.y + pose.cloudOffset
                    guard let boundsSize else { return CGPoint(x: rawX, y: rawY) }
                    return OverlayPlacement.clampCenter(
                        CGPoint(x: rawX, y: rawY),
                        itemSize: CGSize(width: 36, height: 36),
                        in: boundsSize,
                        margin: OverlayPlacement.margin,
                        topInset: 24
                    )
                }()
                BuddyView(pose: pose, motion: exitCloud, state: pose.exitState, micLevel: 0, burst: nil, atCamera: false)
                    .scaleEffect(reduce ? 1 : 0.72 + 0.28 * pose.exitProgress)
                    .opacity(reduce ? 0 : pose.exitProgress)
                    .position(cloudPos)
            }
        }
    }

    private var landingScale: Double {
        guard let ripple, (0..<0.25).contains(ripple.age) else { return 1 }
        let k = ripple.age / 0.25
        return 1 - 0.14 * sin(2 * .pi * k) * (1 - k) * (1 - k)
    }

    private var trail: some View {
        Canvas { context, _ in
            let dots = pose.trail
            guard let head = dots.first, let tail = dots.last else { return }
            context.translateBy(x: center.x - pose.tip.x, y: center.y - pose.tip.y)
            // Offset both sides of the path along its local normal.
            var left = [CGPoint](), right = [CGPoint]()
            for i in dots.indices {
                let a = dots[max(0, i - 1)].point
                let b = dots[min(dots.count - 1, i + 1)].point
                let dx = b.x - a.x, dy = b.y - a.y
                let r = dots[i].size / (2 * max(0.001, hypot(dx, dy)))
                let p = dots[i].point
                left.append(CGPoint(x: p.x - dy * r, y: p.y + dx * r))
                right.append(CGPoint(x: p.x + dy * r, y: p.y - dx * r))
            }
            var ribbon = Path()
            ribbon.addLines(left + right.reversed())
            ribbon.closeSubpath()
            let fade = Gradient(colors: [Theme.Palette.cloudAccent.opacity(head.alpha), Theme.Palette.cloudAccent.opacity(0)])
            context.fill(ribbon, with: .linearGradient(fade, startPoint: head.point, endPoint: tail.point))
        }
    }
}

/// Capsule under the buddy with its status and stop button.
public struct LabelPill: View {
    public let state: BuddyState
    public let text: String
    public var time: Double = 0
    public var micLevel: Double
    public var onStop: () -> Void
    /// A missing permission: clicking the label opens its System Settings page.
    public var onFix: (() -> Void)?

    public init(state: BuddyState, text: String, time: Double = 0, micLevel: Double = 0,
                onStop: @escaping () -> Void, onFix: (() -> Void)? = nil) {
        self.state = state
        self.text = text
        self.time = time
        self.micLevel = micLevel
        self.onStop = onStop
        self.onFix = onFix
    }

    public var body: some View {
        HStack(spacing: 7) {
            Group {
                if state == .listening {
                    let reduce = Theme.Motion.reduce
                    HStack(spacing: 1.5) {
                        ForEach(0..<5, id: \.self) { i in
                            let weight = 1.0 - Double(abs(2 - i)) * 0.22
                            let wave = reduce ? 0.55 : (0.35 + 0.65 * abs(sin(time * 5.6 + Double(i) * 0.85)))
                            let level = reduce ? 0.45 : max(0.18, micLevel)
                            Capsule().fill(Theme.Palette.cloudAccent)
                                .frame(width: 2.0, height: 3.0 + 11.0 * weight * wave * level)
                        }
                    }
                    .frame(height: 14)
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                } else if state == .thinking {
                    Image(systemName: "sparkles").font(.system(size: 11)).foregroundStyle(Theme.Palette.cloudAccent)
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                } else {
                    Circle().fill(state.dot).frame(width: 6, height: 6)
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }
            }
            .animation(Theme.Motion.snappy, value: state)
            if let onFix {
                Button(action: onFix) {
                    HStack(spacing: 4) {
                        labelText
                        Image(systemName: "arrow.up.forward.app").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.Palette.ink2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open System Settings")
                .accessibilityLabel("\(text). Open System Settings")
            } else {
                labelText
            }
            Button(action: onStop) {
                ZStack {
                    Circle().fill(Theme.Palette.ink.opacity(0.10))
                    RoundedRectangle(cornerRadius: 1.5).fill(Theme.Palette.ink).frame(width: 7, height: 7)
                }
                .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop task")
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: 26)
        .floatingSurface(Capsule(), material: .ultraThinMaterial)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Hop, \(text)")
        .accessibilityAction(named: "Stop task", onStop)
    }

    @ViewBuilder var labelText: some View {
        let t = Text(text).font(Theme.Typography.label).foregroundStyle(Theme.Palette.ink)
        if state == .thinking && !Theme.Motion.reduce {
            let phase = time.truncatingRemainder(dividingBy: 1.1) / 1.1
            t.overlay(
                LinearGradient(stops: [.init(color: .clear, location: max(0, phase - 0.25)),
                                       .init(color: Theme.Palette.sky, location: phase),
                                       .init(color: .clear, location: min(1, phase + 0.25))],
                               startPoint: .leading, endPoint: .trailing)
                    .mask(t)
            )
        } else {
            t.contentTransition(.interpolate)
        }
    }
}

/// Countdown ring + summary + Cancel / Now. Replaces the label pill.
public struct ConfirmPill: View {
    public let summary: String
    public let remaining: Double
    public let total: Double
    public var hovering = false
    public var onApprove: (BuddyModel.ConfirmSource) -> Void
    public var onCancel: () -> Void

    public init(summary: String, remaining: Double, total: Double, hovering: Bool = false,
                onApprove: @escaping (BuddyModel.ConfirmSource) -> Void, onCancel: @escaping () -> Void)
    {
        self.summary = summary
        self.remaining = remaining
        self.total = total
        self.hovering = hovering
        self.onApprove = onApprove
        self.onCancel = onCancel
    }

    static func cleanSummary(_ raw: String) -> String {
        raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    public var body: some View {
        let secs = Int(remaining.rounded(.up))
        let displaySummary = Self.cleanSummary(summary)
        HStack(spacing: 8) {
            ZStack {
                Circle().stroke(hovering ? Theme.Palette.hold.opacity(0.2) : Theme.Palette.ink.opacity(0.12), lineWidth: 2.2)
                Circle().trim(from: 0, to: total > 0 ? remaining / total : 0)
                    .stroke(Theme.Palette.hold, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(secs)").font(Theme.Typography.monoStrong).foregroundStyle(Theme.Palette.ink)
            }
            .frame(width: 22, height: 22)
            Text(displaySummary)
                .font(Theme.Typography.label)
                .foregroundStyle(Theme.Palette.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 280, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
            if hovering {
                Text("Paused")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.Palette.holdDeep)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Theme.Palette.hold.opacity(0.16)))
            } else {
                Text("in \(secs) s").font(Theme.Typography.callout.monospacedDigit()).foregroundStyle(Theme.Palette.ink2)
            }
            Rectangle().fill(Theme.Palette.hairlineStrong).frame(width: 0.5, height: 18)
            Button("Cancel", action: onCancel)
                .buttonStyle(PillTextButton(color: Theme.Palette.ink, filled: true))
                .keyboardShortcut(.cancelAction)
            // No Return shortcut: a Return still on its way from the agent's
            // own typed line must never approve. Esc still cancels.
            Button("Now") { onApprove(Self.buttonSource()) }
                .buttonStyle(PillTextButton(color: Theme.Palette.canopy, filled: false))
        }
        .padding(.leading, 6)
        .padding(.trailing, 6)
        .frame(height: 34)
        .floatingSurface(Capsule(), material: .ultraThinMaterial)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Hop wants to \(summary.lowercased()) in \(secs) seconds")
        .accessibilityAction(named: "Cancel", onCancel)
        .accessibilityAction(named: "Do it now") { onApprove(.accessibility) }
    }

    /// A click, or a key on the focused button (full keyboard access).
    static func buttonSource() -> BuddyModel.ConfirmSource {
        switch (NSApp as NSApplication?)?.currentEvent?.type {
        case .keyDown?, .keyUp?: return .key
        default: return .click
        }
    }
}

struct PillTextButton: ButtonStyle {
    let color: Color
    let filled: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Typography.label)
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(Capsule().fill(filled ? Theme.Palette.ink.opacity(configuration.isPressed ? 0.14 : 0.07) : .clear))
            .contentShape(Capsule())
    }
}

/// Rounded bubble with an optional tail toward the buddy (left, right, or top).
public struct BubbleShape: Shape {
    public var tailOnLeft: Bool
    public var tailOnTop: Bool
    public var showTail: Bool

    public init(tailOnLeft: Bool, tailOnTop: Bool = false, showTail: Bool = true) {
        self.tailOnLeft = tailOnLeft
        self.tailOnTop = tailOnTop
        self.showTail = showTail
    }

    public func path(in r: CGRect) -> Path {
        guard showTail else {
            return Path(roundedRect: r, cornerRadius: min(Theme.Radius.bubble, r.height / 2), style: .continuous)
        }
        if tailOnTop {
            let tail: CGFloat = 6
            let rect = CGRect(x: r.minX, y: r.minY + tail, width: r.width, height: max(0, r.height - tail))
            var p = Path(roundedRect: rect, cornerRadius: min(Theme.Radius.bubble, rect.height / 2), style: .continuous)
            let cx = r.midX
            p.move(to: CGPoint(x: cx - 6, y: rect.minY + 1))
            p.addQuadCurve(to: CGPoint(x: cx, y: r.minY), control: CGPoint(x: cx - 1.5, y: rect.minY - 2))
            p.addQuadCurve(to: CGPoint(x: cx + 6, y: rect.minY + 1), control: CGPoint(x: cx + 1.5, y: rect.minY - 2))
            return p
        }
        let tail: CGFloat = 8
        let rect = CGRect(x: tailOnLeft ? r.minX + tail : r.minX, y: r.minY, width: r.width - tail, height: r.height)
        var p = Path(roundedRect: rect, cornerRadius: min(Theme.Radius.bubble, rect.height / 2), style: .continuous)
        let cy = r.midY
        if tailOnLeft {
            p.move(to: CGPoint(x: rect.minX + 1, y: cy - 5))
            p.addQuadCurve(to: CGPoint(x: r.minX, y: cy), control: CGPoint(x: rect.minX - 2, y: cy - 1))
            p.addQuadCurve(to: CGPoint(x: rect.minX + 1, y: cy + 5), control: CGPoint(x: rect.minX - 2, y: cy + 1))
        } else {
            p.move(to: CGPoint(x: rect.maxX - 1, y: cy - 5))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: cy), control: CGPoint(x: rect.maxX + 2, y: cy - 1))
            p.addQuadCurve(to: CGPoint(x: rect.maxX - 1, y: cy + 5), control: CGPoint(x: rect.maxX + 2, y: cy + 1))
        }
        return p
    }
}

public struct SpeechBubble: View {
    public let bubble: BuddyModel.Bubble
    public let time: Double
    public let tailOnLeft: Bool
    public var tailOnTop: Bool
    public var showTail: Bool

    public init(bubble: BuddyModel.Bubble, time: Double, tailOnLeft: Bool, tailOnTop: Bool = false, showTail: Bool = true) {
        self.bubble = bubble
        self.time = time
        self.tailOnLeft = tailOnLeft
        self.tailOnTop = tailOnTop
        self.showTail = showTail
    }

    public var body: some View {
        let reduce = Theme.Motion.reduce
        let shown = String(bubble.text.prefix(bubble.visible(at: time)))
        let appear = reduce ? 1.0 : min(1.0, max(0.0, (time - bubble.start) / 0.22))
        let ease = 1.0 - pow(1.0 - appear, 3)
        let fade = bubble.opacity(at: time)
        let sideTail = showTail && !tailOnTop
        Group {
            if bubble.style == .say {
                // Reserve final text bounds from frame 1 so the material backdrop never resizes mid-type.
                ZStack(alignment: .topLeading) {
                    Text(bubble.text)
                        .font(Theme.Typography.bubble)
                        .lineLimit(8)
                        .hidden()
                    Text(shown)
                        .font(Theme.Typography.bubble)
                        .foregroundStyle(Theme.Palette.ink)
                        .lineLimit(8)
                }
            } else {
                HStack(spacing: 1) {
                    Text(shown)
                        .font(Theme.Typography.bubble)
                        .foregroundStyle(Theme.Palette.ink2)
                    if !bubble.final {
                        Rectangle().fill(Theme.Palette.canopy).frame(width: 1.5, height: 15)
                            .opacity(time.truncatingRemainder(dividingBy: 1) < 0.5 ? 1 : 0)
                    }
                }
                .lineLimit(8)
            }
        }
        .frame(maxWidth: 360, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 9 + (showTail && tailOnTop ? 6 : 0))
        .padding(.bottom, 9)
        .padding(.leading, 14 + (sideTail && tailOnLeft ? 8 : 0))
        .padding(.trailing, 14 + (sideTail && !tailOnLeft ? 8 : 0))
        .floatingSurface(BubbleShape(tailOnLeft: tailOnLeft, tailOnTop: tailOnTop, showTail: showTail), material: .regularMaterial)
        .scaleEffect(reduce ? 1 : 0.92 + 0.08 * ease, anchor: .top)
        .opacity(ease * fade)
        .offset(y: reduce ? 0 : -8 * (1 - ease) - 4 * (1 - fade))
        .accessibilityHidden(true)
    }
}
