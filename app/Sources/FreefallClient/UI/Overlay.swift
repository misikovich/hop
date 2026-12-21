import AppKit
import SwiftUI

/// Transparent panel covering one screen at screen-saver level. Click-through
/// everywhere except over a pill (stop, cancel, now): `OverlayController`
/// turns mouse events on only while the pointer is over one. Never activates
/// Freefall. `sharingType = .none` keeps it out of ScreenCaptureKit unless the
/// user lets the model see Freefall.
final class OverlayPanel: NSPanel {
    let displayID: CGDirectDisplayID

    init(screen: NSScreen, displayID: CGDirectDisplayID) {
        self.displayID = displayID
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        sharingType = .none
        setFrame(screen.frame, display: false)
    }
    /// Drive mode lets clicks through this window only while it ignores mouse events.
    override var ignoresMouseEvents: Bool {
        didSet { OwnWindows.set(windowNumber, ignoresMouseEvents: ignoresMouseEvents) }
    }
    override var canBecomeKey: Bool { true }  // Esc on the confirmation pill
    override var canBecomeMain: Bool { false }

    /// Input Freefall posted itself never reaches the pill: the agent cannot
    /// answer its own question.
    override func sendEvent(_ event: NSEvent) {
        if Self.dropsInjected(event.type, event.cgEvent) { return }
        super.sendEvent(event)
    }

    static let inputTypes: Set<NSEvent.EventType> = [
        .keyDown, .keyUp, .flagsChanged, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
        .otherMouseDown, .otherMouseUp,
    ]

    static func dropsInjected(_ type: NSEvent.EventType, _ event: CGEvent?) -> Bool {
        inputTypes.contains(type) && InjectedInput.isOurs(event)
    }
}

struct PillFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .null
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let n = nextValue()
        if !n.isNull { value = n }
    }
}

/// Pure geometry helpers for clamping the buddy, bubble, and pill within a display.
enum OverlayPlacement {
    static let margin: CGFloat = 16

    static func clampCenter(_ point: CGPoint, itemSize: CGSize, in bounds: CGSize,
                            margin: CGFloat = OverlayPlacement.margin, topInset: CGFloat = 24) -> CGPoint {
        let halfW = itemSize.width / 2
        let halfH = itemSize.height / 2
        let minX = min(bounds.width / 2, margin + halfW)
        let maxX = max(bounds.width / 2, bounds.width - margin - halfW)
        let minY = min(bounds.height / 2, max(margin, topInset) + halfH)
        let maxY = max(bounds.height / 2, bounds.height - margin - halfH)
        return CGPoint(x: min(max(point.x, minX), maxX),
                       y: min(max(point.y, minY), maxY))
    }

    static func pillAnchor(companion: CGPoint, tip: CGPoint, pointing: Bool, confirmActive: Bool) -> CGPoint {
        (confirmActive && pointing) ? tip : companion
    }

    static func pillCenter(anchor: CGPoint, atCamera: Bool, pillSize: CGSize, in bounds: CGSize,
                           margin: CGFloat = OverlayPlacement.margin, topInset: CGFloat = 24) -> CGPoint {
        let gap: CGFloat = atCamera ? 32 : 26
        let raw = CGPoint(x: anchor.x, y: anchor.y + gap + pillSize.height / 2)
        return clampCenter(raw, itemSize: pillSize, in: bounds, margin: margin, topInset: topInset)
    }

    static func bubbleCenter(companion: CGPoint, atCamera: Bool, pillUnderCompanion: Bool,
                             pillCenter: CGPoint?, pillSize: CGSize, bubbleSize: CGSize, in bounds: CGSize,
                             margin: CGFloat = OverlayPlacement.margin, topInset: CGFloat = 24) -> CGPoint {
        let cloudHalf: CGFloat = atCamera ? 22 : 18
        let gap: CGFloat = 10
        let belowTop: CGFloat
        if pillUnderCompanion, let pc = pillCenter {
            belowTop = max(companion.y + cloudHalf + gap, pc.y + pillSize.height / 2 + gap)
        } else {
            belowTop = companion.y + cloudHalf + gap
        }
        let maxBottom = bounds.height - margin
        let rawY: CGFloat
        if belowTop + bubbleSize.height > maxBottom, companion.y - cloudHalf - gap - bubbleSize.height >= max(margin, topInset) {
            rawY = companion.y - cloudHalf - gap - bubbleSize.height / 2
        } else {
            rawY = belowTop + bubbleSize.height / 2
        }
        return clampCenter(CGPoint(x: companion.x, y: rawY), itemSize: bubbleSize, in: bounds, margin: margin, topInset: topInset)
    }

