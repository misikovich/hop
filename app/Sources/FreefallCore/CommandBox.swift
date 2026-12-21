import CoreGraphics
import Foundation

/// Sizing and shortcut validation for the menu-bar command box popover.
public enum CommandBox {
    public static let reserve: CGFloat = 48

    public static func maxHeight(visibleFrame v: CGRect) -> CGFloat {
        max(0, (v.height - reserve).rounded(.down))
    }

    public static func openShortcutProblem(open: Shortcut?, talk: Shortcut, stop: Shortcut?,
                                           systemHeld: Bool, registered: Bool = true) -> String? {
        guard let open else { return nil }
        let fix = "Pick another in Settings > Shortcuts > Open the command box."
        if open == talk { return "\(open.display) is your talk shortcut, so it cannot also open the command box. \(fix)" }
        if open == stop { return "\(open.display) is your stop shortcut, so it cannot also open the command box. \(fix)" }
        if systemHeld { return "\(open.display) switches the keyboard input source on this Mac. \(fix)" }
        if !registered { return "\(open.display) is already used by another app. \(fix)" }
        return nil
    }
}
