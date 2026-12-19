import FreefallClient
import FreefallCore
import SwiftUI

typealias P = Theme.Palette
typealias T = Theme.Typography

/// The Drop as a brand mark.
struct DropMark: View {
    var size: CGFloat = 16
    var body: some View {
        DropShape().fill(Theme.Gradient.body(for: .idle))
            .overlay(DropShape().stroke(.white.opacity(0.9), lineWidth: 1))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct Keycap: View {
    let text: String
    var lit = false
    var body: some View {
        Text(text)
            .font(T.mono)
            .foregroundStyle(P.ink2)
            .padding(.horizontal, 6)
            .frame(height: 20)
            .background(RoundedRectangle(cornerRadius: 5).fill(P.surface))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(lit ? P.canopy : P.hairlineStrong, lineWidth: lit ? 1.5 : 0.5))
    }
}

/// Dry-run | Background | Drive | Guide, styled like the mock (white selected segment on a sunken track).
struct ModeSegments: View {
    @Binding var mode: InputMode
    var driveAllowed: Bool
    @Namespace private var thumbSpace
    @ViewState private var hovered: InputMode?
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let noMotion = reduce || Theme.Motion.reduce
        HStack(spacing: 2) {
            ForEach(InputMode.allCases, id: \.self) { m in
                let disabled = m == .drive && !driveAllowed
                let selected = mode == m
                Button { if !disabled { mode = m } } label: {
                    Text(m.title)
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .foregroundStyle(disabled ? P.ink3 : P.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                        .background {
                            if selected {
                                let thumb = RoundedRectangle(cornerRadius: Theme.Radius.segment)
                                    .fill(P.surface)
                                    .shadow(color: .black.opacity(0.08), radius: 1.5, y: 1)
                                if noMotion {
                                    thumb
                                } else {
                                    thumb.matchedGeometryEffect(id: "modeThumb", in: thumbSpace)
                                }
                            } else if hovered == m && !disabled {
                                RoundedRectangle(cornerRadius: Theme.Radius.segment)
                                    .fill(P.ink.opacity(0.05))
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(disabled)
                .onHover { inside in
                    if inside && !disabled { hovered = m }
                    else if hovered == m { hovered = nil }
                }
                .help(disabled ? "Turn on Allow Drive mode in Settings first" : m.note)
                .accessibilityLabel(m.title)
                .accessibilityHint(disabled ? "Turn on Allow Drive mode in Settings first" : m.note)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9).fill(P.surfaceSunken))
        .animation(noMotion ? nil : Theme.Motion.snappy, value: mode)
    }
}

extension InputMode {
    var title: String {
        switch self {
        case .dryRun: return "Dry-run"
        case .background: return "Background"
        case .drive: return "Drive"
        case .guide: return "Guide"
        }
    }
    var note: String {
        switch self {
        case .dryRun: return "Shows what it would do. Nothing is clicked."
        case .background: return "Acts in your apps while you keep working."
        case .drive: return "Uses your real mouse and keyboard. Move to take over."
        case .guide: return "Explains, points and draws. You do the clicking; it never acts."
        }
    }
}

/// 16 pt status glyph for a step or task: a check, the accent dot for the
/// step running now, a ring for waiting or to do, a red cross for a failure.
/// No loops: the bold step text and the timer already say it is running.
struct StepGlyph: View {
    let status: Step.Status
    var time: Double = 0

    var body: some View {
        ZStack {
            switch status {
            case .done:
                Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(P.ink2)
            case .active:
                Circle().fill(P.canopy).frame(width: 7, height: 7)
            case .waiting:
                Circle().stroke(P.hold, lineWidth: 1.5).padding(2.5)
            case .todo:
                Circle().stroke(P.ink3, lineWidth: 1).padding(3)
            case .failed:
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(P.cutaway)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}

struct SectionHeader: View {
    let text: String
    var trailing: AnyView? = nil
    var body: some View {
        HStack {
            Text(text).font(T.caption).foregroundStyle(P.ink3)
            Spacer()
            trailing
        }
    }
}

/// The one filled button: flat accent, no glow (the onboarding's action colour).
struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @ViewState private var hovering = false

    private static let fill = Color(nsColor: NSColor(hex: 0xC93C12))
    private static let pressed = Color(nsColor: NSColor(hex: 0xB1330D))

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button)
                    .fill(configuration.isPressed ? Self.pressed : Self.fill)
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.button)
                            .fill(.white.opacity(hovering && isEnabled && !configuration.isPressed ? 0.08 : 0))
                    )
            )
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { hovering = $0 }
    }
}

struct SecondaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @ViewState private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(P.ink)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button)
                    .fill(P.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.button)
                            .fill(P.ink.opacity(hovering && isEnabled ? 0.05 : 0))
                    )
            )
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button).stroke(P.hairlineStrong, lineWidth: 0.5))
            .opacity(isEnabled ? (configuration.isPressed ? 0.72 : 1) : 0.45)
            .onHover { hovering = $0 }
    }
}

struct LinkButton: ButtonStyle {
    var color: Color = P.ink2
    @Environment(\.isEnabled) private var isEnabled
    @ViewState private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(T.callout)
            .foregroundStyle(hovering && isEnabled ? P.ink : color)
            .underline(hovering && isEnabled)
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.45)
            .onHover { hovering = $0 }
    }
}

/// Switch tinted in every window state (the system switch greys out
/// in inactive windows, which reads as "off").
struct CanopySwitch: ToggleStyle {
    var tint: Color = P.canopy
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduce

    func makeBody(configuration: Configuration) -> some View {
        let noMotion = reduce || Theme.Motion.reduce
        HStack {
            configuration.label
            Spacer()
            Button {
                guard isEnabled else { return }
                configuration.isOn.toggle()
            } label: {
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(configuration.isOn ? tint : P.ink.opacity(0.22))
                        .overlay(
                            Capsule()
                                .strokeBorder(configuration.isOn ? Color.clear : P.hairlineStrong, lineWidth: 1)
                        )
                        .frame(width: 32, height: 19)
                    Circle()
                        .fill(.white)
                        .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
                        .frame(width: 17, height: 17)
                        .padding(1)
                }
                .animation(noMotion ? nil : Theme.Motion.snappy, value: configuration.isOn)
            }
            .buttonStyle(.plain)
            .disabled(!isEnabled)
            .opacity(isEnabled ? 1 : 0.45)
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
                .disabled(!isEnabled)
        }
    }
}

struct FormHeader: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(T.caption).foregroundStyle(P.ink3) }
}

func formatDuration(_ s: Double) -> String {
    if s < 10 { return String(format: "%.1f s", s) }
    if s < 60 { return String(format: "%.0f s", s) }
    if s < 3600 { return String(format: "%.0f min", s / 60) }
    return String(format: "%.0f h", s / 3600)
}
