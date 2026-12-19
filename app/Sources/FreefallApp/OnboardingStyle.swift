import AppKit
import FreefallClient
import SwiftUI

/// Onboarding look: big type, few colours, every text pair at least WCAG AA
/// (4.5:1) in light and dark. The colours are hex pairs so the contrast test
/// can check the exact values drawn.
enum OB {
    struct Pair: Equatable { let light: UInt32, dark: UInt32 }

    // One graphite ramp. The brand orange is the only colour in the chrome,
    // and only on the primary action and switches that are on.
    static let inkHex = Pair(light: 0x171717, dark: 0xEDEDED)
    static let ink2Hex = Pair(light: 0x525252, dark: 0xA1A1A6)
    static let surfaceHex = Pair(light: 0xFFFFFF, dark: 0x161618)
    static let cardHex = Pair(light: 0xF5F5F6, dark: 0x1E1E21)
    /// The selected row or segment: one surface step up, never a colour.
    static let cardOnHex = Pair(light: 0xEBEBED, dark: 0x2A2A2E)
    /// The primary button. White text on it passes AA in both modes.
    static let actionHex = Pair(light: 0xC93C12, dark: 0xC93C12)
    static let actionTextHex = Pair(light: 0xFFFFFF, dark: 0xFFFFFF)
    /// Accent text, kept for rare emphasis: on surface and card.
    static let accentTextHex = Pair(light: 0xB33A10, dark: 0xFF9A78)
    /// Granted.
    static let okHex = Pair(light: 0x137A50, dark: 0x4CC38A)
    /// Hairlines.
    static let lineHex = Pair(light: 0xE4E4E7, dark: 0x2E2E33)

    static func color(_ p: Pair) -> Color {
        Color(nsColor: NSColor(name: nil) { app in
            let dark = app.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil
            return NSColor(hex: dark ? p.dark : p.light)
        })
    }

    static let ink = color(inkHex)
    static let ink2 = color(ink2Hex)
    static let surface = color(surfaceHex)
    static let card = color(cardHex)
    static let cardOn = color(cardOnHex)
    static let action = color(actionHex)
    static let actionText = color(actionTextHex)
    static let accentText = color(accentTextHex)
    static let ok = color(okHex)
    static let line = color(lineHex)

    /// Text drawn on a background; the contrast test walks this list.
    static let textPairs: [(name: String, text: Pair, on: Pair)] = [
        ("ink on surface", inkHex, surfaceHex), ("ink2 on surface", ink2Hex, surfaceHex),
        ("ink on card", inkHex, cardHex), ("ink2 on card", ink2Hex, cardHex),
        ("ink on selected card", inkHex, cardOnHex), ("ink2 on selected card", ink2Hex, cardOnHex),
        ("accent on surface", accentTextHex, surfaceHex), ("accent on card", accentTextHex, cardHex),
        ("ok on card", okHex, cardHex), ("ok on surface", okHex, surfaceHex),
        ("button text", actionTextHex, actionHex),
    ]

    /// One easing curve for every move in onboarding.
    static func ease(_ duration: Double) -> Animation { .timingCurve(0.22, 1, 0.36, 1, duration: duration) }

    // MARK: - WCAG

    static func luminance(_ hex: UInt32) -> Double {
        func ch(_ v: UInt32) -> Double {
            let c = Double(v) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * ch((hex >> 16) & 0xFF) + 0.7152 * ch((hex >> 8) & 0xFF) + 0.0722 * ch(hex & 0xFF)
    }

    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

// MARK: - VoiceOver

/// What the onboarding views gave VoiceOver while rendering. Tests turn it on,
/// render each screen and check that every control has a label and a hint.
@MainActor
enum OBAccessibilityLog {
    struct Entry: Equatable { let label: String; let hint: String?; let control: Bool }
    static var recording = false
    static var entries: [Entry] = []
}

extension View {
    /// A control: label and hint for VoiceOver (and the onboarding accessibility test).
    @MainActor
    func obControl(_ label: String, hint: String, value: String? = nil) -> some View {
        if OBAccessibilityLog.recording { OBAccessibilityLog.entries.append(.init(label: label, hint: hint, control: true)) }
        return accessibilityLabel(label).accessibilityHint(hint).accessibilityValue(value ?? "")
    }

    /// Something VoiceOver reads that is not a control (a heading, a status).
    @MainActor
    func obLabel(_ label: String) -> some View {
        if OBAccessibilityLog.recording { OBAccessibilityLog.entries.append(.init(label: label, hint: nil, control: false)) }
        return accessibilityLabel(label)
    }
}

// MARK: - Buttons

struct OBPrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.body, weight: .semibold))
            .foregroundStyle(OB.actionText)
            .padding(.horizontal, 16)
            .frame(minHeight: 36)
            .background(RoundedRectangle(cornerRadius: 8).fill(OB.action))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(enabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 8))
            .animation(OB.ease(0.12), value: configuration.isPressed)
    }
}

