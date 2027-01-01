import SwiftData
import SwiftUI

/// The charges behind one category row for one month (reservoir-473), read-only. `detailed`
/// narrows it to one Plaid detailed label; `.none` means the whole category. With a `firstMonth`
/// it lists every month from there to `month`: the range and its count first, then a section per month.
struct CategoryChargesView: View {
    let title: String
    let category: String?
    var detailed: String?? = nil
    var merchant: String? = nil
    /// Every charge in the month, whatever its category (`category` is then ignored).
    var allCategories = false
    /// The last month, as its first day.
    let month: Date
    /// The first month of a range, as its first day; nil lists `month` alone.
    var firstMonth: Date?
    /// Shown inside another screen (the wide ledger spread), so it adds no navigation title.
    var isEmbedded = false

    @Query private var transactions: [SpendTransaction]
    @Environment(TodayClock.self) private var todayClock

    var body: some View {
        let calendar = Calendar.current
        let interval = TransactionsScreenCalculator.interval(from: firstMonth, through: month, calendar: calendar)
        let charges = TransactionsScreenCalculator.charges(transactions, category: category, detailed: detailed, merchant: merchant, allCategories: allCategories, in: interval)
        let outliers = CategorySpendCalculator.outliers(in: transactions, now: todayClock.referenceDate)
        List {
            if charges.isEmpty {
                Text(TransactionsScreenCalculator.emptyText(from: firstMonth, through: month, calendar: calendar))
                    .foregroundStyle(.secondary)
            } else {
                if firstMonth != nil { Section { rangeRow(charges, calendar: calendar) } }
                ForEach(TransactionsScreenCalculator.groupedByMonth(charges, calendar: calendar)) { section in
                    Section {
                        ForEach(section.transactions, id: \.persistentModelID) { transaction in
                            TransactionRowView(transaction: transaction, showDate: true, usualAmount: outliers[transaction.persistentModelID])
                                .listRowBackground(Color("ReservoirBackground"))
                        }
                    } header: {
                        Text(section.month.formatted(.dateTime.month(.wide).year()))
                    } footer: {
                        Text(TransactionsScreenCalculator.summary(count: section.count, total: section.total))
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color("ReservoirBackground"))
        .modifier(ChargesTitle(title: title, isEmbedded: isEmbedded))
        .accessibilityIdentifier("categories.charges")
    }

    /// The range and the count and total for all of it, so it can be checked against the answer card.
    private func rangeRow(_ charges: [SpendTransaction], calendar: Calendar) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(TransactionsScreenCalculator.periodTitle(from: firstMonth, through: month, calendar: calendar))
                .font(.headline)
            Text(TransactionsScreenCalculator.summary(count: charges.count, total: charges.reduce(Decimal(0)) { $0 + $1.amount }))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("categories.range")
        .listRowBackground(Color("ReservoirBackground"))
    }
}

private struct ChargesTitle: ViewModifier {
    let title: String
    let isEmbedded: Bool

    func body(content: Content) -> some View {
        if isEmbedded {
            content
        } else {
            content.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        }
    }
}
