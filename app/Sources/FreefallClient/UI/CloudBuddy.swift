import SwiftUI

/// A frame of the cloud, in units of its diameter. Positive y points down.
struct CloudMotion: Equatable {
    var gaze: CGSize = .zero
    var eyes = 1.0
    var eyeWidth = 1.0
    var eyeTilt = 0.0
    var smile = false
    var scale = 1.0
    var stretch = 1.0
    var lift = 0.0
    var roll = 0.0
    var spin = 0.0
    var shimmer = 0.0
    public var state: BuddyState
    let isOverlay: Bool

    init(age: Double, pointer: CGSize, hop: Double? = nil, state: BuddyState = .idle, reduce: Bool,
         isOverlay: Bool = false) {
        self.isOverlay = isOverlay
        self.state = state
        guard !reduce else {
            switch state {
            case .listening:
                eyes = 1.12
                eyeWidth = 1.08
            case .thinking:
                gaze = CGSize(width: 0.08, height: -0.07)
                shimmer = 0.5
            case .working:
                eyes = 0.84
                eyeWidth = 1.08
                eyeTilt = 5
            case .error:
                eyes = 0.56
                eyeWidth = 1.14
                eyeTilt = 14
            case .done:
                smile = true
            case .waiting, .paused, .idle:
                break
            }
            // A blink still acknowledges a press without moving the cloud.
            if let hop, hop < 0.18 { eyes = min(eyes, 0.12) }
            return
        }

        // Round off the centre so crossing the face doesn't flip the eyes.
        let distance = hypot(pointer.width, pointer.height)
        let radius = hypot(52, distance)
        gaze = CGSize(width: 0.155 * pointer.width / radius, height: 0.125 * pointer.height / radius)

        // The live overlay keeps the pointer gaze and blinks, with a steady
        // posture between commands. The command box retains its idle animation.
        let t = isOverlay ? 0 : max(0, age)
        if isOverlay {
            scale = 0.94 + 0.06 * Theme.Motion.overlayProgress(age)
        } else {
            let float = sin(2 * .pi * t / 3.6)
            lift = 0.035 * float
            roll = 3 * sin(2 * .pi * t / 4.7)
            stretch += 0.016 * float
            // Unfurl from a dot and settle. The face stays upright as the lobes turn.
            if t < 0.65 {
                scale = 1 - 0.88 * exp(-8 * t) * cos(14 * t)
                spin = -48 * pow(1 - t / 0.65, 3)
            }
        }
        let cycle = max(0, age).truncatingRemainder(dividingBy: 12)
        for blink in [2.4, 2.67, 6.8, 10.5] where abs(cycle - blink) < 0.09 {
            eyes = 1 - 0.88 * pow(cos((cycle - blink) / 0.09 * .pi / 2), 2)
        }
        // Occasionally lean over for a closer look, then settle back.
        if !isOverlay, cycle > 5, cycle < 6.8 {
            roll -= 11 * pow(sin(.pi * (cycle - 5) / 1.8), 2)
        }

        // Expressive posture and eye adjustments per companion state.
        switch state {
        case .idle:
            break
        case .listening:
            eyes *= 1.12
            eyeWidth = 1.08
            stretch += 0.02 * sin(2 * .pi * t / 1.8)
        case .thinking:
            gaze = CGSize(
                width: max(-0.155, min(0.155, gaze.width * 0.35 + 0.085)),
                height: max(-0.125, min(0.125, gaze.height * 0.35 - 0.075))
            )
            spin += 14 * sin(2 * .pi * t / 3.8)
            roll += 4.5 * sin(2 * .pi * t / 5.2)
            shimmer = 0.5 + 0.5 * sin(2 * .pi * t / 1.6)
        case .working:
            eyes *= 0.84
            eyeWidth = 1.08
            eyeTilt = 5
            roll *= 0.55
        case .waiting, .paused:
            lift += 0.03 + 0.018 * sin(2 * .pi * t / 2.2)
            stretch += 0.025
            eyes *= 1.06
        case .error:
            eyes = min(eyes, 0.56)
            eyeWidth = 1.14
            eyeTilt = 14
            stretch -= 0.04
        case .done:
            smile = true
            lift += 0.025 * abs(sin(2 * .pi * t / 1.4))
        }

        // Compress, spring up in an arc, then cushion the landing.
        if let hop, hop >= 0, hop < 0.58 {
            let flight = min(1, max(0, (hop - 0.1) / 0.34))
            let arc = 4 * flight * (1 - flight)
            let squash = max(0, 1 - min(abs(hop - 0.075) / 0.075, abs(hop - 0.46) / 0.1))
            stretch += 0.09 * arc - 0.18 * squash
            lift += 0.19 * arc - 0.09 * squash
            spin += 48 * arc
            roll += 10 * arc
            eyes = min(eyes, 1 - 0.85 * squash)
        }
    }

