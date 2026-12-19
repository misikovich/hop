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
    @ObservedObject var model: BuddyModel
    var onActivate: (() -> Void)?
    @ViewState private var appeared = Date.now
    @ViewState private var hop: Date?
    @ViewState private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    public init(model: BuddyModel, onActivate: (() -> Void)? = nil) {
        self.model = model
        self.onActivate = onActivate
    }

    private var pointer: CGSize {
        guard let view = model.commandCloud, let window = view.window else { return .zero }
        let p = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return CGSize(width: p.x - view.bounds.midX, height: view.bounds.midY - p.y)
    }

    private var capsuleTitle: String {
        model.state == .idle ? "Hop" : model.state.word
    }

    public var body: some View {
        let blinking = hop.map { Date.now.timeIntervalSince($0) < 0.25 } ?? false
        let animate = !reduce || blinking
        Button {
            if let hop, Date.now.timeIntervalSince(hop) < 0.58 { return }
            let now = Date.now
            hop = now
            onActivate?()
            if reduce {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 280_000_000)
                    if hop == now { hop = nil }
                }
            }
        } label: {
            VStack(spacing: 3) {
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !animate)) { context in
                    let now = context.date
                    let motion = CloudMotion(age: now.timeIntervalSince(appeared), pointer: pointer,
                                             hop: hop.map { now.timeIntervalSince($0) }, state: model.state, reduce: reduce)
                    CloudBuddy(
                        size: 48,
                        motion: motion,
                        voice: model.state == .listening ? model.micLevel : 0,
                        state: model.state,
                        errorFlash: model.pose.errorFlash,
                        doneBurst: model.burstStart.map { model.pose.time - $0 }
                    )
                }
                .background(CloudAnchor(model: model).opacity(0).allowsHitTesting(false))
                HStack(spacing: 5) {
                    if model.state != .idle {
                        Circle()
                            .fill(model.state.dot)
                            .frame(width: 6, height: 6)
                    }
                    Text(capsuleTitle)
                        .font(Theme.Typography.body)
                        .foregroundStyle(Theme.Palette.ink)
                }
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(Capsule(style: .circular).fill(Theme.Palette.ink.opacity(hovering ? 0.08 : 0.03)))
                .overlay(Capsule(style: .circular).strokeBorder(
                    model.state == .idle ? Theme.Palette.hairlineStrong : model.state.dot.opacity(0.45),
                    lineWidth: 0.75
                ))
                if model.pose.atCamera {
                    Text("On screen")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.Palette.ink2)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .background(Capsule(style: .circular).fill(Theme.Palette.cloudAccent.opacity(0.14)))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(HopStyle())
        .onHover { hovering = $0 }
        .onAppear { appeared = .now; hop = nil }
        .accessibilityLabel(model.state == .idle ? "Hop" : "Hop, \(model.state.word)")
        .accessibilityHint(onActivate == nil ? "Makes the cloud hop." : "Makes the cloud hop and activates Hop.")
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
