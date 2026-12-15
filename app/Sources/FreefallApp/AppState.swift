import AppKit
import AVFoundation
import Combine
import FreefallClient
import FreefallCore
import Security
import Speech
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general = "General", voice = "Voice", models = "Models", safety = "Safety", shortcuts = "Shortcuts", privacy = "Privacy", about = "About"
    var id: String { rawValue }
    var icon: (String, Color) {
        switch self {
        case .general: return ("gearshape.fill", .gray)
        case .voice: return ("mic.fill", P.canopy)
        case .models: return ("cpu", P.sky)
        case .safety: return ("shield.fill", P.hold)
        case .shortcuts: return ("command", .gray)
        case .privacy: return ("lock.fill", P.landed)
        case .about: return ("info", .gray)
        }
    }
}

/// Action offered alongside an inline error in the popover.
enum ErrorAction: Equatable {
    case openModels
    case grantScreen
    case grantAccessibility
    case grantInputMonitoring
    case grantMic
    case grantSpeech

    var title: String {
        switch self {
        case .openModels: return L("Open Settings")
        case .grantScreen: return L("Allow Screen Recording")
        case .grantAccessibility: return L("Allow Accessibility")
        case .grantInputMonitoring: return L("Allow Input Monitoring")
        case .grantMic: return L("Allow Microphone")
        case .grantSpeech: return L("Open Privacy Settings")
        }
    }
}

/// One executed line and its six clocks (ms), for the popover and History.
struct Step: Identifiable, Codable, Equatable {
    enum Status: String, Codable { case done, active, waiting, todo, failed }
    var id: String  // cmd_id
    var line: String
    var text: String  // plain words: "Typed \"Jev\""
    var status: Status
    var ok = true
    var via = ""
    var see: Double?, send: Double?, think: Double?, act: Double?, app: Double?, check: Double?
    var waitedMs: Double?  // confirmation wait inside Act
    var totalMs: Double { [see, send, think, act, app, check].compactMap { $0 }.reduce(0, +) }
}

struct TaskRecord: Identifiable, Codable, Equatable {
    var id: String
    var title: String
    var state: String  // active | queued | done | stopped
    var started: Date
    var ended: Date?
    var mode: String
    var notes: [String] = []
    var steps: [Step] = []
    var duration: Double { (ended ?? Date()).timeIntervalSince(started) }
    var landed: Bool { state == "done" }
}

enum ConnectionStatus: Equatable { case off, connecting, connected, unreachable(String) }