    /// Start from the last frame on screen, including any interrupted blend.
    /// Scale belongs to activation, and the smile cross-fades in the view.
    mutating func blend(from previous: CloudMotion, progress: Double) {
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * progress }
        gaze.width = mix(previous.gaze.width, gaze.width)
        gaze.height = mix(previous.gaze.height, gaze.height)
        eyes = mix(previous.eyes, eyes)
        eyeWidth = mix(previous.eyeWidth, eyeWidth)
        eyeTilt = mix(previous.eyeTilt, eyeTilt)
        stretch = mix(previous.stretch, stretch)
        lift = mix(previous.lift, lift)
        roll = mix(previous.roll, roll)
        spin = mix(previous.spin, spin)
        shimmer = mix(previous.shimmer, shimmer)
    }
}

/// Six soft lobes traced in a 100 x 100 design space, softly padded inside [4, 96].
private struct Puff: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let px = 4 + x * 0.92
            let py = 4 + y * 0.92
            return CGPoint(x: rect.minX + px * rect.width / 100, y: rect.minY + py * rect.height / 100)
        }
        var path = Path()
        path.move(to: p(20, 18))
        path.addCurve(to: p(59, 7), control1: p(25, -3), control2: p(45, -6))
        path.addQuadCurve(to: p(63, 8), control: p(61, 9))
        path.addCurve(to: p(92, 36), control1: p(83, 3), control2: p(96, 17))
        path.addQuadCurve(to: p(93, 41), control: p(91, 39))
        path.addCurve(to: p(82, 79), control1: p(106, 55), control2: p(101, 73))
        path.addQuadCurve(to: p(79, 82), control: p(80, 79))
        path.addCurve(to: p(41, 93), control1: p(73, 102), control2: p(55, 105))
        path.addQuadCurve(to: p(36, 92), control: p(39, 91))
        path.addCurve(to: p(8, 64), control1: p(16, 96), control2: p(4, 83))
        path.addQuadCurve(to: p(7, 59), control: p(9, 61))
        path.addCurve(to: p(17, 21), control1: p(-6, 44), control2: p(-1, 26))
        path.addQuadCurve(to: p(20, 18), control: p(20, 20))
        path.closeSubpath()
        return path
    }
}

private struct SmileEye: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY),
                          control: CGPoint(x: rect.midX, y: rect.minY))
        return path
    }
}

struct CloudBuddy: View {
    let size: CGFloat
    let motion: CloudMotion
    var voice: Double = 0
    var state: BuddyState = .idle
    var errorFlash: Double = 0
    var doneBurst: Double? = nil
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let activeState = state == .idle ? motion.state : state
        let level = activeState == .listening ? voice : 0
        let stretch = motion.stretch + (reduce ? 0 : 0.085 * level)
        let miniHop: Double = {
            guard !motion.isOverlay, activeState == .done, !reduce, let d = doneBurst, d >= 0, d < 0.7 else { return 0 }
            let k = d / 0.7
            return 0.14 * sin(.pi * k) * (1 - 0.35 * k)
        }()
        let rimColor: Color = {
            if contrast == .increased {
                return colorScheme == .dark ? Color.white.opacity(0.65) : Color.black.opacity(0.6)
            }
            switch activeState {
            case .waiting, .paused:
                return Theme.Palette.hold.opacity(0.68)
            case .error:
                return Theme.Palette.cutaway.opacity(motion.isOverlay ? 0.65 : 0.45 + 0.4 * errorFlash)
            case .done:
                return Theme.Palette.landed.opacity(0.55)
            case .listening:
                return Theme.Palette.cloudAccent.opacity(0.32 + 0.4 * level)
            case .thinking:
                return Theme.Palette.sky.opacity(0.28 + 0.25 * motion.shimmer)
            case .idle, .working:
                return colorScheme == .dark ? Color.white.opacity(0.28) : Theme.Palette.cloudAccent.opacity(0.22)
            }
        }()
        let rimWidth: CGFloat = contrast == .increased ? 1.0 : (activeState == .waiting || activeState == .paused || activeState == .error ? 1.15 : 0.9)
        let auraColor: Color = {
            if motion.isOverlay { return .clear }
            switch activeState {
            case .listening: return Theme.Palette.cloudAccent.opacity(0.22 + 0.58 * level)
            case .thinking: return Theme.Palette.sky.opacity(0.22 + 0.22 * motion.shimmer)
            case .waiting, .paused: return Theme.Palette.hold.opacity(0.42)
            case .error: return Theme.Palette.cutaway.opacity(0.55 * max(0.35, errorFlash))
            case .done: return Theme.Palette.landed.opacity(0.36)
            case .idle, .working: return .clear
            }
        }()
        let eyeGradient = LinearGradient(colors: [Color(white: 0.18), Color(white: 0.025)],
                                         startPoint: .topLeading, endPoint: .bottom)

