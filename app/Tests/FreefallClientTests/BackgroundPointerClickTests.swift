import CoreGraphics
import Foundation
import Testing
@testable import FreefallClient
@testable import FreefallCore

/// Chromium drops clicks posted to its process. Background mode clicks it
/// with the pointer, then puts the pointer back, only where the click can
/// land nowhere else. A recording poster only: nothing is posted.
@Suite struct BackgroundPointerClickTests {
    static let pid: pid_t = 4242
    static let click: [OSEvent] = [
        OSEvent(.mouseMove, x: 100, y: 100),
        OSEvent(.mouseDown, x: 100, y: 100),
        OSEvent(.mouseUp, x: 100, y: 100),
    ]

    func executor(front: pid_t?, stack: [StackedWindow]) -> (Executor, RecordingPoster, () -> [CGPoint]) {
        let poster = RecordingPoster()
        let ex = Executor(mode: .background, poster: poster)
        var returned: [CGPoint] = []
        ex.frontmostPID = { front }
        ex.clickWindows = { _ in stack }
        ex.pointerLocation = { (500, 600) }
        ex.pointerReturn = { returned.append($0) }
        return (ex, poster, { returned })
    }

    @Test func clicksWithThePointerAndPutsItBack() {
        let target = StackedWindow(x: 0, y: 0, w: 800, h: 600, isTarget: true, owner: "Helium")
        let (ex, poster, returned) = executor(front: Self.pid, stack: [target])
        let out = ex.clickWithPointer(Self.click, pid: Self.pid, cursor: CGPoint(x: 100, y: 100))
        #expect(out.ok && out.via == "hid-events")
        #expect(poster.log.map(\.1) == [.system, .system, .system])
        #expect(returned() == [CGPoint(x: 500, y: 600)])
        #expect(ex.held.button == nil)
    }

    @Test func refusesWhenTheAppIsNotInFrontOrIsCovered() {
        let target = StackedWindow(x: 0, y: 0, w: 800, h: 600, isTarget: true, owner: "Helium")
        let other = StackedWindow(x: 50, y: 50, w: 200, h: 200, isTarget: false, owner: "Notes")
        for (front, stack) in [(pid_t(7), [target]), (Self.pid, [other, target]), (Self.pid, [])] {
            let (ex, poster, returned) = executor(front: front, stack: stack)
            let out = ex.clickWithPointer(Self.click, pid: Self.pid, cursor: CGPoint(x: 100, y: 100))
            #expect(!out.ok && out.error == Executor.backgroundClickRefused)
            #expect(poster.log.isEmpty && returned().isEmpty)
        }
    }

    @Test func chromiumIsRecognisedByItsRendererHelper() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("chromium-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Some Browser.app")
        let helpers = app.appendingPathComponent("Contents/Frameworks/Some Browser Framework.framework/Helpers")
        try FileManager.default.createDirectory(at: helpers.appendingPathComponent("Some Browser Helper (Renderer).app"),
                                                withIntermediateDirectories: true)
        #expect(SecureFieldMask.isChromium(bundle: app))
        let plain = root.appendingPathComponent("Notes.app/Contents/Frameworks/Thing.framework")
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        #expect(!SecureFieldMask.isChromium(bundle: root.appendingPathComponent("Notes.app")))
    }
}

@Test func fullScreenDockWindowNeverBlocksAPointerClickButTheDockBarDoes() {
    func row(_ owner: String, layer: Int, _ r: CGRect) -> [String: Any] {
        [kCGWindowOwnerName as String: owner, kCGWindowOwnerPID as String: NSNumber(value: owner == "Dock" ? 90 : 91),
         kCGWindowLayer as String: NSNumber(value: layer),
         kCGWindowBounds as String: ["X": r.minX, "Y": r.minY, "Width": r.width, "Height": r.height] as [String: CGFloat]]
    }
    let screen = CGRect(x: 0, y: 0, width: 1710, height: 1112)
    let rows = [row("Dock", layer: 20, screen), row("Dock", layer: 20, CGRect(x: 400, y: 1040, width: 900, height: 72)),
                row("Helium", layer: 0, CGRect(x: 0, y: 38, width: 1710, height: 1009))]
    let kept = Executor.droppingFullScreenChrome(rows, displays: [screen], isChrome: { pid, _ in pid == 90 })
    #expect(kept.count == 2)
    #expect((kept.first?[kCGWindowBounds as String] as? [String: CGFloat])?["Width"] == 900)
}

@Test func aScrollUsesThePointerTooAndPutsItBack() {
    let poster = RecordingPoster()
    let ex = Executor(mode: .background, poster: poster)
    var returned: [CGPoint] = []
    ex.frontmostPID = { 4242 }
    ex.clickWindows = { _ in [StackedWindow(x: 0, y: 0, w: 800, h: 600, isTarget: true)] }
    ex.pointerLocation = { (500, 600) }
    ex.pointerReturn = { returned.append($0) }
    let scroll = [OSEvent(.mouseMove, x: 200, y: 200), OSEvent(.scroll, x: 200, y: 200, dy: -3)]
    let out = ex.clickWithPointer(scroll, pid: 4242, cursor: CGPoint(x: 200, y: 200))
    #expect(out.ok && out.via == "hid-events" && poster.log.map(\.1) == [.system, .system])
    #expect(returned == [CGPoint(x: 500, y: 600)])
}
