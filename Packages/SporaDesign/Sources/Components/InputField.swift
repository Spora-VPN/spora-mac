import SwiftUI

/// Underline-only text field (brand invariant §3.1). No box, no fill — a single
/// baseline rule that turns rust-red + 2px on error, with a diamond-marked
/// message. Ported from `_ds/components/forms/InputField.jsx`.
public struct InputField: View {
    private let label: String?
    private let placeholder: String
    @Binding private var text: String
    private let helper: String?
    private let error: String?
    private let multiline: Bool
    private let mono: Bool
    private let leftToRight: Bool
    @Environment(\.layoutDirection) private var layoutDirection

    /// - Parameters:
    ///   - multiline: grows downward as the text wraps (a message body).
    ///   - mono: data entry (addresses, tokens) in the mono face, left to right.
    ///   - leftToRight: what is entered reads left to right in every language
    ///     (a link).
    public init(
        label: String? = nil,
        placeholder: String = "",
        text: Binding<String>,
        helper: String? = nil,
        error: String? = nil,
        multiline: Bool = false,
        mono: Bool = false,
        leftToRight: Bool = false
    ) {
        self.label = label
        self.placeholder = placeholder
        self._text = text
        self.helper = helper
        self.error = error
        self.multiline = multiline
        self.mono = mono
        self.leftToRight = mono || leftToRight
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let label {
                Text(label).sporaType(.micro).foregroundStyle(SporaColor.textMuted)
            }
            directedField
                .textFieldStyle(.plain)
                .font(fieldFont)
                .foregroundStyle(SporaColor.textPrimary)
                .tint(SporaColor.primary)
                .padding(.top, 8)
                .padding(.bottom, 6)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(error != nil ? SporaColor.error : SporaColor.textPrimary)
                        .frame(height: error != nil ? 2 : 1.5)
                }

            if let error {
                HStack(spacing: 7) {
                    StatusDot(.error, box: 7)
                    Text(error).font(SporaFont.sans(12)).foregroundStyle(SporaColor.error)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 8)
            } else if let helper {
                Text(helper)
                    .font(SporaFont.sans(11)).lineSpacing(SporaScript.lineSpacing(2, size: 11))
                    .foregroundStyle(SporaColor.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
        }
    }

    private var fieldFont: Font {
        // The mono face has no Arabic, which a placeholder can be
        let isArabicPlaceholder = SporaScript.isArabic && text.isEmpty
            && placeholder.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) }
        if mono { return isArabicPlaceholder ? SporaFont.sans(16) : SporaFont.mono(16) }
        if leftToRight { return SporaFont.latin(21) }
        return SporaFont.sans(multiline ? 15 : 21)
    }

    /// In a right-to-left layout a link or an address keeps its own direction
    /// and starts under its label, at the right.
    @ViewBuilder private var directedField: some View {
        if leftToRight && layoutDirection == .rightToLeft {
            field.multilineTextAlignment(.trailing).leftToRightValue()
        } else {
            field
        }
    }

    @ViewBuilder private var field: some View {
        if multiline {
            TextField(placeholder, text: $text, axis: .vertical).lineLimit(3...8)
        } else {
            TextField(placeholder, text: $text)
        }
    }
}