    static func clampedCloudY(tipY: CGFloat, offset: CGFloat, radius: CGFloat = 18,
                              margin: CGFloat = OverlayPlacement.margin, topInset: CGFloat = 24) -> CGFloat {
        max(max(margin, topInset) + radius, tipY + offset)
    }
}

/// Measure the stack and the bubble together. Feeding sizes back through
/// preferences puts placement one transaction behind a growing card.
private struct CompanionLayout: Layout {
    struct IsBubble: LayoutValueKey { static let defaultValue = false }

    let companion: CGPoint
    let atCamera: Bool
    let anchor: CGPoint
    let pillAtCamera: Bool
    let pillUnderCompanion: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let pill = subviews.first { !$0[IsBubble.self] }
        let stackSize = pill?.sizeThatFits(.unspecified) ?? .zero
        let center = OverlayPlacement.pillCenter(anchor: anchor, atCamera: pillAtCamera,
                                                 pillSize: stackSize, in: bounds.size)
        func place(_ view: LayoutSubview, at point: CGPoint, size: CGSize) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
                       anchor: .center, proposal: ProposedViewSize(size))
        }
        if let pill { place(pill, at: center, size: stackSize) }
        if let bubble = subviews.first(where: { $0[IsBubble.self] }) {
            let size = bubble.sizeThatFits(proposal)
            let point = OverlayPlacement.bubbleCenter(
                companion: companion, atCamera: atCamera, pillUnderCompanion: pillUnderCompanion,
                pillCenter: center, pillSize: stackSize, bubbleSize: size, in: bounds.size
            )
            place(bubble, at: point, size: size)
        }
    }
}

/// Everything drawn on one screen: ink, trail, ripple, buddy, bubble, pill.
struct OverlayRootView: View {
    @ObservedObject var model: BuddyModel
    let displayID: CGDirectDisplayID
    /// Quartz origin of this screen (global points, top-left).
    let origin: CGPoint
    let size: CGSize

    init(model: BuddyModel, displayID: CGDirectDisplayID = CGMainDisplayID(), origin: CGPoint, size: CGSize) {
        self.model = model
        self.displayID = displayID
        self.origin = origin
        self.size = size
    }

    private struct PillIdentity: Hashable {
        let confirmation: String?
        let atTarget: Bool
    }

