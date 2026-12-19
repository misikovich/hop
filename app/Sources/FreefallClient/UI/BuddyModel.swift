import AppKit
import Combine
import FreefallCore
import QuartzCore
import SwiftUI

/// State of the companion and everything around it (label pill, bubble,
/// confirmation pill, ink). Positions are Quartz global points. Advanced at
/// 60 Hz by `OverlayController`; views read `pose` and the published fields.
public final class BuddyModel: ObservableObject {
    public struct Pose: Equatable {
        /// The cursor hot spot, at the center of the disk.
        public var tip: CGPoint = .zero
        public var tilt: Double = 0
        public var scale: Double = 1
        public var breath: Double = 0  // 0...1
        public var trail: [TrailDot] = []
        public var shake: CGFloat = 0
        public var time: Double = 0
        var cameraEntry: Double = 0
        var errorFlash: Double = 0
        var cloud: CloudMotion?
        var exitCloud: CloudMotion?
        var exitCenter: CGPoint?
        var exitAtCamera: Bool = false
        var exitState: BuddyState = .idle
        var exitProgress: Double = 0
        var statePop: Double = 0
        var pointing = false
        var pinnedCenter: CGPoint?
        var atCamera: Bool { pinnedCenter != nil }
        var companionCenter: CGPoint { pinnedCenter ?? tip }
        var cloudOffset: CGFloat { pointing ? -30 : 0 }

        mutating func apply(_ flight: Flight, at time: Double) {
            (tip, tilt, scale) = flight.pose(at: time)
            trail = flight.trail(at: time).enumerated().map {
                TrailDot(id: $0.offset, point: $0.element.0, size: $0.element.1, alpha: $0.element.2)
            }
        }

        mutating func resetMotion() {
            tilt = 0
            scale = 1
            trail = []
        }
    }

    public struct TrailDot: Equatable, Identifiable {
        public var id: Int
        public var point: CGPoint
        public var size: CGFloat
        public var alpha: Double
    }

    public struct Bubble: Equatable {
        public enum Style: Equatable { case transcript, say }
        public var text: String
        public var style: Style
        public var start: Double
        public var final: Bool = false

        public init(text: String, style: Style, start: Double, final: Bool = false) {
            self.text = text
            self.style = style
            self.start = start
            self.final = final
        }

        /// Characters visible at `time` (type-on 22 ms per char, capped 0.9 s).
        public func visible(at time: Double) -> Int {
            guard style == .say else { return text.count }
            let per = min(0.022, 0.9 / Double(max(1, text.count)))
            return min(text.count, max(0, Int((time - start) / per)))
        }
        public func expired(at time: Double) -> Bool {
            if style == .transcript {
                guard final else { return false }
                return time > start + 2.6 + Theme.Duration.slow
            }
            let typed = min(0.9, 0.022 * Double(text.count))
            let words = Double(text.split(separator: " ").count)
            let hold = min(12.0, 4.5 + 0.14 * words)
            return time > start + typed + hold + Theme.Duration.slow
        }
        public func opacity(at time: Double) -> Double {
            if style == .transcript {
                guard final else { return 1 }
                let fadeStart = start + 2.6
                return time < fadeStart ? 1 : max(0, 1 - (time - fadeStart) / Theme.Duration.slow)
            }
            let typed = min(0.9, 0.022 * Double(text.count))
            let words = Double(text.split(separator: " ").count)
            let hold = min(12.0, 4.5 + 0.14 * words)
            let fadeStart = start + typed + hold
            return time < fadeStart ? 1 : max(0, 1 - (time - fadeStart) / Theme.Duration.slow)
        }
    }

    public struct Confirm: Equatable {
        public var id: String
        public var summary: String
        public var total: Double
        public var start: Double
        public var pausedFor: Double = 0
        public var hoverStart: Double?
        public func remaining(at time: Double) -> Double {
            let paused = pausedFor + (hoverStart.map { time - $0 } ?? 0)
            return max(0, total - (time - start - paused))
        }
    }

