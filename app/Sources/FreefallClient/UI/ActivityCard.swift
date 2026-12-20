import SwiftUI

/// The task Hop is working on, for the card under its pill while it acts:
/// the request, how long it has run and its latest steps. The app fills it
/// from its task list (`BuddyModel.activity`).
public struct ActivityCard: Equatable, Sendable {
    public enum Mark: Sendable { case done, active, waiting, todo, failed }

    public struct Row: Equatable, Sendable, Identifiable {
        public let id: String
        public let text: String
        public let mark: Mark
        public init(id: String, text: String, mark: Mark) {
            self.id = id
            self.text = text
            self.mark = mark
        }
    }

    public var title: String
    public var started: Date
    /// The latest few steps, oldest first.
    public var rows: [Row]
    /// The steps just before `rows`, oldest first: drawn fading and blurred
    /// above them, as if they scrolled away (History keeps every step).
    public var faded: [Row]

    public init(title: String, started: Date, rows: [Row], faded: [Row] = []) {
        self.title = title
        self.started = started
        self.rows = rows
        self.faded = faded
    }

    /// How many steps the card shows clearly, and how many fade above them:
    /// a long run must not grow it down the screen.
    public static let rowsShown = 4
    public static let rowsFaded = 2

    /// Crossing the clear/faded boundary changes presentation, never identity.
    struct DisplayRow: Identifiable {
        let row: Row
        let depth: Int
        var id: String { row.id }
    }

    var displayRows: [DisplayRow] {
        (faded + rows).enumerated().map { index, row in
            DisplayRow(row: row, depth: max(0, faded.count - index))
        }
    }

    /// "0:06", "12:40".
    public static func elapsed(since start: Date, now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// The card itself, under the label pill. Read-only: the pill above it has
/// Stop, and the card never takes a click (the overlay lets them through).
struct ActivityCardView: View {
    let card: ActivityCard

    // Reveal the card down to the moving bubble, without stretching text.
    private struct Reveal: ViewModifier {
        let fraction: CGFloat
        func body(content: Content) -> some View {
            // Leave the surface's shadow outside its layout bounds intact.
            content.mask(Rectangle().scaleEffect(x: 1, y: fraction, anchor: .top).padding(-24))
        }
    }

    static var transition: AnyTransition {
        Theme.Motion.reduce ? .opacity.animation(Theme.Motion.overlay) : .asymmetric(
            insertion: .modifier(active: Reveal(fraction: 0), identity: Reveal(fraction: 1)).combined(with: .opacity),
            removal: .opacity
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(card.title).font(Theme.Typography.label).foregroundStyle(Theme.Palette.ink).lineLimit(1)
                Spacer(minLength: 8)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(ActivityCard.elapsed(since: card.started, now: ctx.date))
                        .font(Theme.Typography.caption.monospacedDigit()).foregroundStyle(Theme.Palette.ink2)
                }
            }
            ForEach(card.displayRows) { item in
                let depth = item.depth
                stepRow(item.row)
                    .geometryGroup()
                    .opacity(depth == 0 ? 1 : depth == 1 ? 0.42 : 0.18)
                    .blur(radius: CGFloat(depth) * 0.9)
                    // Close up the spacing as each row recedes, lifting the list.
                    .padding(.vertical, depth == 0 ? 0 : -3)
                    .accessibilityHidden(depth > 0)
                    .transition(Theme.Motion.reduce ? .opacity.animation(Theme.Motion.overlay) : .asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 8)),
                        removal: .opacity.combined(with: .offset(y: -8))
                    ))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: 280, alignment: .leading)
        .clipped()
        .floatingSurface(RoundedRectangle(cornerRadius: 12, style: .continuous), material: .ultraThinMaterial)
        .accessibilityElement(children: .combine)
    }

    func stepRow(_ row: ActivityCard.Row) -> some View {
        HStack(spacing: 8) {
            ZStack { mark(row.mark).transition(.opacity.animation(Theme.Motion.overlay)) }
                .frame(width: 12, height: 12)
            Text(row.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .font(row.mark == .active || row.mark == .waiting ? Theme.Typography.headline : Theme.Typography.body)
                .foregroundStyle(row.mark == .todo ? Theme.Palette.ink3 : Theme.Palette.ink)
                .lineLimit(1)
                .id(row.text)
                .transition(Theme.Motion.replaceText)
        }
    }

    /// The same marks as History: a check, the accent dot for the step
    /// running now, a ring for waiting or to do, a red cross for a failure.
    @ViewBuilder func mark(_ m: ActivityCard.Mark) -> some View {
        switch m {
        case .done:
            Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.Palette.ink2)
        case .active:
            Circle().fill(Theme.Palette.canopy).frame(width: 7, height: 7)
        case .waiting:
            Circle().stroke(Theme.Palette.hold, lineWidth: 1.5).padding(1)
        case .todo:
            Circle().stroke(Theme.Palette.ink3, lineWidth: 1).padding(1.5)
        case .failed:
            Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.Palette.cutaway)
        }
    }
}
