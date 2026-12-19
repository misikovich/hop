import FreefallClient
import FreefallCore
import SwiftUI

/// Menu-bar popover: ask, pick a mode, watch the steps. Width 360.
struct PopoverView: View {
    @ObservedObject var state: AppState
    var openSettings: () -> Void = {}
    var openHistory: () -> Void = {}
    /// The tallest the box may be on the screen it opens on
    /// (`CommandBox.maxHeight`); nil for previews and `--shot` renders.
    var maximumHeight: CGFloat?
    @ViewState private var activityHeight: CGFloat = 0
    @ViewState private var answerExpanded = false
    @FocusState var askFocused: Bool

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE"
        return f
    }()

    /// The controller for the popover or the floating window. AppKit places
    /// the popover from the view's size when the controller is attached, so
    /// the measured size is set first: a size that changed after placing
    /// pushed the box past the screen edge or under the menu bar (#854, #1007).
    func makeController() -> NSHostingController<PopoverView> {
        let host = NSHostingController(rootView: self)
        host.sizingOptions = [.preferredContentSize]
        host.view.setFrameSize(host.preferredContentSize)
        return host
    }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 14).padding(.top, state.showBuddy ? 16 : 12).padding(.bottom, 10)
            if let note = state.brainNote, state.status != .connected {
                brainProblem(note).padding(.horizontal, 14).padding(.bottom, 10)
            }
            if let offer = state.modelOffer {
                modelOffer(offer).padding(.horizontal, 14).padding(.bottom, 10)
            }
            if let offer = state.routineOffer {
                routineOffer(offer).padding(.horizontal, 14).padding(.bottom, 10)
            }
            askField.padding(.horizontal, 14)
            if !state.wakeEnabled {
                talkHint.padding(.horizontal, 14).padding(.top, 6)
            }
            if let note = state.talkMovedNote ?? state.shortcutNote {
                shortcutNotice(note, dismissable: state.talkMovedNote != nil).padding(.horizontal, 14).padding(.top, 6)
            }
            if let note = state.updateNote {
                updateNotice(note).padding(.horizontal, 14).padding(.top, 6)
            }
            mode.padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 12)
            if maximumHeight != nil {
                // Its natural height until the screen runs out; then only the
                // answer, the steps and Recent scroll, and the controls stay.
                // Keep the scroll area unconstrained until the first geometry
                // pass measures it, avoiding a 0-height collapse pop on open.
                ScrollView {
                    activity.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { activityHeight = $0 }
                }
                .frame(idealHeight: activityHeight > 0 ? activityHeight : nil,
                       maxHeight: activityHeight > 0 ? activityHeight : nil)
                .scrollBounceBehavior(.basedOnSize)
            } else {
                activity
            }
            Divider().overlay(P.hairline)
            footer.padding(.horizontal, 14).padding(.vertical, 9)
        }
        .frame(width: 360)
        .frame(maxHeight: maximumHeight)
        .fixedSize(horizontal: false, vertical: true)
        .background(P.surface.opacity(Theme.Accessibility.reduceTransparency ? 1 : 0))
        .onAppear {
            if !ProcessInfo.processInfo.arguments.contains("--shot") {
                DispatchQueue.main.async { askFocused = true }
            }
        }
        .onChange(of: state.answer) { _, _ in
            answerExpanded = false
        }
    }

    private var activity: some View {
        VStack(spacing: 0) {
            if let a = state.answer {
                Divider().overlay(P.hairline)
                answerCard(a).padding(14)
            }
            if let t = state.current {
                Divider().overlay(P.hairline)
                now(t).padding(14)
            }
            Divider().overlay(P.hairline)
            recent.padding(14)
        }
    }

    var statusText: (String, Color) {
        switch state.status {
        case .off: return ("Not connected", P.ink3)
        case .connecting: return ("Connecting", P.hold)
        case .unreachable: return ("Not reachable", P.cutaway)
        case .connected:
            let s = state.menuBarActivity.displayLabel
            return s == .idle ? ("Ready", P.landed) : (s.word, s.dot)
        }
    }

    /// Why the brain is not there, in plain words, with a retry.
    func brainProblem(_ note: String) -> some View {
        let failed: Bool = { if case .unreachable = state.status { return true }; return false }()
        return HStack(alignment: .top, spacing: 8) {
            if failed {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(P.cutaway)
            } else {
                ProgressView().controlSize(.mini)
            }
            Text(note).font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            if failed { Button("Retry") { state.connect() }.buttonStyle(LinkButton()) }
        }
        .accessibilityElement(children: .combine)
    }

    /// A completed task in Private mode can be saved as a routine. The user
    /// reviews the name and steps before it leaves the Mac on the next request.
    func routineOffer(_ offer: RoutineOffer) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "repeat").font(.system(size: 11, weight: .semibold)).foregroundStyle(P.canopy)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Save this task as a routine?").font(T.label).foregroundStyle(P.ink)
                    Text("\(offer.plan.request) in \(offer.plan.target)").font(T.caption).foregroundStyle(P.ink2).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            ForEach(Array(offer.plan.stepsSummary.prefix(3).enumerated()), id: \.offset) { _, line in
                Text("• " + line).font(T.caption).foregroundStyle(P.ink2).lineLimit(1)
            }
            if offer.plan.stepsSummary.count > 3 {
                Text("and \(offer.plan.stepsSummary.count - 3) more").font(T.caption).foregroundStyle(P.ink3)
            }
            HStack(spacing: 8) {
                TextField("Routine name", text: $state.routineOfferName)
                    .textFieldStyle(.roundedBorder)
                    .font(T.callout)
                    .onSubmit { state.saveRoutineOffer() }
                Button("Save") { state.saveRoutineOffer() }.buttonStyle(PrimaryButton())
                Button("Not now") { state.dismissRoutineOffer() }.buttonStyle(LinkButton())
            }
            if let note = state.routineNote {
                Text(note).font(T.caption).foregroundStyle(P.cutaway).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(P.surfaceSunken))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(P.canopy.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    /// The selected model cannot do real work (the Demo model, or no key):
    /// say so plainly and offer one click to a model that can.
    func modelOffer(_ offer: ModelChoice.Offer) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(P.hold)
                Text(offer.note).font(T.callout).foregroundStyle(P.ink).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 10) {
                Button(offer.title) { if !state.acceptModelOffer() { openSettings() } }.buttonStyle(PrimaryButton())
                if offer.provider != nil {
                    Button("Other models") { openSettings() }.buttonStyle(LinkButton())
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(P.surfaceSunken))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(P.hold.opacity(0.6), lineWidth: 1))
        .onAppear { if state.chatgptSignIn == .unchecked { state.checkChatGPTPlan() } }
    }

    var header: some View {
        ZStack(alignment: .topTrailing) {
            if state.showBuddy {
                CloudHopButton(model: state.overlay.model) {
                    if state.listening { state.stopListening() } else { state.startListening(handsFree: true) }
                }
                .frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 6) {
                    DropMark(size: 16)
                    Text("Hop").font(T.headline).foregroundStyle(P.ink)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
            HStack(spacing: 5) {
                Circle().fill(statusText.1).frame(width: 6, height: 6)
                Text(statusText.0).font(T.caption).foregroundStyle(P.ink2)
            }
            .accessibilityElement(children: .combine)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    var askField: some View {
        let hasDraft = !state.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 8) {
            Button { state.listening ? state.stopListening() : state.startListening(handsFree: true) } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: Theme.Radius.segment)
                        .fill(P.cloudAccent.opacity(state.listening ? 1 : 0.12))
                    Image(systemName: state.listening ? "waveform" : "mic.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(state.listening ? P.surface : P.cloudAccent)
                }
                .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.listening ? "Send now" : "Talk")
            .help(state.listening ? "Send now"
                  : "Click, speak, and pause: it sends by itself. Or hold \(state.companion.talk.display) from any app.")
            TextField(askPlaceholder, text: $state.draft)
                .textFieldStyle(.plain)
                .font(T.body)
                .foregroundStyle(P.ink)
                .focused($askFocused)
                .onSubmit { state.ask(state.draft) }
            if hasDraft {
                Button { state.ask(state.draft) } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(P.canopy)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Send request")
                .help("Send request")
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, hasDraft ? 6 : 8)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.surfaceSunken))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(askFocused ? P.canopy.opacity(0.6) : P.hairline, lineWidth: askFocused ? 1.5 : 0.5))
        .animation(Theme.Motion.snappy, value: hasDraft)
    }

    /// While the microphone is open, the field says how the turn ends.
    var askPlaceholder: String {
        guard state.listening else { return "Ask Hop to do something" }
        if state.handsFreeTalk { return "Listening… pause and it sends" }
        if state.wakeStatus == .listening { return "Listening…" }
        return "Listening… release \(state.companion.talk.display) to send"
    }

    /// The talk shortcut, in words, right under the field (users asked for a
    /// shortcut that already existed), plus the instant commands.
    var talkHint: some View {
        HStack(spacing: 6) {
            Text("Hold").font(T.caption).foregroundStyle(P.ink2)
            Keycap(text: state.companion.talk.display)
            Text("to talk from any app").font(T.caption).foregroundStyle(P.ink2)
            Spacer(minLength: 4)
            Text("Instant: \u{201C}scroll down\u{201D}").font(T.caption).foregroundStyle(P.ink3).lineLimit(1)
                .help("Instant commands need no model: " + Freefall.instantExamples.joined(separator: ", "))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Talk shortcut: hold \(state.companion.talk.words), from any app")
    }

    /// Under the talk hint: the shortcut was changed for this Mac, or the
    /// chosen one is held by macOS or another app (also in Settings > Shortcuts).
    func shortcutNotice(_ note: String, dismissable: Bool) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "keyboard").font(.system(size: 10)).foregroundStyle(P.hold)
            Text(note).font(T.caption).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if dismissable {
                Button("OK") { state.talkMovedNote = nil }.buttonStyle(LinkButton())
            } else {
                Button("Change") { openSettings() }.buttonStyle(LinkButton())
            }
        }
    }

    /// The opt-in daily check found a newer release: it only tells, the user downloads.
    func updateNotice(_ note: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "arrow.down.circle").font(.system(size: 10)).foregroundStyle(P.sky)
            Text(note).font(T.caption).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Download…") { state.openUpdate() }.buttonStyle(LinkButton())
            Button("Later") { state.updateNote = nil }.buttonStyle(LinkButton())
        }
        .accessibilityElement(children: .contain)
    }

    /// Live: always-on voice + screen session (README: Live mode).
    var liveToggle: some View {
        HStack(spacing: 8) {
            Circle().fill(state.live ? P.cloudAccent : P.ink3).frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 1) {
                Text("Live").font(T.label).foregroundStyle(P.ink)
                Text(state.live ? (state.liveDetail ?? "Listening and watching") : "Talk while it watches and acts")
                    .font(T.caption).foregroundStyle(P.ink2).lineLimit(1)
            }
            Spacer()
            Toggle("", isOn: Binding(get: { state.live }, set: { state.setLive($0) }))
                .toggleStyle(CanopySwitch(tint: P.cloudAccent)).labelsHidden().frame(width: 32)
                .accessibilityLabel("Live mode")
        }
    }

    private var wakeDetail: String {
        switch state.wakeStatus {
        case .off: return state.wakeEnabled ? "Connecting…" : "Say “\(state.wakePhrase)” to bring up Hop"
        case .starting: return "Starting on this Mac…"
        case .armed: return state.wakePhrase
        case .listening: return "Listening for your request…"
        case .failed(let message): return message
        case .paused:
            if state.live || state.listening { return "Off while you talk" }
            if state.session?.stopped == true { return "Stopped. Use the mic button to resume." }
            return "Paused until Hop reconnects"
        }
    }

    private var wakeToggle: some View {
        HStack(spacing: 8) {
            Image(systemName: state.wakeEnabled ? "waveform" : "mic.slash")
                .foregroundStyle(state.wakeEnabled ? P.cloudAccent : P.ink3)
            VStack(alignment: .leading, spacing: 2) {
                Text("Voice activation").font(T.label).foregroundStyle(P.ink)
                Text(wakeDetail).font(T.caption).foregroundStyle(P.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if case .failed = state.wakeStatus {
                Button("Retry") { state.setWake(true) }.buttonStyle(LinkButton())
            } else if state.wakeEnabled && state.status != .connected && state.status != .connecting {
                Button("Connect") { state.connect() }.buttonStyle(LinkButton())
            }
            Toggle("", isOn: Binding(get: { state.wakeEnabled }, set: state.setWake))
                .toggleStyle(CanopySwitch(tint: P.cloudAccent)).labelsHidden().frame(width: 32)
                .accessibilityLabel("Voice activation")
                .accessibilityValue(wakeDetail)
        }
    }

    var mode: some View {
        VStack(alignment: .leading, spacing: 7) {
            if WakeModel.directory != nil {
                wakeToggle.padding(.bottom, 3)
            }
            if state.live || !(state.voiceKeptLocal || state.voiceStaysLocal) {
                liveToggle.padding(.bottom, 3)
            }
            ModeSegments(mode: $state.mode, driveAllowed: state.driveConsent)
            Text(BrainLaunch.provider(named: state.provider).scripted && state.mode != .guide
                 ? "The Demo model always runs as a dry run (or Guide): it plans and clicks nothing."
                 : state.mode.note).font(T.callout).foregroundStyle(P.ink2)
                .animation(Theme.Motion.snappy, value: state.mode)
        }
    }

    /// The latest answer in words: copy it, or type it into the field you were in.
    func answerCard(_ text: String) -> some View {
        let isLong = text.count > 240 || text.filter({ $0 == "\n" }).count >= 6
        return VStack(alignment: .leading, spacing: 8) {
            SectionHeader(text: state.answerIsProblem ? "What happened" : "Answer",
                          trailing: AnyView(Button("Dismiss") { state.answer = nil }.buttonStyle(LinkButton())))
            Text(text).font(T.body).foregroundStyle(P.ink)
                .lineLimit(isLong && !answerExpanded ? 6 : nil)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if isLong {
                Button(answerExpanded ? "Show less" : "Show more") {
                    answerExpanded.toggle()
                }
                .buttonStyle(LinkButton(color: P.canopy))
            }
            HStack(spacing: 8) {
                if state.answerIsProblem, state.problemSettingsPane != nil {
                    Button("Open System Settings") { state.openProblemSettings() }.buttonStyle(PrimaryButton())
                        .help("Opens the privacy page where you turn this permission on for Hop.")
                }
                Button("Copy") { state.copyAnswer() }.buttonStyle(SecondaryButton())
                if !state.answerIsProblem {  // an error is for reading, never for typing into an app
                    Button("Insert") { state.insertAnswer() }.buttonStyle(SecondaryButton())
                        .help("Types the answer into the field you were in, through the safety checks, in the current mode.")
                } else {
                    Button("Copy a report") { state.copyReport() }.buttonStyle(SecondaryButton())
                        .help(DiagnosticReport.contents)
                }
                Spacer()
                if let note = state.answerNote { Text(note).font(T.caption).foregroundStyle(P.ink2) }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(P.surfaceSunken))
    }

    func now(_ t: TaskRecord) -> some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(text: "Now", trailing: AnyView(
                    Group {
                        if state.canStopAndEdit(t) {
                            Button("Stop & edit") {
                                if state.stopAndEdit(t) { askFocused = true }
                            }
                            .buttonStyle(LinkButton())
                            .help("Stop the task and put your request back in the text field")
                        }
                    }
                ))
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(t.title).font(T.headline).foregroundStyle(P.ink).lineLimit(1)
                        Spacer()
                        Text(elapsed(t.duration)).font(T.mono.monospacedDigit()).foregroundStyle(P.ink2)
                        Button { state.stop() } label: {
                            HStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: 1.5).fill(P.cutaway).frame(width: 7, height: 7)
                                Text("Stop").font(T.label).foregroundStyle(P.ink)
                            }
                            .padding(.horizontal, 7).frame(height: 22)
                            .background(Capsule().fill(P.surface))
                            .overlay(Capsule().stroke(P.hairlineStrong, lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Stop task")
                    }
                    .padding(.bottom, 8)
                    // The latest few steps only: a long run must not grow the
                    // box past the screen (it then turns into a window) or
                    // push Recent away. History keeps every step.
                    let shown = t.steps.suffix(Self.stepsShown)
                    if t.steps.count > shown.count {
                        Text("\(t.steps.count - shown.count) earlier steps")
                            .font(T.caption).foregroundStyle(P.ink3).padding(.leading, 24).frame(height: 18)
                    }
                    ZStack(alignment: .topLeading) {
                        Rectangle().fill(P.hairlineStrong).frame(width: 1).padding(.leading, 7.5).padding(.vertical, 8)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(shown) { s in
                                stepRow(s, time: ctx.date.timeIntervalSinceReferenceDate)
                                    .transition(.opacity)
                            }
                        }
                    }
                    if shown.contains(where: { $0.status == .waiting }) {
                        LiveConfirmBanner(model: state.overlay.model, fallbackSeconds: state.countdown)
                            .padding(.top, 8)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(P.surfaceSunken))
                .animation(Theme.Motion.soft, value: t.steps)
            }
        }
    }

    func stepRow(_ s: Step, time: Double) -> some View {
        HStack(spacing: 8) {
            StepGlyph(status: s.status, time: time).background(Circle().fill(P.surfaceSunken))
            Text(s.text).font(s.status == .active || s.status == .waiting ? T.headline : T.body)
                .foregroundStyle(s.status == .todo ? P.ink3 : P.ink).lineLimit(1)
            Spacer()
            // No per-step time here: steps planned in one model turn share its
            // wait, so each showed the same seconds again. History has them.
            if s.status == .waiting {
                WaitingCountdownText(model: state.overlay.model, fallbackSeconds: state.countdown)
            }
        }
        .frame(height: 24)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(s.status.rawValue), \(String(format: "%.1f", s.totalMs / 1000)) seconds")
    }

    var recent: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(text: "Recent", trailing: AnyView(Button("See all", action: openHistory).buttonStyle(LinkButton())))
            if state.recent.isEmpty {
                Text("Nothing yet. Ask for something above.").font(T.callout).foregroundStyle(P.ink2).frame(height: 26)
            }
            ForEach(state.recent) { t in
                RecentTaskRow(task: t, agoText: ago(t.started)) {
                    state.selectHistoryTask(t.id)
                    openHistory()
                }
            }
        }
    }

    var footer: some View {
        HStack(spacing: 14) {
            Button("History", action: openHistory).buttonStyle(LinkButton())
            Button("Settings", action: openSettings).buttonStyle(LinkButton())
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }.buttonStyle(LinkButton())
        }
    }

    static let stepsShown = 4

    func elapsed(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }

    func ago(_ d: Date) -> String {
        let s = Date().timeIntervalSince(d)
        if s < 60 { return "now" }
        if s < 3600 { return "\(Int(s / 60)) m" }
        if s < 86400 { return "\(Int(s / 3600)) h" }
        return Self.dayFormatter.string(from: d)
    }
}

