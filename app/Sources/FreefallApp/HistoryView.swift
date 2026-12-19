import FreefallClient
import SwiftUI

/// History: tasks by day, each action with its six clocks
/// (See, Send, Think, Act, App, Check). Resizable, default 800 x 540.
struct HistoryView: View {
    @ObservedObject var state: AppState
    @ViewState var selection: String?
    @ViewState var query = ""
    @ViewState private var copiedTaskID: String?
    @ViewState private var confirmClear = false
    @ViewState private var deleteTarget: TaskRecord?

    var filtered: [TaskRecord] {
        Self.filter(state.tasks, matching: query)
    }

    private static func searchTerm(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func filter(_ tasks: [TaskRecord], matching query: String) -> [TaskRecord] {
        let term = searchTerm(query)
        return term.isEmpty ? tasks : tasks.filter { $0.title.localizedCaseInsensitiveContains(term) }
    }

    var groups: [(String, [TaskRecord])] {
        let cal = Calendar.current
        var today: [TaskRecord] = [], yesterday: [TaskRecord] = [], earlier: [TaskRecord] = []
        for t in filtered {
            if cal.isDateInToday(t.started) { today.append(t) } else if cal.isDateInYesterday(t.started) { yesterday.append(t) } else { earlier.append(t) }
        }
        return [("Today", today), ("Yesterday", yesterday), ("Earlier", earlier)].filter { !$0.1.isEmpty }
    }

    static func detailTask(from tasks: [TaskRecord], matching query: String, selection: String?) -> TaskRecord? {
        let visible = filter(tasks, matching: query)
        return visible.first { $0.id == selection } ?? visible.first { $0.state != "active" } ?? visible.first
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(groups, id: \.0) { g in
                    Section(g.0) {
                        ForEach(g.1) { t in row(t).tag(t.id) }
                    }
                }
            }
            .searchable(text: $query, placement: .sidebar, prompt: "Search tasks")
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !state.tasks.isEmpty {
                    VStack(spacing: 0) {
                        Divider().overlay(P.hairline)
                        HStack {
                            Text("\(state.tasks.count) \(state.tasks.count == 1 ? "task" : "tasks")")
                                .font(T.caption).foregroundStyle(P.ink3)
                            Spacer()
                            Button("Clear") { confirmClear = true }
                                .buttonStyle(LinkButton())
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    }
                    .background(.bar)
                }
            }
            .navigationSplitViewColumnWidth(230)
        } detail: {
            if let t = Self.detailTask(from: state.tasks, matching: query, selection: selection) {
                detail(t)
            } else {
                Text(Self.searchTerm(query).isEmpty ? "No tasks yet" : "No tasks match your search").font(T.body).foregroundStyle(P.ink2)
            }
        }
        .tint(P.canopy)
        .frame(minWidth: 740, idealWidth: 800, minHeight: 480, idealHeight: 540)
        .onAppear {
            if let requested = state.openHistoryTaskID {
                query = ""
                selection = requested
                state.openHistoryTaskID = nil
            } else if selection == nil {
                selection = Self.detailTask(from: state.tasks, matching: query, selection: nil)?.id
            }
        }
        .onChange(of: state.openHistoryTaskID) { _, requested in
            guard let requested else { return }
            query = ""
            selection = requested
            state.openHistoryTaskID = nil
        }
        .confirmationDialog(
            "Clear task history?",
            isPresented: $confirmClear,
            titleVisibility: .visible
        ) {
            Button("Clear history", role: .destructive) {
                state.clearHistory()
                selection = Self.detailTask(from: state.tasks, matching: query, selection: nil)?.id
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes finished tasks from History on this Mac. This cannot be undone.")
        }
        .confirmationDialog(
            "Delete \u{201C}\(deleteTarget?.title ?? "this task")\u{201D}?",
            isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete task", role: .destructive) {
                if let t = deleteTarget {
                    state.deleteTask(id: t.id)
                    if selection == t.id {
                        selection = Self.detailTask(from: state.tasks, matching: query, selection: nil)?.id
                    }
                }
                deleteTarget = nil
            }
            Button("Cancel", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("Removes this task record from History on this Mac. This cannot be undone.")
        }
    }