    /// A drawing on the overlay. Shapes: circle, rect (inspect), highlight,
    /// arrow (from `rect.origin` to `end`), label (a bubble next to `rect`),
    /// text. Fades out over its last `fade` seconds.
    public struct Ink: Identifiable, Equatable {
        public var id = UUID()
        public var shape: String
        public var rect: CGRect  // global points
        public var color: Color
        public var until: Double
        public var text: String?
        /// Arrow head, global points.
        public var end: CGPoint?
        /// Draw only inside these rects (the target app's windows, global
        /// points); nil draws anywhere.
        public var clip: [CGRect]?
        public var fade: Double = 0.8

        public func opacity(at t: Double) -> Double {
            guard fade > 0 else { return t < until ? 1 : 0 }
            return max(0, min(1, (until - t) / fade))
        }
    }

    /// How long Guide ink and points stay up (seconds), fading at the end.
    public static let guideInkSeconds = 6.0

    @Published public var state: BuddyState = .idle
    @Published public var labelText: String = ""
    /// Set with an error that has a fix (a missing permission): clicking the
    /// label pill or the cloud runs it. Any new state or label clears it.
    @Published public var fixAction: (() -> Void)?
    /// The task Hop is working on, shown in a card under its pill while it
    /// acts (the app fills it from its task list). The card takes no clicks.
    @Published public var activity: ActivityCard?
    /// Where the cloud takes a click while `fixAction` is set (global coordinates).
    public var fixRect: CGRect? {
        guard fixAction != nil, visible else { return nil }
        let c = pose.companionCenter
        return CGRect(x: c.x - 34, y: c.y - 26, width: 68, height: 52)
    }
    @Published public private(set) var pose = Pose()
    @Published public var bubble: Bubble?
    @Published public var confirm: Confirm?
    @Published public var micLevel: Double = 0
    @Published public var ink: [Ink] = []
    @Published public var visible = true
    @Published public private(set) var burstStart: Double?
    @Published public private(set) var ripple: (point: CGPoint, time: Double)? {
        didSet {}
    }

    public var followPointer = true
    var cameraAnchor: CGPoint?
    /// The command box can outlive its window being visible.
    weak var commandCloud: NSView?
    private var cloudStart: Double?
    private var pillRects: [CGDirectDisplayID: CGRect] = [:]
    private var overridePillRect: CGRect?

    /// Record the visible pill's global frame for a specific display so inactive
    /// displays emitting `.null` never clobber the active display's hit rect.
    public func setPillRect(_ rect: CGRect?, for displayID: CGDirectDisplayID) {
        overridePillRect = nil
        if let rect, !rect.isNull, !rect.isEmpty {
            pillRects[displayID] = rect
        } else {
            pillRects[displayID] = nil
        }
    }

    /// Global frame of the visible pill (for click routing), unioned across displays.
    public var pillRect: CGRect? {
        get {
            if let overridePillRect { return overridePillRect }
            guard let first = pillRects.values.first else { return nil }
            return pillRects.values.dropFirst().reduce(first) { $0.union($1) }
        }
        set {
            overridePillRect = newValue
            if newValue == nil { pillRects.removeAll() }
        }
    }
    public var onStop: (() -> Void)?
    public var onConfirm: ((String, Bool) -> Void)?
    public var onConfirmRequested: (() -> Void)?
    /// True while an unanchored answer card is open under Hop so Hop stays active.
    public var answerVisible = false

