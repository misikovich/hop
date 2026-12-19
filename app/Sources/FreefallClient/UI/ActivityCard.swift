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
            // Earlier steps sink into the card: the older, the fainter and softer.
            ForEach(Array(card.faded.enumerated()), id: \.element.id) { i, row in
                let depth = Double(card.faded.count - i)
                stepRow(row)
                    .opacity(depth > 1 ? 0.18 : 0.42)
                    .blur(radius: depth > 1 ? 1.8 : 0.9)
                    .accessibilityHidden(true)
            }
            ForEach(card.rows) { stepRow($0) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: 280, alignment: .leading)
        .floatingSurface(RoundedRectangle(cornerRadius: 12, style: .continuous), material: .ultraThinMaterial)
        .accessibilityElement(children: .combine)
    }

    func stepRow(_ row: ActivityCard.Row) -> some View {
        HStack(spacing: 8) {
            mark(row.mark).frame(width: 12, height: 12)
            Text(row.text)
                .font(row.mark == .active || row.mark == .waiting ? Theme.Typography.headline : Theme.Typography.body)
                .foregroundStyle(row.mark == .todo ? Theme.Palette.ink3 : Theme.Palette.ink)
                .lineLimit(1)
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
