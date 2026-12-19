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

    @Test func hopStaysAboveThePreciseHotspotDuringPreviewAndConfirmation() {
        let model = BuddyModel()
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
}
