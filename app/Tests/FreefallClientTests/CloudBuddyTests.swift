import AppKit
import Testing
@testable import FreefallClient

@MainActor @Suite struct CloudBuddyTests {
    @Test func gazeTracksInScreenCoordinatesAndStaysOnTheFace() {
        func gaze(_ x: CGFloat, _ y: CGFloat) -> CGSize {
            CloudMotion(age: 1, pointer: CGSize(width: x, height: y), reduce: false).gaze
        }
        #expect(gaze(0, 0) == .zero)
        #expect(gaze(-100, 40).width < 0 && gaze(-100, 40).height > 0)
        #expect(gaze(100, -40).width > 0 && gaze(100, -40).height < 0)
        #expect(gaze(1, 0).width < gaze(20, 0).width)
        #expect(gaze(10000, 0).width <= 0.155)
        #expect(gaze(0, 10000).height <= 0.125)
    }

    @Test func hopSpringsUpAndLandsWithoutChangingTheRestingPose() {
        func frame(_ t: Double? = nil) -> CloudMotion {
            CloudMotion(age: 1, pointer: .zero, hop: t, reduce: false)
        }
        #expect(frame(0.075).stretch < frame().stretch)
        #expect(frame(0.27).lift > frame().lift)
        #expect(frame(0.46).stretch < frame().stretch)
        #expect(frame(0.6) == frame())
        #expect(CloudMotion(age: 2.4, pointer: .zero, reduce: false).eyes < 0.2)
    }

    @Test func reducedMotionSkipsTheEntranceDriftAndJump() {
        let rest = CloudMotion(age: 0, pointer: .zero, reduce: true)
        let jump = CloudMotion(age: 4, pointer: CGSize(width: 100, height: 15), hop: 0.27, reduce: true)
        #expect(rest.scale == 1 && rest.lift == 0)
        #expect(jump == rest)
    }

    @Test func popsOncePerActivationAndTracksEvenWhenTheBuddyIsParked() throws {
        let model = BuddyModel()
        model.followPointer = false
        let tip = model.pose.tip
        let left = CGPoint(x: tip.x - 100, y: tip.y)
        let right = CGPoint(x: tip.x + 100, y: tip.y)
        let start = BuddyModel.now
        model.set(state: .listening)
        model.advance(pointer: left, now: start)
        let first = try #require(model.pose.cloud)
        model.advance(pointer: tip, now: start + 0.5)
        #expect(model.pose.cloud?.gaze == CGSize.zero)
        model.set(state: .thinking)
        model.advance(pointer: right, now: start + 1)
        let settled = try #require(model.pose.cloud)
        #expect(model.pose.tip == tip)
        if !Theme.Motion.reduce {
            #expect(first.gaze.width < 0 && settled.gaze.width > 0)
            #expect(first.scale < settled.scale)
        }
        model.set(state: .idle)
        model.advance(pointer: left, now: start + 2)
        #expect(model.pose.cloud == nil)
        model.set(state: .listening)
        model.advance(pointer: left, now: start + 3)
        #expect(model.pose.cloud == first)
        model.visible = false
        model.advance(pointer: right, now: start + 4)
        #expect(model.pose.cloud == nil)
    }

    @Test func hopStaysBelowTheCameraThroughErrorsAndActions() {
        let model = BuddyModel()
        let anchor = CGPoint(x: -840, y: 72)
        let target = CGPoint(x: 420, y: 500)
        model.cameraAnchor = anchor
        model.followPointer = false
        model.set(state: .listening)
        model.advance(pointer: target)
        #expect(model.pose.atCamera && model.pose.tip == anchor && model.pose.cloud != nil)
        model.set(state: .thinking)
        model.advance(pointer: .zero)
        #expect(model.pose.tip == anchor)
        model.showError("Permission required")
        model.advance(pointer: target)
        #expect(model.pose.companionCenter == anchor)
        model.preview(to: target)
        model.advance(pointer: .zero, now: BuddyModel.now + 2)
        #expect(model.pose.companionCenter == anchor && model.pose.tip == target && model.pose.pointing)
    }

