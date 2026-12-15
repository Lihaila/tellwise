import AppKit
import Carbon
import Foundation
import FreefallCore

/// Push-to-talk shortcut: conflict-free single modifier hold (Right ⌥, Fn, Right ⌘),
/// a preset key chord, a user-recorded custom chord, or disabled.
enum TalkKey: String, CaseIterable, Identifiable {
    case rightOption = "right-option"
    case fnKey = "fn"
    case rightCommand = "right-command"
    case f5 = "f5"
    case ctrlShiftSpace = "ctrl-shift-space"
    case ctrlOptSpace = "ctrl-opt-space"
    case optSpace = "opt-space"
    case ctrlSpace = "ctrl-space"
    case custom = "custom"
    case none = "none"

    var id: String { rawValue }

    /// Single-modifier hold keys never claim a system or app shortcut chord.
    var isModifierHold: Bool {
        switch self {
        case .rightOption, .fnKey, .rightCommand: return true
        default: return false
        }
    }

    var isDisabled: Bool { self == .none }

    /// Virtual key code for Carbon RegisterEventHotKey (nil for modifier-hold or disabled).
    func keyCode(customCode: UInt32) -> UInt32? {
        switch self {
        case .rightOption, .fnKey, .rightCommand, .none: return nil
        case .f5: return UInt32(kVK_F5)
        case .ctrlSpace, .ctrlOptSpace, .optSpace, .ctrlShiftSpace: return UInt32(kVK_Space)
        case .custom: return customCode
        }
    }

    /// Carbon modifier flags for RegisterEventHotKey.
    func carbonModifiers(customMods: UInt32) -> UInt32 {
        switch self {
        case .ctrlSpace: return UInt32(controlKey)
        case .ctrlOptSpace: return UInt32(controlKey | optionKey)
        case .optSpace: return UInt32(optionKey)
        case .ctrlShiftSpace: return UInt32(controlKey | shiftKey)
        case .f5: return 0
        case .custom: return customMods
        case .rightOption, .fnKey, .rightCommand, .none: return 0
        }
    }

    /// Human-readable label shown on keycaps and menus.
    func label(customCode: UInt32 = 0, customMods: UInt32 = 0) -> String {
        switch self {
        case .rightOption: return "Right ⌥"
        case .fnKey: return "Fn"
        case .rightCommand: return "Right ⌘"
        case .f5: return "F5"
        case .ctrlSpace: return "⌃Space"
        case .ctrlOptSpace: return "⌃⌥Space"
        case .optSpace: return "⌥Space"
        case .ctrlShiftSpace: return "⌃⇧Space"
        case .none: return "Off"
        case .custom: return Self.format(keyCode: customCode, carbonModifiers: customMods)
        }
    }

    /// Backwards-compatible default label for static call sites.
    var label: String { label(customCode: Self.savedCustomCode, customMods: Self.savedCustomMods) }

    /// Keycaps for onboarding: list of (small subtitle, main glyph, wide).
    func caps(customCode: UInt32 = 0, customMods: UInt32 = 0) -> [(small: String?, main: String, wide: Bool)] {
        switch self {
        case .rightOption: return [("right option", "⌥", true)]
        case .fnKey: return [("globe", "fn", false)]
        case .rightCommand: return [("right command", "⌘", true)]
        case .f5: return [(nil, "F5", false)]
        case .ctrlSpace: return [("control", "⌃", false), (nil, "space", true)]
        case .ctrlOptSpace: return [("control", "⌃", false), ("option", "⌥", false), (nil, "space", true)]
        case .optSpace: return [("option", "⌥", false), (nil, "space", true)]
        case .ctrlShiftSpace: return [("control", "⌃", false), ("shift", "⇧", false), (nil, "space", true)]
        case .none: return []
        case .custom:
            var out: [(String?, String, Bool)] = []
            if customMods & UInt32(controlKey) != 0 { out.append(("control", "⌃", false)) }
            if customMods & UInt32(optionKey) != 0 { out.append(("option", "⌥", false)) }
            if customMods & UInt32(shiftKey) != 0 { out.append(("shift", "⇧", false)) }
            if customMods & UInt32(cmdKey) != 0 { out.append(("command", "⌘", false)) }
            let name = Self.keyName(for: customCode)
            out.append((nil, name, name.count > 2))
            return out
        }
    }

