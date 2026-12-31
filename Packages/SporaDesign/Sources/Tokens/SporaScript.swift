import SwiftUI

/// What the script of the app's language changes in the type and the layout.
/// Latin and Cyrillic follow the design as drawn; Arabic runs right to left,
/// and its letters join, so it takes a face of its own, no letter-spacing and
/// labels large enough to read.
public enum SporaScript {
    /// Whether the app is shown in Arabic (its language, not the device's).
    public static let isArabic = Bundle.main.preferredLocalizations.first?.hasPrefix("ar") ?? false

    /// The design's letter-spacing, or none where the letters join.
    public static func tracking(_ value: CGFloat) -> CGFloat { isArabic ? 0 : value }

    /// The design's extra space between lines. IBM Plex Sans Arabic's own
    /// lines are 0.2 em taller than IBM Plex Sans's, so it needs that less.
    static func lineSpacing(_ value: CGFloat, size: CGFloat) -> CGFloat {
        isArabic ? max(0, value - 0.2 * size) : value
    }
}

public extension View {
    /// A value that reads left to right in every language: a link, an address,
    /// an ID, a version. Without it, punctuation jumps to the wrong end of the
    /// value in a right-to-left layout.
    func leftToRightValue() -> some View {
        environment(\.layoutDirection, .leftToRight)
    }
}
