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

extension BuddyState {
    var showsCloud: Bool { self == .listening || self == .thinking }
}

/// The center of the disk is the action point, even during breathing and flight.
public struct BuddyView: View {
    public let state: BuddyState
    public var micLevel: Double
    public var time: Double
    public var breath: Double
    public var burst: Double?
    private let cloud: CloudMotion?

    public init(state: BuddyState, micLevel: Double = 0, time: Double = 0, breath: Double = 0, burst: Double? = nil) {
        // Standalone previews have no pointer or active flight.
        let cloud = state.showsCloud ? CloudMotion(age: time + 1, pointer: .zero, reduce: Theme.Motion.reduce) : nil
        self.init(state: state, micLevel: micLevel, time: time, breath: breath, burst: burst, cloud: cloud)
    }

    fileprivate init(state: BuddyState, micLevel: Double, time: Double, breath: Double, burst: Double?, cloud: CloudMotion?) {
        self.cloud = cloud
        self.state = state
        self.micLevel = micLevel
        self.time = time
        self.breath = breath
        self.burst = burst
    }

    @ViewBuilder public var body: some View {
        if let cloud {
            CloudBuddy(size: 36, motion: cloud, voice: state == .listening ? micLevel : 0)
        } else {
            disk
        }
    }

    private var disk: some View {
        let reduce = Theme.Motion.reduce
        let contrast = Theme.Accessibility.increaseContrast
        let diameter = Theme.Buddy.diameter
        return ZStack {
            if state == .listening {
                Circle().fill(state.dot.opacity(0.12 + micLevel * 0.12))
                    .overlay(Circle().stroke(state.dot.opacity(0.4), lineWidth: 1))
                    .scaleEffect(reduce ? 1.35 : 1.18 + 0.78 * micLevel)
            }
            if let b = burst, (0..<0.6).contains(b), !reduce {
                Circle().stroke(Theme.Palette.landed, lineWidth: 1)
                    .scaleEffect(1 + 1.4 * (1 - pow(1 - b / 0.6, 3)))
                    .opacity(0.65 * (1 - b / 0.6))
            }
            Circle()
                .fill(Theme.Gradient.body(for: state))
                .overlay(Circle().strokeBorder(.white, lineWidth: contrast ? 2 : 1.5))
                .overlay(Circle().stroke(.black.opacity(contrast ? 0.8 : 0.16), lineWidth: contrast ? 1.5 : 0.5))
                .compositingGroup()
                .shadow(color: .black.opacity(0.22), radius: 1, y: 1)
                .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
            glyph
                .foregroundStyle(.white)
                .id(state == .working ? .idle : state)
                .transition(reduce ? .opacity : .scale(scale: 0.25).combined(with: .opacity))
        }
        .frame(width: diameter, height: diameter)
        .scaleEffect(1 + (reduce ? 0 : 0.035 * breath))
        .frame(width: Theme.Buddy.size, height: Theme.Buddy.size)
        .animation(.easeOut(duration: Theme.Duration.fast), value: state)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var glyph: some View {
        switch state {
        case .paused, .waiting:
            Image(systemName: "pause.fill").font(.system(size: 8, weight: .bold))
        case .error:
            Image(systemName: "exclamationmark").font(.system(size: 10, weight: .black))
        case .done:
            Image(systemName: "checkmark").font(.system(size: 9, weight: .black))
        case .listening:
            HStack(spacing: 1.5) {
                ForEach(0..<3) { i in
                    Capsule().frame(width: 1.7, height: (i == 1 ? 5 : 3) + micLevel * (i == 1 ? 5 : 3))
                }
            }
        case .thinking:
            Circle().trim(from: 0, to: 0.68)
                .stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                .frame(width: 8, height: 8)
                .rotationEffect(.degrees(Theme.Motion.reduce ? 0 : 360 * time.truncatingRemainder(dividingBy: 1)))
        case .idle, .working:
            Circle().frame(width: 5, height: 5)
        }
    }
}

/// Shared by the live overlay and the offscreen renderer. Only the disk stretches,
/// so the point of contact and the surrounding controls never shift with it.
struct CursorLayer: View {
    let pose: BuddyModel.Pose
    let center: CGPoint
    let state: BuddyState
    var micLevel: Double = 0
    var burst: Double?
    var ripple: (point: CGPoint, age: Double)?