    var flight: Flight?
    var landing: [(Double, () -> Void)] = []
    var velocity = CGPoint.zero
    var lastAdvance: Double = 0
    var lastStateChange: Double = 0
    var errorStart: Double?
    var stateReset: Double?
    var rawLevel: Double = 0
    var lastLandedTarget: CGPoint?
    var lastLandedAt: Double?
    private var previousActiveState: BuddyState = .idle
    private var stateTransitionStart: Double = -10
    private var exitStart: Double?
    private var lastActiveCloud: CloudMotion?
    private var lastActiveCenter: CGPoint?
    private var lastActiveAtCamera = false
    private var lastActiveState: BuddyState = .idle

    public init() {
        let p = Displays.pointer
        pose.tip = CGPoint(x: p.x + Theme.Buddy.restOffset.width, y: p.y + Theme.Buddy.restOffset.height)
    }

    public static var now: Double { CACurrentMediaTime() }

    // MARK: - Commands from the session

    public func setLabel(_ label: String, detail: String? = nil) {
        let s = BuddyState(label: label)
        set(state: s, text: s == .working ? String((detail ?? label).prefix(28)) : (s == .idle ? "" : label))
    }

    public func set(state s: BuddyState, text: String? = nil) {
        let oldState = state
        let changed = s != oldState
        let t = clock()
        state = s
        labelText = text ?? s.word
        fixAction = nil
        if changed {
            lastStateChange = t
            if oldState != .idle && s != .idle {
                previousActiveState = oldState
                stateTransitionStart = t
            } else {
                previousActiveState = .idle
                stateTransitionStart = -10
            }
            Announcer.shared.announce("Hop is \(labelText.isEmpty ? "idle" : labelText)")
        }
        errorStart = s == .error ? t : nil
        if s == .done { burstStart = t }
        stateReset = (s == .error || s == .done) ? t + 4 : nil
        if s != .waiting, let c = confirm {
            // Never drop a pending confirmation silently: the brain is blocked
            // on the reply. Leaving the waiting state answers no.
            confirm = nil
            cancelPreview()  // the previewed line will not run
            onConfirm?(c.id, false)
        }
    }

    /// A few plain words on the pill: 40 characters at most, never cut mid-word.
    public func showError(_ text: String) { set(state: .error, text: CompanionNotice.fit(text)) }

    public func say(_ text: String) { bubble = Bubble(text: text, style: .say, start: clock()) }
    public func transcript(_ text: String, final: Bool = false) {
        bubble = Bubble(text: text, style: .transcript, start: clock(), final: final)
    }

    /// Who answered the confirmation pill; logged with every approval.
    public enum ConfirmSource: String, Sendable {
        case click, key
        case accessibility = "accessibility action"
        case program  // Freefall itself: a time-out, a state change, a demo
    }

    /// No approval counts in the first `approveSettle` seconds of a pill: an
    /// input already on its way (a Return from the agent's typed line, a
    /// click near where the pill appears) cannot press it.
    public static let approveSettle = 0.5
    var clock: () -> Double = { BuddyModel.now }
    public var reduceMotion: () -> Bool = { Theme.Motion.reduce }
    /// Why the input being handled now cannot be the user's (it was posted
    /// by Freefall, or the executor is acting), or nil.
    var injectedReason: () -> String? = { BuddyModel.liveInjectedReason() }
    /// Local log lines (approvals and ignored approvals, with their source).
    public var onLog: ((String) -> Void)?

    static func liveInjectedReason() -> String? {
        if let e = (NSApp as NSApplication?)?.currentEvent, InjectedInput.isOurs(e.cgEvent) {
            return "the event was posted by Hop"
        }
        return InjectedInput.shared.posting ? "Hop was posting input" : nil
    }

    /// Why this approval does not count, or nil.
    static func approvalRefusal(sinceShown: Double, injected: String?) -> String? {
        if sinceShown < approveSettle { return "it came less than \(approveSettle) s after the pill appeared" }
        return injected
    }

    public func requestConfirm(id: String, summary: String, countdown: Double) {
        confirm = Confirm(id: id, summary: summary, total: max(1, countdown), start: clock())
        set(state: .waiting, text: "Waiting for you")
        onConfirmRequested?()
        Announcer.shared.announce("Hop wants to \(summary.lowercased()) in \(Int(countdown)) seconds", high: true)
    }