/// App-wide state. Settings persist in UserDefaults, history in Application
/// Support, API keys in the Keychain (never in files).
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var mode: InputMode {
        didSet {
            defaults.set(mode.rawValue, forKey: "mode")
            if mode != oldValue, let active = session {
                active.close()
                session = nil
                status = .off
                connect()
            }
        }
    }
    @Published var brainURL: String { didSet { defaults.set(brainURL, forKey: "brainURL") } }
    @Published var provider: String { didSet { defaults.set(provider, forKey: "provider") } }
    @Published var model: String { didSet { defaults.set(model, forKey: "model") } }
    @Published var driveConsent: Bool {
        didSet {
            defaults.set(driveConsent, forKey: "driveConsent")
            if !driveConsent && mode == .drive { mode = .background }
        }
    }
    @Published var confirmRisky: Bool {
        didSet {
            defaults.set(confirmRisky, forKey: "confirmRisky")
            if confirmRisky != oldValue { brainSettingsChanged() }
        }
    }
    @Published var countdown: Int { didSet { defaults.set(countdown, forKey: "countdown") } }
    @Published var showBuddy: Bool { didSet { defaults.set(showBuddy, forKey: "showBuddy"); overlay.model.visible = showBuddy } }
    @Published var followCursor: Bool { didSet { defaults.set(followCursor, forKey: "followCursor"); overlay.model.followPointer = followCursor } }
    @Published var speed: Double {
        didSet {
            defaults.set(speed, forKey: "speed")
            if speed != oldValue { brainSettingsChanged() }
        }
    }
    @Published var letModelSeeFreefall: Bool { didSet { defaults.set(letModelSeeFreefall, forKey: "seeFreefall") } }
    @Published var onboarded: Bool { didSet { defaults.set(onboarded, forKey: "onboarded") } }

    @Published var autoStartBrain: Bool { didSet { defaults.set(autoStartBrain, forKey: "autoStartBrain") } }
    /// "auto": the provider's cloud transcriber when a key exists, else this Mac. "mac": always this Mac.
    @Published var voiceEngine: String { didSet { defaults.set(voiceEngine, forKey: "voiceEngine") } }
    /// Locale for on-device recognition; empty means the Mac's language.
    @Published var voiceLocale: String { didSet { defaults.set(voiceLocale, forKey: "voiceLocale") } }
    @Published var talkKey: TalkKey { didSet { defaults.set(talkKey.rawValue, forKey: "talkKey") } }
    /// "hold": hold the key to talk; "toggle": tap once to start/stop continuous voice.
    @Published var talkMode: String { didSet { defaults.set(talkMode, forKey: "talkMode") } }
    @Published var customTalkKeyCode: UInt32 { didSet { defaults.set(Int(customTalkKeyCode), forKey: "customTalkKeyCode") } }
    @Published var customTalkModifiers: UInt32 { didSet { defaults.set(Int(customTalkModifiers), forKey: "customTalkModifiers") } }
    @Published var uiLanguage: String {
        didSet {
            guard uiLanguage != oldValue else { return }
            AppLocalization.apply(uiLanguage)
        }
    }
    let launchLanguage: String
    @Published var hotkeyConflict: String?
    @Published var settingsPane: SettingsPane = .general

    var localVoice: LocalTranscriber?
    /// Held until its transcript arrives: nothing else keeps it alive after the key is released.
    var finishingVoice: LocalTranscriber?

    @Published var status: ConnectionStatus = .off
    @Published var label: BuddyState = .idle
    @Published var tasks: [TaskRecord] = []
    @Published var draft = ""
    @Published var listening = false
    @Published var live = false
    @Published var liveDetail: String?
    @Published var liveError: String?
    /// "auto", "gemini-live:gemini-4-live", "openai-realtime:gpt-realtime-2.1", or "handsfree:auto".
    @Published var liveProvider: String { didSet { defaults.set(liveProvider, forKey: "liveProvider") } }
    /// One line about the brain: who runs it, or what went wrong, in plain words.
    @Published var brainNote: String?
    /// Latest actionable error shown in the popover (missing key, permission, model failure).
    @Published var lastError: String?
    @Published var lastErrorAction: ErrorAction?
    /// The first-run dry run: nil = not run, else what happened.
    @Published var demo: DemoState = .idle

    enum DemoState: Equatable { case idle, running, done(planned: Int, said: String), failed(String) }

    var onTaskSubmitted: (() -> Void)?
    var onOpenSettings: ((SettingsPane) -> Void)?

    let defaults = UserDefaults.standard
    let overlay = OverlayController()
    let brain = BrainProcess()
    var pendingText: [String] = []
    var forcedMode: InputMode?
    var session: ClientSession?
    let mic = MicStreamer()
    var audioSeq: UInt32 = 0
    var confirmStarted: [String: Date] = [:]
    private var brainRestartWorkItem: DispatchWorkItem?

    // Client-side hands-free Live state (for providers using Apple speech recognition).
    private var localLiveActive = false
    private var localLivePreRoll: [Data] = []
    private var localLiveLastVoice = Date.distantPast
    private var localLiveStarted = Date.distantPast
    private var localLiveLatestLevel: Double = 0

    init() {
        let d = UserDefaults.standard
        mode = InputMode(rawValue: d.string(forKey: "mode") ?? "") ?? .background
        brainURL = d.string(forKey: "brainURL") ?? Freefall.defaultBrainURL
        provider = d.string(forKey: "provider") ?? "OpenAI"
        model = d.string(forKey: "model") ?? "gpt-6-luna"
        driveConsent = d.bool(forKey: "driveConsent")
        confirmRisky = d.object(forKey: "confirmRisky") as? Bool ?? true
        countdown = d.object(forKey: "countdown") as? Int ?? 3
        showBuddy = d.object(forKey: "showBuddy") as? Bool ?? true
        followCursor = d.object(forKey: "followCursor") as? Bool ?? true
        speed = d.object(forKey: "speed") as? Double ?? 0.5
        letModelSeeFreefall = d.bool(forKey: "seeFreefall")
        onboarded = d.bool(forKey: "onboarded")
        let savedLive = d.string(forKey: "liveProvider")
        if let savedLive, !savedLive.isEmpty {
            liveProvider = savedLive == "auto" ? "auto" : LiveProviders.forApp(savedLive)
        } else {
            liveProvider = "auto"
        }
        autoStartBrain = d.object(forKey: "autoStartBrain") as? Bool ?? true
        voiceEngine = d.string(forKey: "voiceEngine") ?? "auto"
        voiceLocale = d.string(forKey: "voiceLocale") ?? ""
        customTalkKeyCode = UInt32(d.integer(forKey: "customTalkKeyCode"))
        customTalkModifiers = UInt32(d.integer(forKey: "customTalkModifiers"))
        let savedLang = AppLocalization.savedCode
        uiLanguage = savedLang
        launchLanguage = savedLang
        talkKey = d.string(forKey: "talkKey").flatMap(TalkKey.init(rawValue:)) ?? TalkKey.preferred
        talkMode = d.string(forKey: "talkMode") ?? "hold"
        tasks = HistoryStore.load()
    }

    var needsReopenForLanguage: Bool { uiLanguage != launchLanguage }

    /// Quit and relaunch Tellwise so macOS applies the new UI language everywhere.
    func reopenApp(openSettings: Bool = false) {
        if openSettings {
            defaults.set(true, forKey: "reopenToSettings")
        }
        defaults.synchronize()
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", "sleep 0.5; /usr/bin/open -n \"$0\"", Bundle.main.bundlePath]
        try? relaunch.run()
        NSApp.terminate(nil)
    }

    var talkKeyLabel: String {
        talkKey.label(customCode: customTalkKeyCode, customMods: customTalkModifiers)
    }

    var talkKeyCaps: [(small: String?, main: String, wide: Bool)] {
        talkKey.caps(customCode: customTalkKeyCode, customMods: customTalkModifiers)
    }

    var providerSpec: String { BrainLaunch.spec(provider: provider, model: model) }

    func customBaseURL(for providerName: String) -> String {
        let vendor = BrainLaunch.provider(named: providerName).vendor
        return defaults.string(forKey: "baseURL.\(vendor)") ?? ""
    }

    func setCustomBaseURL(_ raw: String, for providerName: String) {
        let vendor = BrainLaunch.provider(named: providerName).vendor
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == BrainLaunch.provider(named: providerName).defaultBaseURL {
            defaults.removeObject(forKey: "baseURL.\(vendor)")
        } else {
            defaults.set(trimmed, forKey: "baseURL.\(vendor)")
        }
        objectWillChange.send()
        scheduleBrainRestart()
    }

    func effectiveBaseURL(for providerName: String) -> String {
        let custom = customBaseURL(for: providerName)
        return custom.isEmpty ? BrainLaunch.provider(named: providerName).defaultBaseURL : custom
    }

    /// Debounced restart when typing a model ID or base URL so changes apply
    /// even if the user closes Settings without pressing Return.
    func scheduleBrainRestart() {
        brainRestartWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.brainSettingsChanged()
        }
        brainRestartWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: item)
    }

    /// Keys the brain can transcribe with (mirrors STT_FALLBACK in audio/stt.py).
    static let cloudSTTAccounts = ["DASHSCOPE_API_KEY", "OPENAI_API_KEY", "GEMINI_API_KEY", "ZHIPUAI_API_KEY"]

    /// Voice is transcribed on this Mac when asked to, with a local model (audio
    /// stays local, as the rest of the work does), or when no cloud transcriber has a key.
    var usesLocalVoice: Bool {
        if voiceEngine == "mac" { return true }
        let p = BrainLaunch.provider(named: provider)
        if p.vendor == "ollama" { return true }
        return !Self.cloudSTTAccounts.contains(where: { KeychainStore.has(account: $0) })
    }

    /// Concrete Live provider spec resolved from the user's preference, planner and keys.
    var resolvedLiveProvider: String {
        LiveProviders.resolve(preference: liveProvider, plannerProvider: provider, hasKey: KeychainStore.has(account:))
    }

    /// Plain-words description of which Live engine will run right now.
    var liveEngineDescription: String {
        let spec = resolvedLiveProvider
        if spec.hasPrefix("gemini") { return L("Gemini Live (realtime audio + screen)") }
        if spec.hasPrefix("openai") { return L("OpenAI Realtime (realtime audio + screen)") }
        if usesLocalVoice { return L("Hands-free (this Mac speech + \(provider))") }
        return L("Hands-free (continuous voice + \(provider))")
    }

    /// What the session gets: Demo forces dry run whatever the mode switch says.
    var effectiveMode: InputMode {
        BrainLaunch.effectiveMode(requested: forcedMode ?? mode, provider: provider, driveConsent: driveConsent)
    }

    /// Keychain keys + runtime preferences handed to the brain process only.
    func keychainKeys() -> [String: String] {
        var out: [String: String] = [:]
        for account in BrainLaunch.keyAccounts {
            if let v = KeychainStore.read(account: account) { out[account] = v }
        }
        for p in BrainLaunch.providers {
            let custom = customBaseURL(for: p.name)
            if !custom.isEmpty {
                out[p.baseURLEnv] = custom
            }
        }
        out["FREEFALL_RISK_CHECK"] = confirmRisky ? "mutating" : "off"
        out["FREEFALL_APP_RESPONSE_TIMEOUT_S"] = speed < 0.25 ? "1.2" : (speed > 0.75 ? "0.25" : "0.5")
        return out
    }

    /// Plain-words check before a real run: does the picked provider have a key?
    var missingKey: String? {
        let p = BrainLaunch.provider(named: provider)
        guard let account = p.keyAccount, !KeychainStore.has(account: account) else { return nil }
        if p.vendor == "openai-compatible" {
            let base = effectiveBaseURL(for: provider).lowercased()
            if base.contains("localhost") || base.contains("127.0.0.1") { return nil }
        }
        return L("\(p.name) needs a key. Paste it in Settings > Models.")
    }

    var current: TaskRecord? { tasks.first { $0.state == "active" } }
    var recent: [TaskRecord] { Array(tasks.filter { $0.state != "active" }.prefix(3)) }

    func runErrorAction(_ action: ErrorAction) {
        switch action {
        case .openModels:
            onOpenSettings?(.models)
        case .grantScreen:
            PermissionsModel.request("Privacy_ScreenCapture") {}
        case .grantAccessibility:
            PermissionsModel.request("Privacy_Accessibility") {}
        case .grantInputMonitoring:
            PermissionsModel.request("Privacy_ListenEvent") {}
        case .grantMic:
            PermissionsModel.request("Privacy_Microphone") {}
        case .grantSpeech:
            PermissionsModel.open("Privacy_SpeechRecognition")
        }
    }

    // MARK: - Session

    /// Start the local brain if needed (and allowed), then open the session.
    func connect() {
        session?.close()
        session = nil
        status = .connecting
        guard autoStartBrain, BrainLaunch.localEndpoint(brainURL) != nil else {
            openSession()
            return
        }
        brainNote = brain.running ? nil : L("Starting the brain")
        brain.ensure(brainURL: brainURL, providerSpec: providerSpec, keys: keychainKeys()) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .started:
                self.brainNote = nil
                self.openSession()
            case .alreadyRunning:
                self.brainNote = self.brain.running ? nil : L("Using the brain already running at \(self.brainURL)")
                self.openSession()
            case .failed(let why):
                self.brainNote = why
                self.status = .unreachable(why)
                self.failPending(why)
            }
        }
    }

    /// A key or the model changed: restart the brain we started so it picks them up.
    func brainSettingsChanged() {
        brainRestartWorkItem?.cancel()
        brainRestartWorkItem = nil
        lastError = nil
        lastErrorAction = nil
        liveError = nil
        guard brain.running else {
            if session != nil { connect() }  // re-apply the effective mode (Demo = dry run)
            return
        }
        DispatchQueue.global().async { [self] in
            brain.stop()
            DispatchQueue.main.async { self.connect() }
        }
    }

    func failPending(_ why: String) {
        pendingText.removeAll()
        if demo == .running {
            demo = .failed(why)
            forcedMode = nil  // the next session uses the mode the user picked
        }
    }

    func openSession() {
        session?.close()
        var cfg = SessionConfig()
        if let u = URL(string: brainURL) { cfg.brainURL = u }
        cfg.mode = effectiveMode
        cfg.driveConsent = driveConsent
        cfg.capture.includeOwnWindows = letModelSeeFreefall
        cfg.confirmCountdown = Double(countdown)
        overlay.setVisibleToCapture(letModelSeeFreefall)
        cfg.speakLive = true
        let s = ClientSession(config: cfg, overlay: overlay)
        s.isMicActive = { [weak self] in (self?.listening ?? false) || (self?.live ?? false) }
        s.events.connected = { [weak self, weak s] _ in
            guard let self, let s, self.session === s else { return }
            self.status = .connected
            let queued = self.pendingText
            self.pendingText.removeAll()
            queued.forEach { self.session?.sendText($0) }
            if self.live && !self.localLiveActive {
                s.startLive(provider: self.resolvedLiveProvider)
            }
        }
        s.events.disconnected = { [weak self, weak s] why in
            // A session we closed on purpose (reconnect, demo) reports late; ignore it.
            guard let self, let s, self.session === s else { return }
            self.status = .unreachable(why)
            if why.localizedCaseInsensitiveContains("Input Monitoring") {
                self.brainNote = nil
                self.lastError = L("Drive mode needs Input Monitoring permission in System Settings.")
                self.lastErrorAction = .grantInputMonitoring
            } else {
                self.brainNote = L("Lost the connection to the brain. Press Retry.")
            }
            self.failPending(why)
            if self.live { self.endLive(notify: false, keepError: true) }
        }
        s.events.captureError = { [weak self, weak s] err in
            guard let self, let s, self.session === s else { return }
            if !ScreenCapturer.hasPermission || err.localizedCaseInsensitiveContains("declined") || err.localizedCaseInsensitiveContains("permission") {
                self.lastError = L("Screen capture is blocked. Grant Screen Recording and reopen Tellwise.")
                self.lastErrorAction = .grantScreen
            }
        }
        s.events.error = { [weak self, weak s] err in
            guard let self, let s, self.session === s else { return }
            let raw = err.message
            let lower = raw.lowercased()
            let p = BrainLaunch.provider(named: self.provider)
            if lower.contains("http 404") || lower.contains("does not exist") || lower.contains("do not have access") || lower.contains("model_not_found") {
                self.lastError = ProviderDiagnostics.friendlyError(status: 404, raw: raw, providerName: p.name, vendor: p.vendor, model: self.model)
                self.lastErrorAction = .openModels
            } else if lower.contains("http 401") || lower.contains("api key") || lower.contains("unauthorized") {
                self.lastError = ProviderDiagnostics.friendlyError(status: 401, raw: raw, providerName: p.name, vendor: p.vendor, model: self.model)
                self.lastErrorAction = .openModels
            } else if lower.contains("http 402") || lower.contains("insufficient") || lower.contains("arrearage") || lower.contains("quota") {
                self.lastError = ProviderDiagnostics.friendlyError(status: 402, raw: raw, providerName: p.name, vendor: p.vendor, model: self.model)
                self.lastErrorAction = .openModels
            } else if lower.contains("http 403") || lower.contains("forbidden") || lower.contains("permission") {
                self.lastError = ProviderDiagnostics.friendlyError(status: 403, raw: raw, providerName: p.name, vendor: p.vendor, model: self.model)
                self.lastErrorAction = .openModels
            } else if err.code == "audio.no_stt" || lower.contains("providererror") {
                self.lastError = raw
                self.lastErrorAction = .openModels
            } else if raw.localizedCaseInsensitiveContains("Screen Recording") || raw.localizedCaseInsensitiveContains("no frames") {
                self.lastError = raw
                self.lastErrorAction = .grantScreen
            } else {
                self.lastError = raw
                self.lastErrorAction = nil
            }
        }
        s.events.liveState = { [weak self, weak s] l in
            guard let self, let s, self.session === s else { return }
            if let e = l.error {
                let msg = Self.friendlyLiveError(e)
                self.liveError = msg
                self.overlay.model.showError(msg)
                self.overlay.model.say(msg)
            } else if l.on {
                self.liveError = nil
            }
            if l.on {
                let name = l.provider.map { String($0.split(separator: ":").last ?? "") } ?? ""
                if l.provider?.hasPrefix("handsfree") == true {
                    self.liveDetail = L("Hands-free · listening")
                } else {
                    self.liveDetail = "\(name) · \(Int((l.fps ?? 1).rounded())) fps"
                }
            }
            if !l.on && self.live && !self.localLiveActive {
                self.endLive(notify: false, keepError: l.error != nil)
            }
        }
        s.events.say = { [weak self] text in self?.demoSaid = text }
        s.events.label = { [weak self] l in self?.label = BuddyState(label: l.label) }
        s.events.task = { [weak self] t in self?.taskUpdated(t) }
        s.events.commandDone = { [weak self] c, out in self?.commandDone(c, out) }
        s.events.clock = { [weak self] c in self?.clock(c) }
        s.events.userStopped = { [weak self] in self?.endLive(notify: false) }
        s.events.log = { NSLog("Tellwise: %@", $0) }
        status = .connecting
        session = s
        s.start()
        // Route pill stop button through AppState so local voice & Live stop cleanly too.
        overlay.model.onStop = { [weak self] in self?.stop() }
    }

    static func friendlyLiveError(_ raw: String) -> String {
        if raw == "no_key" {
            return L("Live needs an API key for the selected provider. Add one in Settings > Models.")
        }
        if raw.localizedCaseInsensitiveContains("no_stt") {
            return L("No cloud speech key found. Switch Live to Automatic or enable Speech Recognition.")
        }
        return raw
    }

    func ask(_ text: String, fromPopover: Bool = true) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        lastError = nil
        lastErrorAction = nil

        if let missing = missingKey {
            lastError = missing
            lastErrorAction = .openModels
            overlay.model.showError(missing)
            return
        }
        if !ScreenCapturer.hasPermission {
            let msg = L("Tellwise needs Screen Recording permission to see your screen.")
            lastError = msg
            lastErrorAction = .grantScreen
            overlay.model.showError(msg)
            return
        }
        if effectiveMode != .dryRun && !AXIsProcessTrusted() {
            let msg = L("Tellwise needs Accessibility permission to click and type.")
            lastError = msg
            lastErrorAction = .grantAccessibility
            overlay.model.showError(msg)
            return
        }

        if fromPopover {
            draft = ""
            onTaskSubmitted?()
        }
        if let session, status == .connected {
            session.sendText(t)  // also resumes input after a stop
        } else {
            // Sent once the session is up (the brain may take a few seconds to start).
            pendingText.append(t)
            if status != .connecting { connect() }
        }
    }

    // MARK: - First-run dry run

    var demoSaid = ""
    var demoTaskID: String?

    /// A safe first run: a dry-run session (nothing is posted to any app) with
    /// the picked model, or the scripted Demo model when no key is set.
    func runDemo() {
        if let missing = missingKey {
            demo = .failed(missing + " " + L("Or go back and pick the Demo model."))
            return
        }
        demo = .running
        demoSaid = ""
        demoTaskID = nil
        forcedMode = .dryRun
        pendingText = [L("Find the most obvious button on screen and say what it does. Dry run: do not change anything.")]
        connect()
    }

    /// Called from task updates; finishes the demo and returns to the chosen mode.
    func demoProgress(_ t: TaskUpdated) {
        guard demo == .running else { return }
        if demoTaskID == nil { demoTaskID = t.task_id }
        guard t.task_id == demoTaskID, t.state == "done" || t.state == "stopped" else { return }
        let planned = tasks.first { $0.id == t.task_id }?.steps.count ?? 0
        demo = t.state == "done" ? .done(planned: planned, said: demoSaid)
            : .failed(t.notes?.last ?? L("The dry run stopped before it finished."))
        forcedMode = nil
        connect()
    }

    func stop() {
        pendingText.removeAll()  // a request still waiting for the brain is dropped too
        if listening {
            mic.stop()
            listening = false
            localVoice = nil
            finishingVoice = nil
        }
        if live { endLive(notify: true) }
        session?.userStop()
        overlay.model.setMicLevel(0)
        if overlay.model.state == .paused || overlay.model.state == .idle {
            overlay.model.set(state: .idle, text: "")
        } else {
            overlay.model.set(state: .paused, text: L("Paused"))
        }
    }

    // MARK: - Live

    static let liveKeyHint = L("Live needs a Gemini or OpenAI key. Add one in Settings > Models.")

    /// Live talks to Gemini Live, OpenAI Realtime, or Hands-free (any model).
    func setLive(_ on: Bool) {
        if on == live { return }
        if !on { endLive(notify: true); return }
        liveError = nil
        lastError = nil
        lastErrorAction = nil

        // Ensure microphone permission first (prompting automatically if not yet asked).
        switch MicStreamer.permission {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted {
                        self?.setLive(true)
                    } else {
                        self?.liveError = L("Microphone permission is required for Live mode.")
                    }
                }
            }
            return
        case .denied, .restricted:
            liveError = L("Microphone access is off. Enable it in System Settings > Privacy & Security.")
            overlay.model.showError(L("Microphone unavailable"))
            return
        default:
            break
        }

        if !ScreenCapturer.hasPermission {
            liveError = L("Tellwise needs Screen Recording permission to see your screen.")
            lastError = liveError
            lastErrorAction = .grantScreen
            return
        }

        let spec = resolvedLiveProvider
        if spec.hasPrefix("gemini") && !KeychainStore.has(account: "GEMINI_API_KEY") {
            let msg = L("Gemini Live needs GEMINI_API_KEY. Add it in Settings > Models, or switch Live to Automatic.")
            liveError = msg
            overlay.model.say(msg)
            return
        }
        if spec.hasPrefix("openai") && !KeychainStore.has(account: "OPENAI_API_KEY") {
            let msg = L("OpenAI Realtime needs OPENAI_API_KEY. Add it in Settings > Models, or switch Live to Automatic.")
            liveError = msg
            overlay.model.say(msg)
            return
        }
        if spec.hasPrefix("handsfree"), let missing = missingKey {
            liveError = missing
            lastError = missing
            lastErrorAction = .openModels
            overlay.model.say(missing)
            return
        }

        if listening { stopListening() }

        // Hands-free with local Apple speech recognition (e.g. Ollama, Claude, DeepSeek, Kimi, Doubao, or This Mac only).
        if spec.hasPrefix("handsfree") && usesLocalVoice {
            startLocalHandsFreeLive()
            return
        }

        mic.onLevel = { [weak self] lv in DispatchQueue.main.async { self?.overlay.model.setMicLevel(lv) } }
        mic.onChunk = { [weak self] c in
            guard let self, self.live, !self.localLiveActive else { return }
            self.audioSeq &+= 1
            self.session?.sendAudio(c, seq: self.audioSeq)
        }
        do { try mic.start() } catch {
            let msg = L("Microphone unavailable")
            liveError = msg
            overlay.model.showError(msg)
            return
        }
        localLiveActive = false
        live = true
        liveDetail = L("Starting")
        if let session, status == .connected {
            session.startLive(provider: spec)
        } else if status != .connecting {
            connect()
        }
        overlay.model.set(state: .listening)
    }

    /// Continuous hands-free Live using Apple Speech Recognition + energy VAD.
    /// Works with ANY planner model (DeepSeek, Claude, OpenRouter, Kimi, Doubao, Ollama, etc.).
    private func startLocalHandsFreeLive() {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .notDetermined:
            LocalTranscriber.authorize { [weak self] granted in
                if granted {
                    self?.startLocalHandsFreeLive()
                } else {
                    self?.liveError = L("Turn on Speech Recognition for Tellwise in System Settings > Privacy & Security.")
                }
            }
            return
        case .authorized:
            break
        default:
            let msg = L("Turn on Speech Recognition for Tellwise in System Settings > Privacy & Security.")
            liveError = msg
            lastError = msg
            lastErrorAction = .grantSpeech
            overlay.model.showError(L("Speech recognition is off"))
            return
        }

        // Verify the selected speech locale works before opening the mic.
        let probe = LocalTranscriber(localeID: voiceLocale, offlineOnly: voiceEngine == "mac")
        if voiceEngine == "mac" && !probe.languageIsOffline {
            let msg = L("Add the language in System Settings > Keyboard > Dictation, or switch Voice to Automatic.")
            liveError = msg
            overlay.model.showError(L("Language not available on this Mac"))
            return
        }

        if session == nil || status != .connected { connect() }
        session?.resumeInput()

        localLivePreRoll.removeAll()
        localLiveLastVoice = .distantPast
        localLiveStarted = .distantPast
        localLiveLatestLevel = 0

        mic.onLevel = { [weak self] lv in
            DispatchQueue.main.async {
                guard let self, self.live, self.localLiveActive else { return }
                self.localLiveLatestLevel = lv
                self.overlay.model.setMicLevel(lv)
            }
        }
        mic.onChunk = { [weak self] chunk in
            DispatchQueue.main.async {
                self?.handleLocalLiveChunk(chunk)
            }
        }
        do {
            try mic.start()
        } catch {
            liveError = L("Microphone unavailable")
            overlay.model.showError(L("Microphone unavailable"))
            return
        }
        localLiveActive = true
        live = true
        liveDetail = L("Hands-free · listening")
        overlay.model.set(state: .listening)
    }

    private func handleLocalLiveChunk(_ chunk: Data) {
        guard live, localLiveActive else { return }
        // Don't record while a task or finalization is in flight.
        if current != nil || finishingVoice != nil {
            localLivePreRoll.removeAll()
            return
        }

        let lv = localLiveLatestLevel
        let now = Date()

        if let t = localVoice {
            t.append(chunk)
            if lv > 0.05 {
                localLiveLastVoice = now
            }
            let silenceElapsed = now.timeIntervalSince(localLiveLastVoice)
            let totalElapsed = now.timeIntervalSince(localLiveStarted)
            if (silenceElapsed >= 0.55 && totalElapsed >= 0.25) || totalElapsed >= 20 {
                finishLocalLiveUtterance()
            }
        } else {
            localLivePreRoll.append(chunk)
            if localLivePreRoll.count > 12 { localLivePreRoll.removeFirst() }
            if lv > 0.08 {
                let t = LocalTranscriber(localeID: voiceLocale, offlineOnly: voiceEngine == "mac")
                t.onPartial = { [weak self] partial in
                    self?.overlay.model.transcript(partial)
                }
                do {
                    try t.start()
                } catch {
                    liveError = L("Language not available on this Mac")
                    endLive(notify: false, keepError: true)
                    return
                }
                for pre in localLivePreRoll { t.append(pre) }
                localLivePreRoll.removeAll()
                localVoice = t
                localLiveStarted = now
                localLiveLastVoice = now
                liveDetail = L("Hands-free · hearing you")
                overlay.model.set(state: .listening)
            }
        }
    }

    private func finishLocalLiveUtterance() {
        guard let t = localVoice else { return }
        localVoice = nil
        finishingVoice = t
        liveDetail = L("Hands-free · thinking")
        overlay.model.set(state: .thinking)
        t.end { [weak self] result in
            guard let self else { return }
            self.finishingVoice = nil
            guard self.live, self.localLiveActive else { return }
            switch result {
            case .success(let text):
                self.overlay.model.transcript(text)
                self.ask(text, fromPopover: false)
            case .failure:
                self.liveDetail = L("Hands-free · listening")
                self.overlay.model.set(state: .listening)
            }
        }
    }

    func endLive(notify: Bool, keepError: Bool = false) {
        guard live else { return }
        let wasLocal = localLiveActive
        localLiveActive = false
        localLivePreRoll.removeAll()
        live = false
        liveDetail = nil
        if !keepError { liveError = nil }
        mic.stop()
        localVoice = nil
        finishingVoice = nil
        if notify && !wasLocal { session?.stopLive() }
        overlay.model.setMicLevel(0)
        overlay.model.set(state: .idle)
    }

    /// Push to talk: hold the talk key (Settings > Shortcuts). In Live mode the mic is already open.
    func startListening() {
        guard !listening, !live else { return }
        if MicStreamer.permission == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
            return
        }
        if usesLocalVoice { startLocalListening(); return }
        if session == nil || status != .connected { connect() }
        session?.resumeInput()
        mic.onLevel = { [weak self] lv in DispatchQueue.main.async { self?.overlay.model.setMicLevel(lv) } }
        mic.onChunk = { [weak self] c in
            guard let self else { return }
            self.audioSeq &+= 1
            self.session?.sendAudio(c, seq: self.audioSeq)
        }
        do {
            try mic.start()
            listening = true
            overlay.model.set(state: .listening)
        } catch {
            overlay.model.showError(L("Microphone unavailable"))
        }
    }

    /// Push to talk with Apple's on-device recognizer; the transcript is sent like typed text.
    func startLocalListening() {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .notDetermined:
            LocalTranscriber.authorize { _ in }  // the system asks; the next press works
            return
        case .authorized: break
        default:
            overlay.model.showError(L("Speech recognition is off"))
            overlay.model.say(L("Turn on Speech Recognition for Tellwise in System Settings > Privacy & Security."))
            return
        }
        if session == nil || status != .connected { connect() }
        session?.resumeInput()
        let t = LocalTranscriber(localeID: voiceLocale, offlineOnly: voiceEngine == "mac")
        t.onPartial = { [weak self] partial in
            self?.overlay.model.transcript(partial)
        }
        do { try t.start() } catch {
            overlay.model.showError(L("Language not available on this Mac"))
            overlay.model.say(voiceEngine == "mac"
                ? L("Add the language in System Settings > Keyboard > Dictation, or pick another in Settings > Voice.")
                : L("Pick another voice language in Settings > Voice."))
            return
        }
        localVoice = t
        mic.onLevel = { [weak self] lv in DispatchQueue.main.async { self?.overlay.model.setMicLevel(lv) } }
        mic.onChunk = { [weak t] c in t?.append(c) }
        do {
            try mic.start()
            listening = true
            overlay.model.set(state: .listening)
        } catch {
            localVoice = nil
            overlay.model.showError(L("Microphone unavailable"))
        }
    }

    func stopListening() {
        guard listening, !live else { return }
        if let t = localVoice {
            mic.stop()
            listening = false
            localVoice = nil
            finishingVoice = t
            overlay.model.setMicLevel(0)
            overlay.model.set(state: .thinking)
            t.end { [weak self] result in
                guard let self else { return }
                self.finishingVoice = nil
                switch result {
                case .success(let text):
                    self.overlay.model.transcript(text)
                    self.ask(text, fromPopover: false)
                case .failure:
                    self.overlay.model.showError(L("Didn't catch that"))
                }
            }
            return
        }
        mic.stop()
        listening = false
        session?.endAudio()
        overlay.model.set(state: .thinking)
    }

    // MARK: - Task bookkeeping

    func deleteTask(id: String) {
        tasks.removeAll { $0.id == id }
        HistoryStore.save(tasks)
    }

    func clearHistory() {
        tasks.removeAll { $0.state != "active" }
        HistoryStore.save(tasks)
    }

    func taskUpdated(_ t: TaskUpdated) {
        if let i = tasks.firstIndex(where: { $0.id == t.task_id }) {
            tasks[i].state = t.state
            tasks[i].title = t.title
            if let n = t.notes { tasks[i].notes = n }
            if t.state == "done" || t.state == "stopped" { tasks[i].ended = tasks[i].ended ?? Date() }
        } else {
            tasks.insert(TaskRecord(id: t.task_id, title: t.title, state: t.state, started: Date(), mode: effectiveMode.rawValue, notes: t.notes ?? []), at: 0)
        }
        HistoryStore.save(tasks)
        demoProgress(t)
        if live && localLiveActive && (t.state == "done" || t.state == "stopped") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, self.live, self.localLiveActive, self.current == nil else { return }
                self.liveDetail = L("Hands-free · listening")
                self.overlay.model.set(state: .listening)
            }
        }
    }

    func commandDone(_ c: WireCommand, _ out: ExecOutcome) {
        guard let i = tasks.firstIndex(where: { $0.state == "active" }) else { return }
        var s = Step(id: c.cmd_id, line: c.line, text: Step.words(for: c.line), status: out.ok ? .done : .failed, ok: out.ok, via: out.via)
        if let w = confirmStarted.removeValue(forKey: c.cmd_id) { s.waitedMs = Date().timeIntervalSince(w) * 1000 }
        if let j = tasks[i].steps.firstIndex(where: { $0.id == c.cmd_id }) { tasks[i].steps[j] = s } else { tasks[i].steps.append(s) }
    }

    func clock(_ c: ClockReport) {
        for i in tasks.indices {
            if let j = tasks[i].steps.firstIndex(where: { $0.id == c.cmd_id }) {
                tasks[i].steps[j].see = c.obs
                tasks[i].steps[j].send = c.net
                tasks[i].steps[j].think = c.inf
                tasks[i].steps[j].act = c.disp
                tasks[i].steps[j].app = c.app
                tasks[i].steps[j].check = c.fb
                HistoryStore.save(tasks)
                return
            }
        }
    }
}

