import AppKit
import ApplicationServices
import Foundation
import FreefallCore

/// What happened when one command ran.
public struct ExecOutcome: Sendable {
    public var ok: Bool
    public var error: String?
    /// How it was done: "ax-press", "ax-focus", "ax-insert", "ax-value", "ax-confirm", "pid-events",
    /// "hid-events", "dry-run", "virtual", "noop".
    public var via: String
    /// Session-clock time when the OS event (or AX call) was issued.
    public var postedAt: Double?
    /// AX read-back and other facts for `computer.command.results.observed`.
    public var observed: [String: String]
    /// The OS events this command maps to (always filled, also in dry-run).
    public var planned: [OSEvent]
    /// Global point the companion should fly to, if any.
    public var cursor: CGPoint?
    /// For the user only (client log, pill), never sent to the brain: may
    /// name other apps, e.g. "Blocked by Slack".
    public var localNote: String?

    public init(ok: Bool, error: String? = nil, via: String, postedAt: Double? = nil, observed: [String: String] = [:],
                planned: [OSEvent] = [], cursor: CGPoint? = nil)
    {
        self.ok = ok
        self.error = error
        self.via = via
        self.postedAt = postedAt
        self.observed = observed
        self.planned = planned
        self.cursor = cursor
    }

    public var observedJSON: JSONValue {
        var o: [String: JSONValue] = ["via": .string(via)]
        for (k, v) in observed { o[k] = .string(v) }
        return .object(o)
    }
}

/// Runs parsed commands in one of three modes.
///
/// * dry-run: plans OS events, posts nothing.
/// * background: AX first (press, focus, insert text, confirm), else
///   `CGEventPostToPid` to the target app; the real pointer never moves.
/// * drive: real `CGEventPost` to the HID stream (moves the pointer).
///
/// Tracks held keys and buttons and releases them on stop, NACK or crash.
/// Every posted event carries `Freefall.eventTag`.
public final class Executor {
    public var mode: InputMode
    /// App name or bundle id to aim background input at; nil = the app under the point.
    public var targetApp: String?
    public let poster: EventPoster
    public let clock: SessionClock
    public private(set) var held = HeldState()
    /// Our own pid, never targeted.
    let ownPID = ProcessInfo.processInfo.processIdentifier
    /// Where the last pid-targeted command went (keyboard follows the last click).
    public private(set) var lastPID: pid_t?
    /// Background mode tries AX before events. Off = always CGEventPostToPid.
    public var preferAX = true
    /// OS events actually posted (not planned), for proofs and tests.
    public private(set) var postedCount = 0
    /// Element focused by the last background click, used by `type`.
    var lastFocused: AXNode?
    /// Drive mode with a target app: every on-screen window that can take the
    /// click now, front to back, marked when the target owns it; nil when the
    /// target is not running. Replaceable in tests.
    public lazy var windowStack: () -> [StackedWindow]? = { [unowned self] in
        guard let name = self.targetApp, let pid = Apps.find(name)?.processIdentifier else { return nil }
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let own = OwnWindows.snapshot()
        return Self.clickStack(info, target: pid, own: self.ownPID, ownClickThrough: own.clickThrough, ownTakingClicks: own.takingClicks)
    }

