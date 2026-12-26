import SwiftUI

// The drawn bodies of the answer cards, one per `AnswerVisual`. Presentation only: text and bar
// lengths come ready from `AnswerVisualBuilder`. Sizes follow the approved mockup (1 px = 1 pt).

/// The title, and the one-line scope under it ("Whole Foods, Pending") when the answer is narrowed.
@available(iOS 27.0, *)
private struct CardHeading: View {
    let title: String
    let scope: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color("ReservoirTextSecondary"))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if let scope {
                Text(scope)
                    .font(.subheadline)
                    .foregroundStyle(Color("ReservoirTextSecondary"))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A horizontal bar: a track, a fill and an optional tick, all fractions of the width.
@available(iOS 27.0, *)
private struct MeterBar: View {
    var fill: Double
    var fillColor = "ReservoirAccent"
    /// How much of the width the track covers; the rest is empty.
    var trackWidth = 1.0
    var showsTrack = true
    var tick: Double?
    var height: CGFloat = 12

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                if showsTrack {
                    Capsule().fill(Color("ReservoirDropletTrack"))
                        .frame(width: width * trackWidth, height: height)
                }
                Capsule().fill(Color(fillColor))
                    .frame(width: max(width * fill, fill > 0 ? height / 2 : 0), height: height)
                if let tick, tick > 0 {
                    Rectangle().fill(Color("ReservoirTextPrimary"))
                        .frame(width: 2, height: height + 8)
                        .offset(x: min(max(width * tick - 1, 0), width - 2))
                }
            }
            .frame(height: height)
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

// MARK: - Total

@available(iOS 27.0, *)
struct TotalCardBody: View {
    let total: AnswerVisual.Total
    @ScaledMetric(relativeTo: .largeTitle) private var bigSize = 42.0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                CardHeading(title: total.title, scope: total.scope)
                Text(total.big)
                    .font(.system(size: bigSize, weight: .bold))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .foregroundStyle(Color("ReservoirTextPrimary"))
                Text(total.sub)
                    .font(.callout)
                    .foregroundStyle(Color("ReservoirTextSecondary"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .accessibilityElement(children: .combine)
            if let bar = total.bar {
                VStack(alignment: .leading, spacing: 8) {
                    MeterBar(fill: bar.fill, trackWidth: bar.trackWidth, tick: bar.tick)
                    HStack(spacing: 8) {
                        Text(bar.leftText).lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 8)
                        Text(bar.rightText).monospacedDigit().lineLimit(1).fixedSize()
                    }
                    .font(.footnote)
                    .foregroundStyle(Color("ReservoirTextSecondary"))
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

// MARK: - Breakdown

@available(iOS 27.0, *)
struct BreakdownCardBody: View {
    let breakdown: AnswerVisual.Breakdown
    let isCompact: Bool
    @ScaledMetric(relativeTo: .title) private var midSize = 30.0

    private var rows: [AnswerVisual.Breakdown.Row] {
        breakdown.rows(limit: AnswerVisual.rowLimit(regular: 5, compact: 4, isCompact: isCompact, hasScope: breakdown.scope != nil))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                CardHeading(title: breakdown.title, scope: breakdown.scope)
                Spacer(minLength: 8)
                Text(breakdown.totalText)
                    .font(.system(size: midSize, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(Color("ReservoirTextPrimary"))
            }
            VStack(spacing: 9) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    VStack(spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(row.name).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(row.amountText).fontWeight(.semibold).monospacedDigit().lineLimit(1).fixedSize()
                            Text(row.share)
                                .font(.subheadline)
                                .foregroundStyle(Color("ReservoirTextSecondary"))
                                .monospacedDigit()
                                .lineLimit(1)
                                .fixedSize()
                                .frame(minWidth: 44, alignment: .trailing)
                        }
                        .font(.callout)
                        .foregroundStyle(Color("ReservoirTextPrimary"))
                        MeterBar(
                            fill: row.fraction, fillColor: row.isRest ? "ReservoirTextMuted" : "ReservoirAccent",
                            showsTrack: false, height: 7
                        )
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(rowLabel(row))
                }
            }
        }
    }

    private func rowLabel(_ row: AnswerVisual.Breakdown.Row) -> String {
        row.share.isEmpty ? "\(row.name), \(row.amountText)" : "\(row.name), \(row.amountText), \(row.share.replacingOccurrences(of: "%", with: " percent"))"
    }
}

// MARK: - Comparison

@available(iOS 27.0, *)
struct ComparisonCardBody: View {
    let comparison: AnswerVisual.Comparison
    let isCompact: Bool
    @ScaledMetric(relativeTo: .title) private var midSize = 30.0

    private var movers: [AnswerVisual.Comparison.Mover] {
        comparison.movers(limit: AnswerVisual.rowLimit(
            regular: AnswerVisual.Comparison.maximumMovers, compact: 2, isCompact: isCompact, hasScope: comparison.scope != nil
        ))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                CardHeading(title: comparison.title, scope: comparison.scope)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(comparison.headline)
                        .font(.system(size: midSize, weight: .bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(Color("ReservoirTextPrimary"))
                    if let percent = comparison.percent {
                        Text(percent)
                            .font(.callout)
                            .foregroundStyle(Color("ReservoirTextSecondary"))
                            .lineLimit(1)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            VStack(spacing: 9) {
                monthRow(comparison.current, color: "ReservoirAccent")
                monthRow(comparison.previous, color: "ReservoirTextMuted")
            }
            if !movers.isEmpty {
                VStack(spacing: 9) {
                    ForEach(Array(movers.enumerated()), id: \.offset) { _, mover in
                        HStack(spacing: 8) {
                            Text(mover.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            DivergingBar(fraction: mover.fraction, isUp: mover.isUp).frame(width: 70, height: 10)
                            // Every row's amount, hidden, so the column is as wide as the widest one.
                            ZStack(alignment: .trailing) {
                                ForEach(Array(movers.enumerated()), id: \.offset) { _, other in
                                    Text(other.changeText).hidden()
                                }
                                Text(mover.changeText)
                            }
                            .fontWeight(.semibold).monospacedDigit().lineLimit(1).fixedSize()
                        }
                        .font(.callout)
                        .foregroundStyle(Color("ReservoirTextPrimary"))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(mover.name), \(mover.isUp ? "up" : "down") \(mover.changeText.dropFirst())")
                    }
                }
            }
        }
    }

    private func monthRow(_ month: AnswerVisual.Comparison.Month, color: String) -> some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(month.name).lineLimit(1)
                Spacer(minLength: 8)
                Text(month.amountText).fontWeight(.semibold).monospacedDigit().lineLimit(1).fixedSize()
            }
            .font(.callout)
            .foregroundStyle(Color("ReservoirTextPrimary"))
            MeterBar(fill: month.fraction, fillColor: color, showsTrack: false, height: 7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(month.name), \(month.amountText)")
    }
}

/// A bar that grows left from a centre line for a drop in spending and right (in the deficit colour)
/// for a rise; `fraction` is of the half-width.
@available(iOS 27.0, *)
private struct DivergingBar: View {
    let fraction: Double
    let isUp: Bool

    var body: some View {
        GeometryReader { proxy in
            let half = proxy.size.width / 2
            let length = half * fraction
            Color.clear
                .overlay {
                    Rectangle().fill(Color("ReservoirTextMuted"))
                        .frame(width: 1, height: proxy.size.height + 8)
                }
                .overlay(alignment: .leading) {
                    if isUp {
                        UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4)
                            .fill(Color("ReservoirDropletDeficit"))
                            .frame(width: length)
                            .offset(x: half)
                    } else {
                        UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 4)
                            .fill(Color("ReservoirAccent"))
                            .frame(width: length)
                            .offset(x: half - length)
                    }
                }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Purchases

@available(iOS 27.0, *)
struct PurchasesCardBody: View {
    let purchases: AnswerVisual.Purchases
    let isCompact: Bool

    private var limit: Int {
        AnswerVisual.rowLimit(regular: 5, compact: 4, isCompact: isCompact, hasScope: purchases.scope != nil)
    }

    var body: some View {
        let lines = purchases.lines(limit: limit)
        VStack(alignment: .leading, spacing: 14) {
            CardHeading(title: purchases.title, scope: purchases.scope)
            VStack(spacing: 9) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    VStack(spacing: 9) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(line.merchant).lineLimit(1).truncationMode(.tail)
                            if line.isPending { PendingTag() }
                            Spacer(minLength: 4)
                            Text(line.dateText).font(.subheadline).foregroundStyle(Color("ReservoirTextSecondary")).lineLimit(1).fixedSize()
                            Text(line.amountText).fontWeight(.semibold).monospacedDigit().lineLimit(1).fixedSize()
                        }
                        .font(.callout)
                        .foregroundStyle(Color("ReservoirTextPrimary"))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(label(line))
                        if index < lines.count - 1 {
                            Rectangle().fill(Color("ReservoirTextMuted").opacity(0.3)).frame(height: 1).accessibilityHidden(true)
                        }
                    }
                }
            }
            if let footer = purchases.footer(limit: limit) {
                Text(footer)
                    .font(.callout)
                    .foregroundStyle(Color("ReservoirTextSecondary"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }

    private func label(_ line: AnswerVisual.Purchases.Line) -> String {
        "\(line.merchant), \(line.dateText), \(line.amountText)" + (line.isPending ? ", pending" : "")
    }
}
