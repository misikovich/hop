import AppKit
import FreefallCore
import SwiftUI

/// Sizes shared by the renderer and the click test, so a click lands on what
/// is drawn.
enum DrawMetrics {
    static let labelFont = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
    static let textFont = NSFont.systemFont(ofSize: 15, weight: .semibold)
    static let cardFont = NSFont.systemFont(ofSize: 12.5, weight: .regular)
    static let badge: CGFloat = 26
    static let close: CGFloat = 18
    static let cardWidth: CGFloat = 260
    static let answerWidth: CGFloat = 340
    static let answerMaxHeight: CGFloat = 260
    /// The Freefall mark (an "F" disc) that starts every label, pill and text,
    /// so no drawn word passes for the system's or another app's. Its width
    /// with the gap after it.
    static let mark: CGFloat = 14
    static let markSpan: CGFloat = 18
    /// The "Freefall" header line on note and answer cards.
    static let cardHeader: CGFloat = 20

    static func textSize(_ s: String, font: NSFont, width: CGFloat = 1000) -> CGSize {
        let r = (s as NSString).boundingRect(with: CGSize(width: width, height: 2000),
                                             options: [.usesLineFragmentOrigin, .usesFontLeading],
                                             attributes: [.font: font])
        return CGSize(width: ceil(r.width), height: ceil(r.height))
    }

    /// A label pill's frame, its top centred under `anchor` (global points).
    static func labelRect(_ text: String, icon: String?, at anchor: CGPoint) -> CGRect {
        let t = textSize(text, font: labelFont, width: 280)
        let w = t.width + 20 + markSpan + (icon == nil ? 0 : 18), h = max(22, t.height + 8)
        return CGRect(x: anchor.x - w / 2, y: anchor.y, width: w, height: h)
    }

    /// Where a shape's label goes (the pill's top centre): beside the shape
    /// when there is room on the display, else under it, else over it. Beside
    /// covers the least of the app: lists and forms run down, not across.
    static func labelAnchor(for item: DrawItem, bounds: CGRect?) -> CGPoint {
        let p = item.place
        let icon = item.spec.shape == .step ? item.spec.icon : nil
        let size = labelRect(item.spec.text ?? "", icon: icon, at: .zero).size
        switch item.spec.shape {
        case .arrow, .line:
            let a = p.points.first ?? p.anchor, b = p.points.last ?? p.anchor
            // At the tail, away from the head.
            let up = a.y <= b.y
            return CGPoint(x: a.x, y: up ? a.y - size.height - 8 : a.y + 8)
        case .step:
            // Left of the badge (the margin, or outside the window), else right of it.
            let left = CGPoint(x: p.anchor.x - DrawMetrics.badge / 2 - 6 - size.width / 2, y: p.anchor.y - size.height / 2)
            if bounds.map({ left.x - size.width / 2 >= $0.minX + 8 }) ?? true { return left }
            return CGPoint(x: p.anchor.x + DrawMetrics.badge / 2 + 6 + size.width / 2, y: p.anchor.y - size.height / 2)
        default:
            let side = CGPoint(x: p.rect.maxX + 10 + size.width / 2, y: p.rect.midY - size.height / 2)
            if bounds.map({ side.x + size.width / 2 <= $0.maxX - 8 }) ?? true { return side }
            let below = CGPoint(x: p.rect.midX, y: p.rect.maxY + 8)
            if let b = bounds, below.y + size.height + 8 > b.maxY { return CGPoint(x: p.rect.midX, y: p.rect.minY - size.height - 8) }
            return below
        }
    }

    static func cardSize(_ text: String, icon: String?) -> CGSize {
        // Padding 14 + 14 and a little slack (SwiftUI wraps a few points
        // earlier than NSString measures); the icon sits in the header.
        let extra: CGFloat = 28 + 8
        let t = textSize(text, font: cardFont, width: cardWidth - extra)
        return CGSize(width: min(cardWidth + 20, max(120, t.width + extra)), height: t.height + 22 + cardHeader)
    }

    static func answerEstimate(_ text: String) -> CGSize {
        let font = NSFont.systemFont(ofSize: 13)
        let single = textSize(text, font: font, width: answerWidth - 28)
        let width = min(answerWidth, max(240, single.width + 36))
        let measured = textSize(text, font: font, width: width - 28)
        return CGSize(width: width, height: min(answerMaxHeight, measured.height + 52 + 6 * CGFloat(text.filter { $0 == "\n" }.count)))
    }