    var body: some View {
        let reduce = Theme.Motion.reduce
        let stretch = reduce || pose.cloud != nil ? 1 : pose.scale
        let angle = stretch == 1 ? 0 : pose.tilt
        ZStack {
            if !reduce, !pose.trail.isEmpty {
                trail
            }
            if !reduce, let ripple {
                let k = min(1, max(0, ripple.age / 0.6))
                Circle().stroke(Theme.Palette.canopy, lineWidth: 1.5)
                    .frame(width: Theme.Buddy.diameter, height: Theme.Buddy.diameter)
                    .scaleEffect(1 + 1.35 * (1 - pow(1 - k, 3)))
                    .opacity(0.6 * (1 - k) * (1 - k))
                    .position(ripple.point)
            }
            BuddyView(state: state, micLevel: micLevel, time: pose.time, breath: pose.breath, burst: burst, cloud: pose.cloud)
                // Rotate into the travel axis and back to keep symbols upright.
                .rotationEffect(.degrees(-angle))
                .scaleEffect(x: stretch, y: 1 / stretch)
                .rotationEffect(.degrees(angle))
                .scaleEffect(reduce ? 1 : landingScale)
                .position(x: center.x + pose.shake, y: center.y)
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
            let fade = Gradient(colors: [Theme.Palette.canopy.opacity(head.alpha), Theme.Palette.canopy.opacity(0)])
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

    public init(state: BuddyState, text: String, time: Double = 0, micLevel: Double = 0, onStop: @escaping () -> Void) {
        self.state = state
        self.text = text
        self.time = time
        self.micLevel = micLevel
        self.onStop = onStop
    }

    public var body: some View {
        HStack(spacing: 7) {
            if state == .listening {
                let amplitude = Theme.Motion.reduce ? 3 : 1 + 3 * micLevel
                HStack(spacing: 1.5) {
                    ForEach(0..<5, id: \.self) { i in
                        let peak = CGFloat(3 - abs(2 - i))
                        Capsule().fill(Theme.Palette.cloudAccent)
                            .frame(width: 1.8, height: 2 + peak * amplitude)
                    }
                }
            } else if state == .thinking {
                Image(systemName: "sparkles").font(.system(size: 11)).foregroundStyle(Theme.Palette.cloudAccent)
            } else {
                Circle().fill(state.dot).frame(width: 6, height: 6)
            }
            labelText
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
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Freefall, \(text)")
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

    public var body: some View {
        let secs = Int(remaining.rounded(.up))
        HStack(spacing: 8) {
            ZStack {
                Circle().stroke(hovering ? Theme.Palette.hold.opacity(0.2) : Theme.Palette.ink.opacity(0.12), lineWidth: 2.2)
                Circle().trim(from: 0, to: total > 0 ? remaining / total : 0)
                    .stroke(Theme.Palette.hold, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(secs)").font(Theme.Typography.monoStrong).foregroundStyle(Theme.Palette.ink)
            }
            .frame(width: 22, height: 22)
            Text(summary).font(Theme.Typography.label).foregroundStyle(Theme.Palette.ink).lineLimit(1)
            Text("in \(secs) s").font(Theme.Typography.callout.monospacedDigit()).foregroundStyle(Theme.Palette.ink2)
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
        .accessibilityLabel("Freefall wants to \(summary.lowercased()) in \(secs) seconds")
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

/// Rounded bubble with a tail toward the buddy.
public struct BubbleShape: Shape {
    public var tailOnLeft: Bool
    public func path(in r: CGRect) -> Path {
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

    public var body: some View {
        let shown = String(bubble.text.prefix(bubble.visible(at: time)))
        HStack(spacing: 1) {
            Text(shown)
                .font(Theme.Typography.bubble)
                .foregroundStyle(bubble.style == .transcript ? Theme.Palette.ink2 : Theme.Palette.ink)
            if bubble.style == .transcript {
                Rectangle().fill(Theme.Palette.canopy).frame(width: 1.5, height: 15)
                    .opacity(time.truncatingRemainder(dividingBy: 1) < 0.5 ? 1 : 0)
            }
        }
        .lineLimit(4)
        .frame(maxWidth: 240 - 24, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 9)
        .padding(.leading, 12 + (tailOnLeft ? 8 : 0))
        .padding(.trailing, 12 + (tailOnLeft ? 0 : 8))
        .floatingSurface(BubbleShape(tailOnLeft: tailOnLeft), material: .regularMaterial)
        .opacity(bubble.opacity(at: time))
        .offset(y: -4 * (1 - bubble.opacity(at: time)))
        .accessibilityHidden(true)
    }
}
