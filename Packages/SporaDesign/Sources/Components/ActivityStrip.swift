import SwiftUI

/// The activity strip — Spora's only data-viz motif (readme "Data-viz =
/// barcode"): a run's real traffic, one 2pt bar a second, oldest on the
/// left, at the three heights the core picks (spora-core's
/// `traffic::activity_levels`: 30/60/100%), a faint dot for an idle second.
/// Do not introduce charts or sparklines; this is the one ornament.
///
/// `levels` holds one entry a bar, oldest first: 0 = idle, 1, 2, 3 = the
/// three heights. Fewer than `bars` (before the first reading) are the
/// newest, the rest idle, so the strip keeps its shape. As many bars as
/// fit are drawn, the newest of them: a narrow pane drops the oldest.
///
/// Time runs left to right in every language; a right-to-left layout only
/// starts the strip at the right edge, where the text starts.
public struct ActivityStrip: View {
    private let levels: [UInt8]
    private let bars: Int
    private let height: CGFloat
    private let color: Color
    private let opacity: Double
    private let dotOpacity: Double
    private let barWidth: CGFloat
    private let gap: CGFloat

    public init(
        levels: [UInt8],
        bars: Int = 84,
        height: CGFloat = 18,
        color: Color = SporaColor.successDot,
        opacity: Double = 0.75,
        dotOpacity: Double = 0.28,
        barWidth: CGFloat = 2,
        gap: CGFloat = 2
    ) {
        self.levels = levels
        self.bars = bars
        self.height = height
        self.color = color
        self.opacity = opacity
        self.dotOpacity = dotOpacity
        self.barWidth = barWidth
        self.gap = gap
    }

    public var body: some View {
        Canvas { ctx, size in
            let step = barWidth + gap
            let shown = min(bars, Int((size.width + gap) / step))
            let start = ctx.environment.layoutDirection == .rightToLeft
                ? size.width - (CGFloat(shown) * step - gap) : 0
            for i in 0..<max(shown, 0) {
                let x = start + CGFloat(i) * step
                let level = level(at: i + (bars - shown))
                guard level > 0 else {
                    let dot = CGRect(x: x, y: size.height - barWidth, width: barWidth, height: barWidth)
                    ctx.fill(Path(dot), with: .color(color.opacity(dotOpacity)))
                    continue
                }
                let factor: CGFloat = level == 1 ? 0.3 : level == 2 ? 0.6 : 1
                let h = (size.height * factor).rounded()
                let bar = CGRect(x: x, y: size.height - h, width: barWidth, height: h)
                ctx.fill(Path(roundedRect: bar, cornerRadius: 1), with: .color(color.opacity(opacity)))
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    /// The level of bar `i` of `bars` (0 the oldest), right-aligning
    /// `levels` to the strip's newest end.
    private func level(at i: Int) -> UInt8 {
        let j = i - (bars - levels.count)
        return levels.indices.contains(j) ? levels[j] : 0
    }
}