    /// Where a card or the answer sits, in global points.
    static func cardRect(for item: DrawItem, bounds: CGRect, pointer: CGPoint,
                         companionAnchor: CGPoint? = nil, pillBottomY: CGFloat? = nil) -> CGRect {
        let text = item.spec.text ?? ""
        if item.spec.shape == .answer {
            let size = answerEstimate(text)
            let isUnanchored = item.spec.nums.isEmpty && item.spec.element == nil
            if isUnanchored {
                let onBounds = companionAnchor.map { bounds.contains($0) } ?? false
                let anchorX = onBounds ? companionAnchor!.x : bounds.midX
                let minX = bounds.minX + 16
                let maxX = max(minX, bounds.maxX - 16 - size.width)
                let x = min(max(anchorX - size.width / 2, minX), maxX)
                let baseTop: CGFloat
                if onBounds, let a = companionAnchor {
                    baseTop = max(a.y + 32, (pillBottomY ?? 0) + 10)
                } else {
                    baseTop = bounds.minY + 40
                }
                let minY = bounds.minY + 24
                let maxY = max(minY, bounds.maxY - 16 - size.height)
                let y = min(max(baseTop, minY), maxY)
                return CGRect(x: x, y: y, width: size.width, height: size.height)
            }
            let target: CGRect = item.onElement ? item.place.rect : CGRect(origin: item.place.anchor, size: .zero)
            return OverlayGeometry.placeCard(size: size, near: target, pointer: pointer, in: bounds)
        }
        let size = cardSize(text, icon: item.spec.icon)
        let a = item.place.anchor
        return OverlayGeometry.placeCard(size: size, near: CGRect(origin: a, size: .zero).insetBy(dx: -1, dy: -1),
                                         pointer: pointer, in: bounds, margin: 8, topInset: 8)
    }

    /// The close button of a drawing: its top-right corner.
    static func closeRect(for item: DrawItem) -> CGRect {
        let p = item.place
        let corner: CGPoint
        switch item.spec.shape {
        case .arrow, .line:
            corner = p.points.first ?? p.anchor
        case .step:
            corner = CGPoint(x: p.anchor.x + 14, y: p.anchor.y - 14)
        case .label:
            let r = labelRect(item.spec.text ?? "", icon: item.spec.icon, at: p.anchor)
            corner = CGPoint(x: r.maxX, y: r.minY)
        case .text:
            let s = textSize(item.spec.text ?? "", font: textFont)
            corner = CGPoint(x: p.anchor.x + markSpan + s.width, y: p.anchor.y - s.height / 2)
        default:
            corner = CGPoint(x: p.rect.maxX, y: p.rect.minY)
        }
        return CGRect(x: corner.x - close / 2, y: corner.y - close / 2, width: close, height: close)
    }
}

extension DrawItem {
    var color: Color {
        if let c = DrawColor.rgba(spec.color) { return Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a) }
        return Theme.Palette.canopy
    }

    var lineWidth: CGFloat {
        if let w = spec.width { return CGFloat(w) }
        switch spec.shape {
        case .marker: return 16
        case .arrow: return 3.5
        case .stroke, .pen: return 3.5
        default: return 3
        }
    }

    /// The stroked path of a shape (global points), nil for badges, text and cards.
    var path: Path? {
        let p = place
        switch spec.shape {
        case .box, .highlight:
            return Path(roundedRect: p.rect, cornerRadius: min(8, min(p.rect.width, p.rect.height) / 3))
        case .circle, .ellipse:
            // Start at the top so the pen draws it the way a hand would.
            var path = Path()
            let c = CGPoint(x: p.rect.midX, y: p.rect.midY), rx = p.rect.width / 2, ry = p.rect.height / 2
            let n = 72
            for i in 0...n {
                let a = CGFloat(-Double.pi / 2 + 2 * Double.pi * Double(i) / Double(n))
                let q = CGPoint(x: c.x + rx * cos(a), y: c.y + ry * sin(a))
                if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
            }
            path.closeSubpath()
            return path
        case .line:
            guard let a = p.points.first, let b = p.points.last else { return nil }
            var path = Path()
            path.move(to: a)
            path.addLine(to: b)
            return path
        case .arrow:
            guard let a = p.points.first, let b = p.points.last else { return nil }
            var path = Path()
            path.move(to: a)
            if let c = DrawGeometry.arrowControl(from: a, to: b, straight: spec.straight) {
                path.addQuadCurve(to: b, control: c)
            } else {
                path.addLine(to: b)
            }
            return path
        case .stroke, .pen, .marker:
            guard let first = p.points.first else { return nil }
            var path = Path()
            path.move(to: first)
            for s in Smooth.segments(p.points) { path.addCurve(to: s.end, control1: s.c1, control2: s.c2) }
            return path
        case .erase, .step, .label, .card, .text, .answer:
            return nil
        }
    }

    var isCard: Bool { spec.shape == .card || spec.shape == .answer }
}

