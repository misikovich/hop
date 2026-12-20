import AppKit
import CoreGraphics
import SwiftUI
import Testing
@testable import FreefallClient
@testable import FreefallCore

@MainActor @Suite struct OverlayCraftTests {
    // MARK: - Preview & target sight lifecycle

    @Test func cancelPreviewReturnsToCameraAnchorWhenNotFollowingPointer() {
        var now = 50.0
        let model = BuddyModel()
        model.clock = { now }
        model.reduceMotion = { false }
        model.followPointer = false
        let anchor = CGPoint(x: 720, y: 72)
        let target = CGPoint(x: 220, y: 460)
        let userPointer = CGPoint(x: 1320, y: 600)
        model.cameraAnchor = anchor

        model.set(state: .thinking)
        model.preview(to: target)
        now += 2.0
        model.advance(pointer: userPointer, now: now)
        #expect(model.pose.tip == target && model.previewing)

        model.cancelPreview(pointer: userPointer)
        #expect(!model.previewing)
        #expect(model.flight?.end == anchor)
        now += 2.0
        model.advance(pointer: userPointer, now: now)
        #expect(model.pose.tip == anchor)
        #expect(!model.pose.pointing)
    }

    @Test func targetSightPinsDuringWorkingAndPostLandingDwellThenResets() {
        var now = 10.0
        let model = BuddyModel()
        model.clock = { now }
        model.reduceMotion = { false }
        model.followPointer = false
        let anchor = CGPoint(x: 720, y: 72)
        let target = CGPoint(x: 360, y: 480)
        model.cameraAnchor = anchor

        model.set(state: .working)
        model.fly(to: target)
        now += 2.0
        model.advance(pointer: .zero, now: now)
        #expect(model.pose.tip == target && model.pose.pointing)

        // Remains pinned on the landed target well past 0.5 s while still working.
        now += 2.0
        model.advance(pointer: .zero, now: now)
        #expect(model.pose.tip == target && model.pose.pointing)

        // A fresh landing transitioning to .done keeps the sight for the 0.5 s dwell.
        let secondTarget = CGPoint(x: 500, y: 380)
        model.fly(to: secondTarget)
        now += 2.0
        model.advance(pointer: .zero, now: now)
        model.set(state: .done)
        now += 0.25
        model.advance(pointer: .zero, now: now)
        #expect(model.pose.tip == secondTarget && model.pose.pointing)

        now += 0.4
        model.advance(pointer: .zero, now: now)
        #expect(model.pose.tip == anchor && !model.pose.pointing)

        // Returning to .listening immediately resets tip back to cameraAnchor.
        model.set(state: .working)
        model.fly(to: target)
        now += 2.0
        model.advance(pointer: .zero, now: now)
        #expect(model.pose.tip == target)
        model.set(state: .listening)
        now += 0.1
        model.advance(pointer: .zero, now: now)
        #expect(model.pose.tip == anchor && !model.pose.pointing)
    }

    @Test func confirmationFollowsAPreviewButNotThePreviousActionsDwell() {
        var now = 10.0
        let model = BuddyModel()
        model.clock = { now }
        model.reduceMotion = { false }
        model.followPointer = false
        model.cameraAnchor = CGPoint(x: 720, y: 72)
        let target = CGPoint(x: 360, y: 480)
        model.set(state: .working)
        model.fly(to: target)
        now += 2
        model.advance(pointer: .zero, now: now)
        model.requestConfirm(id: "send", summary: "Send reply", countdown: 10)
        #expect(model.pose.pointing && !model.pointingForConfirmation)
        model.preview(to: target)
        now += 2
        model.advance(pointer: .zero, now: now)
        #expect(model.pose.tip == target && model.pointingForConfirmation)
    }