    func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - origin.x, y: p.y - origin.y) }

    var body: some View {
        let pose = model.pose
        let center = local(pose.companionCenter)
        let margin = Theme.Buddy.trailLength
        let onThisScreen = CGRect(origin: .zero, size: size).insetBy(dx: -margin, dy: -margin).contains(center)
        let pillAnchorLocal = local(OverlayPlacement.pillAnchor(
            companion: pose.companionCenter,
            tip: pose.tip,
            pointing: model.pointingForConfirmation,
            confirmActive: model.confirm != nil
        ))
        let pillOnThisScreen = CGRect(origin: .zero, size: size).insetBy(dx: -margin, dy: -margin).contains(pillAnchorLocal)
        let hasPill = model.confirm != nil || (model.state != .idle && !model.labelText.isEmpty)
        let showPill = model.visible && pillOnThisScreen && hasPill
        let pillAtCamera = pose.atCamera && !(model.confirm != nil && model.pointingForConfirmation)
        let pillID = PillIdentity(confirmation: model.confirm?.id, atTarget: pose.atCamera && !pillAtCamera)
        let pillUnderCompanion = showPill && hypot(pillAnchorLocal.x - center.x, pillAnchorLocal.y - center.y) < 80
        let reduce = Theme.Motion.reduce
        let resize = reduce ? nil : Theme.Motion.overlay
        ZStack(alignment: .topLeading) {
            Color.clear
            if !model.ink.isEmpty { InkLayer(inks: model.ink, origin: origin, time: pose.time) }
            if model.visible {
                CursorLayer(pose: pose, center: local(pose.tip), micLevel: model.micLevel,
                            ripple: model.ripple.map { (local($0.point), pose.time - $0.time) },
                            boundsSize: size)
                    .allowsHitTesting(false)
            }
            if model.visible {
                if onThisScreen, pose.atCamera, let cloud = pose.cloud {
                    let entryOffset = reduce ? 0 : -8 * (1 - pose.cameraEntry)
                    BuddyView(pose: pose, motion: cloud, micLevel: model.micLevel)
                        .opacity(pose.cameraEntry)
                        .transition(reduce ? .opacity.animation(Theme.Motion.overlay) : .identity)
                        .position(x: center.x, y: center.y + entryOffset)
                        .allowsHitTesting(false)
                } else if pose.cloud == nil, pose.exitAtCamera, pose.exitProgress > 0.01,
                          let exitCloud = pose.exitCloud, let exitCenter = pose.exitCenter {
                    let exitLocal = local(exitCenter)
                    let exitOnScreen = CGRect(origin: .zero, size: size).insetBy(dx: -margin, dy: -margin).contains(exitLocal)
                    if exitOnScreen {
                        let exitOffset: CGFloat = reduce ? 0 : -CGFloat(1 - pose.exitProgress) * 8
                        let exitScale: Double = reduce ? 1 : 0.94 + 0.06 * pose.exitProgress
                        BuddyView(pose: pose, motion: exitCloud, micLevel: 0, atCamera: true)
                            .scaleEffect(exitScale)
                            .opacity(reduce ? 0 : pose.exitProgress)
                            .position(x: exitLocal.x, y: exitLocal.y + exitOffset)
                            .allowsHitTesting(false)
                    }
                }
                if onThisScreen, let fix = model.fixAction, let r = model.fixRect {
                    // The cloud itself opens the fix (a missing permission).
                    Color.white.opacity(0.001)
                        .frame(width: r.width, height: r.height)
                        .contentShape(Rectangle())
                        .position(center)
                        .onTapGesture { fix() }
                        .accessibilityLabel("Open System Settings")
                }
            }
            CompanionLayout(companion: center, atCamera: pose.atCamera, anchor: pillAnchorLocal,
                            pillAtCamera: pillAtCamera, pillUnderCompanion: pillUnderCompanion) {
                if model.visible, onThisScreen, let b = model.bubble {
                    SpeechBubble(bubble: b, time: pose.time, tailOnLeft: false,
                                 tailOnTop: !pillUnderCompanion, showTail: !pillUnderCompanion)
                        .allowsHitTesting(false)
                        .transition(Theme.Motion.reveal)
                        .layoutValue(key: CompanionLayout.IsBubble.self, value: true)
                }
                if showPill {
                    PillContent(model: model, time: pose.time)
                        // Confirmation may be at a distant target. Fade at the
                        // two anchors instead of dragging controls across the screen.
                        .id(pillID)
                        .transition(Theme.Motion.reveal)
                }
            }
            // Never animate the pointer, audio levels or countdown on each tick.
            .animation(resize, value: model.bubble?.style)
            .animation(resize, value: showPill)
            .animation(resize, value: pillID)
            .animation(resize, value: model.state)
            .animation(resize, value: model.labelText)
            .animation(resize, value: model.fixAction != nil)
            .animation(resize, value: model.activity)
            .animation(resize, value: pillUnderCompanion)
        }
        .coordinateSpace(name: "overlay")
        .frame(width: size.width, height: size.height)
        .onPreferenceChange(PillFrameKey.self) { r in
            if !r.isNull, !r.isEmpty {
                model.setPillRect(r.offsetBy(dx: origin.x, dy: origin.y), for: displayID)
            } else {
                model.setPillRect(nil, for: displayID)
            }
        }
        .onChange(of: showPill) { _, visible in
            if !visible { model.setPillRect(nil, for: displayID) }
        }
        .accessibilityHidden(model.confirm == nil && (model.state == .idle || model.labelText.isEmpty))
    }
}

/// All ink on one screen, drawn in one canvas. Shapes are clipped to their
/// `clip` rects (the target app's windows); labels are not, so a label next
/// to a window edge stays readable.
struct InkLayer: View {
    let inks: [BuddyModel.Ink]
    let origin: CGPoint
    let time: Double

