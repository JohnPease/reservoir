import SwiftUI

/// Today's entry to "Spending by category" (reservoir-hnt): this month's biggest category and
/// the month's total (plus a "higher than usual" line when one applies), tapping opens the full breakdown. Hidden until the month has categorized spend (manual entries have none).
struct CategorySummaryCard: View {
    let transactions: [SpendTransaction]
    let referenceDate: Date
    var calendar: Calendar = .current

    var body: some View {
        let entries = transactions.map(CategorySpendCalculator.Entry.init)
        let summary = CategorySpendCalculator.month(containing: referenceDate, entries: entries, now: referenceDate)
        let callout = CategorySpendCalculator.callouts(month: referenceDate, entries: entries, now: referenceDate).first
        if let top = summary.rows.first(where: { $0.category != nil && $0.amount > 0 }) {
            NavigationLink(value: AppRoute.categories(month: .init(containing: referenceDate, calendar: calendar))) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Spending by category · \(referenceDate.formatted(.dateTime.month(.wide)))")
                            .font(.caption)
                            .foregroundStyle(Color("ReservoirTextSecondary"))
                        Text("\(top.name) \(top.amount.wholeDollarText)")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Color("ReservoirTextPrimary"))
                        Text("of \(summary.total.wholeDollarText) this month")
                            .font(.caption)
                            .foregroundStyle(Color("ReservoirTextSecondary"))
                        if let callout {
                            // reservoir-qj2: only when a category is well above its usual.
                            Text(callout.text)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color("ReservoirDeficit"))
                                .padding(.top, 2)
                                .accessibilityIdentifier("today.categoryCallout")
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color("ReservoirTextMuted"))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .reservoirCardBackground(Color("ReservoirSurface"))
            }
            .buttonStyle(.plain)
            // .contain, not .combine, so the callout stays reachable by its own identifier.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("today.categoryCard")
        }
    }
}