    /// Carbon modifier mask -> the bits macOS stores for symbolic hotkeys.
    static func symbolicMask(for carbonModifiers: UInt32) -> Int {
        var m = 0
        if carbonModifiers & UInt32(controlKey) != 0 { m |= 0x40000 }
        if carbonModifiers & UInt32(optionKey) != 0 { m |= 0x80000 }
        if carbonModifiers & UInt32(shiftKey) != 0 { m |= 0x20000 }
        if carbonModifiers & UInt32(cmdKey) != 0 { m |= 0x100000 }
        return m
    }

    /// Does macOS reserve this chord in System Settings > Keyboard Shortcuts?
    func takenBySystem(customCode: UInt32 = 0, customMods: UInt32 = 0) -> Bool {
        guard let code = keyCode(customCode: customCode) else { return false }
        let mask = Self.symbolicMask(for: carbonModifiers(customMods: customMods))
        guard let all = UserDefaults(suiteName: "com.apple.symbolichotkeys")?
            .dictionary(forKey: "AppleSymbolicHotKeys") else { return false }
        return all.values.contains { entry in
            guard let e = entry as? [String: Any], (e["enabled"] as? Bool) ?? (e["enabled"] as? Int == 1),
                  let v = e["value"] as? [String: Any], let p = v["parameters"] as? [Int], p.count == 3 else { return false }
            return p[1] == Int(code) && p[2] == mask
        }
    }

    var takenBySystem: Bool { takenBySystem(customCode: Self.savedCustomCode, customMods: Self.savedCustomMods) }

    /// Right Option hold-to-talk never collides with macOS input switching, Spotlight,
    /// Raycast, Alfred, ChatGPT or IDE chords.
    static var preferred: TalkKey { .rightOption }

