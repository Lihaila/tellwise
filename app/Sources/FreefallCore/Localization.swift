import Foundation

/// UI text from the app's Localizable.strings (Bundle.main), for strings that
/// are stored or passed around before they reach a view. Literals typed as
/// LocalizationValue are extracted by the compiler like SwiftUI Text keys.
public func L(_ value: String.LocalizationValue) -> String {
    String(localized: value, bundle: .main)
}

/// Localize a string that is not a literal (an enum raw value, a protocol word).
public func L(dynamic key: String) -> String {
    Bundle.main.localizedString(forKey: key, value: key, table: nil)
}
