import SwiftUI

/// The month page of the sliced tank (reservoir-kjk): the whole drop is the month's budget, the
/// water is what is left of it, each band is one day's spend (latest day lowest), and the dashed
/// line is where the water should be by the end of today. Used in the landscape layout where the
/// daily tank is; figures come from `MonthDropletCalculator`.
struct MonthTankView: View {
    let month: MonthDropletCalculator.Month

    private var pace: SlicedDropView.Marker? {
        month.showsPace ? SlicedDropView.Marker(level: month.paceLevel, label: "pace") : nil
    }

    var body: some View {
        let day = month.day
        return VStack(alignment: .leading, spacing: 16) {
            Text("\(month.monthName) budget")
                .font(.headline)
                .foregroundStyle(Color("ReservoirTextPrimary"))
            HStack(alignment: .center, spacing: 12) {
                SlicedDropView(
                    scale: month.capacity,
                    level: month.left,
                    slices: DayStepsCalculator.slices(for: day),
                    isOver: month.isOver,
                    marker: pace
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(month.isOver ? "Over this month" : "Left this month")
                        .font(.caption)
                        .foregroundStyle(month.isOver ? Color("ReservoirDeficit") : Color("ReservoirTextSecondary"))
                    Text(abs(month.left), format: .currency(code: "USD"))
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(month.isOver ? Color("ReservoirDeficit") : Color("ReservoirTextPrimary"))
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .accessibilityIdentifier("today.monthTank.remaining")
                    Text("of \(CurrencyFormatting.usd(month.capacity))")
                        .font(.subheadline)
                        .foregroundStyle(Color("ReservoirTextSecondary"))
                }
            }
            Text(MonthDropletCalculator.subtext(month, calendar: .current))
                .font(.subheadline)
                .foregroundStyle(Color("ReservoirTextSecondary"))
            DropStepsList(
                startTitle: "Start of \(month.monthName)",
                start: month.startLevel,
                steps: day.steps,
                emptyText: "Nothing spent yet this month.",
                identifier: "today.monthTank.days"
            )
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .reservoirCardBackground()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.monthTank")
    }
}