    @Test func flyClearsActiveTracePath() {
        var now = 20.0
        let model = BuddyModel()
        model.clock = { now }
        model.reduceMotion = { false }
        model.trace([CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100)], duration: 1)
        #expect(model.tracePath != nil)
        model.fly(to: CGPoint(x: 500, y: 500))
        #expect(model.tracePath == nil)
    }

    @Test func cameraEntryGlidesInAndResetsWhenIdle() {
        var now = 1.0
        let model = BuddyModel()
        model.clock = { now }
        model.reduceMotion = { false }
        model.followPointer = false
        model.cameraAnchor = CGPoint(x: 640, y: 72)

        model.set(state: .listening)
        model.advance(pointer: .zero, now: now)
        let first = model.pose.cameraEntry
        #expect(first > 0 && first < 1)
        for _ in 0..<40 {
            now += 1.0 / 60
            model.advance(pointer: .zero, now: now)
        }
        #expect(model.pose.cameraEntry > 0.95)

        model.set(state: .idle)
        now += 1.0 / 60
        model.advance(pointer: .zero, now: now)
        #expect(model.pose.cameraEntry == 0)

        model.reduceMotion = { true }
        model.set(state: .listening)
        now += 1.0 / 60
        model.advance(pointer: .zero, now: now)
        #expect(model.pose.cameraEntry == 1)
    }

    // MARK: - Multi-display pillRect & screen clamping

    @Test func pillRectIsIsolatedPerDisplay() {
        let model = BuddyModel()
        let rect1 = CGRect(x: 100, y: 120, width: 220, height: 34)
        let rect2 = CGRect(x: 1600, y: 200, width: 180, height: 34)

        model.setPillRect(rect1, for: 1)
        #expect(model.pillRect == rect1)

        // Inactive display emitting nil/.null never clobbers display 1.
        model.setPillRect(nil, for: 2)
        #expect(model.pillRect == rect1)
        model.setPillRect(.null, for: 2)
        #expect(model.pillRect == rect1)

        model.setPillRect(rect2, for: 2)
        #expect(model.pillRect == rect1.union(rect2))

        model.setPillRect(nil, for: 1)
        #expect(model.pillRect == rect2)

        model.setPillRect(nil, for: 2)
        #expect(model.pillRect == nil)
    }

    @Test func overlayPlacementClampsInsideDisplayMargins() {
        let screen = CGSize(width: 1280, height: 720)
        let pill = CGSize(width: 300, height: 34)

        let topLeft = OverlayPlacement.clampCenter(CGPoint(x: 10, y: 5), itemSize: pill, in: screen)
        #expect(topLeft.x == CGFloat(166))
        #expect(topLeft.y == CGFloat(41))

        let bottomRight = OverlayPlacement.clampCenter(CGPoint(x: 1275, y: 718), itemSize: pill, in: screen)
        #expect(bottomRight.x == CGFloat(1114))
        #expect(bottomRight.y == CGFloat(687))

        let companion = CGPoint(x: 640, y: 72)
        let target = CGPoint(x: 1920, y: 400)
        #expect(OverlayPlacement.pillAnchor(companion: companion, tip: target, pointing: true, confirmActive: true) == target)
        #expect(OverlayPlacement.pillAnchor(companion: companion, tip: target, pointing: true, confirmActive: false) == companion)
        #expect(OverlayPlacement.clampedCloudY(tipY: 20, offset: -30) >= 42)
    }

    @Test func flightNearTopEdgeAvoidsClippingAboveDisplay() {
        let f = Flight.plan(from: CGPoint(x: 200, y: 72), to: CGPoint(x: 800, y: 72), at: 0)
        #expect(f.control.y > 72)

        let vertical = Flight.plan(from: CGPoint(x: 300, y: 200), to: CGPoint(x: 300, y: 600), at: 0)
        #expect(vertical.control.x < 300)
    }

    // MARK: - Final transcript expiry

    @Test func finalTranscriptExpiresWhileInterimStaysVisible() {
        var now = 200.0
        let model = BuddyModel()
        model.clock = { now }
        model.reduceMotion = { false }

        model.transcript("open mail", final: false)
        now += 10.0
        model.advance(pointer: .zero, now: now)
        #expect(model.bubble?.text == "open mail")
        #expect(model.bubble?.opacity(at: now) == 1)

        model.transcript("open mail", final: true)
        let start = now
        now = start + 2.5
        model.advance(pointer: .zero, now: now)
        #expect(model.bubble != nil && model.bubble?.opacity(at: now) == 1)

        now = start + 2.6 + Theme.Duration.slow / 2
        let midOpacity = model.bubble?.opacity(at: now) ?? -1
        #expect(midOpacity > 0 && midOpacity < 1)

        now = start + 2.6 + Theme.Duration.slow + 0.05
        model.advance(pointer: .zero, now: now)
        #expect(model.bubble == nil)
    }

    // MARK: - Drawing layer craft

    @Test func noteCardAcceptsDismissHandlerAndRenders() {
        var closed = false
        let card = NoteCard(text: "Click Continue to save.", icon: "info.circle", accent: Theme.Palette.canopy) {
            closed = true
        }
        let img = DrawShots.render(card.frame(width: 240), size: CGSize(width: 240, height: 100), scale: 1)
        #expect(img != nil)
        card.onClose()
        #expect(closed)
    }

    @Test func drawingStoreStopsPublishingWhenIdle() throws {
        let store = DrawingStore()
        var answer = DrawItem(spec: DrawSpec(shape: .answer, text: "Hello"), place: DrawPlacement(rect: .zero), start: 10, drawTime: 0.45)
        answer.until = .infinity
        try store.add(answer)

        store.tick(10.2)
        #expect(store.now == 10.2)  // still drawing/fading in

        store.tick(12.0)
        #expect(store.now == 10.2)  // settled: no idle 60 Hz publish
        #expect(!store.needsFrame(at: 12.0))

        // Non-kept item wakes back up when its fade-out window starts.
        let note = DrawItem(spec: DrawSpec(shape: .card, text: "Temp"), place: DrawPlacement(rect: .zero), start: 20, life: 6, drawTime: 0.45)
        try store.add(note)
        let afterAdd = store.now
        store.tick(22.0)
        #expect(store.now == afterAdd)
        store.tick(note.until + 0.1)
        #expect(store.now == note.until + 0.1)
    }

    @Test func closeRectFollowsLabelWidthAndStepIconShiftsAwayFromBadge() {
        let short = DrawItem(spec: DrawSpec(shape: .label, text: "Go"), place: DrawPlacement(rect: .zero, anchor: CGPoint(x: 200, y: 100)), start: 0)
        let long = DrawItem(spec: DrawSpec(shape: .label, text: "Click Export PDF Now"), place: DrawPlacement(rect: .zero, anchor: CGPoint(x: 200, y: 100)), start: 0)
        #expect(DrawMetrics.closeRect(for: long).midX > DrawMetrics.closeRect(for: short).midX)

        let step = DrawItem(spec: DrawSpec(shape: .step, step: 1, text: "Save", icon: "star.fill"),
                            place: DrawPlacement(rect: .zero, anchor: CGPoint(x: 400, y: 200)), start: 0)
        let anchor = DrawMetrics.labelAnchor(for: step, bounds: CGRect(x: 0, y: 0, width: 1000, height: 800))
        let pill = DrawMetrics.labelRect("Save", icon: "star.fill", at: anchor)
        let badgeLeft = step.place.anchor.x - DrawMetrics.badge / 2
        #expect(pill.maxX <= badgeLeft - 5.9)
    }

    // MARK: - WCAG AA contrast

    @Test func paletteInkTokensMeetWCAGAAInLightAndDarkModes() throws {
        func luminance(of color: Color, appearance name: NSAppearance.Name) throws -> Double {
            let appearance = try #require(NSAppearance(named: name))
            var nsColor = NSColor.black
            appearance.performAsCurrentDrawingAppearance {
                nsColor = NSColor(color).usingColorSpace(.sRGB) ?? .black
            }
            func linear(_ c: CGFloat) -> Double {
                let v = Double(c)
                return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(nsColor.redComponent) + 0.7152 * linear(nsColor.greenComponent) + 0.0722 * linear(nsColor.blueComponent)
        }
        func contrast(_ a: Color, _ b: Color, appearance: NSAppearance.Name) throws -> Double {
            let la = try luminance(of: a, appearance: appearance)
            let lb = try luminance(of: b, appearance: appearance)
            return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
        }
        for mode in [NSAppearance.Name.aqua, .darkAqua] {
            for bg in [Theme.Palette.surface, Theme.Palette.surfaceSunken] {
                for fg in [Theme.Palette.ink, Theme.Palette.ink2, Theme.Palette.ink3] {
                    let ratio = try contrast(fg, bg, appearance: mode)
                    #expect(ratio >= 4.5, "Expected >= 4.5:1 for \(mode.rawValue), got \(ratio)")
                }
            }
        }
    }

    // MARK: - View smoke renders

    @Test func cloudHopButtonAcceptsOnActivateAndRenders() {
        let model = BuddyModel()
        model.set(state: .listening)
        let view = CloudHopButton(model: model, onActivate: {})
        let img = DrawShots.render(view, size: CGSize(width: 120, height: 110), scale: 1)
        #expect(img != nil)
    }

    // MARK: - Vertical stacking under Hop & exit / state-change animations

    @Test func bubbleCentersUnderHopAndBelowPillWithoutOverlap() {
        let bounds = CGSize(width: 1440, height: 900)
        let companion = CGPoint(x: 720, y: 72)
        let pillSize = CGSize(width: 160, height: 26)
        let bubbleSize = CGSize(width: 260, height: 48)
        let pillCenter = OverlayPlacement.pillCenter(anchor: companion, atCamera: true, pillSize: pillSize, in: bounds)
        let withPill = OverlayPlacement.bubbleCenter(
            companion: companion, atCamera: true, pillUnderCompanion: true,
            pillCenter: pillCenter, pillSize: pillSize, bubbleSize: bubbleSize, in: bounds
        )
        #expect(abs(withPill.x - companion.x) < 0.01)
        let pillBottom = pillCenter.y + pillSize.height / 2
        let bubbleTop = withPill.y - bubbleSize.height / 2
        #expect(bubbleTop >= pillBottom + 9.9)

        let withoutPill = OverlayPlacement.bubbleCenter(
            companion: companion, atCamera: true, pillUnderCompanion: false,
            pillCenter: nil, pillSize: pillSize, bubbleSize: bubbleSize, in: bounds
        )
        #expect(abs(withoutPill.x - companion.x) < 0.01)
        #expect(withoutPill.y - bubbleSize.height / 2 >= companion.y + 22 + 9.9)
        #expect(withoutPill.y < withPill.y)

        // Distant pill (confirm anchored on a target far from Hop) does not push the bubble down.
        let farPillCenter = CGPoint(x: 200, y: 700)
        let withFarPill = OverlayPlacement.bubbleCenter(
            companion: companion, atCamera: true, pillUnderCompanion: false,
            pillCenter: farPillCenter, pillSize: pillSize, bubbleSize: bubbleSize, in: bounds
        )
        #expect(withFarPill == withoutPill)
    }

    @Test func exitAnimationDecaysAndRespectsReduceMotionAndVisibility() {
        var now = 10.0
        let model = BuddyModel()
        model.clock = { now }
        model.reduceMotion = { false }
        model.followPointer = false
        model.cameraAnchor = CGPoint(x: 720, y: 72)

        model.set(state: .listening)
        model.advance(pointer: .zero, now: now)
        #expect(model.pose.cloud != nil && model.pose.exitProgress == 0)

        model.set(state: .idle)
        now += 0.01
        model.advance(pointer: .zero, now: now)
        #expect(model.pose.cloud == nil)
        #expect(model.pose.cameraEntry == 0)
        #expect(model.pose.exitCloud != nil && model.pose.exitAtCamera)
        #expect(model.pose.exitProgress > 0.9 && model.pose.exitProgress <= 1)

        now += Theme.Motion.overlayDuration / 2
        model.advance(pointer: .zero, now: now)
        #expect(abs(model.pose.exitProgress - 0.125) < 0.001)

        now += 0.2
        model.advance(pointer: .zero, now: now)
        #expect(model.pose.exitCloud == nil && model.pose.exitProgress == 0)

        // Reduce Motion skips exit animation.
        model.reduceMotion = { true }
        model.set(state: .listening)
        now += 0.02
        model.advance(pointer: .zero, now: now)
        model.set(state: .idle)
        now += 0.02
        model.advance(pointer: .zero, now: now)
        #expect(model.pose.exitCloud == nil && model.pose.exitProgress == 0)

        // Hiding the companion skips exit animation.
        model.reduceMotion = { false }
        model.set(state: .listening)
        now += 0.02
        model.advance(pointer: .zero, now: now)
        model.visible = false
        now += 0.02
        model.advance(pointer: .zero, now: now)
        #expect(model.pose.exitCloud == nil && model.pose.exitProgress == 0)
    }

    @Test func stepsKeepIdentityThroughCompletionFadeAndEviction() {
        func row(_ id: Int) -> ActivityCard.Row { .init(id: String(id), text: "Step \(id)", mark: .done) }
        var card = ActivityCard(title: "Mail", started: .now, rows: (1...4).map(row))
        card.rows[3] = .init(id: "4", text: "Opening Mail", mark: .active)
        let initial = card.displayRows
        card.rows = (2...5).map(row)
        card.faded = [row(1)]
        #expect(card.displayRows.prefix(4).map(\.id) == initial.map(\.id))
        #expect(card.displayRows[3].row == row(4))
        #expect(card.displayRows.map(\.depth) == [1, 0, 0, 0, 0])
        card.rows = (3...6).map(row)
        card.faded = [row(1), row(2)]
        let full = card.displayRows
        #expect(full.map(\.depth) == [2, 1, 0, 0, 0, 0])
        card.rows = (4...7).map(row)
        card.faded = [row(2), row(3)]
        #expect(card.displayRows.dropLast().map(\.id) == full.dropFirst().map(\.id))
    }

    @Test func stateChangesBlendFromTheLastFrameWithoutOvershoot() throws {
        var now = 30.0
        let model = BuddyModel()
        model.clock = { now }
        model.reduceMotion = { false }
        model.followPointer = false
        model.cameraAnchor = CGPoint(x: 720, y: 72)
        model.set(state: .listening)
        model.advance(pointer: .zero, now: now)
        now += 0.5
        model.advance(pointer: .zero, now: now)
        let listening = try #require(model.pose.cloud)
        model.set(state: .thinking)
        now += 0.08
        model.advance(pointer: .zero, now: now)
        let mid = try #require(model.pose.cloud)
        #expect(mid.eyes < listening.eyes && mid.eyes > 1)
        #expect(mid.scale == 1)
        model.set(state: .error)
        model.advance(pointer: .zero, now: now)
        #expect(model.pose.cloud?.eyes == mid.eyes)
        #expect(model.pose.cloud?.gaze == mid.gaze)
        var tilt = mid.eyeTilt
        for _ in 0..<20 {
            now += 1.0 / 60
            model.advance(pointer: .zero, now: now)
            let frame = try #require(model.pose.cloud)
            #expect(frame.eyeTilt >= tilt && frame.eyeTilt <= 14)
            #expect(frame.scale == 1 && model.pose.shake == 0)
            tilt = frame.eyeTilt
        }
        #expect(tilt == 14)

        model.reduceMotion = { true }
        model.set(state: .paused)
        model.advance(pointer: .zero, now: now)
        #expect(model.pose.cloud?.eyeTilt == 0 && model.pose.cloud?.lift == 0)
    }

    @Test func answerVisibleKeepsHopActive() {
        var now = 30.0
        let model = BuddyModel()
        model.clock = { now }
        model.followPointer = false
        model.cameraAnchor = CGPoint(x: 720, y: 72)
        model.set(state: .thinking)
        model.advance(pointer: .zero, now: now)
        model.answerVisible = true
        model.set(state: .idle)
        now += 0.05
        model.advance(pointer: .zero, now: now)
        #expect(model.pose.cloud != nil)

        model.answerVisible = false
        now += 0.05
        model.advance(pointer: .zero, now: now)
        #expect(model.pose.cloud == nil)
    }

    @Test func appsPidAtSkipsDockAndSystemChromeWhileKeepingAppMenus() {
        func win(_ pid: pid_t, layer: Int, owner: String, rect: CGRect, alpha: Double = 1.0) -> [String: Any] {
            [
                kCGWindowOwnerPID as String: pid,
                kCGWindowLayer as String: layer,
                kCGWindowOwnerName as String: owner,
                kCGWindowAlpha as String: alpha,
                kCGWindowBounds as String: [
                    "X": rect.minX, "Y": rect.minY, "Width": rect.width, "Height": rect.height,
                ],
            ]
        }
        let full = CGRect(x: 0, y: 0, width: 1710, height: 1112)
        let stack: [[String: Any]] = [
            win(14110, layer: 999, owner: "Hop", rect: full),
            win(424, layer: 24, owner: "Window Server", rect: CGRect(x: 0, y: 0, width: 1710, height: 38)),
            win(660, layer: 20, owner: "Dock", rect: full),
            win(1014, layer: 0, owner: "Helium", rect: CGRect(x: 0, y: 38, width: 1710, height: 1009)),
        ]
        let found = Apps.pidAt(CGPoint(x: 750, y: 500), windows: stack, excluding: [14110]) { pid, owner in
            owner == "Window Server" || pid == 660
        }
        #expect(found == 1014)

        // Even without the process callback flagging Dock, layer 20 is skipped.
        let foundByLayerOnly = Apps.pidAt(CGPoint(x: 750, y: 500), windows: stack, excluding: [14110]) { _, _ in false }
        #expect(foundByLayerOnly == 1014)

        // Non-system popup menu (layer 101) owned by an app still wins over layer 0.
        let withMenu: [[String: Any]] = [
            win(1014, layer: 101, owner: "Helium", rect: CGRect(x: 700, y: 400, width: 180, height: 220)),
            win(1052, layer: 0, owner: "Telegram", rect: CGRect(x: 0, y: 38, width: 1710, height: 1009)),
        ]
        let menuHit = Apps.pidAt(CGPoint(x: 750, y: 500), windows: withMenu, excluding: [14110]) { _, _ in false }
        #expect(menuHit == 1014)
    }
}
