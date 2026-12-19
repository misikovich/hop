import FreefallClient
import FreefallCore
import SwiftUI

/// Settings: 700 x 520, sidebar + grouped forms.
struct SettingsView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case general = "General", routines = "Routines", voice = "Voice", models = "Models", safety = "Safety", shortcuts = "Shortcuts", privacy = "Privacy", about = "About"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .general: return "gearshape"
            case .routines: return "repeat"
            case .voice: return "mic"
            case .models: return "cpu"
            case .safety: return "shield"
            case .shortcuts: return "command"
            case .privacy: return "lock"
            case .about: return "info.circle"
            }
        }
    }

    @ObservedObject var state: AppState
    @ViewState var pane: Pane? = .general
    @StateObject var mic = MicrophonePermission()
    @ViewState private var permissionSnapshot: InputReadiness.Permissions?
    @StateObject var appNotes = AppNotesModel()
    @ViewState var reportNote: String?
    @ViewState var noteApp = ""
    @ViewState var noteText = ""
    /// The app whose notes Remove is about to delete (asks first).
    @ViewState var removeNotesApp: String?
    /// The saved routine Delete is about to remove (asks first).
    @ViewState var removeRoutine: NamedRoutine?

    var body: some View {
        NavigationSplitView {
            List(Pane.allCases, selection: $pane) { p in
                Label {
                    Text(p.rawValue).font(T.body)
                } icon: {
                    Image(systemName: p.icon).font(.system(size: 13)).foregroundStyle(P.ink2)
                        .frame(width: 20)
                }
                .tag(p)
            }
            .navigationSplitViewColumnWidth(170)
        } detail: {
            Group {
                switch pane ?? .general {
                case .general: general
                case .routines: routines
                case .models: models
                case .safety: safety
                case .privacy: privacy
                case .shortcuts: shortcuts
                case .voice: voice
                case .about: about
                }
            }
            .formStyle(.grouped)
            .toggleStyle(CanopySwitch())
            .safeAreaInset(edge: .top, spacing: 0) {
                Text((pane ?? .general).rawValue).font(T.title).foregroundStyle(P.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.top, 14)
            }
        }
        .tint(P.canopy)
        .frame(minWidth: 660, idealWidth: 700, minHeight: 480, idealHeight: 520)
    }

    var general: some View {
        Form {
            Section(header: FormHeader("Behaviour")) {
                // A native control like the rest of the form. Drive is listed
                // once Safety > Allow Drive mode is on (or while it is in use).
                Picker("Input mode", selection: $state.mode) {
                    ForEach(InputMode.allCases.filter { $0 != .drive || state.driveConsent || state.mode == .drive }, id: \.self) {
                        Text($0.title).tag($0)
                    }
                }
                .pickerStyle(.segmented)
                Picker("Pointer speed", selection: $state.cursorSpeed) {
                    Text("Slow").tag(Theme.Buddy.Speed.slow)
                    Text("Normal").tag(Theme.Buddy.Speed.normal)
                    Text("Fast").tag(Theme.Buddy.Speed.fast)
                }
                .pickerStyle(.segmented)
                Toggle("Show Hop", isOn: $state.showBuddy)
                Toggle("Have Hop follow my cursor", isOn: $state.followCursor)
                    .disabled(!state.showBuddy)
            }
            Section(header: FormHeader("Drawing on screen")) {
                Toggle(isOn: $state.drawingOn) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Let Hop draw on my screen")
                        Text("Esc clears them").font(T.callout).foregroundStyle(P.ink2)
                    }
                }
                Toggle("Let the model see its drawings", isOn: $state.drawingsVisible)
                    .disabled(!state.drawingOn)
            }
            startupSection
            Section(header: FormHeader("Setup")) {
                LabeledContent("Onboarding") {
                    Button("Run onboarding again") { state.runOnboarding() }
                        .accessibilityHint("Opens the first-run setup from the start. Your settings and consent stay.")
                }
            }
        }
    }

    var routines: some View {
        Form {
            if let offer = state.routineOffer {
                Section(header: FormHeader("Review a finished task")) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(offer.plan.request).font(T.headline).foregroundStyle(P.ink)
                        Text("Target app: \(offer.plan.target)").font(T.callout).foregroundStyle(P.ink2)
                    }
                    ForEach(Array(offer.plan.stepsSummary.enumerated()), id: \.offset) { _, line in
                        Text(line).font(T.callout).foregroundStyle(P.ink2)
                    }
                    LabeledContent("Routine name") {
                        TextField("Routine name", text: $state.routineOfferName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 260)
                            .onSubmit { state.saveRoutineOffer() }
                    }
                    HStack {
                        Button("Save routine") { state.saveRoutineOffer() }.buttonStyle(PrimaryButton())
                        Button("Not now") { state.dismissRoutineOffer() }.buttonStyle(LinkButton())
                        Spacer()
                    }
                    if let note = state.routineNote {
                        Text(note).font(T.callout).foregroundStyle(P.cutaway).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Section(header: FormHeader("Saved routines")) {
                if state.savedRoutines.isEmpty {
                    Text("None yet. Finish a task in Private mode to save one")
                        .font(T.callout).foregroundStyle(P.ink3)
                } else {
                    ForEach(state.savedRoutines, id: \.name) { r in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(r.name).font(T.headline).foregroundStyle(P.ink)
                                Spacer()
                                Button("Run") { state.runRoutine(r) }
                                    .buttonStyle(SecondaryButton())
                                    .disabled(state.status != .connected)
                                    .help(state.status == .connected
                                          ? "Runs \u{201C}run \(r.name)\u{201D} in the same app, through the safety checks."
                                          : "Connect to the brain first.")
                                Button("Delete") { removeRoutine = r }.buttonStyle(LinkButton())
                            }
                            Text("\(r.plan.request) in \(r.plan.target)").font(T.callout).foregroundStyle(P.ink2)
                            ForEach(Array(r.plan.stepsSummary.prefix(4).enumerated()), id: \.offset) { _, line in
                                Text("• " + line).font(T.callout).foregroundStyle(P.ink2).lineLimit(2)
                            }
                            if r.plan.stepsSummary.count > 4 {
                                Text("and \(r.plan.stepsSummary.count - 4) more").font(T.callout).foregroundStyle(P.ink3)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                if state.routineOffer == nil, let note = state.routineNote {
                    Text(note).font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .confirmationDialog(
            "Delete routine \u{201C}\(removeRoutine?.name ?? "")\u{201D}?",
            isPresented: Binding(get: { removeRoutine != nil }, set: { if !$0 { removeRoutine = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete routine", role: .destructive) {
                if let r = removeRoutine { state.deleteRoutine(r) }
                removeRoutine = nil
            }
            Button("Cancel", role: .cancel) { removeRoutine = nil }
        } message: {
            Text("This removes the routine from this Mac. This cannot be undone.")
        }
    }

    var safetySection: some View {
        Section(header: FormHeader("Safety")) {
            Toggle(isOn: $state.confirmRisky) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ask before sending, deleting, paying or entering a password")
                    Text("Off: Hop asks only before quitting an app or closing a window or tab.").font(T.callout).foregroundStyle(P.ink2)
                }
            }
            Stepper(value: $state.countdown, in: 1...10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack { Text("Countdown"); Spacer(); Text("\(state.countdown) s").monospacedDigit().foregroundStyle(P.ink2) }
                    Text("Without Now, the action is cancelled").font(T.callout).foregroundStyle(P.ink2)
                }
            }
            Toggle(isOn: $state.driveConsent) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Allow Drive mode")
                    Text("Uses your real mouse and keyboard").font(T.callout).foregroundStyle(P.ink2)
                }
            }
            LabeledContent("Stop") { Text("Esc twice, always on").foregroundStyle(P.ink2) }
            VStack(alignment: .leading, spacing: 4) {
                Picker("Pointer tolerance", selection: $state.pointerTolerance) {
                    ForEach(PointerTolerance.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(state.pointerTolerance.note + " Used in Drive and Dry-run.").font(T.callout).foregroundStyle(P.ink2)
            }
        }
    }

    var brainSection: some View {
        Section(header: FormHeader("Brain")) {
            LabeledContent("Brain") {
                HStack(spacing: 8) {
                    statusDot
                    TextField("", text: $state.brainURL).font(T.mono).textFieldStyle(.roundedBorder).frame(width: 210)
                        .onSubmit { state.connect() }
                    Button(connectButtonTitle) { state.connect() }
                }
            }
            if let note = state.brainNote {
                Text(note).font(T.callout).foregroundStyle(P.ink2).textSelection(.enabled)
            }
            Toggle("Start the brain automatically", isOn: $state.autoStartBrain)
            LabeledContent("Provider and model") {
                HStack {
                    Picker("", selection: Binding(get: { state.provider }, set: { name in
                        state.provider = name
                        state.model = ModelChoice.preselectedModel(provider: name)
                        state.brainSettingsChanged()
                    })) {
                        ForEach(BrainLaunch.providers, id: \.name) { Text($0.name).tag($0.name) }
                    }.labelsHidden().frame(width: 110)
                    TextField("", text: $state.model).font(T.mono).textFieldStyle(.roundedBorder).frame(width: 130)
                        .onSubmit { state.brainSettingsChanged() }
                }
            }
            ModelPicksNote(provider: state.provider, model: state.model)
            ChatGPTPlanRow(state: state)
            Toggle(isOn: Binding(
                get: { state.reasoningEffort.isEnabled },
                set: { state.setReasoningEnabled($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Extra reasoning")
                    Text("Better on hard tasks, a little slower").font(T.callout).foregroundStyle(P.ink2)
                }
            }
            if state.reasoningEffort.isEnabled {
                Picker("Reasoning level", selection: Binding(
                    get: { state.reasoningEffort },
                    set: { state.setReasoningEffort($0) }
                )) {
                    ForEach(BrainLaunch.ReasoningEffort.activeCases, id: \.self) { level in
                        Text(level.title).tag(level)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
    }

    var connectButtonTitle: String {
        switch state.status {
        case .connected: return "Reconnect"
        case .unreachable: return "Retry"
        case .off, .connecting: return "Connect"
        }
    }

    var statusDot: some View {
        let (text, color): (String, Color) = {
            switch state.status {
            case .connected: return ("Connected", P.landed)
            case .connecting: return ("Connecting", P.hold)
            case .unreachable: return ("Not reachable", P.cutaway)
            case .off: return ("Not connected", P.ink3)
            }
        }()
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(T.caption).foregroundStyle(P.ink2)
        }
    }

    @ViewState var keyDraft = KeychainDraft()
    @ViewState var keyAccount = "OPENAI_API_KEY"

    var models: some View {
        Form {
            brainSection
            Section(header: FormHeader("API keys")) {
                Picker("Key", selection: $keyAccount) {
                    ForEach(BrainLaunch.keyAccounts, id: \.self) { Text($0).font(T.mono) }
                }
                .onChange(of: keyAccount) { _, _ in
                    keyDraft = KeychainDraft()
                }
                if KeychainStore.has(account: keyAccount) && !keyDraft.replacing {
                    LabeledContent("Saved in Keychain") {
                        Button("Replace") { keyDraft.beginReplacement() }
                    }
                } else {
                    HStack {
                        SecureField("Paste the key", text: $keyDraft.value)
                        Button("Save") {
                            if keyDraft.save(using: { KeychainStore.save($0, account: keyAccount) }) {
                                state.keySaved(account: keyAccount)
                            }
                        }.disabled(!keyDraft.canSave)
                    }
                }
                if keyDraft.saveFailed { Text("Could not save to Keychain. Try again").foregroundStyle(P.cutaway) }
            }
        }
    }

    var safety: some View { Form { safetySection } }

    var privacy: some View {
        Form {
            Section(header: FormHeader("What leaves your Mac")) {
                Picker("Share", selection: $state.captureMode) {
                    Text("Whole screen").tag(CaptureMode.screen)
                    Text("Private mode: one app").tag(CaptureMode.app)
                }
                if state.captureMode == .app {
                    Picker("App to share", selection: $state.privateApp) {
                        Text("Pick an app").tag("")
                        ForEach(Self.appChoices(state.privateApp), id: \.self) { Text($0).tag($0) }
                    }
                }
                Text(state.sendingText).font(T.callout).foregroundStyle(P.ink2)
            }
            Section(header: FormHeader("What the model sees")) {
                Toggle("Let the model see Hop", isOn: $state.letModelSeeFreefall)
            }
            memorySection
            appNotesSection
            Section(header: FormHeader("Permissions")) {
                let granted = permissionSnapshot ?? state.currentPermissions()
                permissionRow("Screen Recording", granted.screenRecordingWorks) {
                    PermissionsModel.open("Privacy_ScreenCapture")
                }
                permissionRow(ControlPermission.name(), granted.accessibility) {
                    PermissionsModel.open("Privacy_Accessibility")
                }
                if let note = ControlPermission.note() {
                    Text(note).font(T.callout).foregroundStyle(P.ink2)
                }
                if let stale = InputReadiness.staleGrantNote(granted) {
                    Text(stale).font(T.callout).foregroundStyle(P.ink2)
                }
                permissionRow("Microphone", mic.status == .authorized,
                              button: mic.status == .notDetermined ? "Allow" : "Open") {
                    Task { await mic.resolve { PermissionsModel.open("Privacy_Microphone") } }
                }
                .disabled(mic.requesting)
                .onAppear { refreshPermissions() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    refreshPermissions()
                }
                .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
                    refreshPermissions()
                }
            }
        }
    }

    private func refreshPermissions() {
        let current = state.currentPermissions()
        guard current != permissionSnapshot else { return }
        permissionSnapshot = current
        mic.refresh()
        state.recordStatus(current)
    }

    /// Running apps for the Private mode picker, keeping the saved one listed.
    static func appChoices(_ saved: String) -> [String] {
        var apps = AppState.shareableApps()
        if !saved.isEmpty, !apps.contains(saved) { apps.insert(saved, at: 0) }
        return apps
    }

    func permissionRow(_ name: String, _ ok: Bool, button: String = "Open", action: @escaping () -> Void) -> some View {
        LabeledContent(name) {
            HStack {
                Image(systemName: ok ? "checkmark.circle.fill" : "circle").foregroundStyle(ok ? P.landed : P.ink3)
                Button(button, action: action)
            }
        }
    }

    var shortcuts: some View {
        Form {
            Section(header: FormHeader("Keys")) {
                LabeledContent("Push to talk (hold)") {
                    ShortcutRecorder(current: state.companion.talk, others: [state.companion.stop, state.companion.open],
                                     clearable: false) { s in
                        if let s { state.companion.talk = s }
                    }
                }
                LabeledContent("Open the command box") {
                    ShortcutRecorder(current: state.companion.open, others: [state.companion.talk, state.companion.stop],
                                     clearable: true) { s in
                        state.companion.open = s
                    }
                }
                if let note = state.openShortcutNote { Text(note).font(T.callout).foregroundStyle(P.cutaway) }
                LabeledContent("Stop everything") { Keycap(text: "Esc Esc") }
                LabeledContent("Also stop with") {
                    ShortcutRecorder(current: state.companion.stop, others: [state.companion.talk, state.companion.open],
                                     clearable: true) { s in
                        state.companion.stop = s
                    }
                }
                LabeledContent("Confirm / cancel") { Text("Esc to cancel · click Now to approve").font(T.callout).foregroundStyle(P.ink2) }
                if let note = state.shortcutNote { Text(note).font(T.callout).foregroundStyle(P.cutaway) }
                if state.companion.talk != .defaultTalk {
                    Button("Restore ⌃Space") { state.companion.talk = .defaultTalk }.buttonStyle(LinkButton())
                }
            }
        }
    }

    @ViewState var microphoneList: [AudioInputDevice] = []

    var voice: some View {
        Form {
            Section(header: FormHeader("Voice")) {
                Picker("Microphone", selection: Binding(get: { state.companion.microphoneUID ?? "" },
                                                        set: { state.companion.microphoneUID = $0.isEmpty ? nil : $0 })) {
                    Text("System default").tag("")
                    ForEach(microphoneList) { Text($0.name).tag($0.uid) }
                    if let uid = state.companion.microphoneUID, MicrophoneChoice.resolve(uid: uid, in: microphoneList) == nil {
                        Text("Not connected (system default)").tag(uid)
                    }
                }
                Toggle("Sounds when Hop wakes and listens", isOn: $state.earconsEnabled)
            }
            if WakeModel.directory != nil {
                VoiceActivationSection(state: state)
            }
            Section(header: FormHeader("Speech to text")) {
                Toggle(isOn: Binding(get: { state.voiceLocal }, set: { on in state.setVoiceLocal(on) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Voice stays on this Mac")
                        Text("Uses a Whisper server at \(BrainLaunch.Voice.localURL). Live stays off")
                            .font(T.callout).foregroundStyle(P.ink2)
                        if let m = LocalSpeechModel.named(state.speechModel) {
                            // The model wins over this switch, so off here does not mean Live can start.
                            Text("\(m.name) below keeps Live off too")
                                .font(T.callout).foregroundStyle(P.ink2)
                        }
                    }
                }
                Picker("Language", selection: Binding(get: { state.voiceLanguage }, set: { code in
                    state.voiceLanguage = code
                    state.brainSettingsChanged()
                })) {
                    ForEach(BrainLaunch.Voice.languages, id: \.code) { Text($0.name).tag($0.code) }
                }
            }
            SpeechRecognitionSection(state: state)
            Section(header: FormHeader("Spoken replies")) {
                Toggle("Read answers out loud", isOn: $state.voiceOn)
                Picker("Voice engine", selection: $state.voiceEngine) {
                    Text("On this Mac").tag(SpeechSettings.Engine.system)
                    Text("OpenAI (cloud)").tag(SpeechSettings.Engine.openai)
                }
                .disabled(!state.voiceOn)
                .onChange(of: state.voiceEngine) { _, _ in state.voiceName = "" }
                Picker("Voice", selection: $state.voiceName) {
                    Text("Default").tag("")
                    if state.voiceEngine == .system {
                        ForEach(SystemSpeech.voices, id: \.id) { v in Text(v.name).tag(v.id) }
                    } else {
                        ForEach(SpeechSettings.cloudVoices, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                }
                .disabled(!state.voiceOn)
                HStack {
                    Text("Rate").accessibilityHidden(true)
                    Spacer()
                    Text("Slow").font(T.caption).foregroundStyle(P.ink3)
                    Slider(value: $state.voiceRate, in: 0...1).frame(width: 150)
                        .accessibilityLabel("Speech rate")
                    Text("Fast").font(T.caption).foregroundStyle(P.ink3)
                }
                .disabled(!state.voiceOn)
                LabeledContent("Test") {
                    Button("Play a test reply") { state.playTestReply() }
                        .accessibilityHint("Speaks one sample line in the chosen voice. No microphone needed.")
                }
                .disabled(!state.voiceOn)
                if state.voiceEngine == .openai && !KeychainStore.has(account: "OPENAI_API_KEY") {
                    Text("Needs an OpenAI key in Models. Until then it speaks on this Mac")
                        .font(T.callout).foregroundStyle(P.ink2)
                }
            }
        }
        .onAppear { microphoneList = state.microphones.inputDevices() }
    }

    @ViewState var launchAtLogin = false
    @ViewState var launchNote: String?

    var startupSection: some View {
        Section(header: FormHeader("Startup")) {
            Toggle("Open Hop at login", isOn: Binding(get: { launchAtLogin }, set: { on in
                state.loginItem.set(on)
                launchAtLogin = state.loginItem.isOn
                launchNote = state.loginItem.note
            }))
            if let launchNote { Text(launchNote).font(T.callout).foregroundStyle(P.ink2) }
            Toggle("Check for updates once a day", isOn: $state.updateDaily)
        }
        .onAppear {
            launchAtLogin = state.loginItem.isOn
            launchNote = state.loginItem.note
        }
    }

    @ViewState var memoryContents = MemoryStore.Contents()

    var memorySection: some View {
        Section(header: FormHeader("Memory")) {
            Toggle(isOn: $state.companion.memoryEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Remember my recent tasks and preferences")
                    Text("Kept in ~/.hop/memory.json").font(T.callout).foregroundStyle(P.ink2)
                }
            }
            if memoryContents.isEmpty {
                Text("Nothing remembered yet").font(T.callout).foregroundStyle(P.ink3)
            } else {
                ForEach(memoryContents.preferences) { e in
                    LabeledContent("Preference") { Text(e.text).font(T.callout).lineLimit(2).textSelection(.enabled) }
                }
                ForEach(memoryContents.tasks) { e in
                    LabeledContent("Task") { Text(e.text).font(T.callout).lineLimit(1).truncationMode(.middle).textSelection(.enabled) }
                }
            }
            Button("Clear memory") {
                state.clearMemory()
                memoryContents = state.memory.load()
            }
            .disabled(memoryContents.isEmpty)
        }
        .onAppear { memoryContents = state.memory.load() }
    }

    /// Per-app notes (#143): the brain keeps them and sends an app's notes
    /// only while that app is the one Freefall works in or the one in front.
    var appNotesSection: some View {
        Section(header: FormHeader("Notes for one app")) {
            Text("Instructions for one app, such as how to sign emails in Mail")
                .font(T.callout).foregroundStyle(P.ink2)
            if !appNotes.answer.enabled {
                Text("Off in the brain's config (app_notes = false)")
                    .font(T.callout).foregroundStyle(P.ink3)
            }
            ForEach(appNotes.answer.appNames, id: \.self) { app in
                LabeledContent(app) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            // Keyed by position, never by the text: two equal notes
                            // would make SwiftUI log a fault that quotes them.
                            ForEach(Array((appNotes.answer.apps[app] ?? []).enumerated()), id: \.offset) { _, line in
                                Text(line).font(T.callout).lineLimit(2).textSelection(.enabled)
                            }
                        }
                        Button("Remove") { removeNotesApp = app }
                            .disabled(appNotes.working)
                    }
                }
            }
            Picker("App", selection: $noteApp) {
                Text("Choose a running app").tag("")
                ForEach(appNotes.choices, id: \.self) { Text($0).tag($0) }
            }
            TextField("Note", text: $noteText, prompt: Text("One line, up to 200 characters"))
            Button("Add note") {
                appNotes.add(app: noteApp, note: noteText) { ok in if ok { noteText = "" } }
            }
            .disabled(appNotes.working || noteApp.isEmpty || noteText.trimmingCharacters(in: .whitespaces).isEmpty)
            if let why = appNotes.error { Text(why).font(T.callout).foregroundStyle(.red) }
        }
        .confirmationDialog(
            "Remove all notes for \(removeNotesApp ?? "this app")?",
            isPresented: Binding(get: { removeNotesApp != nil }, set: { if !$0 { removeNotesApp = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove all notes", role: .destructive) {
                if let app = removeNotesApp { appNotes.remove(app: app) }
                removeNotesApp = nil
            }
            Button("Cancel", role: .cancel) { removeNotesApp = nil }
        } message: {
            Text("Every note for this app is deleted. This cannot be undone.")
        }
        .onAppear {
            appNotes.refreshChoices()
            appNotes.refresh()
        }
    }

    var about: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    DropMark(size: 36)
                    VStack(alignment: .leading) {
                        Text("Hop").font(T.title)
                        Text("Version \(Freefall.version)").font(T.callout).foregroundStyle(P.ink2)
                    }
                }
            }
            Section(header: FormHeader("Something not working?")) {
                HStack {
                    Button("Copy a report") { reportNote = state.pasteboard.write(state.diagnosticReport()) ? "Copied" : "Could not copy" }
                        .help(DiagnosticReport.contents)
                    if let reportNote { Text(reportNote).font(T.caption).foregroundStyle(P.ink2) }
                }
            }
        }
    }
}

private struct VoiceActivationSection: View {
    @ObservedObject var state: AppState

    var body: some View {
        Section(header: FormHeader("Voice activation")) {
            Toggle("Listen for a wake phrase", isOn: Binding(get: { state.wakeEnabled }, set: state.setWake))
            TextField("Wake phrase", text: $state.wakePhrase, prompt: Text(WakeModel.defaultPhrase))
                .disabled(state.wakeEnabled)
            Group {
                switch state.wakeStatus {
                case .off:
                    Text("One to four English words")
                case .starting:
                    Text("Starting…")
                case .paused:
                    Text("Paused. Finish Live or push to talk, or reconnect. After Esc twice, use the talk shortcut to resume.")
                case .armed:
                    Label("Listening locally for “\(state.wakePhrase)”", systemImage: "waveform")
                        .foregroundStyle(P.canopy)
                case .listening:
                    Label("Listening for your request…", systemImage: "mic.fill").foregroundStyle(P.canopy)
                case .failed(let message):
                    Text(message + " Switch off to edit, then switch on to retry.").foregroundStyle(P.cutaway)
                }
            }
            .font(T.callout).foregroundStyle(P.ink2)
        }
    }
}
