import SwiftUI

/// The month page of the Today budget hero (reservoir-kjk): what is left of this month's budget
/// printed inside a droplet drawn like the daily one, with a dashed line where the water should be
/// by the end of today. Figures come from `MonthDropletCalculator`.
struct MonthDropletHeroView: View {
    let month: MonthDropletCalculator.Month

    var body: some View {
        VStack(spacing: 8) {
            Text("\(month.monthName) budget")
                .font(.headline)
                .foregroundStyle(Color("ReservoirTextPrimary"))
            DropletGaugeView(
                displayFill: month.displayFill,
                isOver: month.isOver,
                fill: month.fill,
                amount: month.left,
                caption: month.isOver ? "over this month" : "left this month",
                markerFill: month.showsPace ? month.paceFill : nil,
                amountIdentifier: "today.monthHero.amount"
            )
            Text(MonthDropletCalculator.subtext(month, calendar: .current))
                .font(.subheadline)
                .foregroundStyle(Color("ReservoirTextSecondary"))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.monthHero")
    }
}

/// Spent this month / left this month, under the month droplet.
struct MonthStatRow: View {
    let month: MonthDropletCalculator.Month

    var body: some View {
        HStack(spacing: 16) {
            StatCard(title: "Spent this month", amount: month.spent, isOverLimit: false)
            StatCard(title: "Left this month", amount: month.left, isOverLimit: month.isOver)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.monthHero.stats")
    }
}