    static var savedCustomCode: UInt32 { UInt32(UserDefaults.standard.integer(forKey: "customTalkKeyCode")) }
    static var savedCustomMods: UInt32 { UInt32(UserDefaults.standard.integer(forKey: "customTalkModifiers")) }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var out: UInt32 = 0
        if flags.contains(.command) { out |= UInt32(cmdKey) }
        if flags.contains(.option) { out |= UInt32(optionKey) }
        if flags.contains(.control) { out |= UInt32(controlKey) }
        if flags.contains(.shift) { out |= UInt32(shiftKey) }
        return out
    }

    static func isFunctionKey(_ code: UInt32) -> Bool {
        let fKeys: Set<UInt32> = [
            UInt32(kVK_F1), UInt32(kVK_F2), UInt32(kVK_F3), UInt32(kVK_F4), UInt32(kVK_F5),
            UInt32(kVK_F6), UInt32(kVK_F7), UInt32(kVK_F8), UInt32(kVK_F9), UInt32(kVK_F10),
            UInt32(kVK_F11), UInt32(kVK_F12), UInt32(kVK_F13), UInt32(kVK_F14), UInt32(kVK_F15),
            UInt32(kVK_F16), UInt32(kVK_F17), UInt32(kVK_F18), UInt32(kVK_F19),
        ]
        return fKeys.contains(code)
    }

    static func format(keyCode: UInt32, carbonModifiers mods: UInt32) -> String {
        var s = ""
        if mods & UInt32(controlKey) != 0 { s += "⌃" }
        if mods & UInt32(optionKey) != 0 { s += "⌥" }
        if mods & UInt32(shiftKey) != 0 { s += "⇧" }
        if mods & UInt32(cmdKey) != 0 { s += "⌘" }
        s += keyName(for: keyCode)
        return s
    }

    static func keyName(for code: UInt32) -> String {
        keyNames[code] ?? "Key\(code)"
    }

    private static let keyNames: [UInt32: String] = [
        UInt32(kVK_ANSI_A): "A", UInt32(kVK_ANSI_B): "B", UInt32(kVK_ANSI_C): "C", UInt32(kVK_ANSI_D): "D",
        UInt32(kVK_ANSI_E): "E", UInt32(kVK_ANSI_F): "F", UInt32(kVK_ANSI_G): "G", UInt32(kVK_ANSI_H): "H",
        UInt32(kVK_ANSI_I): "I", UInt32(kVK_ANSI_J): "J", UInt32(kVK_ANSI_K): "K", UInt32(kVK_ANSI_L): "L",
        UInt32(kVK_ANSI_M): "M", UInt32(kVK_ANSI_N): "N", UInt32(kVK_ANSI_O): "O", UInt32(kVK_ANSI_P): "P",
        UInt32(kVK_ANSI_Q): "Q", UInt32(kVK_ANSI_R): "R", UInt32(kVK_ANSI_S): "S", UInt32(kVK_ANSI_T): "T",
        UInt32(kVK_ANSI_U): "U", UInt32(kVK_ANSI_V): "V", UInt32(kVK_ANSI_W): "W", UInt32(kVK_ANSI_X): "X",
        UInt32(kVK_ANSI_Y): "Y", UInt32(kVK_ANSI_Z): "Z",
        UInt32(kVK_ANSI_0): "0", UInt32(kVK_ANSI_1): "1", UInt32(kVK_ANSI_2): "2", UInt32(kVK_ANSI_3): "3",
        UInt32(kVK_ANSI_4): "4", UInt32(kVK_ANSI_5): "5", UInt32(kVK_ANSI_6): "6", UInt32(kVK_ANSI_7): "7",
        UInt32(kVK_ANSI_8): "8", UInt32(kVK_ANSI_9): "9",
        UInt32(kVK_Space): "Space", UInt32(kVK_Return): "Return", UInt32(kVK_Tab): "Tab",
        UInt32(kVK_Delete): "⌫", UInt32(kVK_ForwardDelete): "⌦", UInt32(kVK_Escape): "Esc",
        UInt32(kVK_LeftArrow): "←", UInt32(kVK_RightArrow): "→", UInt32(kVK_UpArrow): "↑", UInt32(kVK_DownArrow): "↓",
        UInt32(kVK_ANSI_Minus): "-", UInt32(kVK_ANSI_Equal): "=", UInt32(kVK_ANSI_LeftBracket): "[",
        UInt32(kVK_ANSI_RightBracket): "]", UInt32(kVK_ANSI_Backslash): "\\", UInt32(kVK_ANSI_Semicolon): ";",
        UInt32(kVK_ANSI_Quote): "'", UInt32(kVK_ANSI_Comma): ",", UInt32(kVK_ANSI_Period): ".",
        UInt32(kVK_ANSI_Slash): "/", UInt32(kVK_ANSI_Grave): "`",
        UInt32(kVK_F1): "F1", UInt32(kVK_F2): "F2", UInt32(kVK_F3): "F3", UInt32(kVK_F4): "F4",
        UInt32(kVK_F5): "F5", UInt32(kVK_F6): "F6", UInt32(kVK_F7): "F7", UInt32(kVK_F8): "F8",
        UInt32(kVK_F9): "F9", UInt32(kVK_F10): "F10", UInt32(kVK_F11): "F11", UInt32(kVK_F12): "F12",
        UInt32(kVK_F13): "F13", UInt32(kVK_F14): "F14", UInt32(kVK_F15): "F15", UInt32(kVK_F16): "F16",
        UInt32(kVK_F17): "F17", UInt32(kVK_F18): "F18", UInt32(kVK_F19): "F19",
    ]
}

/// Manages the active push-to-talk trigger: either a conflict-free single-modifier
/// hold (Right ⌥, Fn, Right ⌘) via passive NSEvent monitors, or a Carbon global
/// hotkey with registration conflict detection.
final class TalkHotkeyMonitor {
    private var hotkey: Hotkey?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var pendingWork: DispatchWorkItem?
    private var holding = false
    private var active = false
    private var modifierChored = false
    private let toggleMode: Bool
    private let down: () -> Void
    private let up: () -> Void
    private let onToggle: () -> Void