    /// A "no" always counts. A "yes" counts only from the user: never in the
    /// first `approveSettle` seconds, never from input Freefall posted.
    public func answerConfirm(_ approved: Bool, source: ConfirmSource = .program) {
        guard let c = confirm else { return }
        if approved {
            if let why = Self.approvalRefusal(sinceShown: clock() - c.start, injected: injectedReason()) {
                onLog?("confirmation \(c.id): approval by \(source.rawValue) ignored: \(why)")
                return
            }
            onLog?("confirmation \(c.id) approved (\(source.rawValue))")
        }
        confirm = nil
        if !approved { cancelPreview() }  // declined or timed out: the previewed line will not run
        onConfirm?(c.id, approved)
        set(state: approved ? .working : .idle)
    }

    public func hoverConfirm(_ inside: Bool) {
        guard var c = confirm else { return }
        let t = clock()
        if inside, c.hoverStart == nil { c.hoverStart = t }
        if !inside, let h = c.hoverStart { c.pausedFor += t - h; c.hoverStart = nil }
        confirm = c
    }

    public func setMicLevel(_ level: Double) { rawLevel = min(1, max(0, level)) }

    public func draw(_ i: Ink) {
        ink.append(i)
        if ink.count > 24 { ink.removeFirst(ink.count - 24) }
    }

    /// `clear`, and Esc: every drawing goes at once.
    public func clearInk() {
        if !ink.isEmpty { ink.removeAll() }
        holdUntil = nil
        tracePath = nil
        lastLandedTarget = nil
        lastLandedAt = nil
    }

    /// While set and in the future, the companion stays where it landed
    /// instead of following the pointer (a Guide point).
    public private(set) var holdUntil: Double?

    /// Guide: fly to a target and stay there for `hold` seconds. The user's
    /// real pointer never moves: only the overlay does.
    public func point(to target: CGPoint, hold: Double = BuddyModel.guideInkSeconds) {
        fly(to: target)
        holdUntil = clock() + hold + (flight?.duration ?? 0)
    }

    /// The current flight (or where it parked) is a gate preview: nothing was
    /// clicked, so it lands with no ripple and `cancelPreview` takes it back.
    public private(set) var previewing = false
    /// Whether the current flight ends with a click ripple.
    var flightRipples = true

    /// The gate is deciding a line that acts at `target`: fly there now, as
    /// feedback only. No ripple on landing; the line itself, if it comes,
    /// flies again with the normal `fly(to:)`.
    public func preview(to target: CGPoint) {
        fly(to: target)
        flightRipples = false
        previewing = true
    }

    /// The previewed line will not run (blocked, declined, timed out, stopped,
    /// or dropped by the brain): end the flight and go back to the pointer (or
    /// the camera anchor when not following the pointer). No ripple.
    public func cancelPreview(pointer: CGPoint = Displays.pointer) {
        guard previewing else { return }
        previewing = false
        holdUntil = nil
        tracePath = nil
        lastLandedTarget = nil
        lastLandedAt = nil
        let home = CGPoint(x: pointer.x + Theme.Buddy.restOffset.width, y: pointer.y + Theme.Buddy.restOffset.height)
        let destination = followPointer ? home : (cameraAnchor ?? home)
        var p = pose
        p.resetMotion()
        if reduceMotion() {
            p.tip = destination
            flight = nil
        } else {
            flight = Flight.plan(from: p.tip, to: destination, at: clock())
        }
        pose = p
        flightRipples = false
    }

