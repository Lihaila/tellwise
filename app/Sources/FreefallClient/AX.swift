import AppKit
import ApplicationServices

/// Thin, fail-soft wrapper over the Accessibility API. Every call returns nil
/// or false instead of throwing, so the executor can fall back to events.
public struct AXNode: CustomStringConvertible {
    public let element: AXUIElement

    public init(_ element: AXUIElement) { self.element = element }

    public static func application(pid: pid_t) -> AXNode { AXNode(AXUIElementCreateApplication(pid)) }
    public static var systemWide: AXNode { AXNode(AXUIElementCreateSystemWide()) }

    public func attr(_ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return err == .success ? value : nil
    }

    public func string(_ name: String) -> String? {
        guard let v = attr(name) else { return nil }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }

    public var role: String { string(kAXRoleAttribute) ?? "" }
    public var subrole: String { string(kAXSubroleAttribute) ?? "" }
    public var title: String { string(kAXTitleAttribute) ?? "" }
    public var identifier: String { string(kAXIdentifierAttribute) ?? "" }
    public var label: String { string(kAXDescriptionAttribute) ?? "" }
    public var value: String? { string(kAXValueAttribute) }
    public var pid: pid_t {
        var p: pid_t = 0
        AXUIElementGetPid(element, &p)
        return p
    }

    public var children: [AXNode] {
        guard let arr = attr(kAXChildrenAttribute) as? [AXUIElement] else { return [] }
        return arr.map(AXNode.init)
    }

