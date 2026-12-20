import CoreGraphics
import Foundation
import Testing
@testable import FreefallCore

private let fullHDVisible = CGRect(x: 0, y: 70, width: 1920, height: 985)
private let notchedVisible = CGRect(x: 0, y: 60, width: 1512, height: 890)
private let aboveVisible = CGRect(x: -320, y: 1080, width: 2560, height: 1415)

@Test func commandBoxMaxHeightRespectsVisibleFrame() {
    #expect(CommandBox.maxHeight(visibleFrame: fullHDVisible) == 937)
    #expect(CommandBox.maxHeight(visibleFrame: notchedVisible) == 842)
    #expect(CommandBox.maxHeight(visibleFrame: aboveVisible) == 1367)
}

@Test func openShortcutDefaultsToShiftCommandSpaceAndKeepsAnExplicitNone() throws {
    #expect(CompanionSettings().open == Shortcut.defaultOpen)
    #expect(Shortcut.defaultOpen.display == "⇧⌘Space")
    #expect(ShortcutRules.conflict(Shortcut.defaultOpen) == nil)
    #expect(Shortcut.defaultOpen != Shortcut.defaultTalk)
    #expect(Shortcut.defaultOpen != Shortcut(keyCode: 49, modifiers: [.control, .shift]))
    #expect(!Shortcut.defaultOpen.modifiers.isSuperset(of: [.control, .option]))
    #expect(ShortcutRules.allowed(Shortcut.defaultOpen, others: [Shortcut.defaultTalk]))
    let old = try JSONDecoder().decode(CompanionSettings.self, from: Data(#"{"memoryEnabled":true}"#.utf8))
    #expect(old.open == Shortcut.defaultOpen)
    var off = CompanionSettings()
    off.open = nil
    let back = try JSONDecoder().decode(CompanionSettings.self, from: JSONEncoder().encode(off))
    #expect(back.open == nil)
    var clash = CompanionSettings()
    clash.talk = Shortcut.defaultOpen
    let loaded = try JSONDecoder().decode(CompanionSettings.self, from: JSONEncoder().encode(clash))
    #expect(loaded.talk == Shortcut.defaultOpen)
    #expect(loaded.open == nil)
}

@Test func defaultOpenShortcutIsFreeOnAMacWithFiveKeyboardLayouts() {
    for sources in [1, 2, 5] {
        #expect(!SystemShortcuts.holds(Shortcut.defaultOpen, symbolicHotKeys: nil, keyboardSources: sources))
        let talk = SystemShortcuts.defaultTalk(symbolicHotKeys: nil, keyboardSources: sources)
        #expect(talk != Shortcut.defaultOpen)
        #expect(CommandBox.openShortcutProblem(open: Shortcut.defaultOpen, talk: talk, stop: nil, systemHeld: false) == nil)
    }
    #expect(Shortcut.defaultOpen != SystemShortcuts.fallbackTalk)
}

@Test func openShortcutClashesAreSaidPlainly() {
    let open = Shortcut.defaultOpen
    let talk = Shortcut.defaultTalk
    #expect(CommandBox.openShortcutProblem(open: open, talk: talk, stop: nil, systemHeld: false) == nil)
    #expect(CommandBox.openShortcutProblem(open: nil, talk: talk, stop: nil, systemHeld: true) == nil)
    #expect(CommandBox.openShortcutProblem(open: open, talk: open, stop: nil, systemHeld: false)?
        .contains("is your talk shortcut") == true)
    #expect(CommandBox.openShortcutProblem(open: open, talk: talk, stop: open, systemHeld: false)?
        .contains("is your stop shortcut") == true)
    #expect(CommandBox.openShortcutProblem(open: open, talk: talk, stop: nil, systemHeld: true)?
        .contains("switches the keyboard input source") == true)
    #expect(CommandBox.openShortcutProblem(open: open, talk: talk, stop: nil, systemHeld: false, registered: false)?
        .contains("already used by another app") == true)
    #expect(CommandBox.openShortcutProblem(open: open, talk: open, stop: nil, systemHeld: false)?
        .contains("Settings > Shortcuts") == true)
}

@Test func everyFreefallShortcutNeedsItsOwnKeys() {
    let c = ShortcutRules.conflict(Shortcut.defaultTalk, others: [Shortcut.defaultTalk])
    #expect(c?.blocking == true)
    #expect(c?.message.contains("already a Hop shortcut") == true)
    #expect(!ShortcutRules.allowed(Shortcut(keyCode: 53, modifiers: [.control]), others: []))
    #expect(!ShortcutRules.allowed(Shortcut("cmd+space")!, others: []))
}
