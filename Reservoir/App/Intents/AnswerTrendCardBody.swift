import SwiftUI

/// Spending month by month: a headline for the change between the first and last whole months, then a
/// row of bars. Months not yet whole are drawn lighter and said so in a caption, so the difference is
/// not colour alone. Bars are equal columns on one baseline; amounts and labels are text, not the accent.
@available(iOS 27.0, *)
struct TrendCardBody: View {
    let trend: AnswerVisual.Trend
    let isCompact: Bool
    @ScaledMetric(relativeTo: .title) private var midSize = 30.0

    private static let regularPlotHeight: CGFloat = 96
    private static let amountTextHeight: CGFloat = 14
    private static let columnSpacing: CGFloat = 2
    /// Room above the tallest bar: the figure and the stack's two gaps. Any less and a bar with a figure
    /// is pushed below the baseline, out of scale with its neighbours.
    private static let amountHeight = amountTextHeight + 2 * columnSpacing
    private static let maximumBarWidth: CGFloat = 28

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                CardHeading(title: trend.title, scope: trend.scope)
                Text(trend.headline)
                    .font(.system(size: midSize, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(Color("ReservoirTextPrimary"))
                Text(trend.sub)
                    .font(.callout)
                    .foregroundStyle(Color("ReservoirTextSecondary"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(Array(trend.bars.enumerated()), id: \.offset) { index, bar in
                        column(index: index, bar: bar)
                    }
                }
                if let caption = trend.caption {
                    Text(caption)
                        .font(.footnote)
                        .foregroundStyle(Color("ReservoirTextSecondary"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    /// With many bars a figure would sit on its neighbours' bars, so figures go in a row above the
    /// tallest bar instead of over their own.
    private var pinsAmounts: Bool { trend.bars.count > 12 }

    /// The figure for one month, or nothing when it is not shown. An overlay, so a figure wider than
    /// its column never changes the column's width.
    @ViewBuilder
    private func amount(_ bar: AnswerVisual.Trend.Bar, index: Int) -> some View {
        if trend.showsAmount(at: index, isCompact: isCompact) {
            Color.clear
                .frame(height: Self.amountTextHeight)
                .overlay(alignment: edge(index)) {
                    Text(bar.amountText)
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(Color("ReservoirTextPrimary"))
                        .lineLimit(1)
                        .fixedSize()
                }
        }
    }

    /// Where a text wider than its column sits: centred, except at the two ends of a crowded chart,
    /// where it is kept inside the card.
    private func edge(_ index: Int) -> Alignment {
        guard trend.bars.count > 6 else { return .center }
        if index == 0 { return .leading }
        return index == trend.bars.count - 1 ? .trailing : .center
    }

    /// About 96 pt; lower when a scope line or larger text takes room, so the card with its buttons stays
    /// inside Siri's 340 pt guide.
    private var plotHeight: CGFloat {
        Self.regularPlotHeight - (trend.scope != nil ? 16 : 0) - (isCompact ? 4 : 0)
    }

    /// One month: the amount (when shown) over the bar, the baseline, then the month label.
    private func column(index: Int, bar: AnswerVisual.Trend.Bar) -> some View {
        let barSpace = plotHeight - Self.amountHeight
        return VStack(spacing: 0) {
            VStack(spacing: Self.columnSpacing) {
                if pinsAmounts {
                    amount(bar, index: index)
                }
                Spacer(minLength: 0)
                if !pinsAmounts {
                    amount(bar, index: index)
                }
                UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                    .fill(Color("ReservoirAccent").opacity(bar.isSoFar ? 0.45 : 1))
                    .frame(maxWidth: Self.maximumBarWidth)
                    .frame(height: max(barSpace * bar.fraction, 0))
                    .padding(.horizontal, 2)
            }
            .frame(height: plotHeight)
            Rectangle().fill(Color("ReservoirTextMuted")).frame(height: 1)
            Color.clear
                .frame(height: 16)
                .overlay(alignment: edge(index)) {
                    if trend.showsLabel(at: index) {
                        Text(bar.label)
                            .font(.caption2)
                            .foregroundStyle(Color("ReservoirTextSecondary"))
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(bar.name), \(bar.amountText)")
    }
}
