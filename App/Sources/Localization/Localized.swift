import Foundation
import SporaDesign

/// Localized-string helpers. All user-facing strings resolve through the String
/// Catalog (`Localizable.xcstrings`) in locales en/ru/be/es/ar, updated
/// together (CLAUDE.md rule). Micro-labels/statuses/buttons are ALREADY-UPPERCASE in the
/// catalog values. `SPORA` is hardcoded, never localized.
///
/// Keys are semantic (e.g. `error_generic`), so lookups go through
/// `NSLocalizedString` rather than source-string keying.
func L(_ key: String) -> String {
    NSLocalizedString(key, comment: "")
}

/// Formatted variant. Keys carry `%@` / `%lld` placeholders.
func Lf(_ key: String, _ args: CVarArg...) -> String {
    String(format: NSLocalizedString(key, comment: ""), arguments: args)
}

// MARK: - Names and arrows in either direction

/// A name set into a sentence. In Arabic it is isolated, so that one in Latin
/// or Cyrillic does not reorder the words and the punctuation around it.
func isolated(_ name: String) -> String {
    SporaScript.isArabic ? "\u{2068}\(name)\u{2069}" : name
}

/// A name in its guillemets.
func quoted(_ name: String) -> String { "«\(isolated(name))»" }

/// Names in a row, with the language's comma.
func listed(_ names: [String], inQuotes: Bool = false) -> String {
    names.map(inQuotes ? quoted : isolated).joined(separator: SporaScript.isArabic ? "، " : ", ")
}

/// A label that leads somewhere, with an arrow pointing along the text.
func onward(_ label: String) -> String {
    label + (SporaScript.isArabic ? " ←" : " →")
}