/// Every drawing on one display, at one moment. Pure: the live overlay and
/// the screenshot tool render the same view.
struct DrawLayerContent: View {
    let items: [DrawItem]
    let time: Double
    /// The display, in global points.
    let bounds: CGRect
    var hover: String?
    var pointer: CGPoint = .zero
    var companionAnchor: CGPoint? = nil
    var companionPillBottomY: CGFloat? = nil
    var reduceMotion = Theme.Motion.reduce
    var onDismiss: (String) -> Void = { _ in }
    var onCardFrame: (String, CGRect) -> Void = { _, _ in }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            Canvas { ctx, _ in
                ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
                for item in items where !item.isCard {
                    DrawRenderer.draw(item, in: &ctx, time: time, bounds: bounds, hover: hover == item.id, reduce: reduceMotion)
                }
                for item in items where item.isCard && (item.spec.element != nil || !item.spec.nums.isEmpty) {
                    DrawRenderer.connector(item, card: DrawMetrics.cardRect(for: item, bounds: bounds, pointer: pointer,
                                                                            companionAnchor: companionAnchor,
                                                                            pillBottomY: companionPillBottomY),
                                           in: &ctx, time: time)
                }
            }
            .allowsHitTesting(false)
            ForEach(items.filter(\.isCard)) { item in
                let r = DrawMetrics.cardRect(for: item, bounds: bounds, pointer: pointer,
                                             companionAnchor: companionAnchor,
                                             pillBottomY: companionPillBottomY)
                let k = item.progress(at: time, reduceMotion: reduceMotion)
                let unanchoredAnswer = item.spec.shape == .answer && item.spec.nums.isEmpty && item.spec.element == nil
                let eased = reduceMotion ? 1.0 : 1.0 - pow(1.0 - k, 3)
                Group {
                    if item.spec.shape == .answer {
                        AnswerCard(text: item.spec.text ?? "", icon: item.spec.icon, accent: item.color,
                                   width: r.width, onClose: { onDismiss(item.id) })
                    } else {
                        NoteCard(text: item.spec.text ?? "", icon: item.spec.icon, accent: item.color,
                                 onClose: { onDismiss(item.id) })
                            .frame(width: r.width, alignment: .leading)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .opacity(item.opacity(at: time) * eased)
                .scaleEffect(reduceMotion ? 1 : (unanchoredAnswer ? 0.90 + 0.10 * eased : 0.96 + 0.04 * k),
                             anchor: unanchoredAnswer ? .top : .topLeading)
                .modifier(CardFrameReporter { frame in
                    onCardFrame(item.id, frame.offsetBy(dx: bounds.minX, dy: bounds.minY))
                })
                .offset(x: r.minX - bounds.minX,
                        y: r.minY - bounds.minY + (reduceMotion || !unanchoredAnswer ? 0 : -10 * (1 - eased)))
                .animation(Theme.Motion.buddy, value: r.minY)
            }
        }
        .coordinateSpace(name: "draw")
        .frame(width: bounds.width, height: bounds.height, alignment: .topLeading)
    }
}

