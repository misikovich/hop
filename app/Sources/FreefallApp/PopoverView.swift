import FreefallClient
import FreefallCore
import SwiftUI

/// Menu-bar popover: ask, and read the answer. Width 360. The task's steps
/// show next to Hop on screen while it acts (`ActivityCard`); History has
/// every past task.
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
            voiceToggles.padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 12)
            if state.answer == nil {
                EmptyView()
            } else if maximumHeight != nil {
                // Its natural height until the screen runs out; then only the
                // answer scrolls, and the controls stay.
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
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(P.hairline, lineWidth: 0.5))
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
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card).stroke(P.hairline, lineWidth: 0.5))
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
            if !state.showBuddy || state.status != .connected {
                HStack(spacing: 6) {
                    Circle().fill(statusText.1).frame(width: 6, height: 6)
                    Text(statusText.0).font(T.caption).foregroundStyle(P.ink2)
                }
                .accessibilityElement(children: .combine)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    var askField: some View {
        let hasDraft = !state.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 8) {
            Button { state.listening ? state.stopListening() : state.startListening(handsFree: true) } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: Theme.Radius.segment)
                        .fill(state.listening ? P.cloudAccent : Color.clear)
                    Image(systemName: state.listening ? "waveform" : "mic")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(state.listening ? P.surface : P.ink2)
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

    /// The talk shortcut, right under the field (users asked for a shortcut
    /// that already existed).
    var talkHint: some View {
        HStack(spacing: 6) {
            Text("Hold").font(T.caption).foregroundStyle(P.ink2)
            Keycap(text: state.companion.talk.display)
            Text("to talk from any app").font(T.caption).foregroundStyle(P.ink2)
            Spacer(minLength: 0)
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
            Image(systemName: "arrow.down.circle").font(.system(size: 10)).foregroundStyle(P.ink2)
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
            VStack(alignment: .leading, spacing: 2) {
                Text("Live").font(T.label).foregroundStyle(P.ink)
                if state.live {
                    Text(state.liveDetail ?? "Listening and watching")
                        .font(T.caption).foregroundStyle(P.ink2).lineLimit(1)
                }
            }
            Spacer()
            Toggle("", isOn: Binding(get: { state.live }, set: { state.setLive($0) }))
                .toggleStyle(CanopySwitch()).labelsHidden().frame(width: 32)
                .accessibilityLabel("Live mode")
                .help("Talk while it watches and acts")
        }
    }

    private var wakeDetail: String? {
        switch state.wakeStatus {
        case .off: return state.wakeEnabled ? "Connecting…" : nil
        case .starting: return "Starting…"
        case .armed: return nil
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
            VStack(alignment: .leading, spacing: 2) {
                Text("Voice activation").font(T.label).foregroundStyle(P.ink)
                if let detail = wakeDetail {
                    Text(detail).font(T.caption).foregroundStyle(P.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            if case .failed = state.wakeStatus {
                Button("Retry") { state.setWake(true) }.buttonStyle(LinkButton())
            } else if state.wakeEnabled && state.status != .connected && state.status != .connecting {
                Button("Connect") { state.connect() }.buttonStyle(LinkButton())
            }
            Toggle("", isOn: Binding(get: { state.wakeEnabled }, set: state.setWake))
                .toggleStyle(CanopySwitch()).labelsHidden().frame(width: 32)
                .accessibilityLabel("Voice activation")
                .accessibilityValue(wakeDetail ?? (state.wakeEnabled ? "Listening for \(state.wakePhrase)" : "Off"))
                .help("Say \u{201C}\(state.wakePhrase)\u{201D} to bring up Hop")
        }
    }

    /// Voice activation and Live; the Demo model says it only plans.
    var voiceToggles: some View {
        VStack(alignment: .leading, spacing: 8) {
            if WakeModel.directory != nil {
                wakeToggle
            }
            if state.live || !(state.voiceKeptLocal || state.voiceStaysLocal) {
                liveToggle
            }
            if BrainLaunch.provider(named: state.provider).scripted {
                Text("The Demo model only plans. It clicks nothing")
                    .font(T.callout).foregroundStyle(P.ink2)
            }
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
                        .help("Types the answer into the field you were in, through the safety checks.")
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

    var footer: some View {
        HStack(spacing: 14) {
            Button("History", action: openHistory).buttonStyle(LinkButton())
            Button("Settings", action: openSettings).buttonStyle(LinkButton())
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }.buttonStyle(LinkButton())
        }
    }
}