extension Step {
    /// Plain words for a command line ("click 712 116" -> "Clicked").
    static func words(for line: String) -> String {
        guard let c = CommandParser.parse(line)?.command else { return line }
        switch c {
        case .type(let t): return L("Typed \u{201C}\(t)\u{201D}")
        case .click: return L("Clicked")
        case .double: return L("Double-clicked")
        case .press(let k): return L("Pressed \(k.joined(separator: "+"))")
        case .scroll: return L("Scrolled")
        case .drag: return L("Dragged")
        case .move: return L("Moved")
        case .wait(let ms): return L("Waited \(ms) ms")
        case .say(let t): return L("Said \u{201C}\(t)\u{201D}")
        case .done(let t): return t.isEmpty ? L("Done") : t
        case .inspect: return L("Looked closer")
        case .open(let t): return L("Opened \u{201C}\(t)\u{201D}")
        case .quit(let t): return L("Quit \u{201C}\(t)\u{201D}")
        default: return line
        }
    }
}

enum HistoryStore {
    static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Tellwise")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.json")
    }
    static func load() -> [TaskRecord] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([TaskRecord].self, from: d)) ?? []
    }
    static func save(_ t: [TaskRecord]) {
        if let d = try? JSONEncoder().encode(Array(t.prefix(200))) { try? d.write(to: url, options: .atomic) }
    }
}