        ZStack {
            if !motion.isOverlay, activeState == .done, !reduce, let d = doneBurst, (0..<0.7).contains(d) {
                let k = d / 0.7
                Circle()
                    .stroke(Theme.Palette.landed, lineWidth: max(0.8, 1.8 * (1 - k)))
                    .frame(width: size, height: size)
                    .scaleEffect(0.95 + 0.72 * (1 - pow(1 - k, 3)))
                    .opacity(0.75 * (1 - k))
            }
            if !motion.isOverlay, activeState == .listening, !reduce, level > 0.04 {
                Circle()
                    .stroke(Theme.Palette.cloudAccent.opacity(0.32 * level), lineWidth: 1.5)
                    .frame(width: size, height: size)
                    .scaleEffect(1.04 + 0.24 * level)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
            if !motion.isOverlay, activeState == .thinking, !reduce {
                Circle()
                    .stroke(
                        AngularGradient(
                            colors: [Theme.Palette.cloudAccent.opacity(0.05), Theme.Palette.sky.opacity(0.55),
                                     Theme.Palette.cloudAccent.opacity(0.05)],
                            center: .center,
                            angle: .degrees(motion.shimmer * 360)
                        ),
                        lineWidth: 1.4
                    )
                    .frame(width: size * 1.06, height: size * 1.06)
                    .opacity(0.65)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
            ZStack {
                Puff()
                    .fill(LinearGradient(colors: [.white, Color(nsColor: NSColor(hex: 0xECEFFA)),
                                                  Color(nsColor: NSColor(hex: 0xDCE2F2))],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)
                        .shadow(.inner(color: Color.indigo.opacity(0.16), radius: size * 0.09, x: -size * 0.03, y: -size * 0.055))
                        .shadow(.inner(color: .white.opacity(0.85), radius: size * 0.045, x: size * 0.025, y: size * 0.03)))
                    .overlay(Puff().stroke(rimColor, lineWidth: rimWidth))
                    .rotationEffect(.degrees(motion.spin))
                HStack(spacing: size * 0.095) {
                    ForEach(0..<2, id: \.self) { index in
                        if motion.smile {
                            SmileEye()
                                .stroke(eyeGradient, style: StrokeStyle(lineWidth: max(1.8, size * 0.055), lineCap: .round))
                                .frame(width: size * 0.135, height: size * 0.085)
                        } else {
                            Ellipse()
                                .fill(eyeGradient)
                                .frame(width: size * 0.105 * motion.eyeWidth,
                                       height: max(1.5, size * 0.155 * motion.eyes))
                                .rotationEffect(.degrees(index == 0 ? motion.eyeTilt : -motion.eyeTilt))
                        }
                    }
                }
                .offset(x: size * motion.gaze.width, y: size * (motion.gaze.height - 0.065))
            }
            .frame(width: size, height: size)
            .compositingGroup()
            .shadow(color: Color.black.opacity(0.18), radius: size * 0.08, y: size * 0.05)
            .shadow(color: auraColor, radius: size * (activeState == .listening ? 0.24 : 0.20))
            .rotationEffect(.degrees(motion.roll))
            .scaleEffect(x: motion.scale / stretch, y: motion.scale * stretch)
            .offset(y: -size * (motion.lift + miniHop))
        }
        .frame(width: size, height: size)
        .animation(motion.isOverlay ? Theme.Motion.overlay : Theme.Motion.buddy, value: activeState)
        .accessibilityHidden(true)
    }
}
