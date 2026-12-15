import Foundation

/// Supported UI languages (matches `app/Resources/Localizations/*.lproj`).
public struct AppLanguage: Identifiable, Equatable, Sendable {
    public let code: String        // "" = follow macOS
    public let nativeName: String  // always shown in its own script
    public var id: String { code }

    public static let all: [AppLanguage] = [
        AppLanguage(code: "", nativeName: ""),
        AppLanguage(code: "en", nativeName: "English"),
        AppLanguage(code: "zh-Hans", nativeName: "简体中文"),
        AppLanguage(code: "zh-Hant", nativeName: "繁體中文"),
        AppLanguage(code: "ja", nativeName: "日本語"),
        AppLanguage(code: "ko", nativeName: "한국어"),
        AppLanguage(code: "es", nativeName: "Español"),
        AppLanguage(code: "fr", nativeName: "Français"),
        AppLanguage(code: "de", nativeName: "Deutsch"),
        AppLanguage(code: "pt-BR", nativeName: "Português (Brasil)"),
        AppLanguage(code: "ru", nativeName: "Русский"),
        AppLanguage(code: "it", nativeName: "Italiano"),
    ]

    public static let validCodes: Set<String> = Set(all.map(\.code))
}

/// Manages optional in-app UI language override via `AppleLanguages`.
/// `L(...)` always reads `Bundle.main` (matching SwiftUI views) so the app
/// never shows a mixed-language state; switching language cleanly reopens Tellwise.
public enum AppLocalization {
    public static let defaultsKey = "uiLanguage"

    public static var savedCode: String {
        let code = UserDefaults.standard.string(forKey: defaultsKey) ?? ""
        return AppLanguage.validCodes.contains(code) ? code : ""
    }

    /// Persist `code` ("" = follow macOS) to both `uiLanguage` and `AppleLanguages`.
    public static func apply(_ rawCode: String) {
        let code = AppLanguage.validCodes.contains(rawCode) ? rawCode : ""
        let d = UserDefaults.standard
        if code.isEmpty {
            d.removeObject(forKey: defaultsKey)
            d.removeObject(forKey: "AppleLanguages")
        } else {
            d.set(code, forKey: defaultsKey)
            d.set([code], forKey: "AppleLanguages")
        }
        d.synchronize()
    }
}

/// UI text from the app's Localizable.strings (`Bundle.main`).
public func L(_ value: String.LocalizationValue) -> String {
    String(localized: value, bundle: .main)
}

/// Localize a string that is not a literal (an enum raw value, a protocol word).
public func L(dynamic key: String) -> String {
    Bundle.main.localizedString(forKey: key, value: key, table: nil)
}
