import AppKit
import Carbon
import CoreGraphics
import FreefallClient
import FreefallCore
import SwiftUI

/// Settings: 700 x 540, sidebar + grouped forms.
struct SettingsView: View {
    @ObservedObject var state: AppState
    @StateObject var perms = PermissionsModel()
    @State var keyDraft = ""
    @State var keyAccount = "OPENAI_API_KEY"
    @State var keySaved = false
    @State var replacing = false
    @State var showKey = false
    @State var saveFailed = false
    @State var testingConnection = false
    @State var testResult: ProviderDiagnostics.TestResult?
    @State var fetchingModels = false
    @State var fetchedModels: [String] = []
    @State var fetchModelsError: String?

    private var paneSelection: Binding<SettingsPane?> {
        Binding(get: { state.settingsPane }, set: { if let p = $0 { state.settingsPane = p } })
    }

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: paneSelection) { p in
                Label {
                    Text(L(dynamic: p.rawValue)).font(T.body)
                } icon: {
                    Image(systemName: p.icon.0).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(RoundedRectangle(cornerRadius: 5).fill(p.icon.1.opacity(0.85)))
                }
                .tag(p)
            }
            .navigationSplitViewColumnWidth(170)
        } detail: {
            Group {
                switch state.settingsPane {
                case .general: general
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
                Text(L(dynamic: state.settingsPane.rawValue)).font(T.title).foregroundStyle(P.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.top, 14)
            }
        }
        .tint(P.canopy)
        .frame(minWidth: 700, idealWidth: 700, maxWidth: .infinity, minHeight: 540, idealHeight: 540, maxHeight: .infinity)
        .onAppear { syncKeyAccountToProvider() }
        .onChange(of: state.provider) { _, _ in syncKeyAccountToProvider() }
        .onDisappear {
            if state.settingsPane == .models { state.brainSettingsChanged() }
        }
    }

    private func syncKeyAccountToProvider() {
        testResult = nil
        fetchedModels = []
        fetchModelsError = nil
        if let acc = BrainLaunch.provider(named: state.provider).keyAccount {
            keyAccount = acc
            replacing = false
            saveFailed = false
            keyDraft = ""
            showKey = false
        }
    }

    var general: some View {
        Form {
            Section(header: FormHeader("Language")) {
                Picker("UI language", selection: Binding(
                    get: { state.uiLanguage },
                    set: { next in
                        guard next != state.uiLanguage else { return }
                        state.uiLanguage = next
                        state.reopenApp(openSettings: true)
                    }
                )) {
                    ForEach(AppLanguage.all) { lang in
                        if lang.code.isEmpty {
                            Text("Same as the Mac").tag(lang.code)
                        } else {
                            Text(lang.nativeName).tag(lang.code)
                        }
                    }
                }
            }
            Section(header: FormHeader("Behaviour")) {
                // A plain row: LabeledContent pins the label to the top of a tall control.
                HStack {
                    Text("Input mode")
                    Spacer()
                    ModeSegments(mode: $state.mode, driveAllowed: state.driveConsent) {
                        state.driveConsent = true
                        state.mode = .drive
                    }.frame(width: 250)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Speed")
                        Spacer()
                        // The slider's own end labels sit tight against the track.
                        Slider(value: $state.speed, in: 0...1, step: 0.5) {
                            EmptyView()
                        } minimumValueLabel: {
                            Text("Careful").font(T.caption).foregroundStyle(P.ink2)
                        } maximumValueLabel: {
                            Text("Fast").font(T.caption).foregroundStyle(P.ink2)
                        }
                        .labelsHidden()
                        .frame(width: 250)
                    }
                    Text("Careful waits for the screen to settle after every step.").font(T.callout).foregroundStyle(P.ink2)
                }
                Toggle("Show the buddy", isOn: $state.showBuddy)
                Toggle("Follow my cursor when idle", isOn: $state.followCursor)
            }
            safetySection
            generalBrainSection
        }
    }

    var generalBrainSection: some View {
        Section(header: FormHeader("Brain")) {
            LabeledContent("Status") {
                HStack(spacing: 8) {
                    statusDot
                    if case .unreachable = state.status { Button("Retry") { state.connect() } }
                }
            }
            LabeledContent("Model") {
                HStack(spacing: 8) {
                    Text("\(L(dynamic: state.provider)) · \(state.model.isEmpty ? BrainLaunch.provider(named: state.provider).defaultModel : state.model)")
                        .font(T.mono)
                        .foregroundStyle(P.ink2)
                        .lineLimit(1)
                    Button("Configure…") { state.settingsPane = .models }
                }
            }
        }
    }

    var safetySection: some View {
        Section(header: FormHeader("Safety")) {
            Toggle("Confirm before sending, deleting or paying", isOn: $state.confirmRisky)
            Stepper(value: $state.countdown, in: 1...10) {
                HStack { Text("Countdown"); Spacer(); Text("\(state.countdown) s").font(T.number).foregroundStyle(P.ink2) }
            }
            Toggle(isOn: $state.driveConsent) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Allow Drive mode")
                    Text("Drive uses your real mouse and keyboard. Press Esc twice to stop.").font(T.callout).foregroundStyle(P.ink2)
                }
            }
            LabeledContent("Stop") { Text("Esc twice, always on").foregroundStyle(P.ink2) }
        }
    }

    var modelConfigSection: some View {
        let currentProvider = BrainLaunch.provider(named: state.provider)
        return Section(header: FormHeader("Model")) {
            Picker("Provider", selection: Binding(get: { state.provider }, set: { name in
                state.provider = name
                state.model = BrainLaunch.provider(named: name).defaultModel
                state.brainSettingsChanged()
            })) {
                ForEach(BrainLaunch.providers, id: \.name) { Text(L(dynamic: $0.name)).tag($0.name) }
            }

            LabeledContent("Model") {
                HStack(spacing: 8) {
                    TextField("", text: $state.model, prompt: Text(currentProvider.defaultModel))
                        .labelsHidden()
                        .multilineTextAlignment(.leading)
                        .font(T.mono)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 230)
                        .onChange(of: state.model) { _, _ in
                            testResult = nil
                            state.scheduleBrainRestart()
                        }
                        .onSubmit { state.brainSettingsChanged() }
                    if !availableModelChoices.isEmpty {
                        Menu("Presets") {
                            if !fetchedModels.isEmpty {
                                Section(L("Available on your account")) {
                                    ForEach(fetchedModels.prefix(40), id: \.self) { m in
                                        Button(m) {
                                            state.model = m
                                            state.brainSettingsChanged()
                                        }
                                    }
                                }
                            }
                            if !currentProvider.suggestedModels.isEmpty {
                                Section(L("Recommended vision models")) {
                                    ForEach(currentProvider.suggestedModels, id: \.self) { m in
                                        Button(m) {
                                            state.model = m
                                            state.brainSettingsChanged()
                                        }
                                    }
                                }
                            }
                        }
                        .fixedSize()
                        .help(L("Pick a model"))
                    }
                }
            }

            if !currentProvider.scripted {
                if !currentProvider.endpointPresets.isEmpty {
                    Picker("Region", selection: Binding(
                        get: {
                            let cur = state.effectiveBaseURL(for: state.provider)
                            return currentProvider.endpointPresets.first(where: { $0.url == cur })?.url ?? "__custom__"
                        },
                        set: { chosen in
                            guard chosen != "__custom__" else { return }
                            testResult = nil
                            state.setCustomBaseURL(chosen, for: state.provider)
                            state.brainSettingsChanged()
                        }
                    )) {
                        ForEach(currentProvider.endpointPresets, id: \.url) { preset in
                            Text(L(dynamic: preset.label)).tag(preset.url)
                        }
                        if !currentProvider.endpointPresets.contains(where: { $0.url == state.effectiveBaseURL(for: state.provider) }) {
                            Text(L("Custom")).tag("__custom__")
                        }
                    }
                }

                LabeledContent("API base URL") {
                    HStack(spacing: 6) {
                        TextField(
                            "",
                            text: Binding(
                                get: { state.customBaseURL(for: state.provider) },
                                set: {
                                    testResult = nil
                                    state.setCustomBaseURL($0, for: state.provider)
                                }
                            ),
                            prompt: Text(currentProvider.defaultBaseURL)
                        )
                        .labelsHidden()
                        .multilineTextAlignment(.leading)
                        .font(T.mono)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 280)
                        .onSubmit { state.brainSettingsChanged() }
                        if !state.customBaseURL(for: state.provider).isEmpty {
                            Button("Reset") {
                                state.setCustomBaseURL("", for: state.provider)
                                state.brainSettingsChanged()
                            }
                            .controlSize(.small)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        runConnectionTest()
                    } label: {
                        HStack(spacing: 5) {
                            if testingConnection { ProgressView().controlSize(.mini) }
                            Text("Test connection")
                        }
                    }
                    .disabled(testingConnection)
                    Button {
                        runFetchModels()
                    } label: {
                        HStack(spacing: 5) {
                            if fetchingModels { ProgressView().controlSize(.mini) }
                            Text("Fetch models")
                        }
                    }
                    .disabled(fetchingModels)
                    Spacer()
                    statusDot
                }

                if let res = testResult {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: res.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(res.ok ? P.landed : P.cutaway)
                                .padding(.top, 1)
                            Text(res.message)
                                .font(T.callout)
                                .foregroundStyle(res.ok ? P.ink : P.cutaway)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        if let detail = res.detail, !detail.isEmpty {
                            Text(detail)
                                .font(T.mono)
                                .foregroundStyle(P.ink3)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                                .padding(.leading, 20)
                        }
                    }
                }
                if let err = fetchModelsError {
                    Text(err)
                        .font(T.caption)
                        .foregroundStyle(P.cutaway)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !fetchedModels.isEmpty {
                    Text(L("Loaded \(fetchedModels.count) models. Click Presets next to the model field to pick one."))
                        .font(T.caption)
                        .foregroundStyle(P.landed)
                }
            }
        }
    }

    var brainSection: some View {
        Section(header: FormHeader("Brain")) {
            LabeledContent("Brain URL") {
                HStack(spacing: 8) {
                    TextField("", text: $state.brainURL, prompt: Text(Freefall.defaultBrainURL))
                        .labelsHidden()
                        .multilineTextAlignment(.leading)
                        .font(T.mono)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                    if case .unreachable = state.status { Button("Retry") { state.connect() } }
                }
            }
            if let note = state.brainNote {
                Text(note).font(T.callout).foregroundStyle(P.ink2).textSelection(.enabled)
            }
            Toggle(isOn: $state.autoStartBrain) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Start the brain automatically")
                    Text("When nothing answers at a local brain URL, Tellwise starts one with your model and keys.")
                        .font(T.callout).foregroundStyle(P.ink2)
                }
            }
        }
    }

    private var availableModelChoices: [String] {
        fetchedModels + BrainLaunch.provider(named: state.provider).suggestedModels
    }

    private func runConnectionTest() {
        let providerName = state.provider
        let model = state.model
        let baseURL = state.effectiveBaseURL(for: providerName)
        let key = BrainLaunch.provider(named: providerName).keyAccount.flatMap(KeychainStore.read(account:))
        testingConnection = true
        testResult = nil
        Task {
            let result = await ProviderDiagnostics.testConnection(
                providerName: providerName,
                model: model,
                baseURL: baseURL,
                apiKey: key
            )
            await MainActor.run {
                testingConnection = false
                if !result.fetchedModels.isEmpty {
                    fetchedModels = result.fetchedModels
                }
                if let fixedURL = result.fixedBaseURL {
                    state.setCustomBaseURL(fixedURL, for: providerName)
                }
                if let fixedModel = result.fixedModel {
                    state.model = fixedModel
                }
                // Set testResult AFTER model/baseURL mutations (whose onChange clears testResult).
                DispatchQueue.main.async {
                    testResult = result
                }
                if result.ok { state.brainSettingsChanged() }
            }
        }
    }

    private func runFetchModels() {
        let providerName = state.provider
        let baseURL = state.effectiveBaseURL(for: providerName)
        let key = BrainLaunch.provider(named: providerName).keyAccount.flatMap(KeychainStore.read(account:))
        fetchingModels = true
        fetchModelsError = nil
        Task {
            let result = await ProviderDiagnostics.fetchModels(
                providerName: providerName,
                baseURL: baseURL,
                apiKey: key
            )
            await MainActor.run {
                fetchingModels = false
                switch result {
                case .success(let fetched):
                    fetchedModels = fetched.models
                    fetchModelsError = nil
                    if let workingURL = fetched.workingBaseURL {
                        state.setCustomBaseURL(workingURL, for: providerName)
                        state.brainSettingsChanged()
                    }
                case .failure(let err):
                    fetchModelsError = err.localizedDescription
                }
            }
        }
    }

    var statusDot: some View {
        let (text, color): (String, Color) = {
            switch state.status {
            case .connected: return (L("Connected"), P.landed)
            case .connecting: return (L("Connecting"), P.hold)
            case .unreachable: return (L("Not reachable"), P.cutaway)
            case .off: return (L("Not connected"), P.ink3)
            }
        }()
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(T.caption).foregroundStyle(P.ink2)
        }
    }

    private func labelForKeyAccount(_ account: String) -> String {
        let badge = KeychainStore.has(account: account) ? " · \(L("Saved"))" : ""
        if let p = BrainLaunch.providers.first(where: { $0.keyAccount == account }) {
            return "\(p.name) (\(account))\(badge)"
        }
        return "\(account)\(badge)"
    }

    var models: some View {
        Form {
            modelConfigSection
            Section(header: FormHeader("API keys")) {
                Picker("Key", selection: $keyAccount) {
                    ForEach(BrainLaunch.keyAccounts, id: \.self) { acc in
                        Text(labelForKeyAccount(acc)).font(T.mono).tag(acc)
                    }
                }
                .onChange(of: keyAccount) { _, _ in
                    replacing = false
                    saveFailed = false
                    keyDraft = ""
                    showKey = false
                }
                if KeychainStore.has(account: keyAccount) && !replacing {
                    LabeledContent("Saved in Keychain") {
                        HStack(spacing: 8) {
                            Button("Replace") { replacing = true }
                            Button("Remove") {
                                KeychainStore.delete(account: keyAccount)
                                keySaved.toggle()
                                state.brainSettingsChanged()
                            }
                        }
                    }
                } else {
                    HStack(spacing: 6) {
                        Group {
                            if showKey {
                                TextField("", text: $keyDraft, prompt: Text(L("Paste the key")))
                            } else {
                                SecureField("", text: $keyDraft, prompt: Text(L("Paste the key")))
                            }
                        }
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(saveCurrentKey)
                        Button { showKey.toggle() } label: {
                            Image(systemName: showKey ? "eye.slash" : "eye")
                                .font(.system(size: 12)).foregroundStyle(P.ink2)
                        }
                        .buttonStyle(.plain)
                        .help(showKey ? L("Hide key") : L("Show key"))
                        Button("Paste") {
                            if let s = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                               !s.isEmpty
                            {
                                keyDraft = s
                                saveFailed = false
                            }
                        }
                        Button("Save", action: saveCurrentKey)
                            .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                if saveFailed { Text("Could not save to Keychain. Try again.").foregroundStyle(.red) }
                if let hint = BrainLaunch.providers.first(where: { $0.keyAccount == keyAccount })?.keyHint {
                    Text(L(dynamic: hint)).font(T.caption).foregroundStyle(P.ink3)
                }
                Text("Keys stay in your login Keychain. Tellwise hands them to the brain it starts on this Mac; they are never written to files. A brain you start yourself reads environment variables.")
                    .font(T.callout).foregroundStyle(P.ink2)
            }
            .id(keySaved)
            brainSection
        }
    }

    private func saveCurrentKey() {
        let trimmed = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        saveFailed = !KeychainStore.saveReplacing(trimmed, account: keyAccount)
        guard !saveFailed else { return }
        replacing = false
        keyDraft = ""
        showKey = false
        keySaved.toggle()
        state.brainSettingsChanged()
        if BrainLaunch.provider(named: state.provider).keyAccount == keyAccount {
            runConnectionTest()
        }
    }

    var safety: some View { Form { safetySection } }

    var privacy: some View {
        Form {
            Section(header: FormHeader("What the model sees")) {
                Toggle("Let the model see Tellwise", isOn: $state.letModelSeeFreefall)
                Text("Off: the buddy, pills and popover are hidden from screen capture.").font(T.callout).foregroundStyle(P.ink2)
            }
            Section(header: FormHeader("Permissions")) {
                permissionRow("Screen Recording", perms.screen, "Privacy_ScreenCapture")
                permissionRow("Accessibility", perms.accessibility, "Privacy_Accessibility")
                permissionRow("Microphone", perms.microphone, "Privacy_Microphone")
                permissionRow("Input Monitoring", perms.inputMonitoring, "Privacy_ListenEvent")
                if !perms.screen || !perms.inputMonitoring || !perms.accessibility {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Screen Recording and Input Monitoring take effect after reopening Tellwise. If a toggle is already on from an older build, remove Tellwise (−) in System Settings and add it again.")
                            .font(T.callout).foregroundStyle(P.ink2)
                        HStack(spacing: 8) {
                            Button("Reopen Tellwise") { state.reopenApp(openSettings: true) }
                            Button("Refresh") { perms.refresh() }
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
        .onAppear { perms.poll() }
        .onDisappear { perms.stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            perms.refresh()
        }
    }

    func permissionRow(_ name: LocalizedStringKey, _ ok: Bool, _ pane: String) -> some View {
        LabeledContent(name) {
            HStack {
                Image(systemName: ok ? "checkmark.circle.fill" : "circle").foregroundStyle(ok ? P.landed : P.ink3)
                Button(ok ? "Open" : "Allow") {
                    if ok {
                        PermissionsModel.open(pane)
                    } else {
                        PermissionsModel.request(pane) { perms.refresh() }
                    }
                }
            }
        }
    }

    var shortcuts: some View {
        Form {
            Section(header: FormHeader("Keys")) {
                Picker("Push to talk", selection: $state.talkKey) {
                    ForEach(TalkKey.allCases) { k in
                        if k == .custom {
                            let lbl = state.customTalkKeyCode == 0 ? L("Custom…") : "\(L("Custom")) (\(k.label(customCode: state.customTalkKeyCode, customMods: state.customTalkModifiers)))"
                            Text(lbl).tag(k)
                        } else if k == .rightOption {
                            Text("\(k.label) " + L("(no conflict)")).tag(k)
                        } else if k == .none {
                            Text(L("Off")).tag(k)
                        } else {
                            Text(k.takenBySystem ? "\(k.label) " + L("(used by macOS)") : k.label).tag(k)
                        }
                    }
                }
                Picker("Talk key mode", selection: $state.talkMode) {
                    Text("Hold to talk").tag("hold")
                    Text("Tap to toggle continuous voice").tag("toggle")
                }
                LabeledContent("Custom shortcut") {
                    ShortcutRecorderButton(
                        currentLabel: state.talkKey == .custom && state.customTalkKeyCode != 0
                            ? state.talkKeyLabel : nil
                    ) { code, mods in
                        state.customTalkKeyCode = code
                        state.customTalkModifiers = mods
                        state.talkKey = .custom
                    }
                }
                if let conflict = state.hotkeyConflict {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(P.hold)
                        Text(conflict).font(T.callout).foregroundStyle(P.ink)
                        Spacer()
                        Button("Use Right ⌥") { state.talkKey = .rightOption }
                    }
                }
                Text("Hold Right ⌥, Fn or Right ⌘ to talk without colliding with any app shortcut. You can also record any custom shortcut or turn it off.")
                    .font(T.callout).foregroundStyle(P.ink2)
                LabeledContent("Stop everything") { Keycap(text: "Esc Esc") }
                LabeledContent("Confirm / cancel") { HStack { Keycap(text: "Return"); Keycap(text: "Esc") } }
            }
        }
    }

    var voice: some View {
        Form {
            Section(header: FormHeader("Live mode")) {
                Picker("Live engine", selection: $state.liveProvider) {
                    Text("Automatic").tag("auto")
                    Text("Hands-free (any model)").tag(LiveProviders.handsfree)
                    Text("Gemini Live (gemini-4-live)").tag(LiveProviders.appDefault)
                    Text("OpenAI Realtime (gpt-realtime-2.1)").tag(LiveProviders.openaiDefault)
                }
                Text(state.liveEngineDescription)
                    .font(T.callout).foregroundStyle(P.ink2)
            }
            Section(header: FormHeader("Voice")) {
                LabeledContent("Microphone") { Text("System default").foregroundStyle(P.ink2) }
                LabeledContent("Format") { Text("24 kHz mono, 40 ms chunks").font(T.mono).foregroundStyle(P.ink2) }
                Text("The microphone opens only while you hold the talk keys or when Live mode is on.").font(T.callout).foregroundStyle(P.ink2)
            }
            Section(header: FormHeader("Speech to text")) {
                Picker("Transcribe with", selection: $state.voiceEngine) {
                    Text("Automatic").tag("auto")
                    Text("This Mac only").tag("mac")
                }
                Text(!state.usesLocalVoice
                     ? "Now: your model provider. Voice is transcribed by the cloud service you have a key for, in whatever language you speak."
                     : state.voiceEngine == "mac"
                     ? "Now: this Mac only. Audio never leaves the Mac. Languages not installed for offline dictation are not available."
                     : LocalTranscriber(localeID: state.voiceLocale).languageIsOffline
                     ? "Now: this Mac. Your voice is turned into text on the Mac and never leaves it."
                     : "Now: Apple speech recognition. This language is not installed for offline use, so Apple's service transcribes it; no key needed.")
                    .font(T.callout).foregroundStyle(P.ink2)
                Picker("Language you speak", selection: $state.voiceLocale) {
                    Text("Same as the Mac").tag("")
                    ForEach(LocalTranscriber.supportedLocales(), id: \.identifier) { loc in
                        Text(Locale.current.localizedString(forIdentifier: loc.identifier) ?? loc.identifier).tag(loc.identifier)
                    }
                }
                Text("Apple speech recognition needs to know the language you speak. To run a language offline, add it in System Settings > Keyboard > Dictation.")
                    .font(T.callout).foregroundStyle(P.ink2)
            }
        }
    }

    var about: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    DropMark(size: 36)
                    VStack(alignment: .leading) {
                        Text("Tellwise").font(T.title)
                        Text("Version \(Freefall.version). Open source, model-agnostic.").font(T.callout).foregroundStyle(P.ink2)
                    }
                }
            }
        }
    }
}

/// Interactive button that records the next user-pressed key combination.
struct ShortcutRecorderButton: View {
    var currentLabel: String?
    var onRecord: (UInt32, UInt32) -> Void
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(recording ? L("Press shortcut… (Esc to cancel)") : (currentLabel ?? L("Record shortcut…"))) {
            if recording { stopRecording() } else { startRecording() }
        }
        .onDisappear { stopRecording() }
    }

    private func startRecording() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { ev in
            let code = UInt32(ev.keyCode)
            if code == UInt32(kVK_Escape) {
                stopRecording()
                return nil
            }
            let flags = ev.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let mods = TalkKey.carbonModifiers(from: flags)
            // Require at least one modifier unless it's a Function key (F1-F19).
            guard mods != 0 || TalkKey.isFunctionKey(code) else {
                NSSound.beep()
                return nil
            }
            stopRecording()
            onRecord(code, mods)
            return nil
        }
    }

    private func stopRecording() {
        recording = false
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
    }
}