    public var parent: AXNode? {
        guard let v = attr(kAXParentAttribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return AXNode(v as! AXUIElement)
    }

    public var focused: AXNode? {
        guard let v = attr(kAXFocusedUIElementAttribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return AXNode(v as! AXUIElement)
    }

    public var windows: [AXNode] {
        guard let arr = attr(kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        return arr.map(AXNode.init)
    }

    func node(_ name: String) -> AXNode? {
        guard let v = attr(name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return AXNode(v as! AXUIElement)
    }

    /// Every window we can reach. `AXWindows` can come back empty (for example
    /// while the app's windows sit on another Space), so also try the main and
    /// focused window, the focused element's window, and window children.
    public var allWindows: [AXNode] {
        var out = windows
        let extra = [node(kAXMainWindowAttribute), node(kAXFocusedWindowAttribute), focused?.node(kAXWindowAttribute),
                     focused.flatMap { $0.role == "AXWindow" ? $0 : nil }]
        for case let w? in extra where !out.contains(where: { CFEqual($0.element, w.element) }) { out.append(w) }
        for c in children where c.role == "AXWindow" && !out.contains(where: { CFEqual($0.element, c.element) }) { out.append(c) }
        return out
    }

    /// Frame in Quartz global points (top-left origin).
    public var frame: CGRect? {
        guard let p = attr(kAXPositionAttribute), let s = attr(kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        AXValueGetValue(p as! AXValue, .cgPoint, &point)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }

    public var actions: [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success, let arr = names as? [String] else { return [] }
        return arr
    }

    public func isSettable(_ name: String) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success && settable.boolValue
    }

    @discardableResult
    public func perform(_ action: String) -> Bool {
        AXUIElementPerformAction(element, action as CFString) == .success
    }

    @discardableResult
    public func set(_ name: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(element, name as CFString, value) == .success
    }

    /// Hit test. On an application element the app itself answers, so this
    /// works even when other windows cover the point.
    public func element(at point: CGPoint) -> AXNode? {
        var out: AXUIElement?
        guard AXUIElementCopyElementAtPosition(element, Float(point.x), Float(point.y), &out) == .success, let e = out else {
            return nil
        }
        return AXNode(e)
    }

    /// Hit test with a fallback: when the app does not answer the hit test
    /// (seen right after launch), walk its windows for the smallest element
    /// whose frame holds the point.
    public func elementOrDeepest(at p: CGPoint) -> AXNode? {
        // Inactive apps can answer with an element that does not hold the point
        // (often their menu bar); ignore such hits.
        let hit = element(at: p).flatMap { h -> AXNode? in
            guard h.role != "AXApplication" else { return h }
            return (h.frame?.contains(p) ?? false) ? h : nil
        }
        // A hit on a leaf is final; a hit on a container (window, group) is
        // refined by walking down, because some apps answer coarse hit tests
        // when their window is not on the current Space.
        let containers: Set<String> = ["AXApplication", "AXWindow", "AXGroup", "AXScrollArea", "AXSplitGroup", "AXLayoutArea"]
        if let h = hit, !containers.contains(h.role) { return h }
        var best: (AXNode, CGFloat)?
        let roots = hit.map { $0.role == "AXApplication" ? allWindows : [$0] } ?? allWindows
        var stack = roots.filter { $0.frame?.contains(p) ?? false }
        var seen = 0
        while let n = stack.popLast(), seen < 3000 {
            seen += 1
            guard let f = n.frame, f.contains(p) else { continue }
            let area = f.width * f.height
            if best == nil || area <= best!.1 { best = (n, area) }
            stack.append(contentsOf: n.children)
        }
        return best?.0
    }

    /// Depth-first search, bounded so a huge tree cannot stall the executor.
    public func first(maxNodes: Int = 4000, where match: (AXNode) -> Bool) -> AXNode? {
        var stack = [self]
        var seen = 0
        while let n = stack.popLast(), seen < maxNodes {
            seen += 1
            if match(n) { return n }
            stack.append(contentsOf: n.children.reversed())
        }
        return nil
    }

    public static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"]
    public static let pressRoles: Set<String> = [
        "AXButton", "AXCheckBox", "AXRadioButton", "AXMenuItem", "AXMenuButton", "AXPopUpButton",
        "AXLink", "AXDisclosureTriangle", "AXMenuBarItem", "AXTab",
    ]

    public var isText: Bool { Self.textRoles.contains(role) }
    public var isPressable: Bool { Self.pressRoles.contains(role) || actions.contains(kAXPressAction) && role != "AXWindow" }

    /// A password field (NSSecureTextField reports role AXTextField with
    /// subrole AXSecureTextField). Its value is never read back or reported.
    public var isSecure: Bool { AXSearch.isSecure(role: role, subrole: subrole) }

    public var summary: [String: String] {
        var d = ["role": role]
        if !title.isEmpty { d["title"] = title }
        if !identifier.isEmpty { d["id"] = identifier }
        if !label.isEmpty { d["label"] = label }
        if !isSecure, let v = value, !v.isEmpty { d["value"] = String(v.prefix(200)) }
        return d
    }

    public var description: String {
        let name = [title, label, identifier].first(where: { !$0.isEmpty }) ?? ""
        return "\(role)\(name.isEmpty ? "" : " '\(name)'")\(value.map { " value='\($0.prefix(60))'" } ?? "")"
    }
}

public enum AXPermission {
    public static var trusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt only when `prompt` is true.
    public static func check(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }
}

/// Finding running apps by name or bundle id.
public enum Apps {
    private static let lock = NSLock()
    private static var _lastExternalPID: pid_t?
    private static var trackingObserver: NSObjectProtocol?

    /// Remember the last non-Tellwise app the user activated so commands still
    /// know where to go if the Tellwise popover is momentarily frontmost.
    public static func trackExternalApps() {
        lock.lock()
        let already = trackingObserver != nil
        lock.unlock()
        guard !already else { return }
        let own = ProcessInfo.processInfo.processIdentifier
        if let f = NSWorkspace.shared.frontmostApplication, f.processIdentifier != own {
            lock.lock(); _lastExternalPID = f.processIdentifier; lock.unlock()
        }
        let obs = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != own else { return }
            lock.lock(); _lastExternalPID = app.processIdentifier; lock.unlock()
        }
        lock.lock(); trackingObserver = obs; lock.unlock()
    }

    public static var lastExternalPID: pid_t? {
        lock.lock(); defer { lock.unlock() }
        return _lastExternalPID
    }

    /// Frontmost app if it is not Tellwise, else the last external app that is still running.
    public static var bestExternalApp: NSRunningApplication? {
        let own = ProcessInfo.processInfo.processIdentifier
        if let f = frontmost, f.processIdentifier != own { return f }
        if let pid = lastExternalPID,
           let app = NSRunningApplication(processIdentifier: pid),
           !app.isTerminated
        {
            return app
        }
        return nil
    }

    /// Names to try for a spoken app name: the normalised words, then the
    /// English bundle name from `AppVocabulary` (any supported language).
    private static func normalizedCandidates(for raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return [] }
        var out: [String] = []
        func add(_ s: String) {
            let v = s.hasSuffix(".app") ? String(s.dropLast(4)) : s
            if !v.isEmpty, !out.contains(v) { out.append(v) }
        }
        add(trimmed)
        add(AppVocabulary.key(raw))
        if let mapped = AppVocabulary.appName(raw) { add(mapped.lowercased()) }
        return out
    }

    public static func isGenericBrowser(_ raw: String) -> Bool {
        AppVocabulary.genericKind(raw) == .browser
    }

    private static func handler(for scheme: String) -> URL? {
        URL(string: "\(scheme)://example.com").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    }

    /// The app macOS opens https links with.
    public static var defaultBrowserURL: URL? { handler(for: "https") }

    /// The app macOS opens mailto links with.
    public static var defaultMailURL: URL? {
        URL(string: "mailto:someone@example.com").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    }

    private static func isBrowser(_ app: NSRunningApplication) -> Bool {
        guard let url = app.bundleURL?.standardizedFileURL,
              let probe = URL(string: "https://example.com") else { return false }
        return NSWorkspace.shared.urlsForApplications(toOpen: probe)
            .contains { $0.standardizedFileURL == url }
    }

    private static func running(at url: URL?) -> NSRunningApplication? {
        guard let url = url?.standardizedFileURL else { return nil }
        return NSWorkspace.shared.runningApplications.first { $0.bundleURL?.standardizedFileURL == url }
    }

    /// The browser the user means: the frontmost (or last used) app if it is a
    /// browser, else the running default browser, else any running browser.
    public static func runningBrowser() -> NSRunningApplication? {
        if let app = bestExternalApp, isBrowser(app) { return app }
        if let hit = running(at: defaultBrowserURL) { return hit }
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .first(where: isBrowser)
    }

    private static let settingsBundleID = "com.apple.systempreferences"

    /// The running app for a name in any supported language ("Chrome",
    /// "ブラウザ", "Notizen", "设置"). Exact names only, never a substring.
    public static func find(_ nameOrBundle: String) -> NSRunningApplication? {
        switch AppVocabulary.genericKind(nameOrBundle) {
        case .browser: return runningBrowser()
        case .mail: return running(at: defaultMailURL)
        case .settings:
            return NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == settingsBundleID }
        case nil: break
        }
        let candidates = normalizedCandidates(for: nameOrBundle)
        guard !candidates.isEmpty else { return nil }
        let apps = NSWorkspace.shared.runningApplications
        for q in candidates {
            if let hit = apps.first(where: { $0.bundleIdentifier?.lowercased() == q })
                ?? apps.first(where: { $0.localizedName?.lowercased() == q })
                ?? apps.first(where: { $0.executableURL?.lastPathComponent.lowercased() == q })
                ?? apps.first(where: { $0.bundleURL?.deletingPathExtension().lastPathComponent.lowercased() == q })
            {
                return hit
            }
        }
        return nil
    }

    /// Whether `query` names `name` loosely: its whole words appear in order in
    /// the name ("word" -> "Microsoft Word", "zoom" -> "zoom.us"), or, for
    /// Chinese/Japanese/Korean, it is a 2+ character part of the name.
    static func looseMatch(_ query: String, _ name: String) -> Bool {
        guard query.count >= 3 || (query.count >= 2 && query.unicodeScalars.contains(where: isCJK)) else {
            return false
        }
        if query.unicodeScalars.contains(where: isCJK) { return name.contains(query) }
        let words = { (s: String) in s.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init) }
        let q = words(query), n = words(name)
        guard !q.isEmpty, q.count <= n.count else { return false }
        for start in 0...(n.count - q.count) where Array(n[start..<start + q.count]) == q { return true }
        return false
    }