    /// The windows a HID click can land on, front to back, from
    /// CGWindowListCopyWindowInfo rows (already front to back, all layers):
    /// floating panels, banners, the Dock, menus and popovers count like any
    /// window, so another app's on top of the target blocks the point. Rows
    /// with alpha 0 are dropped. Freefall's own windows are dropped only when
    /// they ignore mouse events (`ownClickThrough`, by window number), and
    /// the parts of those that still take clicks (`ownTakingClicks`, Quartz
    /// global points) go on top as blocking.
    static func clickStack(_ info: [[String: Any]], target pid: pid_t, own: pid_t,
                           ownClickThrough: Set<Int>, ownTakingClicks: [CGRect]) -> [StackedWindow] {
        var out = ownTakingClicks.map {
            StackedWindow(x: Double($0.minX), y: Double($0.minY), w: Double($0.width), h: Double($0.height), isTarget: false, owner: "Tellwise")
        }
        for w in info {
            guard let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            if let a = (w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue, a <= 0 { continue }
            let owner = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            if owner == own, let n = (w[kCGWindowNumber as String] as? NSNumber)?.intValue, ownClickThrough.contains(n) { continue }
            out.append(StackedWindow(x: Double(b["X"] ?? 0), y: Double(b["Y"] ?? 0), w: Double(b["Width"] ?? 0), h: Double(b["Height"] ?? 0),
                                     isTarget: owner == pid && owner != own, owner: w[kCGWindowOwnerName as String] as? String))
        }
        return out
    }
    /// The `off_target_window` error line for the brain, plus a note for the
    /// user only. Another app's name never goes to the brain or a model: the
    /// error says just "blocked by another app's window", and the owner's name
    /// (kCGWindowOwnerName; "Window Server" for the menu bar) goes into the
    /// local note for the client log and the pill.
    static func offTarget(app: String, blocker: StackedWindow?) -> (error: String, localNote: String?) {
        guard let blocker else {
            return ("off_target_window: that point is not on a visible part of \(app)'s windows (a gap or the border "
                + "around them); aim inside a visible part of the app", nil)
        }
        let name = blocker.owner.flatMap { $0.isEmpty ? nil : $0 }
        return ("off_target_window: blocked by another app's window", name.map { "Blocked by \($0)" } ?? "Blocked by another window")
    }

    /// The real pointer (Quartz points), where a press without a point lands.
    public var pointerLocation: () -> (x: Double, y: Double) = {
        let p = CGEvent(source: nil)?.location ?? .zero
        return (Double(p.x), Double(p.y))
    }

    public init(mode: InputMode, targetApp: String? = nil, poster: EventPoster? = nil, clock: SessionClock = SessionClock()) {
        self.mode = mode
        self.targetApp = targetApp
        self.poster = poster ?? (mode == .dryRun ? RecordingPoster() : CGEventPoster())
        self.clock = clock
    }

    public var inputBackend: String {
        switch mode {
        case .dryRun: return "none"
        case .background: return "ax+pid"
        case .drive: return "cgevent"
        }
    }

    // MARK: - Target resolution

    public func targetPID(at point: CGPoint?) -> pid_t? {
        if let name = targetApp {
            return Apps.find(name)?.processIdentifier
        }
        if let p = point, let pid = Apps.pidAt(p, excluding: [ownPID]) { return pid }
        if let last = lastPID, let app = NSRunningApplication(processIdentifier: last), !app.isTerminated { return last }
        if let f = Apps.bestExternalApp?.processIdentifier, f != ownPID { return f }
        return nil
    }

    // MARK: - Execute

    public func execute(_ cmd: Command, mapping: Mapping?) -> ExecOutcome {
        var planHeld = held
        let planned: [OSEvent]
        do {
            planned = try EventPlanner.plan(cmd, mapping: mapping, held: &planHeld)
        } catch {
            return ExecOutcome(ok: false, error: "no_frame_mapping", via: "none")
        }
        let cursor: CGPoint? = cmd.point.flatMap { p in
            mapping.map { m in let g = m.toGlobal(Double(p.x), Double(p.y)); return CGPoint(x: g.x, y: g.y) }
        }
        switch mode {
        case .dryRun:
            held = planHeld
            for e in planned { try? poster.post(e, to: .system) }
            if case .open(let target) = cmd {
                return ExecOutcome(ok: true, via: "dry-run", postedAt: clock.now(), observed: ["open": target], planned: planned)
            }
            if case .quit(let target) = cmd {
                return ExecOutcome(ok: true, via: "dry-run", postedAt: clock.now(), observed: ["quit": target], planned: planned)
            }
            return ExecOutcome(ok: true, via: cmd.isMutating || cursor != nil ? "dry-run" : "noop", postedAt: clock.now(),
                               planned: planned, cursor: cursor)
        case .drive:
            if case .open(let target) = cmd {
                return openTarget(target, planned: planned)
            }
            if case .quit(let target) = cmd {
                return quitTarget(target, planned: planned)
            }
            // A release without a point (`release_mouse`) always goes through.
            if targetApp != nil, planned.contains(where: { $0.kind == .mouseDown || $0.kind == .scroll || ($0.kind == .mouseUp && $0.x != nil) }) {
                // HID events land on the frontmost window under the point:
                // refuse any where that is not the target app's.
                guard let stack = windowStack() else {
                    return ExecOutcome(ok: false, error: "no_target_app", via: "none", planned: planned, cursor: cursor)
                }
                if let off = CaptureSource.offTarget(planned, stack: stack, pointer: pointerLocation()) {
                    let msg = Self.offTarget(app: targetApp ?? "the target app", blocker: off.blocker)
                    var out = ExecOutcome(ok: false, error: msg.error, via: "none", planned: planned, cursor: cursor)
                    out.localNote = msg.localNote
                    return out
                }
            }
            let t = clock.now()
            do {
                try postAll(planned, to: .system)
            } catch {
                return ExecOutcome(ok: false, error: "\(error)", via: "hid-events", planned: planned, cursor: cursor)
            }
            return ExecOutcome(ok: true, via: planned.isEmpty ? "noop" : "hid-events", postedAt: t, planned: planned, cursor: cursor)
        case .background:
            return background(cmd, planned: planned, planHeld: planHeld, cursor: cursor)
        }
    }

    func postAll(_ evs: [OSEvent], to target: PostTarget) throws {
        do {
            for e in evs {
                try poster.post(e, to: target)
                if e.kind != .sleep { postedCount += 1 }
                // Track only events actually posted, including partial chords and drags.
                switch e.kind {
                case .keyDown:
                    if let key = e.key, !held.keys.contains(key) { held.keys.append(key) }
                case .keyUp: held.keys.removeAll { $0 == e.key }
                case .mouseDown: held.button = e.button
                case .mouseUp: held.button = nil
                default: break
                }
            }
        } catch {
            releaseAll()
            throw error
        }
    }

    func background(_ cmd: Command, planned: [OSEvent], planHeld: HeldState, cursor: CGPoint?) -> ExecOutcome {
        func fail(_ why: String) -> ExecOutcome { ExecOutcome(ok: false, error: why, via: "none", planned: planned, cursor: cursor) }

        switch cmd {
        case .say, .done, .note, .taskAdd, .taskActivate, .taskDone:
            return ExecOutcome(ok: true, via: "noop", postedAt: clock.now(), planned: planned)
        case .wait(let ms):
            usleep(useconds_t(max(0, ms)) * 1000)
            return ExecOutcome(ok: true, via: "noop", postedAt: clock.now(), planned: planned)
        case .inspect:
            guard let p = cursor, let pid = targetPID(at: p) else { return fail("no_target_app") }
            let node = AXNode.application(pid: pid).element(at: p)
            return ExecOutcome(ok: true, via: "ax-read", postedAt: clock.now(), observed: node?.summary ?? [:], planned: planned, cursor: cursor)
        case .open(let target):
            return openTarget(target, planned: planned)
        case .quit(let target):
            return quitTarget(target, planned: planned)
        case .press(let keys) where targetApp == nil && Self.isSystemShortcut(keys):
            // System shortcuts (Spotlight, App Switcher) never move the pointer and are ignored by CGEventPostToPid.
            let t = clock.now()
            do {
                try postAll(planned, to: .system)
            } catch {
                return fail("\(error)")
            }
            return ExecOutcome(ok: true, via: "system-shortcut", postedAt: t, planned: planned)
        default:
            break
        }

        guard let pid = targetPID(at: cursor) else { return fail("no_target_app") }
        if !held.isEmpty && lastPID != pid {
            releaseAll()
            return fail("target_changed")
        }
        lastPID = pid
        let app = AXNode.application(pid: pid)

        // AX first.
        switch preferAX ? cmd : .wait(ms: 0) {
        case .click(_, _, let button, let count) where button == .left && count == 1:
            if let p = cursor, let hit = app.elementOrDeepest(at: p) {
                if let out = axClick(hit, planned: planned, cursor: p) { return out }
            }
        case .type(let text):
            if let out = axType(text, app: app, planned: planned) { return out }
        case .press(let keys) where keys.count == 1:
            if let out = axPress(keys[0], app: app, planned: planned) { return out }
        default:
            break
        }

        // Fallback: events to the process; the real pointer stays put.
        let t = clock.now()
        do {
            try postAll(planned, to: .process(pid))
        } catch {
            return fail("\(error)")
        }
        var observed: [String: String] = ["pid": String(pid)]
        if let f = app.focused { observed.merge(f.summary.mapValues { $0 }, uniquingKeysWith: { a, _ in a }) }
        return ExecOutcome(ok: true, via: planned.isEmpty ? "noop" : "pid-events", postedAt: t, observed: observed, planned: planned, cursor: cursor)
    }

    /// Press a button-like element, or focus a text element.
    func axClick(_ hit: AXNode, planned: [OSEvent], cursor: CGPoint) -> ExecOutcome? {
        var node: AXNode? = hit
        for _ in 0..<4 {
            guard let n = node else { break }
            if n.isText {
                let t = clock.now()
                guard n.set(kAXFocusedAttribute, kCFBooleanTrue) else { return nil }
                let didFocus = AXNode.application(pid: n.pid).focused.map { CFEqual($0.element, n.element) } ?? false
                guard didFocus else { return nil }
                lastFocused = n
                var obs = n.summary
                obs["focused"] = "true"
                return ExecOutcome(ok: true, via: "ax-focus", postedAt: t, observed: obs, planned: planned, cursor: cursor)
            }
            if AXNode.pressRoles.contains(n.role), n.actions.contains(kAXPressAction) {
                let t = clock.now()
                guard n.perform(kAXPressAction) else { return nil }
                return ExecOutcome(ok: true, via: "ax-press", postedAt: t, observed: n.summary, planned: planned, cursor: cursor)
            }
            node = n.parent
        }
        return nil
    }

    /// Insert text into the focused text element of the app.
    func axType(_ text: String, app: AXNode, planned: [OSEvent]) -> ExecOutcome? {
        let candidates = [app.focused, lastFocused].compactMap { $0 }.filter { $0.isText && $0.pid == app.pid }
        guard let field = candidates.first else { return nil }
        let before = field.value ?? ""
        let t = clock.now()
        // 1) Replace the selection (inserts at the caret, like typing).
        if field.isSettable(kAXSelectedTextAttribute), field.set(kAXSelectedTextAttribute, text as CFString) {
            let after = field.value ?? ""
            if after != before, after.contains(text) {
                var obs = field.summary
                if !field.isSecure { obs["value"] = after }
                return ExecOutcome(ok: true, via: "ax-insert", postedAt: t, observed: obs, planned: planned)
            }
        }
        // 2) Set the whole value.
        if field.isSettable(kAXValueAttribute), field.set(kAXValueAttribute, (before + text) as CFString) {
            let after = field.value ?? ""
            if after == before + text {
                var obs = field.summary
                if !field.isSecure { obs["value"] = after }
                return ExecOutcome(ok: true, via: "ax-value", postedAt: clock.now(), observed: obs, planned: planned)
            }
        }
        return nil
    }

    /// Return confirms and Escape cancels the focused element when it supports it.
    func axPress(_ key: String, app: AXNode, planned: [OSEvent]) -> ExecOutcome? {
        guard let f = app.focused else { return nil }
        let action: String
        switch key {
        case "return": action = kAXConfirmAction
        case "escape": action = kAXCancelAction
        default: return nil
        }
        guard f.actions.contains(action) else { return nil }
        let t = clock.now()
        guard f.perform(action) else { return nil }
        return ExecOutcome(ok: true, via: "ax-confirm", postedAt: t, observed: f.summary, planned: planned)
    }

    // MARK: - Open app or URL

    static func isSystemShortcut(_ keys: [String]) -> Bool {
        let s = Set(keys)
        return s == ["cmd", "space"] || s == ["cmd", "tab"] || s == ["cmd", "shift", "tab"]
    }

    func openTarget(_ target: String, planned: [OSEvent]) -> ExecOutcome {
        if let restrict = targetApp {
            return ExecOutcome(ok: false, error: "off_target_window: restricted to \(restrict)", via: "none", planned: planned)
        }
        let t = clock.now()
        let lower = target.lowercased()
        if lower.hasPrefix("https://") || lower.hasPrefix("http://") {
            guard let url = URL(string: target) else {
                return ExecOutcome(ok: false, error: "invalid_url: \(target)", via: "none", planned: planned)
            }
            let ok = NSWorkspace.shared.open(url)
            return ExecOutcome(ok: ok, error: ok ? nil : "open_url_failed", via: "workspace-open", postedAt: t,
                               observed: ["url": target], planned: planned)
        }
        if let place = AppVocabulary.place(target) ?? Self.placeURL(target) {
            let ok = NSWorkspace.shared.open(place.url)
            return ExecOutcome(ok: ok, error: ok ? nil : "open_failed: \(target)", via: "workspace-open", postedAt: t,
                               observed: ["place": place.url.absoluteString], planned: planned)
        }
        if let web = Self.bareDomainURL(target) {
            let ok = NSWorkspace.shared.open(web)
            return ExecOutcome(ok: ok, error: ok ? nil : "open_url_failed", via: "workspace-open", postedAt: t,
                               observed: ["url": web.absoluteString], planned: planned)
        }
        if let running = Apps.find(target) {
            running.activate()
            lastPID = running.processIdentifier
            return ExecOutcome(ok: true, via: "workspace-activate", postedAt: t,
                               observed: ["app": running.localizedName ?? target], planned: planned)
        }
        guard let appURL = Apps.resolveAppURL(named: target) else {
            return ExecOutcome(ok: false, error: "app_not_found: \(target)", via: "none", planned: planned)
        }
        let sem = DispatchSemaphore(value: 0)
        var launched: NSRunningApplication?
        var launchErr: Error?
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: appURL, configuration: cfg) { app, err in
            launched = app
            launchErr = err
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 4)
        if let launchErr {
            return ExecOutcome(ok: false, error: "open_failed: \(launchErr.localizedDescription)", via: "none", planned: planned)
        }
        if let pid = launched?.processIdentifier { lastPID = pid }
        return ExecOutcome(ok: true, via: "workspace-open", postedAt: t,
                           observed: ["app": launched?.localizedName ?? appURL.deletingPathExtension().lastPathComponent],
                           planned: planned)
    }

