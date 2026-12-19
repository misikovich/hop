import AppKit
import SwiftUI

/// The command box hosts Hop between requests. A reference to its unanimated
/// frame lets it look outside the window, too, without installing event taps.
private struct CloudAnchor: NSViewRepresentable {
    let model: BuddyModel

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        model.commandCloud = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

public struct CloudHopButton: View {
    let model: BuddyModel
    @ViewState private var appeared = Date.now
    @ViewState private var hop: Date?
    @ViewState private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    public init(model: BuddyModel) { self.model = model }

    private var pointer: CGSize {
        guard let view = model.commandCloud, let window = view.window else { return .zero }
        let p = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return CGSize(width: p.x - view.bounds.midX, height: view.bounds.midY - p.y)
    }

    public var body: some View {
        Button {
            if let hop, Date.now.timeIntervalSince(hop) < 0.56 { return }
            hop = .now
        } label: {
            VStack(spacing: 3) {
                TimelineView(.animation(minimumInterval: 1.0 / 60)) { context in
                    let now = context.date
                    let motion = CloudMotion(age: now.timeIntervalSince(appeared), pointer: pointer,
                                             hop: hop.map { now.timeIntervalSince($0) }, reduce: reduce)
                    if model.pose.atCamera {
                        Image(systemName: model.state == .listening ? "waveform" : "sparkles")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(Theme.Palette.cloudAccent)
                            .frame(width: 48, height: 48)
                    } else {
                        CloudBuddy(size: 48, motion: motion, voice: model.state == .listening ? model.micLevel : 0)
                    }
                }
                .background(CloudAnchor(model: model).opacity(0).allowsHitTesting(false))
                HStack(spacing: 4) {
                    Text("Hop").font(Theme.Typography.body).foregroundStyle(Theme.Palette.ink)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.Palette.ink2)
                }
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(Capsule(style: .circular).fill(Theme.Palette.ink.opacity(hovering ? 0.08 : 0)))
                .overlay(Capsule(style: .circular).strokeBorder(Theme.Palette.hairlineStrong, lineWidth: 0.75))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(HopStyle())
        .onHover { hovering = $0 }
        .onAppear { appeared = .now; hop = nil }
        .accessibilityLabel("Hop")
        .accessibilityHint("Makes the cloud hop.")
    }
}

private struct HopStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduce

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!reduce && configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: Theme.Duration.micro), value: configuration.isPressed)
    }
}