    var body: some View {
        Canvas { ctx, size in
            for ink in inks {
                var c = ctx
                c.opacity = ink.opacity(at: time)
                let r = ink.rect.offsetBy(dx: -origin.x, dy: -origin.y)
                if let clip = ink.clip, ink.shape != "label" {
                    var p = Path()
                    for w in clip { p.addRect(w.offsetBy(dx: -origin.x, dy: -origin.y)) }
                    c.clip(to: p)
                }
                switch ink.shape {
                case "circle":
                    c.stroke(Path(ellipseIn: r), with: .color(ink.color), lineWidth: 3)
                case "highlight":
                    let p = Path(roundedRect: r.insetBy(dx: -3, dy: -3), cornerRadius: 6)
                    c.fill(p, with: .color(ink.color.opacity(0.14)))
                    c.stroke(p, with: .color(ink.color), lineWidth: 2.5)
                case "arrow":
                    guard let e = ink.end else { continue }
                    Self.arrow(&c, from: r.origin, to: CGPoint(x: e.x - origin.x, y: e.y - origin.y), color: ink.color)
                case "label":
                    Self.label(&c, ink.text ?? "", near: r, size: size, color: ink.color)
                case "text":
                    c.draw(c.resolve(Text(ink.text ?? "").font(Theme.Typography.headline).foregroundColor(ink.color)),
                           at: CGPoint(x: r.midX, y: r.midY))
                default:  // rect (inspect)
                    c.stroke(Path(roundedRect: r, cornerRadius: 6), with: .color(ink.color),
                             style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                }
            }
        }
        .allowsHitTesting(false)
    }

    static func arrow(_ c: inout GraphicsContext, from a: CGPoint, to b: CGPoint, color: Color) {
        let angle = atan2(b.y - a.y, b.x - a.x), head: CGFloat = 14
        var line = Path()
        line.move(to: a)
        line.addLine(to: CGPoint(x: b.x - cos(angle) * head * 0.6, y: b.y - sin(angle) * head * 0.6))
        c.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        var tip = Path()
        tip.move(to: b)
        tip.addLine(to: CGPoint(x: b.x - cos(angle - .pi / 7) * head, y: b.y - sin(angle - .pi / 7) * head))
        tip.addLine(to: CGPoint(x: b.x - cos(angle + .pi / 7) * head, y: b.y - sin(angle + .pi / 7) * head))
        tip.closeSubpath()
        c.fill(tip, with: .color(color))
    }

    /// A bubble below the target (above it near the bottom edge), kept on screen.
    static func label(_ c: inout GraphicsContext, _ text: String, near r: CGRect, size: CGSize, color: Color) {
        guard !text.isEmpty else { return }
        let t = c.resolve(Text(text).font(Theme.Typography.headline).foregroundColor(.white))
        let m = t.measure(in: CGSize(width: 280, height: 60))
        let w = m.width + 20, h = m.height + 10
        let below = r.maxY + 10 + h < size.height
        let x = min(max(8, r.midX - w / 2), size.width - w - 8)
        let y = below ? r.maxY + 10 : r.minY - 10 - h
        let box = CGRect(x: x, y: y, width: w, height: h)
        c.fill(Path(roundedRect: box, cornerRadius: h / 2), with: .color(color))
        c.draw(t, in: box.insetBy(dx: 10, dy: 5))
    }
}

/// Confirmation pill when a confirm is pending, else the label pill.
struct PillContent: View {
    // Capture each presentation by value. A disappearing label must not turn
    // into a second live confirmation while it fades out at its old anchor.
    let model: BuddyModel
    let time: Double
    let confirmation: BuddyModel.Confirm?
    let state: BuddyState
    let text: String
    let micLevel: Double
    let onFix: (() -> Void)?
    let card: ActivityCard?

    init(model: BuddyModel, time: Double) {
        self.model = model
        self.time = time
        confirmation = model.confirm
        state = model.state
        text = model.labelText
        micLevel = model.micLevel
        onFix = model.fixAction
        card = state != .listening && model.activity?.rows.isEmpty == false ? model.activity : nil
    }

    var body: some View {
        VStack(spacing: 8) {
            if let c = confirmation {
                ConfirmPill(summary: c.summary, remaining: c.remaining(at: time), total: c.total, hovering: c.hoverStart != nil,
                            onApprove: { model.answerConfirm(true, source: $0) }, onCancel: { model.answerConfirm(false) })
                    .onHover { model.hoverConfirm($0) }
                    .background(clickArea)
            } else if state != .idle && !text.isEmpty {
                LabelPill(state: state, text: text, time: time, micLevel: micLevel,
                          onStop: { model.onStop?() }, onFix: onFix)
                    .background(clickArea)
                if let card {
                    ActivityCardView(card: card)
                        .allowsHitTesting(false)
                        .transition(ActivityCardView.transition)
                }
            }
        }
        .fixedSize()
    }

    /// Only the pill takes clicks (`OverlayController.step`); the card lets them through.
    var clickArea: some View {
        GeometryReader { g in
            Color.clear.preference(key: PillFrameKey.self, value: g.frame(in: .named("overlay")))
        }
    }
}

/// The pill and the card under it outside the overlay window.
/// Owns the overlay windows and steps the model at 60 Hz (idles cleanly when quiescent).
public final class OverlayController {
    public let model: BuddyModel
    /// The drawing layer: shapes, ink and the answer card (DrawOverlay.swift).
    public let drawing = DrawOverlayController()
    var panels: [OverlayPanel] = []
    var timer: Timer?
    var observer: NSObjectProtocol?

