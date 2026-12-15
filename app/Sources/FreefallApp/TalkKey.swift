import Carbon
import Foundation

/// The push-to-talk chord. ⌃Space is macOS's "Select previous input source"
/// shortcut on most Macs with a Chinese, Japanese or Korean input method, and
/// macOS then keeps the key for itself, so the default avoids it there.
enum TalkKey: String, CaseIterable, Identifiable {
    case ctrlSpace = "ctrl-space"
    case ctrlOptSpace = "ctrl-opt-space"
    case optSpace = "opt-space"
    case ctrlShiftSpace = "ctrl-shift-space"

    var id: String { rawValue }

    var carbonModifiers: UInt32 {
        switch self {
        case .ctrlSpace: return UInt32(controlKey)
        case .ctrlOptSpace: return UInt32(controlKey | optionKey)
        case .optSpace: return UInt32(optionKey)
        case .ctrlShiftSpace: return UInt32(controlKey | shiftKey)
        }
    }

    var label: String {
        switch self {
        case .ctrlSpace: return "⌃Space"
        case .ctrlOptSpace: return "⌃⌥Space"
        case .optSpace: return "⌥Space"
        case .ctrlShiftSpace: return "⌃⇧Space"
        }
    }

    /// Modifier keycaps for onboarding: (small name, symbol).
    var caps: [(String, String)] {
        switch self {
        case .ctrlSpace: return [("control", "⌃")]
        case .ctrlOptSpace: return [("control", "⌃"), ("option", "⌥")]
        case .optSpace: return [("option", "⌥")]
        case .ctrlShiftSpace: return [("control", "⌃"), ("shift", "⇧")]
        }
    }

    /// Carbon modifier mask -> the bits macOS stores for symbolic hotkeys.
    var symbolicMask: Int {
        var m = 0
        if carbonModifiers & UInt32(controlKey) != 0 { m |= 0x40000 }
        if carbonModifiers & UInt32(optionKey) != 0 { m |= 0x80000 }
        if carbonModifiers & UInt32(shiftKey) != 0 { m |= 0x20000 }
        return m
    }

    /// Does macOS use this chord itself (input source switching, Spotlight...)?
    var takenBySystem: Bool {
        guard let all = UserDefaults(suiteName: "com.apple.symbolichotkeys")?
            .dictionary(forKey: "AppleSymbolicHotKeys") else { return false }
        return all.values.contains { entry in
            guard let e = entry as? [String: Any], (e["enabled"] as? Bool) ?? (e["enabled"] as? Int == 1),
                  let v = e["value"] as? [String: Any], let p = v["parameters"] as? [Int], p.count == 3 else { return false }
            return p[1] == kVK_Space && p[2] == symbolicMask
        }
    }

    /// ⌃Space where it is free, else the first chord macOS does not use.
    static var preferred: TalkKey {
        [.ctrlSpace, .ctrlOptSpace, .ctrlShiftSpace].first { !$0.takenBySystem } ?? .ctrlOptSpace
    }
}
