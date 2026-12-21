import SwiftUI

/// The budget hero (reservoir-wrx): the amount left to spend today printed inside a large
/// droplet, with the water rising behind it. Replaces the small gauge beside the number for the
/// budget; the identifiers are the budget hero's, so the same tests find it. The number is the
/// remaining amount, which the savings hero does not show, so the stat row below it still carries
/// "Spent today" and "Remaining".
struct DropletHeroView: View {
    let summary: TodayScreenCalculator.Summary
    var title: String?
    var identifiers: HeroIdentifiers = .budget

    private var isOver: Bool { summary.remaining < 0 }
    /// Over the limit nothing is left, so the drop is empty; the number says how far over.
    private var fill: Double { DayStepsCalculator.fill(level: summary.remaining, limit: summary.limit) }

    var body: some View {
        VStack(spacing: 8) {
            if let title {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Color("ReservoirTextPrimary"))
            }
            DropletGaugeView(
                isOver: isOver,
                fill: fill,
                amount: summary.remaining,
                caption: isOver ? "over today" : "left to spend",
                amountIdentifier: identifiers.amount
            )

            Text("of \(CurrencyFormatting.usd(summary.limit)) · \(CurrencyFormatting.usd(summary.dailyBase)) base + \(CurrencyFormatting.usd(summary.carriedForward)) carried")
                .font(.subheadline)
                .foregroundStyle(Color("ReservoirTextSecondary"))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        // .contain so the container stays queryable as its own element, as HeroSection does.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifiers.container)
    }
}