enum DrawRenderer {
    static func draw(_ item: DrawItem, in ctx: inout GraphicsContext, time: Double, bounds: CGRect, hover: Bool, reduce: Bool) {
        let alpha = item.opacity(at: time)
        guard alpha > 0.001 else { return }
        var c = ctx
        c.opacity = alpha
        let k = item.progress(at: time, reduceMotion: reduce)
        let color = item.color
        let w = item.lineWidth
        switch item.spec.shape {
        case .step:
            badge(item, in: &c, progress: k, reduce: reduce, bounds: bounds)
        case .label:
            pill(item.spec.text ?? "", icon: item.spec.icon, at: item.place.anchor, color: color, in: &c)
        case .text:
            text(item.spec.text ?? "", at: item.place.anchor, color: color, in: &c)
        default:
            guard let full = item.path else { break }
            let path = k < 1 ? full.trimmedPath(from: 0, to: k) : full
            if item.spec.shape == .marker {
                c.stroke(path, with: .color(color.opacity(0.38)), style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round))
                break
            }
            // Soft glow, a dark halo for light backgrounds, then the ink.
            c.drawLayer { l in
                l.addFilter(.blur(radius: 5))
                l.stroke(path, with: .color(color.opacity(0.55)), style: StrokeStyle(lineWidth: w + 5, lineCap: .round, lineJoin: .round))
            }
            c.stroke(path, with: .color(.black.opacity(0.28)), style: StrokeStyle(lineWidth: w + 2.5, lineCap: .round, lineJoin: .round))
            c.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round))
            if (item.spec.shape == .box || item.spec.shape == .highlight), k >= 1 {
                c.fill(full, with: .color(color.opacity(0.08)))
            }
            if item.spec.shape == .arrow, k > 0.8, let a = item.place.points.first, let b = item.place.points.last {
                var h = c
                h.opacity = alpha * min(1, (k - 0.8) / 0.2)
                head(from: a, to: b, straight: item.spec.straight, width: w, color: color, in: &h)
            }
            if let label = item.spec.text, !label.isEmpty, k > 0.6 {
                var l = c
                l.opacity = alpha * min(1, (k - 0.6) / 0.4)
                pill(label, icon: nil, at: DrawMetrics.labelAnchor(for: item, bounds: bounds), color: color, in: &l)
            }
        }
        if hover { closeButton(DrawMetrics.closeRect(for: item), in: &ctx) }
    }

    static func head(from a: CGPoint, to b: CGPoint, straight: Bool, width: CGFloat, color: Color, in c: inout GraphicsContext) {
        let control = DrawGeometry.arrowControl(from: a, to: b, straight: straight)
        let angle = DrawGeometry.headAngle(from: a, to: b, control: control)
        let size = 11 + Double(width) * 1.6
        let (l, r) = DrawGeometry.headCorners(tip: b, angle: angle, size: size)
        var tip = Path()
        tip.move(to: b)
        tip.addLine(to: l)
        tip.addLine(to: r)
        tip.closeSubpath()
        c.stroke(tip, with: .color(.black.opacity(0.28)), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
        c.fill(tip, with: .color(color))
    }

    static func pill(_ text: String, icon: String?, at anchor: CGPoint, color: Color, in c: inout GraphicsContext) {
        guard !text.isEmpty else { return }
        let r = DrawMetrics.labelRect(text, icon: icon, at: anchor)
        let shape = Path(roundedRect: r, cornerRadius: r.height / 2)
        c.drawLayer { l in
            l.addFilter(.shadow(color: .black.opacity(0.25), radius: 4, y: 2))
            l.fill(shape, with: .color(color))
        }
        c.stroke(shape, with: .color(.white.opacity(0.85)), lineWidth: 1)
        var x = r.minX + 8
        mark(at: CGPoint(x: x + DrawMetrics.mark / 2, y: r.midY), disc: .white, ink: color, in: &c)
        x += DrawMetrics.markSpan + 2
        if let icon {
            var img = c.resolve(Image(systemName: icon))
            img.shading = .color(.white)
            c.draw(img, in: CGRect(x: x, y: r.midY - 7, width: 14, height: 14))
            x += 18
        }
        let t = c.resolve(Text(text).font(Font(DrawMetrics.labelFont)).foregroundColor(.white))
        c.draw(t, at: CGPoint(x: x, y: r.midY), anchor: .leading)
    }

    static func text(_ s: String, at p: CGPoint, color: Color, in c: inout GraphicsContext) {
        mark(at: CGPoint(x: p.x + DrawMetrics.mark / 2, y: p.y), disc: color, ink: .white, in: &c)
        var l = c
        l.addFilter(.shadow(color: .black.opacity(0.55), radius: 2))
        l.draw(l.resolve(Text(s).font(Font(DrawMetrics.textFont)).foregroundColor(color)),
               at: CGPoint(x: p.x + DrawMetrics.markSpan, y: p.y), anchor: .leading)
    }

    /// The Freefall mark: a small disc with an "F", the same on every drawn word.
    static func mark(at p: CGPoint, disc: Color, ink: Color, in c: inout GraphicsContext) {
        let d = DrawMetrics.mark
        let r = CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)
        c.fill(Path(ellipseIn: r), with: .color(disc))
        let f = c.resolve(Text("F").font(.system(size: 9.5, weight: .heavy, design: .rounded)).foregroundColor(ink))
        c.draw(f, at: p)
    }

    static func badge(_ item: DrawItem, in c: inout GraphicsContext, progress k: Double, reduce: Bool, bounds: CGRect? = nil) {
        let p = item.place.anchor
        // A small pop: 0.6 -> 1.08 -> 1.
        let s = reduce ? 1 : (k < 0.7 ? 0.6 + 0.48 * k / 0.7 : 1.08 - 0.08 * (k - 0.7) / 0.3)
        let d = DrawMetrics.badge * s
        let r = CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)
        c.drawLayer { l in
            l.addFilter(.shadow(color: .black.opacity(0.3), radius: 4, y: 2))
            l.fill(Path(ellipseIn: r), with: .color(item.color))
        }
        c.stroke(Path(ellipseIn: r), with: .color(.white), lineWidth: 2)
        let n = c.resolve(Text("\(item.spec.step ?? 1)").font(.system(size: 13 * s, weight: .bold, design: .rounded)).foregroundColor(.white))
        c.draw(n, at: p)
        if let label = item.spec.text, !label.isEmpty, k > 0.5 {
            let a = DrawMetrics.labelAnchor(for: item, bounds: bounds)
            pill(label, icon: item.spec.icon, at: a, color: item.color, in: &c)
        }
    }

    static func closeButton(_ r: CGRect, in c: inout GraphicsContext) {
        c.drawLayer { l in
            l.addFilter(.shadow(color: .black.opacity(0.3), radius: 3, y: 1))
            l.fill(Path(ellipseIn: r), with: .color(Color(nsColor: .windowBackgroundColor).opacity(0.95)))
        }
        c.stroke(Path(ellipseIn: r), with: .color(.primary.opacity(0.15)), lineWidth: 0.5)
        var x = Path()
        let i = r.insetBy(dx: 5.5, dy: 5.5)
        x.move(to: CGPoint(x: i.minX, y: i.minY))
        x.addLine(to: CGPoint(x: i.maxX, y: i.maxY))
        x.move(to: CGPoint(x: i.maxX, y: i.minY))
        x.addLine(to: CGPoint(x: i.minX, y: i.maxY))
        c.stroke(x, with: .color(.primary.opacity(0.8)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
    }

    /// A thin dashed line from a card to what it is about.
    static func connector(_ item: DrawItem, card: CGRect, in c: inout GraphicsContext, time: Double) {
        let target = item.onElement ? item.place.rect : CGRect(origin: item.place.anchor, size: .zero)
        let from = DrawGeometry.edgePoint(of: card, from: CGPoint(x: target.midX, y: target.midY),
                                          center: CGPoint(x: card.midX, y: card.midY))
        let to = DrawGeometry.edgePoint(of: target.insetBy(dx: -4, dy: -4), from: from,
                                        center: CGPoint(x: target.midX, y: target.midY))
        guard hypot(to.x - from.x, to.y - from.y) > 12 else { return }
        var path = Path()
        path.move(to: from)
        path.addLine(to: to)
        var l = c
        l.opacity = item.opacity(at: time) * 0.8
        l.stroke(path, with: .color(item.color), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [4, 4]))
        l.fill(Path(ellipseIn: CGRect(x: to.x - 3, y: to.y - 3, width: 6, height: 6)), with: .color(item.color))
    }
}