    public init(model: BuddyModel = BuddyModel()) {
        self.model = model
    }

    public func show() {
        drawing.show()
        rebuild()
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in
                self?.drawing.rebuild()
                self?.rebuild()
            }
        }
    }

    public func hide() {
        timer?.invalidate()
        timer = nil
        panels.forEach { $0.orderOut(nil) }
        OwnWindows.setTakingClicks([])
        drawing.hide()
    }

    /// Let the model see Freefall: include the overlay in screen capture.
    public func setVisibleToCapture(_ on: Bool) {
        visibleToCapture = on
        panels.forEach { $0.sharingType = on ? .readOnly : .none }
    }

    /// True when the user lets the model see Freefall: then anything on the
    /// pill can reach the model through a frame.
    public private(set) var visibleToCapture = false

    /// Window numbers to exclude from capture by id (belt and braces).
    public var windowNumbers: [Int] { panels.map(\.windowNumber) }

    func rebuild() {
        for p in panels {
            p.orderOut(nil)
            OwnWindows.set(p.windowNumber, ignoresMouseEvents: false)  // the number may go to another window of ours
        }
        model.pillRect = nil
        // Quartz positions use the top-left origin, including on secondary displays.
        // Prefer the laptop camera even when an external screen has the menu bar.
        let screens = NSScreen.screens
        let cameraScreen = screens.first {
            guard let id = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return false }
            return CGDisplayIsBuiltin(id) != 0
        } ?? screens.first
        let cameraDisplayID = cameraScreen.map {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        }
        model.cameraAnchor = cameraScreen.map { screen in
            let top = max(screen.safeAreaInsets.top, screen.frame.maxY - screen.visibleFrame.maxY)
            let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
            let bounds = CGDisplayBounds(id)
            return CGPoint(x: bounds.midX, y: bounds.minY + max(24, top) + 34)
        }
        drawing.store.preferredAnswerDisplay = cameraDisplayID
        drawing.store.updateCompanion(anchor: model.cameraAnchor, pillBottomY: nil)
        panels = screens.map { screen in
            let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
            let p = OverlayPanel(screen: screen, displayID: id)
            p.sharingType = visibleToCapture ? .readOnly : .none
            let b = CGDisplayBounds(id)
            let host = NSHostingView(rootView: OverlayRootView(model: model, displayID: id, origin: b.origin, size: b.size))
            p.contentView = host
            p.orderFrontRegardless()
            OwnWindows.set(p.windowNumber, ignoresMouseEvents: p.ignoresMouseEvents)
            return p
        }
    }

    var lastTakers: [CGRect] = []
    var lastIdleCheck: Double = 0

    func step() {
        let now = BuddyModel.now
        let hasDrawings = !drawing.store.items.isEmpty
        if model.isQuiescent && !hasDrawings && !model.followPointer {
            // Quiescent fast path: avoid 60 Hz CGEvent/SwiftUI/NSLock churn while idle.
            if now - lastIdleCheck < 0.25 { return }
            lastIdleCheck = now
            if !lastTakers.isEmpty {
                lastTakers = []
                OwnWindows.setTakingClicks([])
                for p in panels where !p.ignoresMouseEvents { p.ignoresMouseEvents = true }
            }
            if drawing.hasVisiblePanels { drawing.step(pointer: .zero, now: now) }
            return
        }
        let pointer = Displays.pointer
        model.advance(pointer: pointer, now: now)
        let anchor = model.cameraAnchor ?? (model.pose.cloud != nil ? model.pose.companionCenter : nil)
        let pillBottom: CGFloat? = {
            guard let pill = model.pillRect, let a = anchor,
                  abs(pill.midX - a.x) < 180, pill.minY >= a.y - 20 else { return nil }
            return pill.maxY
        }()
        drawing.store.updateCompanion(anchor: anchor, pillBottomY: pillBottom)
        if hasDrawings || drawing.hasVisiblePanels {
            drawing.step(pointer: pointer, now: model.pose.time)
        }
        let takers = [model.pillRect?.insetBy(dx: -2, dy: -2), model.fixRect].compactMap { $0 }
        if takers != lastTakers {
            lastTakers = takers
            OwnWindows.setTakingClicks(takers)
        }
        let overPill = takers.contains { $0.contains(pointer) }
        for p in panels where p.ignoresMouseEvents == overPill {
            p.ignoresMouseEvents = !overPill
        }
    }
}