    func row(_ t: TaskRecord) -> some View {
        HStack(spacing: 8) {
            StepGlyph(status: t.state == "active" ? .active : t.landed ? .done : .failed)
            VStack(alignment: .leading, spacing: 1) {
                Text(t.title).font(T.body).lineLimit(1)
                Text(t.started.formatted(date: .omitted, time: .shortened)).font(T.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(formatDuration(t.duration)).font(T.mono.monospacedDigit()).foregroundStyle(.secondary)
        }
        .frame(height: 34)
        .accessibilityElement(children: .combine)
    }

    func detail(_ t: TaskRecord) -> some View {
        let scale = max(1, t.steps.map(\.totalMs).max() ?? 1)
        let waited = t.steps.compactMap(\.waitedMs).reduce(0, +)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t.title).font(T.title).foregroundStyle(P.ink)
                    Text(meta(t, waited: waited)).font(T.caption).foregroundStyle(P.ink2)
                }
                if !t.notes.isEmpty {
                    Text(t.notes.joined(separator: " ")).font(T.body).foregroundStyle(P.ink2)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(P.surfaceSunken))
                }
                legend
                VStack(spacing: 0) {
                    ForEach(Array(t.steps.enumerated()), id: \.1.id) { i, s in
                        actionRow(i + 1, s, scale: scale)
                        if i < t.steps.count - 1 { Divider().overlay(P.hairline) }
                    }
                }
                HStack(spacing: 8) {
                    Button("Replay in Dry-run") {
                        state.replayDryRun(t.title)
                    }.buttonStyle(SecondaryButton())
                    Button {
                        let log = t.steps.map { "\($0.line)\t\(String(format: "%.2f s", $0.totalMs / 1000))" }.joined(separator: "\n")
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(log, forType: .string)
                        let taskID = t.id
                        copiedTaskID = taskID
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                            if copiedTaskID == taskID { copiedTaskID = nil }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if copiedTaskID == t.id {
                                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(P.landed)
                            }
                            Text(copiedTaskID == t.id ? "Copied" : "Copy log")
                        }
                    }
                    .buttonStyle(SecondaryButton())
                    Spacer()
                    if t.state != "active" {
                        Button("Delete") { deleteTarget = t }
                            .buttonStyle(LinkButton(color: P.cutaway))
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(P.surface)
    }

    func meta(_ t: TaskRecord, waited: Double) -> String {
        let cal = Calendar.current
        let day = cal.isDateInToday(t.started) ? "Today" : cal.isDateInYesterday(t.started) ? "Yesterday"
            : t.started.formatted(.dateTime.day().month(.abbreviated))
        var s = "\(day) \(t.started.formatted(date: .omitted, time: .shortened)) · \(t.mode.capitalized) · \(t.steps.count) actions · \(String(format: "%.1f s", t.duration))"
        if waited > 0 { s += String(format: ", %.1f s of it waiting for you", waited / 1000) }
        return s
    }

    static let clockNames = ["See", "Send", "Think", "Act", "App", "Check"]
    static let clockColors: [Color] = [P.ink3, P.ink3.opacity(0.5), P.canopy, P.canopyHi.opacity(0.6), P.sky, P.sky.opacity(0.45)]

