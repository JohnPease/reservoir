import SwiftUI

/// Today's budget as a sliced droplet (reservoir-wrx): the whole drop is today's limit, the water
/// is what is left to spend, and above the water each purchase is a faint band at the height it
/// took. A dashed line marks the daily base, so what sits above it is carried-forward money. Used
/// where the screen is wide and short (landscape on either display). Figures come from
/// `DayStepsCalculator`; the hero and stat identifiers are the budget hero's, so the same tests
/// find both. The drawing is `SlicedDropView`, shared with the month tank (reservoir-kjk).
struct TodayTankView: View {
    let summary: TodayScreenCalculator.Summary
    let day: DayStepsCalculator.Day

    private var isOver: Bool { day.remaining < 0 }

    /// The dashed daily-base line, only when carried-forward money lifts the limit above it.
    private var baseMarker: SlicedDropView.Marker? {
        guard day.limit > summary.dailyBase, summary.dailyBase > 0 else { return nil }
        return SlicedDropView.Marker(level: summary.dailyBase, label: "base")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(BudgetHeroCardView.title)
                .font(.headline)
                .foregroundStyle(Color("ReservoirTextPrimary"))
            HStack(alignment: .center, spacing: 12) {
                SlicedDropView(
                    scale: day.limit,
                    level: day.remaining,
                    slices: DayStepsCalculator.slices(for: day),
                    isOver: isOver,
                    marker: baseMarker
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(isOver ? "Over today" : "Left to spend today")
                        .font(.caption)
                        .foregroundStyle(isOver ? Color("ReservoirDeficit") : Color("ReservoirTextSecondary"))
                    Text(abs(day.remaining), format: .currency(code: "USD"))
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(isOver ? Color("ReservoirDeficit") : Color("ReservoirTextPrimary"))
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .accessibilityIdentifier("today.tank.remaining")
                    Text("of \(CurrencyFormatting.usd(summary.limit))")
                        .font(.subheadline)
                        .foregroundStyle(Color("ReservoirTextSecondary"))
                }
            }
            Text("\(CurrencyFormatting.usd(summary.dailyBase)) base + \(CurrencyFormatting.usd(summary.carriedForward)) carried forward")
                .font(.subheadline)
                .foregroundStyle(Color("ReservoirTextSecondary"))
            DropStepsList(
                startTitle: "Start of day",
                start: day.limit,
                steps: day.steps,
                emptyText: "Nothing spent yet today.",
                identifier: "today.tank.steps"
            )
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .reservoirCardBackground()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.tank")
    }
}
