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

/// 16 pt status glyph for a step or task.
struct StepGlyph: View {
    let status: Step.Status
    var time: Double = 0
    @ViewState private var pulsing = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let noMotion = reduce || Theme.Motion.reduce
        ZStack {
            switch status {
            case .done:
                Circle().fill(P.canopySoft)
                Image(systemName: "checkmark").font(.system(size: 7.5, weight: .bold)).foregroundStyle(P.canopy)
            case .active:
                Circle().fill(P.canopySoft)
                Circle().fill(P.canopy).frame(width: 6, height: 6)
                    .opacity(noMotion ? 1 : (pulsing ? 0.35 : 1))
                    .scaleEffect(noMotion ? 1 : (pulsing ? 0.85 : 1.05))
                    .onAppear {
                        guard !noMotion else { return }
                        withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                            pulsing = true
                        }
                    }
                    .onDisappear { pulsing = false }
            case .waiting:
                Circle().stroke(P.hold, lineWidth: 2).padding(2)
            case .todo:
                Circle().stroke(P.ink3, lineWidth: 1).padding(1.5)
            case .failed:
                Circle().fill(P.cutaway.opacity(0.14))
                Image(systemName: "xmark").font(.system(size: 7, weight: .bold)).foregroundStyle(P.cutaway)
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

struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @ViewState private var hovering = false

    private static let top = Color(nsColor: NSColor(hex: 0xE04A1D))
    private static let bottom = Color(nsColor: NSColor(hex: 0xC93C12))
    private static let pressed = Color(nsColor: NSColor(hex: 0xB1330D))

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button)
                    .fill(LinearGradient(
                        colors: configuration.isPressed ? [Self.bottom, Self.pressed] : [Self.top, Self.bottom],
                        startPoint: .top, endPoint: .bottom
                    ))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.button)
                            .fill(.white.opacity(hovering && isEnabled && !configuration.isPressed ? 0.08 : 0))
                    )
            )
            .shadow(color: Self.bottom.opacity(isEnabled ? (hovering ? 0.42 : 0.30) : 0), radius: hovering ? 5 : 3, y: 2)
            .opacity(isEnabled ? (configuration.isPressed ? 0.92 : 1) : 0.45)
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
