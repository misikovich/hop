import SwiftUI

/// A frame of the cloud, in units of its diameter. Positive y points down.
struct CloudMotion: Equatable {
    var gaze: CGSize = .zero
    var eyes = 1.0
    var scale = 1.0
    var stretch = 1.0
    var lift = 0.0
    var roll = 0.0
    var spin = 0.0

    init(age: Double, pointer: CGSize, hop: Double? = nil, reduce: Bool) {
        guard !reduce else {
            // A blink still acknowledges a press without moving the cloud.
            if let hop, hop < 0.18 { eyes = 0.12 }
            return
        }

        // Round off the centre so crossing the face doesn't flip the eyes.
        let distance = hypot(pointer.width, pointer.height)
        let radius = hypot(52, distance)
        gaze = CGSize(width: 0.155 * pointer.width / radius, height: 0.125 * pointer.height / radius)

        let t = max(0, age)
        let float = sin(2 * .pi * t / 3.6)
        lift = 0.035 * float
        roll = 3 * sin(2 * .pi * t / 4.7)
        stretch += 0.016 * float
        // Unfurl from a dot and settle. The face stays upright as the lobes turn.
        if t < 0.65 {
            scale = 1 - 0.88 * exp(-8 * t) * cos(14 * t)
            spin = -48 * pow(1 - t / 0.65, 3)
        }
        let cycle = t.truncatingRemainder(dividingBy: 12)
        for blink in [2.4, 2.67, 6.8, 10.5] where abs(cycle - blink) < 0.09 {
            eyes = 1 - 0.88 * pow(cos((cycle - blink) / 0.09 * .pi / 2), 2)
        }
        // Occasionally lean over for a closer look, then settle back.
        if cycle > 5, cycle < 6.8 {
            roll -= 11 * pow(sin(.pi * (cycle - 5) / 1.8), 2)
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
            eyes = 1 - 0.85 * squash
        }
    }
}

/// Six soft lobes traced in a 100 x 100 design space.
private struct Puff: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width / 100, y: rect.minY + y * rect.height / 100)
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

struct CloudBuddy: View {
    let size: CGFloat
    let motion: CloudMotion
    var voice: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let stretch = motion.stretch + (reduce ? 0 : 0.07 * voice)
        ZStack {
            Puff()
                .fill(LinearGradient(colors: [.white, Color(nsColor: NSColor(hex: 0xECEFFA)),
                                              Color(nsColor: NSColor(hex: 0xDCE2F2))],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
                    .shadow(.inner(color: Color.indigo.opacity(0.16), radius: size * 0.09, x: -size * 0.03, y: -size * 0.055))
                    .shadow(.inner(color: .white.opacity(0.85), radius: size * 0.045, x: size * 0.025, y: size * 0.03)))
                .overlay(Puff().stroke(.black.opacity(contrast == .increased ? 0.6 : 0.08), lineWidth: 0.75))
                .rotationEffect(.degrees(motion.spin))
            HStack(spacing: size * 0.095) {
                ForEach(0..<2, id: \.self) { _ in
                    Ellipse()
                        .fill(LinearGradient(colors: [Color(white: 0.18), Color(white: 0.025)],
                                             startPoint: .topLeading, endPoint: .bottom))
                        .frame(width: size * 0.105, height: size * 0.155 * motion.eyes)
                }
            }
            .offset(x: size * motion.gaze.width, y: size * (motion.gaze.height - 0.065))
            .animation(.easeOut(duration: 0.1), value: motion.gaze)
        }
        .frame(width: size, height: size)
        .compositingGroup()
        .shadow(color: Color.black.opacity(0.18), radius: size * 0.08, y: size * 0.05)
        .shadow(color: Theme.Palette.cloudAccent.opacity(voice * 0.7), radius: size * 0.23)
        .rotationEffect(.degrees(motion.roll))
        .scaleEffect(x: motion.scale / stretch, y: motion.scale * stretch)
        .offset(y: -size * motion.lift)
        .accessibilityHidden(true)
    }
}