private struct WaitingCountdownText: View {
    @ObservedObject var model: BuddyModel
    let fallbackSeconds: Int

    var body: some View {
        let seconds = model.confirm.map { max(0, Int(ceil($0.remaining(at: BuddyModel.now)))) } ?? fallbackSeconds
        Text("in \(seconds) s")
            .font(T.mono.monospacedDigit())
            .foregroundStyle(P.hold)
    }
}

private struct LiveConfirmBanner: View {
    @ObservedObject var model: BuddyModel
    let fallbackSeconds: Int

    var body: some View {
        if let confirm = model.confirm {
            let remaining = max(0, Int(ceil(confirm.remaining(at: BuddyModel.now))))
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(confirm.summary.isEmpty ? "Confirm action" : confirm.summary)
                        .font(T.label).foregroundStyle(P.ink).lineLimit(1)
                    Text("Cancels automatically in \(remaining) s")
                        .font(T.caption.monospacedDigit()).foregroundStyle(P.hold)
                }
                Spacer(minLength: 4)
                Button("Cancel") {
                    model.answerConfirm(false, source: .click)
                }
                .buttonStyle(SecondaryButton())
                Button("Now") {
                    model.answerConfirm(true, source: .click)
                }
                .buttonStyle(PrimaryButton())
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.hold.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(P.hold.opacity(0.45), lineWidth: 1))
        } else {
            HStack(spacing: 8) {
                Text("Waiting to confirm (\(fallbackSeconds) s)")
                    .font(T.caption.monospacedDigit()).foregroundStyle(P.hold)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.hold.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(P.hold.opacity(0.35), lineWidth: 1))
        }
    }
}

private struct RecentTaskRow: View {
    let task: TaskRecord
    let agoText: String
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                StepGlyph(status: task.landed ? .done : .failed)
                Text(task.title).font(T.body).foregroundStyle(P.ink).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(formatDuration(task.duration)).font(T.mono.monospacedDigit()).foregroundStyle(P.ink3)
                Text(agoText).font(T.caption).foregroundStyle(P.ink3).frame(width: 34, alignment: .trailing)
            }
            .padding(.horizontal, 6)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? P.ink.opacity(0.06) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -6)
        .onHover { hovering = $0 }
        .help(task.landed ? "Open \u{201C}\(task.title)\u{201D} in History" : (task.notes.last ?? "Stopped before it finished."))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens this task in History")
    }
}