/// Reports the unscaled card frame in the `draw` coordinate space (with macOS 14 fallback).
private struct CardFrameReporter: ViewModifier {
    let onFrame: (CGRect) -> Void

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("draw")) }) { _, frame in
                onFrame(frame)
            }
        } else {
            content.background(GeometryReader { g in
                Color.clear
                    .onAppear { onFrame(g.frame(in: .named("draw"))) }
                    .onChange(of: g.frame(in: .named("draw"))) { _, frame in
                        onFrame(frame)
                    }
            })
        }
    }
}

/// A small capsule button on the answer or note card.
struct CardButton: View {
    let title: String?
    let symbol: String
    let help: String
    var compact = false
    let action: () -> Void
    @ViewState private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: compact ? 9 : 10, weight: .bold))
                if let title { Text(title).font(Theme.Typography.caption) }
            }
            .foregroundStyle(Theme.Palette.ink2)
            .padding(.horizontal, title == nil ? (compact ? 4 : 6) : 8)
            .frame(height: compact ? 16 : 22)
            .background(Capsule().fill(Theme.Palette.ink.opacity(hover ? 0.12 : 0.06)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// A short glass note (`card`), headed "Freefall" like the answer card so it
/// never passes for a system alert or another app's.
struct NoteCard: View {
    let text: String
    let icon: String?
    let accent: Color
    var onClose: () -> Void = {}
    @ViewState private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon ?? "text.bubble.fill").foregroundStyle(accent).font(.system(size: 11, weight: .semibold))
                Text("Freefall").font(Theme.Typography.caption).foregroundStyle(Theme.Palette.ink2)
                Spacer(minLength: 8)
                CardButton(title: nil, symbol: "xmark", help: "Dismiss the note", compact: true, action: onClose)
                    .opacity(hover ? 1 : 0)
                    .allowsHitTesting(hover)
            }
            .frame(height: DrawMetrics.cardHeader - 4)
            Text(text).font(Font(DrawMetrics.cardFont)).foregroundStyle(Theme.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2).fill(accent).frame(width: 3).padding(.vertical, 8).padding(.leading, 4)
        }
        .floatingSurface(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .onHover { hover = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Freefall note: \(text)")
        .accessibilityAction(named: "Dismiss", onClose)
    }
}