    /// With Reduce Motion (as on CI's Macs) the preview has no flight to hold
    /// Hop on the target; it must still stay there instead of following the pointer.
    @Test(arguments: [false, true])
    func hopStaysAboveThePreciseHotspotDuringPreviewAndConfirmation(reduce: Bool) {
        let model = BuddyModel()
        model.reduceMotion = { reduce }
        let target = CGPoint(x: 400, y: 140)
        model.set(state: .thinking)
        model.preview(to: target)
        model.advance(pointer: .zero, now: BuddyModel.now + 2)
        #expect(model.pose.tip == target && model.pose.pointing)
        #expect(model.pose.cloud != nil && model.pose.cloudOffset < 0)
        model.requestConfirm(id: "a", summary: "Press Search", countdown: 10)
        model.advance(pointer: .zero, now: BuddyModel.now + 3)
        #expect(model.confirm != nil && model.pose.cloud != nil)
    }

    @Test func allSevenStatesHaveDistinctExpressions() {
        let idle = CloudMotion(age: 1, pointer: .zero, state: .idle, reduce: false)
        let listening = CloudMotion(age: 1, pointer: .zero, state: .listening, reduce: false)
        let thinking = CloudMotion(age: 1, pointer: .zero, state: .thinking, reduce: false)
        let working = CloudMotion(age: 1, pointer: .zero, state: .working, reduce: false)
        let waiting = CloudMotion(age: 1, pointer: .zero, state: .waiting, reduce: false)
        let error = CloudMotion(age: 1, pointer: .zero, state: .error, reduce: false)
        let done = CloudMotion(age: 1, pointer: .zero, state: .done, reduce: false)

        #expect(idle.state == .idle && !idle.smile && idle.eyeTilt == 0)
        #expect(listening.state == .listening && listening.eyes > idle.eyes && listening.eyeWidth > 1)
        #expect(thinking.state == .thinking && thinking.gaze.width > 0 && thinking.gaze.height < 0 && thinking.shimmer > 0)
        #expect(working.state == .working && working.eyes < idle.eyes && working.eyeTilt > 0)
        #expect(waiting.state == .waiting && waiting.lift > idle.lift && waiting.eyes > idle.eyes)
        #expect(error.state == .error && error.eyes < working.eyes && error.eyeTilt > working.eyeTilt)
        #expect(done.state == .done && done.smile)
    }

    @Test func hopDoesNotSnapOpenMidBlink() {
        let midBlinkNoHop = CloudMotion(age: 2.4, pointer: .zero, hop: nil, reduce: false)
        let midBlinkWithHop = CloudMotion(age: 2.4, pointer: .zero, hop: 0.25, reduce: false)
        #expect(midBlinkNoHop.eyes < 0.2)
        #expect(midBlinkWithHop.eyes <= midBlinkNoHop.eyes)
    }

    @Test func reduceMotionPreservesSemanticExpressionsWithoutMovement() {
        let done = CloudMotion(age: 1, pointer: CGSize(width: 80, height: 40), state: .done, reduce: true)
        let error = CloudMotion(age: 1, pointer: .zero, state: .error, reduce: true)
        let thinking = CloudMotion(age: 1, pointer: .zero, state: .thinking, reduce: true)
        #expect(done.smile && done.scale == 1 && done.lift == 0 && done.roll == 0)
        #expect(error.eyes < 0.6 && error.eyeTilt > 0 && error.scale == 1 && error.lift == 0)
        #expect(thinking.gaze.width > 0 && thinking.gaze.height < 0 && thinking.lift == 0)
    }

    @Test func workingStateGazesTowardTargetWhileWaitingTracksPointer() throws {
        var now = 100.0
        let model = BuddyModel()
        model.clock = { now }
        model.reduceMotion = { false }
        model.followPointer = false
        model.cameraAnchor = CGPoint(x: 700, y: 72)

        let targetLeft = CGPoint(x: 200, y: 500)
        let pointerRight = CGPoint(x: 1300, y: 120)

        model.set(state: .working)
        model.fly(to: targetLeft)
        now += 2.0
        model.advance(pointer: pointerRight, now: now)
        #expect(model.pose.tip == targetLeft && model.pose.pointing)
        let workingGaze = try #require(model.pose.cloud?.gaze)
        #expect(workingGaze.width < 0 && workingGaze.height > 0)

        model.requestConfirm(id: "c1", summary: "Click Save", countdown: 10)
        now += 0.1
        model.advance(pointer: pointerRight, now: now)
        let waitingGaze = try #require(model.pose.cloud?.gaze)
        #expect(waitingGaze.width > 0)
    }
}