    /// Fly the cursor to a global point; `then` runs 50 ms after landing (the click).
    public func fly(to target: CGPoint, then: (() -> Void)? = nil) {
        let t = clock()
        holdUntil = nil
        tracePath = nil
        previewing = false
        flightRipples = true
        velocity = .zero
        if reduceMotion() {
            pose.resetMotion()
            pose.tip = target
            flight = nil
            lastLandedTarget = target
            lastLandedAt = t
            if let then { landing.append((t + 0.15, then)) }
            return
        }
        flight = Flight.plan(from: pose.tip, to: target, at: t)
        if let then, let f = flight { landing.append((f.startTime + f.duration + 0.05, then)) }
    }

    /// Ink: fly to the start of `points`, then move along them for `duration`
    /// seconds, like a hand holding the pen. Returns when the ink starts
    /// (seconds from now). Reduce Motion: no flight, no trace, 0.
    @discardableResult
    public func trace(_ points: [CGPoint], duration: Double) -> Double {
        guard let first = points.first, !reduceMotion() else { return 0 }
        fly(to: first)
        let t = clock()
        let begin = (flight.map { $0.startTime + $0.duration } ?? t) + 0.05
        tracePath = (points, begin, duration)
        holdUntil = begin + duration + 1.5
        return begin - t
    }

    var tracePath: (points: [CGPoint], start: Double, duration: Double)?