/// The written answer: headings, steps, lists and code; scrolls when long;
/// Copy and close at the top. Dismiss via the close button or Esc.
struct AnswerCard: View {
    let text: String
    let icon: String?
    let accent: Color
    var width: CGFloat = DrawMetrics.answerWidth
    var onClose: () -> Void = {}
    @ViewState private var copied = false
    @ViewState private var copyToken = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: icon ?? "text.bubble.fill").foregroundStyle(accent).font(.system(size: 12, weight: .semibold))
                Text("Freefall").font(Theme.Typography.caption).foregroundStyle(Theme.Palette.ink2)
                Spacer()
                CardButton(title: copied ? "Copied" : "Copy", symbol: copied ? "checkmark" : "doc.on.doc", help: "Copy the answer") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(AnswerBlock.plain(text), forType: .string)
                    copied = true
                    copyToken += 1
                }
                CardButton(title: nil, symbol: "xmark", help: "Dismiss the answer (Esc)", action: onClose)
            }
            .padding(.horizontal, 14)
            .padding(.top, 9)
            .padding(.bottom, 4)
            ViewThatFits(in: .vertical) {
                blocks
                ScrollView(.vertical) { blocks }
            }
            .frame(maxHeight: DrawMetrics.answerMaxHeight - 40)
        }
        .frame(width: width, alignment: .leading)
        .floatingSurface(RoundedRectangle(cornerRadius: Theme.Radius.bubble, style: .continuous))
        .task(id: copyToken) {
            guard copyToken > 0 else { return }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !Task.isCancelled { copied = false }
        }
        // Belt and braces with attributed(): no URL ever opens from the card.
        .environment(\.openURL, OpenURLAction { _ in .discarded })
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Freefall's answer")
    }

    var blocks: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(AnswerBlock.parse(text).enumerated()), id: \.offset) { _, b in block(b) }
        }
        .textSelection(.enabled)
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func inline(_ s: String) -> Text { Text(Self.attributed(s)) }

    /// Bold, italic and code from inline markdown, never a live link: a
    /// `[text](url)` or `<url>` becomes plain text, so nothing on the card
    /// opens a page in one click past the gate (the model wrote it).
    static func attributed(_ s: String) -> AttributedString {
        var md = (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
        let linked = md.runs.filter { $0.link != nil }.map(\.range)
        for r in linked { md[r].link = nil }
        return md
    }

    @ViewBuilder func block(_ b: AnswerBlock) -> some View {
        switch b {
        case .heading(let level, let t):
            inline(t).font(.system(size: level == 1 ? 15 : 13.5, weight: .semibold)).foregroundStyle(Theme.Palette.ink)
                .padding(.top, 2)
        case .paragraph(let t):
            inline(t).font(.system(size: 13)).foregroundStyle(Theme.Palette.ink).fixedSize(horizontal: false, vertical: true)
        case .bullet(let t):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Circle().fill(accent).frame(width: 5, height: 5).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                inline(t).font(.system(size: 13)).foregroundStyle(Theme.Palette.ink).fixedSize(horizontal: false, vertical: true)
            }
        case .numbered(let n, let t):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("\(n)").font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    .frame(width: 18, height: 18).background(Circle().fill(accent))
                inline(t).font(.system(size: 13)).foregroundStyle(Theme.Palette.ink).fixedSize(horizontal: false, vertical: true)
            }
        case .code(let t):
            Text(t).font(Theme.Typography.mono).foregroundStyle(Theme.Palette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.Palette.surfaceSunken))
        case .rule:
            Divider()
        }
    }
}