    var legend: some View {
        HStack(spacing: 12) {
            ForEach(0..<6) { i in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(Self.clockColors[i]).frame(width: 8, height: 8)
                    Text(Self.clockNames[i]).font(T.caption).foregroundStyle(P.ink2)
                }
            }
            HStack(spacing: 4) {
                Hatch().frame(width: 8, height: 8).clipShape(RoundedRectangle(cornerRadius: 2))
                Text("Waited for you").font(T.caption).foregroundStyle(P.ink2)
            }
        }
        .accessibilityHidden(true)
    }

    /// Segment widths clamped strictly to `availableWidth` (including gaps).
    static func barWidths(values: [Double], scale: Double, availableWidth: CGFloat, gap: CGFloat = 1) -> [CGFloat] {
        let positive = values.map { max(0, $0) }
        let activeCount = positive.filter { $0 > 0 }.count
        guard activeCount > 0, availableWidth > 0, scale > 0 else { return Array(repeating: 0, count: values.count) }
        let usable = max(0, availableWidth - CGFloat(max(0, activeCount - 1)) * gap)
        let raw = positive.map { v -> CGFloat in
            guard v > 0 else { return 0 }
            return max(1.5, CGFloat(v / scale) * usable)
        }
        let total = raw.reduce(0, +)
        guard total > usable, total > 0 else { return raw }
        let shrink = usable / total
        return raw.map { $0 * shrink }
    }

    static func actionAccessibilityLabel(_ n: Int, _ s: Step) -> String {
        let outcome = s.ok ? "passed" : "failed"
        var label = "Action \(n), \(outcome), \(s.text), \(String(format: "%.1f", s.totalMs / 1000)) seconds: "
            + "see \(Int(s.see ?? 0)) ms, send \(Int(s.send ?? 0)) ms, think \(Int(s.think ?? 0)) ms, "
            + "act \(Int(s.act ?? 0)) ms, app \(Int(s.app ?? 0)) ms, check \(Int(s.check ?? 0)) ms"
        if let waited = s.waitedMs, waited > 0 {
            label += ", waited \(Int(waited)) ms for you"
        }
        return label
    }

    func actionRow(_ n: Int, _ s: Step, scale: Double) -> some View {
        let values = [s.see, s.send, s.think, s.act, s.app, s.check].map { $0 ?? 0 }
        return HStack(spacing: 8) {
            Text("\(n)").font(T.mono).foregroundStyle(P.ink3).frame(width: 16, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.line).font(T.mono).foregroundStyle(P.ink).lineLimit(1)
                Text(s.text).font(T.caption).foregroundStyle(P.ink3).lineLimit(1)
            }
            .frame(width: 156, alignment: .leading)
            Image(systemName: s.ok ? "checkmark" : "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(s.ok ? P.canopy : P.cutaway)
                .frame(width: 10)
            VStack(alignment: .leading, spacing: 2) {
                GeometryReader { geo in
                    let widths = Self.barWidths(values: values, scale: scale, availableWidth: geo.size.width, gap: 1)
                    HStack(spacing: 1) {
                        ForEach(0..<6) { i in
                            let w = widths[i]
                            if w > 0 {
                                if i == 3, let waited = s.waitedMs, waited > 0 {
                                    let ww = min(w, CGFloat(waited / max(1, values[3])) * w)
                                    HStack(spacing: 0) {
                                        RoundedRectangle(cornerRadius: 2).fill(Self.clockColors[3]).frame(width: max(0, w - ww))
                                        Hatch().frame(width: ww).clipShape(RoundedRectangle(cornerRadius: 2))
                                    }
                                } else {
                                    RoundedRectangle(cornerRadius: 2).fill(Self.clockColors[i]).frame(width: w)
                                }
                            }
                        }
                    }
                    .frame(width: geo.size.width, height: 10, alignment: .leading)
                }
                .frame(minWidth: 80, maxWidth: .infinity, minHeight: 10, maxHeight: 10)
                if let waited = s.waitedMs, waited > 0 {
                    Text(String(format: "waited %.1f s for you", waited / 1000)).font(.system(size: 9.5)).foregroundStyle(P.hold)
                }
            }
            .help(zip(Self.clockNames, values).map { "\($0) \(Int($1)) ms" }.joined(separator: "  "))
            Text(String(format: "%.2f s", s.totalMs / 1000)).font(T.monoStrong.monospacedDigit()).foregroundStyle(P.ink)
                .fixedSize().frame(width: 52, alignment: .trailing)
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.actionAccessibilityLabel(n, s))
    }
}

/// Amber diagonal stripes for time spent waiting on a confirmation.
struct Hatch: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(P.hold.opacity(0.25)))
            var x: CGFloat = -size.height
            while x < size.width {
                var p = Path()
                p.move(to: CGPoint(x: x, y: size.height))
                p.addLine(to: CGPoint(x: x + size.height, y: 0))
                ctx.stroke(p, with: .color(P.hold), lineWidth: 1.6)
                x += 4
            }
        }
    }
}
