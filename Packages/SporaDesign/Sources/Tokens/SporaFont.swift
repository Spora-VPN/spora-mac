import SwiftUI

/// Type system ported from `_ds/tokens/typography.css`: IBM Plex Sans (display +
/// body) and IBM Plex Mono (labels + data), chosen for full Cyrillic including
/// the be-specific Ў ў І і. Fonts are bundled in the app
/// (`App/Resources/Fonts`, registered via `ATSApplicationFontsPath`) — no
/// runtime fetches.
///
/// In Arabic the text and the labels are IBM Plex Sans Arabic, which has the
/// same Latin letters; IBM Plex Mono, which has no Arabic, stays for data
/// (links, addresses, clocks).
///
/// Weights are addressed by PostScript name so the exact face is selected
/// deterministically (IBM Plex groups every weight under one family name, but
/// `.weight()` matching on a many-face family is unreliable across releases).
public enum SporaFont {
    public enum Weight { case regular, medium, semibold, bold }

    static func sansName(_ w: Weight) -> String {
        switch w {
        case .regular: return "IBMPlexSans"
        case .medium: return "IBMPlexSans-Medm"
        case .semibold: return "IBMPlexSans-SmBld"
        case .bold: return "IBMPlexSans-Bold"
        }
    }

    static func arabicName(_ w: Weight) -> String {
        switch w {
        case .regular: return "IBMPlexSansArabic"
        case .medium: return "IBMPlexSansArabic-Medm"
        case .semibold, .bold: return "IBMPlexSansArabic-SmBld"
        }
    }

    static func monoName(_ w: Weight) -> String {
        switch w {
        case .regular: return "IBMPlexMono"
        case .medium, .semibold: return w == .medium ? "IBMPlexMono-Medm" : "IBMPlexMono-SmBld"
        case .bold: return "IBMPlexMono-SmBld"
        }
    }

    public static func sans(_ size: CGFloat, _ weight: Weight = .regular) -> Font {
        face(SporaScript.isArabic ? arabicName(weight) : sansName(weight), size)
    }

    /// IBM Plex Sans in every language, for what is always Latin (a link).
    public static func latin(_ size: CGFloat, _ weight: Weight = .regular) -> Font {
        face(sansName(weight), size)
    }

    public static func mono(_ size: CGFloat, _ weight: Weight = .regular) -> Font {
        face(monoName(weight), size)
    }

    /// Words set in the mono face (micro-labels, statuses, dates). In Arabic
    /// they are sans, and larger: its letters are smaller than capitals.
    public static func label(_ size: CGFloat, _ weight: Weight = .regular) -> Font {
        SporaScript.isArabic ? face(arabicName(weight), size + 2) : mono(size, weight)
    }

    /// The sizes are the design's, fixed on the Mac. On iPhone they are the
    /// sizes at the system's default text size and follow its setting
    /// (Dynamic Type), all by the one ratio the body text takes.
    private static func face(_ name: String, _ size: CGFloat) -> Font {
#if os(iOS)
        .custom(name, size: size, relativeTo: .body)
#else
        .custom(name, fixedSize: size)
#endif
    }
}

/// A named type role: font plus its letter-spacing and (optional) extra line
/// spacing, so a single modifier reproduces a CSS `font` shorthand faithfully.
public struct SporaTextStyle: Sendable {
    public let font: Font
    public let tracking: CGFloat
    public let lineSpacing: CGFloat

    /// `latin`: a role that is Latin in every language keeps its tracking.
    init(_ font: Font, tracking: CGFloat = 0, lineSpacing: CGFloat = 0, latin: Bool = false) {
        self.font = font
        self.tracking = latin ? tracking : SporaScript.tracking(tracking)
        self.lineSpacing = lineSpacing
    }
}

public extension SporaTextStyle {
    // display — hero titles, modal titles, big numbers
    static let display = SporaTextStyle(SporaFont.sans(26, .semibold), tracking: -0.5)
    static let displayLarge = SporaTextStyle(SporaFont.sans(30, .semibold), tracking: -0.5)
    // name — connection names, screen titles
    static let name = SporaTextStyle(SporaFont.sans(17, .semibold), tracking: -0.2)
    static let title = SporaTextStyle(SporaFont.sans(20, .semibold), tracking: -0.3)
    // body
    static let body = SporaTextStyle(SporaFont.sans(13.5), lineSpacing: SporaScript.lineSpacing(3.5, size: 13.5))
    static let bodySmall = SporaTextStyle(SporaFont.sans(11.5), lineSpacing: SporaScript.lineSpacing(2, size: 11.5))
    // micro label (mono, uppercase in source)
    static let micro = SporaTextStyle(SporaFont.label(9.5, .medium), tracking: 1.4)
    // status (mono, uppercase in source)
    static let status = SporaTextStyle(SporaFont.label(10, .medium), tracking: 0.6)
    // data — URLs, clocks, amounts
    static let data = SporaTextStyle(SporaFont.mono(11), tracking: 0)
    // date — a date in words, beside data
    static let date = SporaTextStyle(SporaFont.label(11), tracking: 0)
    // button label
    static let button = SporaTextStyle(SporaFont.sans(14, .semibold), tracking: 1)
    // wordmark (SPORA is always typeset, never drawn)
    static let wordmark = SporaTextStyle(SporaFont.latin(13, .bold), tracking: 2.4, latin: true)
    // stat value
    static let stat = SporaTextStyle(SporaFont.sans(32, .semibold), tracking: -1)
}

private struct SporaTypeModifier: ViewModifier {
    let style: SporaTextStyle
    func body(content: Content) -> some View {
        content
            .font(style.font)
            .tracking(style.tracking)
            .lineSpacing(style.lineSpacing)
    }
}

public extension View {
    /// Apply a Spora type role (font + tracking + line spacing) in one call.
    func sporaType(_ style: SporaTextStyle) -> some View {
        modifier(SporaTypeModifier(style: style))
    }
}

public extension Text {
    /// Convenience for `Text(...).sporaType(...)` returning `some View`.
    func sporaType(_ style: SporaTextStyle) -> some View {
        self.font(style.font).tracking(style.tracking).lineSpacing(style.lineSpacing)
    }
}