    private static func isCJK(_ u: Unicode.Scalar) -> Bool {
        (0x3040...0x30FF).contains(u.value) || (0x3400...0x9FFF).contains(u.value) || (0xAC00...0xD7AF).contains(u.value)
    }

    /// Background-only helpers (WiFiAgent, menu extras) are never what a
    /// spoken app name means.
    private static func isUserApp(_ url: URL) -> Bool {
        guard let info = Bundle(url: url)?.infoDictionary else { return true }
        let flag = { (k: String) -> Bool in
            if let b = info[k] as? Bool { return b }
            if let s = info[k] as? String { return s == "1" || s.lowercased() == "true" }
            return false
        }
        return !flag("LSUIElement") && !flag("LSBackgroundOnly")
    }

    /// Locate an installed macOS app bundle by a name in any supported
    /// language, or by bundle id. `exactOnly` skips the loose word match (used
    /// where a wrong guess would report success, like quitting).
    public static func resolveAppURL(named raw: String, exactOnly: Bool = false) -> URL? {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return nil }
        switch AppVocabulary.genericKind(q) {
        case .browser: return runningBrowser()?.bundleURL ?? defaultBrowserURL
        case .mail: return defaultMailURL
        case .settings: return NSWorkspace.shared.urlForApplication(withBundleIdentifier: settingsBundleID)
        case nil: break
        }
        let candidates = normalizedCandidates(for: q)
        if let running = find(q)?.bundleURL { return running }
        if let byID = NSWorkspace.shared.urlForApplication(withBundleIdentifier: q) { return byID }