/// API keys live in the login Keychain as generic passwords. They are never
/// read back into the UI, only "Saved in Keychain".
enum KeychainStore {
    static let service = "com.lihaila.tellwise"

    static func save(_ value: String, account: String) -> Bool {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service, kSecAttrAccount as String: account]
        let attributes: [String: Any] = [kSecValueData as String: Data(value.utf8),
                                         kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked]
        return KeychainWrite.save(
            update: { SecItemUpdate(query as CFDictionary, attributes as CFDictionary) },
            insert: { SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil) }
        )
    }

    /// Explicit replacement: if an ad-hoc rebuild changed the binary's ACL and
    /// SecItemUpdate refuses, remove the stale entry and insert the new key.
    static func saveReplacing(_ value: String, account: String) -> Bool {
        if save(value, account: account) { return true }
        _ = delete(account: account)
        return save(value, account: account)
    }

    /// Only for handing the key to the brain process; never shown in the UI.
    static func read(account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func has(account: String) -> Bool {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnAttributes as String: true]
        return SecItemCopyMatching(q as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    static func delete(account: String) -> Bool {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        return SecItemDelete(q as CFDictionary) == errSecSuccess
    }
}

/// Permission checks (polling never prompts; `request` does).
final class PermissionsModel: ObservableObject {
    @Published var screen = CGPreflightScreenCaptureAccess()
    @Published var accessibility = AXIsProcessTrusted()
    @Published var microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    @Published var inputMonitoring = CGPreflightListenEventAccess()
    var timer: Timer?

    func poll() {
        timer?.invalidate()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }
    func stop() {
        timer?.invalidate()
        timer = nil
    }
    func refresh() {
        screen = CGPreflightScreenCaptureAccess()
        accessibility = AXIsProcessTrusted()
        microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        inputMonitoring = CGPreflightListenEventAccess()
    }
    /// Ask macOS first (shows the system prompt and adds Tellwise to the
    /// list in System Settings; the Microphone list has no + button, so
    /// without this the app never appears there). If access was already
    /// refused, open the pane instead.
    static func request(_ pane: String, refresh: @escaping () -> Void) {
        switch pane {
        case "Privacy_Microphone":
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async(execute: refresh) }
            case .authorized: refresh()
            default: open(pane)
            }
        case "Privacy_ScreenCapture":
            if !CGPreflightScreenCaptureAccess() && !CGRequestScreenCaptureAccess() { open(pane) }
        case "Privacy_Accessibility":
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            if !AXIsProcessTrustedWithOptions(opts) { open(pane) }
        case "Privacy_ListenEvent":
            if !CGPreflightListenEventAccess() && !CGRequestListenEventAccess() { open(pane) }
        default:
            open(pane)
        }
    }
    static func open(_ pane: String) {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(u) }
    }
}