    /// Async variant for the executor: returns once the cursor has landed.
    public func flyAndLand(to target: CGPoint) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { self.fly(to: target) { c.resume() } }
        }
    }

    public func clickRipple(at p: CGPoint) { ripple = (p, clock()) }

    // MARK: - Frame step

    public func advance(pointer: CGPoint, now t: Double = BuddyModel.now) {
        let dt = lastAdvance == 0 ? 1.0 / 60 : min(0.05, t - lastAdvance)
        lastAdvance = t
        let reduce = reduceMotion()
        var p = pose
        p.time = t
        p.resetMotion()
        // mic level: 40 ms attack, 180 ms release
        let tau = rawLevel > micLevel ? 0.04 : 0.18
        let lv = micLevel + (rawLevel - micLevel) * (1 - exp(-dt / tau))
        if abs(lv - micLevel) > 0.002 { micLevel = lv }

        let holdActive = holdUntil.map { t < $0 } ?? false
        let postLandingDwell = lastLandedAt.map { t - $0 < 0.5 } ?? false
        if (state == .idle || state == .listening || state == .thinking) && flight == nil && !previewing && !holdActive && tracePath == nil {
            lastLandedTarget = nil
            lastLandedAt = nil
        }

        // Anchor immediately so the entrance starts below the camera, even if
        // the pointer is on another display. A precise action still owns its target.
        // A target may move across displays independently of the companion.
        var leanVelocityX: Double = 0
        p.pinnedCenter = !followPointer || state == .listening || state == .thinking ? cameraAnchor : nil
        if let anchor = p.pinnedCenter,
           flight == nil, tracePath == nil, !previewing, !holdActive {
            if let target = lastLandedTarget, (state == .working || postLandingDwell) {
                p.tip = target
            } else {
                p.tip = anchor
                lastLandedTarget = nil
                lastLandedAt = nil
            }
            velocity = .zero
        } else if let tr = tracePath, t >= tr.start, flight.map({ $0.finished(at: t) }) ?? true {
            flight = nil  // landed on the pen's start
            let done = t >= tr.start + tr.duration
            p.tip = (done ? tr.points.last : Polyline.point(tr.points, at: (t - tr.start) / max(tr.duration, 0.01))) ?? p.tip
            if done {
                lastLandedTarget = tr.points.last
                lastLandedAt = t
                tracePath = nil
            }
        } else if let f = flight {
            p.apply(f, at: t)
            if !f.finished(at: t) {
                let tan = f.tangent(Flight.ease(f.progress(at: t)).position)
                leanVelocityX = Double(tan.x) / max(0.01, f.duration)
            } else {
                flight = nil
                if flightRipples {
                    ripple = (f.end, t)
                    lastLandedTarget = f.end
                    lastLandedAt = t
                }
            }
        } else if followPointer && state != .working && state != .waiting && !holdActive {
            let target = CGPoint(x: pointer.x + Theme.Buddy.restOffset.width, y: pointer.y + Theme.Buddy.restOffset.height)
            if reduce {
                p.tip = target
                velocity = .zero
            } else {
                // Exact critically damped spring step. Keep the same feel across missed frames.
                let omega = 26.0
                let decay = exp(-omega * dt)
                func follow(_ x: CGFloat, _ v: CGFloat, _ goal: CGFloat) -> (CGFloat, CGFloat) {
                    let offset = x - goal
                    let step = (v + omega * offset) * dt
                    return (goal + (offset + step) * decay, (v - omega * step) * decay)
                }
                (p.tip.x, velocity.x) = follow(p.tip.x, velocity.x, target.x)
                (p.tip.y, velocity.y) = follow(p.tip.y, velocity.y, target.y)
                leanVelocityX = Double(velocity.x)
                (p.tilt, p.scale) = Flight.stretch(velocity: velocity)
            }
        } else {
            velocity = .zero
        }
        // landing callbacks
        if !landing.isEmpty {
            let due = landing.filter { $0.0 <= t }
            landing.removeAll { $0.0 <= t }
            due.forEach { $0.1() }
        }
        // idle breathing 2 s after the last state change
        if !reduce, flight == nil, t - lastStateChange > 2 {
            p.breath = (1 - cos(2 * .pi * (t - lastStateChange - 2) / Theme.Buddy.breathPeriod)) / 2
        } else {
            p.breath = 0
        }
        // error shake: 3 cycles, 6 pt, 0.4 s + coral halo flash
        if let e = errorStart, t - e < 0.4 {
            let u = max(0, (t - e) / 0.4)
            p.shake = reduce ? 0 : 6 * sin(u * 3 * 2 * .pi) * (1 - u)
            p.errorFlash = reduce ? 0.6 : (1 - u)
        } else {
            p.shake = 0
            p.errorFlash = 0
        }
        if let r = stateReset, t > r { stateReset = nil; set(state: .idle, text: "") }
        if let b = bubble, b.expired(at: t) { bubble = nil }
        if let c = confirm, c.remaining(at: t) <= 0 { answerConfirm(false) }  // time-out means no
        if ink.contains(where: { $0.until < t }) { ink.removeAll { $0.until < t } }
        if let h = holdUntil, t >= h { holdUntil = nil; velocity = .zero }
        if let r = ripple, t - r.time > 0.6 { ripple = nil }
        if let b = burstStart, t - b > 0.7 { burstStart = nil }
        // The target stays exact even when Hop is in the command box or pinned at the camera.
        p.pointing = flight != nil || previewing || holdActive || tracePath != nil
            || (state == .working && (!p.atCamera || lastLandedTarget != nil))
            || (postLandingDwell && lastLandedTarget != nil)
        let active = state != .idle || bubble != nil || answerVisible || p.pointing
        if !visible {
            cloudStart = nil
            p.cloud = nil
            exitStart = nil
            lastActiveCloud = nil
            lastActiveCenter = nil
            lastActiveAtCamera = false
            lastActiveState = .idle
            p.exitCloud = nil
            p.exitCenter = nil
            p.exitAtCamera = false
            p.exitState = .idle
            p.exitProgress = 0
            p.statePop = 0
        } else if active, p.atCamera || commandCloud?.window?.isVisible != true {
            let start = cloudStart ?? t
            cloudStart = start
            exitStart = nil
            p.exitCloud = nil
            p.exitCenter = nil
            p.exitAtCamera = false
            p.exitState = .idle
            p.exitProgress = 0
            let gazeTarget = (p.pointing && state != .waiting) ? p.tip : pointer
            let look = CGSize(width: gazeTarget.x - p.companionCenter.x,
                              height: gazeTarget.y - p.companionCenter.y - (p.atCamera ? 0 : p.cloudOffset))
            var cloud = CloudMotion(age: t - start, pointer: look, state: state, reduce: reduce)
            if !reduce, previousActiveState != .idle, previousActiveState != state {
                let u = min(1, max(0, (t - stateTransitionStart) / 0.28))
                if u >= 1 {
                    previousActiveState = .idle
                } else {
                    let from = CloudMotion(age: t - start, pointer: look, state: previousActiveState, reduce: false)
                    let e = 1 - pow(1 - u, 3)
                    func lerp(_ a: Double, _ b: Double) -> Double { a + (b - a) * e }
                    cloud.eyes = lerp(from.eyes, cloud.eyes)
                    cloud.eyeWidth = lerp(from.eyeWidth, cloud.eyeWidth)
                    cloud.eyeTilt = lerp(from.eyeTilt, cloud.eyeTilt)
                    cloud.stretch = lerp(from.stretch, cloud.stretch)
                    cloud.lift = lerp(from.lift, cloud.lift)
                    cloud.shimmer = lerp(from.shimmer, cloud.shimmer)
                }
            }
            if !reduce, !p.atCamera, leanVelocityX != 0 {
                cloud.roll += max(-12, min(12, leanVelocityX / 110))
            }
            if !reduce, stateTransitionStart > 0, t - stateTransitionStart >= 0, t - stateTransitionStart < 0.26 {
                p.statePop = sin(.pi * (t - stateTransitionStart) / 0.26)
            } else {
                p.statePop = 0
            }
            p.cloud = cloud
            lastActiveCloud = cloud
            lastActiveCenter = p.companionCenter
            lastActiveAtCamera = p.atCamera
            lastActiveState = state
        } else {
            cloudStart = nil
            p.cloud = nil
            p.statePop = 0
            if !reduce, !active, let snap = lastActiveCloud {
                let startExit = exitStart ?? t
                exitStart = startExit
                let rem = max(0, 1 - (t - startExit) / 0.28)
                if rem <= 0.001 {
                    lastActiveCloud = nil
                    lastActiveCenter = nil
                    lastActiveAtCamera = false
                    lastActiveState = .idle
                    exitStart = nil
                    p.exitCloud = nil
                    p.exitCenter = nil
                    p.exitAtCamera = false
                    p.exitState = .idle
                    p.exitProgress = 0
                } else {
                    p.exitCloud = snap
                    p.exitCenter = lastActiveCenter
                    p.exitAtCamera = lastActiveAtCamera
                    p.exitState = lastActiveState
                    p.exitProgress = rem * rem * (3 - 2 * rem)
                }
            } else {
                lastActiveCloud = nil
                lastActiveCenter = nil
                lastActiveAtCamera = false
                lastActiveState = .idle
                exitStart = nil
                p.exitCloud = nil
                p.exitCenter = nil
                p.exitAtCamera = false
                p.exitState = .idle
                p.exitProgress = 0
            }
        }
        if !active { p.pinnedCenter = nil }
        if p.atCamera {
            if reduce {
                p.cameraEntry = 1
            } else {
                p.cameraEntry = min(1, p.cameraEntry + (1 - p.cameraEntry) * (1 - exp(-12 * dt)))
                if p.cameraEntry > 0.995 { p.cameraEntry = 1 }
            }
        } else {
            p.cameraEntry = 0
        }
        pose = p
    }
}

/// VoiceOver announcements, throttled to one per 1.5 s (high priority skips the throttle).
public final class Announcer {
    public static let shared = Announcer()
    var last: Double = 0
    public func announce(_ text: String, high: Bool = false) {
        let t = CACurrentMediaTime()
        guard high || t - last > 1.5 else { return }
        last = t
        let priority: NSAccessibilityPriorityLevel = high ? .high : .medium
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: priority.rawValue])
    }
}