struct OBSecondaryButton: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.body, weight: .medium))
            .foregroundStyle(OB.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .background(RoundedRectangle(cornerRadius: 8).fill(configuration.isPressed ? OB.cardOn : OB.card))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(OB.line, lineWidth: 1))
            .opacity(enabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// Quiet text button (Back, Skip, links). `accent` makes it primary text,
/// for the one link a page offers; the rest stay secondary.
struct OBTextButton: ButtonStyle {
    var accent = false
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.body, weight: accent ? .medium : .regular))
            .foregroundStyle(accent ? OB.ink : OB.ink2)
            .padding(.vertical, 4)
            .opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.45)
            .contentShape(Rectangle())
    }
}

/// A two or three way choice: a segmented control drawn in SwiftUI (so it
/// renders to PNG). The selected segment is one surface step up.
struct OBSegments<V: Hashable>: View {
    let label: String
    let options: [(value: V, title: String)]
    @Binding var selection: V
    var enabled = true

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { i in
                let o = options[i]
                let on = o.value == selection
                Button { selection = o.value } label: {
                    Text(o.title).font(.system(.callout, weight: on ? .medium : .regular))
                        .foregroundStyle(on ? OB.ink : OB.ink2)
                        .padding(.horizontal, 12).frame(minHeight: 28)
                        .background(RoundedRectangle(cornerRadius: 6).fill(on ? OB.surface : Color.clear))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? OB.line : Color.clear, lineWidth: 1))
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .obControl("\(label): \(o.title)", hint: "Choose \(o.title) for \(label.lowercased())",
                           value: on ? "Selected" : "Not selected")
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(OB.card))
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .fixedSize()
    }
}

/// On/off switch. VoiceOver reads On or Off; the knob's side says it on screen.
struct OBSwitch: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool
    var hint: String

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body).foregroundStyle(OB.ink)
                    if let detail {
                        Text(detail).font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                ZStack(alignment: isOn ? .trailing : .leading) {
                    Capsule().fill(isOn ? OB.action : OB.cardOn).frame(width: 36, height: 20)
                    Circle().fill(.white).frame(width: 16, height: 16).padding(2)
                }
                .animation(OB.ease(0.15), value: isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .obControl(title, hint: hint, value: isOn ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
    }
}

/// A status in quiet text: a check and the word, or the word alone.
struct OBStatusTag: View {
    let on: Bool
    var onText = "On"
    var offText = "Off"
    var body: some View {
        HStack(spacing: 4) {
            if on { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)) }
            Text(on ? onText : offText).font(.callout)
        }
        .foregroundStyle(on ? OB.ok : OB.ink2)
    }
}

/// The signature: every shortcut is drawn as a key.
struct OBKeycap: View {
    let text: String
    var small = false
    var body: some View {
        Text(text).font(.system(small ? .callout : .body, design: .rounded, weight: .medium)).foregroundStyle(OB.ink)
            .padding(.horizontal, small ? 8 : 12).frame(minWidth: small ? 32 : 40, minHeight: small ? 24 : 32)
            .background(RoundedRectangle(cornerRadius: 6).fill(OB.card))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(OB.line, lineWidth: 1))
            // A key's lower edge: the same hairline, 2 px deeper (no shadow).
            .background(RoundedRectangle(cornerRadius: 6).fill(OB.line).offset(y: 2))
    }
}
