import Foundation

/// Looks up a translation in the app bundle. The Spanish text is the key.
/// If a language has no entry, the Spanish text is shown.
enum L10n {
    static func text(_ key: String) -> String {
        Bundle.main.localizedString(forKey: key, value: key, table: nil)
    }
}

func t(_ key: String) -> String {
    L10n.text(key)
}