    /// Non-nil when the requested hotkey could not be registered cleanly.
    private(set) var conflict: String?

    init(key: TalkKey, customCode: UInt32, customMods: UInt32, toggleMode: Bool = false,
         down: @escaping () -> Void, up: @escaping () -> Void, onToggle: @escaping () -> Void = {}) {
        self.toggleMode = toggleMode
        self.down = down
        self.up = up
        self.onToggle = onToggle

        switch key {
        case .none:
            return
        case .rightOption:
            installModifierHold(keyCode: UInt16(kVK_RightOption), flag: .option, forbidden: [.command, .control, .shift])
        case .rightCommand:
            installModifierHold(keyCode: UInt16(kVK_RightCommand), flag: .command, forbidden: [.option, .control, .shift])
        case .fnKey:
            installModifierHold(keyCode: UInt16(kVK_Function), flag: .function, forbidden: [.command, .option, .control, .shift])
        default:
            guard let code = key.keyCode(customCode: customCode) else { return }
            let mods = key.carbonModifiers(customMods: customMods)
            let hk = Hotkey(
                keyCode: code,
                modifiers: mods,
                down: toggleMode ? onToggle : down,
                up: toggleMode ? {} : up
            )
            hotkey = hk
            let lbl = key.label(customCode: customCode, customMods: customMods)
            if hk.registerStatus != noErr {
                conflict = L("Shortcut \(lbl) is already used by another app.")
            } else if key.takenBySystem(customCode: customCode, customMods: customMods) {
                conflict = L("Shortcut \(lbl) is reserved by macOS.")
            }
        }
    }

    private func installModifierHold(keyCode: UInt16, flag: NSEvent.ModifierFlags, forbidden: NSEvent.ModifierFlags) {
        let handleFlags: (NSEvent) -> Void = { [weak self] ev in
            guard let self else { return }
            let flags = ev.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let hasForbidden = !flags.intersection(forbidden).isEmpty
            let pressed = flags.contains(flag)

            if ev.keyCode == keyCode && pressed && !hasForbidden {
                guard !self.holding else { return }
                self.holding = true
                self.modifierChored = false
                if !self.toggleMode {
                    self.pendingWork?.cancel()
                    let work = DispatchWorkItem { [weak self] in
                        guard let self, self.holding, !self.active else { return }
                        self.active = true
                        self.down()
                    }
                    self.pendingWork = work
                    // 70 ms hold threshold: snappy push-to-talk while normal modifier combos cancel cleanly.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.07, execute: work)
                }
            } else if hasForbidden {
                self.modifierChored = true
                self.cancelOrRelease()
            } else if !pressed {
                let shouldToggle = self.toggleMode && self.holding && !self.modifierChored
                self.cancelOrRelease()
                if shouldToggle {
                    self.onToggle()
                }
            }
        }

        let handleKeyDown: (NSEvent) -> Void = { [weak self] _ in
            guard let self, self.holding else { return }
            self.modifierChored = true
            if !self.active {
                // Another key was pressed before the hold threshold: treat as a normal shortcut.
                self.holding = false
                self.pendingWork?.cancel()
                self.pendingWork = nil
            }
        }

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { ev in
            if ev.type == .flagsChanged { handleFlags(ev) } else { handleKeyDown(ev) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { ev in
            if ev.type == .flagsChanged { handleFlags(ev) } else { handleKeyDown(ev) }
            return ev
        }
    }

    private func cancelOrRelease() {
        holding = false
        pendingWork?.cancel()
        pendingWork = nil
        if active {
            active = false
            up()
        }
    }

    deinit {
        pendingWork?.cancel()
        if let g = globalMonitor { NSEvent.removeMonitor(g) }
        if let l = localMonitor { NSEvent.removeMonitor(l) }
        hotkey = nil
    }
}
