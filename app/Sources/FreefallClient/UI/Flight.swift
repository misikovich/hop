import CoreGraphics
import Foundation

/// The cursor's flight from S to T: a quadratic Bezier that always arcs over
/// (up the screen) to the target of an action. Coordinates are
/// Quartz global points (Y down). Pure math, unit tested.
public struct Flight: Equatable, Sendable {
    public var start: CGPoint
    public var control: CGPoint
    public var end: CGPoint
    public var duration: Double
    public var startTime: Double

    public static func plan(from s: CGPoint, to t: CGPoint, at time: Double) -> Flight {
        let dx = t.x - s.x, dy = t.y - s.y
        let rawD = hypot(dx, dy)
        let d = max(0.001, rawD)
        let mid = CGPoint(x: (s.x + t.x) / 2, y: (s.y + t.y) / 2)
        guard rawD >= 0.5 else {
            return Flight(start: s, control: mid, end: t, duration: Theme.Buddy.flightDuration(d), startTime: time)
        }
        // The two unit normals of S->T; pick the one pointing up the screen (negative Y),
        // and always arc left for vertical flights regardless of floating-point sign.
        var n = CGPoint(x: -dy / d, y: dx / d)
        if abs(dx) < 0.5 {
            n = CGPoint(x: -1, y: 0)
        } else if n.y > 0 {
            n = CGPoint(x: -n.x, y: -n.y)
        }
        let lift = Theme.Buddy.arcLift(d)
        // Near the top of the screen (e.g. launching from cameraAnchor), flip an
        // upward arc downward so the flight never clips above the display.
        if min(s.y, t.y) < 120 && n.y < 0 && mid.y + n.y * lift < 48 {
            n = CGPoint(x: -n.x, y: -n.y)
        }
        let c = CGPoint(x: mid.x + n.x * lift, y: mid.y + n.y * lift)
        return Flight(start: s, control: c, end: t, duration: Theme.Buddy.flightDuration(d), startTime: time)
    }

    /// Peak speed about 8% into the flight, then coast to rest. Subtract a
    /// fast-decaying term so the cursor launches from rest without a jump.
    static func ease(_ u: Double) -> (position: Double, speed: Double) {
        let remaining = 1 - u
        let coastPower = 1.5, launchPower = 40.0
        let coast = pow(remaining, coastPower)
        let launch = pow(remaining, launchPower)
        // Integrate the same speed curve for position, normalized to unit travel.
        let area = 1 / (coastPower + 1) - 1 / (launchPower + 1)
        let distanceLeft = remaining * (coast / (coastPower + 1) - launch / (launchPower + 1)) / area
        return (1 - distanceLeft, (coast - launch) / area)
    }

    /// Linear progress 0...1 at `time`.
    public func progress(at time: Double) -> Double { min(max((time - startTime) / duration, 0), 1) }
    public func finished(at time: Double) -> Bool { time >= startTime + duration }

    public func point(_ e: Double) -> CGPoint {
        let a = (1 - e) * (1 - e), b = 2 * (1 - e) * e, c = e * e
        return CGPoint(x: a * start.x + b * control.x + c * end.x, y: a * start.y + b * control.y + c * end.y)
    }

    public func tangent(_ e: Double) -> CGPoint {
        CGPoint(x: 2 * (1 - e) * (control.x - start.x) + 2 * e * (end.x - control.x),
                y: 2 * (1 - e) * (control.y - start.y) + 2 * e * (end.y - control.y))
    }

    /// The long axis follows the direction of motion, relaxing to a circle at rest.
    static func stretch(velocity v: CGPoint) -> (tilt: Double, scale: Double) {
        let speed = hypot(v.x, v.y)
        guard speed > 0 else { return (0, 1) }
        return (atan2(v.y, v.x) * 180 / .pi, 1 + 0.12 * min(speed / 1300, 1))
    }

    public func pose(at time: Double) -> (point: CGPoint, tilt: Double, scale: Double) {
        guard !finished(at: time) else { return (end, 0, 1) }
        let (e, speed) = Self.ease(progress(at: time))
        let tan = tangent(e)
        let rate = speed / duration
        let motion = Self.stretch(velocity: CGPoint(x: tan.x * rate, y: tan.y * rate))
        return (point(e), motion.tilt, motion.scale)
    }

    /// Sample a short ribbon along the actual arc, limited in both time and length.
    /// Each sample is a center, diameter and opacity, newest first.
    public func trail(at time: Double) -> [(CGPoint, CGFloat, Double)] {
        guard time > startTime, !finished(at: time) else { return [] }
        let e = Self.ease(progress(at: time)).position
        let previous = Self.ease(progress(at: time - Theme.Buddy.trailDuration)).position
        let distance = hypot(end.x - start.x, end.y - start.y)
        guard distance > 0 else { return [] }
        // The tangent is longest at the ends of this symmetric arc.
        let maxSpeed = hypot(distance, 2 * Theme.Buddy.arcLift(distance))
        let span = min(e - previous, Theme.Buddy.trailLength / maxSpeed)
        let length = span * distance
        guard length > Theme.Buddy.diameter / 2 else { return [] }
        let alpha = 0.48 * min(1, length / 40)
        return (0...Theme.Buddy.trailSamples).map { i in
            let k = Double(i) / Double(Theme.Buddy.trailSamples)
            return (point(e - span * k), 15 * (1 - k) * (1 - k), alpha * (1 - k))
        }
    }
}