        let fm = FileManager.default
        let homeApps = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        let userDirs = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Applications/Utilities"),
            URL(fileURLWithPath: "/Applications/Utilities"),
            homeApps,
        ]
        // CoreServices holds Finder and friends, and many helper agents:
        // only exact names count there.
        let dirs = userDirs.map { ($0, true) } + [(URL(fileURLWithPath: "/System/Library/CoreServices"), false)]
        var partialMatch: URL?
        for (dir, allowLoose) in dirs {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for item in items where item.pathExtension.lowercased() == "app" {
                let fileBase = item.deletingPathExtension().lastPathComponent.lowercased()
                let displayRaw = fm.displayName(atPath: item.path).lowercased()
                let display = displayRaw.hasSuffix(".app") ? String(displayRaw.dropLast(4)) : displayRaw
                for ql in candidates {
                    if fileBase == ql || display == ql { return item }
                    if !exactOnly, allowLoose, partialMatch == nil,
                       looseMatch(ql, fileBase) || looseMatch(ql, display),
                       isUserApp(item)
                    {
                        partialMatch = item
                    }
                }
            }
        }
        return partialMatch
    }

    public static var frontmost: NSRunningApplication? { NSWorkspace.shared.frontmostApplication }

    /// The app that owns the on-screen window under a global point.
    public static func pidAt(_ p: CGPoint, excluding: Set<pid_t> = []) -> pid_t? {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for w in info {
            guard let layer = w[kCGWindowLayer as String] as? Int, layer == 0,
                let pid = w[kCGWindowOwnerPID as String] as? pid_t, !excluding.contains(pid),
                let b = w[kCGWindowBounds as String] as? [String: CGFloat]
            else { continue }
            let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            if r.contains(p) { return pid }
        }
        return nil
    }
}