    /// A System Settings URL or an existing folder path the planner wrote.
    static func placeURL(_ target: String) -> AppVocabulary.Place? {
        let t = target.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.lowercased().hasPrefix("x-apple.systempreferences:"), let u = URL(string: t) {
            return .settingsPane(u)
        }
        guard t.hasPrefix("/") || t.hasPrefix("~/") else { return nil }
        let path = (t as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return nil }
        return .folder(URL(fileURLWithPath: path))
    }

    /// "google.com", "www.youtube.com/watch" -> https URL. Not app names
    /// like "zoom.us" that are installed apps.
    static func bareDomainURL(_ target: String) -> URL? {
        let t = target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard t.range(of: #"^(www\.)?[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}(/\S*)?$"#, options: .regularExpression) != nil,
              Apps.resolveAppURL(named: t, exactOnly: true) == nil
        else { return nil }
        return URL(string: "https://" + t)
    }

    func quitTarget(_ target: String, planned: [OSEvent]) -> ExecOutcome {
        if let restrict = targetApp {
            return ExecOutcome(ok: false, error: "off_target_window: restricted to \(restrict)", via: "none", planned: planned)
        }
        let t = clock.now()
        if let running = Apps.find(target) {
            // Finder, ourselves, and system agents (Control Center, Dock,
            // Notification Center) are never quit by voice.
            if running.processIdentifier == ownPID || running.bundleIdentifier == "com.apple.finder"
                || running.activationPolicy != .regular
            {
                return ExecOutcome(ok: false, error: "quit_failed: cannot quit \(running.localizedName ?? target)", via: "none", planned: planned)
            }
            let ok = running.terminate()
            return ExecOutcome(ok: ok, error: ok ? nil : "quit_failed: \(target)", via: "workspace-quit", postedAt: t,
                               observed: ["app": running.localizedName ?? target], planned: planned)
        }
        // If it's a real installed app that simply isn't running, treat as already closed.
        // Exact names only: a loose guess here would report success for an app
        // the user never meant ("close it" must not match "Linearity Curve").
        if let appURL = Apps.resolveAppURL(named: target, exactOnly: true) {
            return ExecOutcome(ok: true, via: "already-closed", postedAt: t,
                               observed: ["app": appURL.deletingPathExtension().lastPathComponent], planned: planned)
        }
        return ExecOutcome(ok: false, error: "app_not_found: \(target)", via: "none", planned: planned)
    }

    // MARK: - Stop

    /// Release every held key and button. Returns the names released
    /// (for `computer.input.nack.released`).
    @discardableResult
    public func releaseAll() -> [String] {
        let names = held.names
        guard !names.isEmpty else { return [] }
        let evs = EventPlanner.releaseAll(&held)
        switch mode {
        case .dryRun: break
        case .drive: for e in evs { try? poster.post(e, to: .system) }
        case .background:
            if let pid = lastPID { for e in evs { try? poster.post(e, to: .process(pid)) } }
        }
        return names
    }
}
