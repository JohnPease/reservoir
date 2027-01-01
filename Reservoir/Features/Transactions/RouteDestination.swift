import SwiftUI

/// The screens an `AppRoute` pushes on Today: the categories for a month, or a list of charges.
struct RouteDestination: View {
    let route: AppRoute
    let calendar: Calendar

    var body: some View {
        switch route {
        case .categories(let month):
            CategoryBreakdownView(initialMonth: month.start(calendar: calendar))
        case .charges(let month, let from, let scope):
            RouteChargesView(month: month.start(calendar: calendar) ?? .now, firstMonth: from?.start(calendar: calendar), scope: scope)
        case .today, .budgetMonth:
            EmptyView()
        }
    }
}

/// The charges for an answer card: a month's, or a range of months', for all of them, one merchant's,
/// or one category's, titled by what they are.
struct RouteChargesView: View {
    /// The last month, as its first day.
    let month: Date
    /// The first month of a range, as its first day; nil for `month` alone.
    var firstMonth: Date?
    let scope: AppRoute.ChargesScope

    var body: some View {
        let selection = TransactionsScreenCalculator.selection(for: scope)
        CategoryChargesView(
            title: title, category: selection.category, detailed: selection.detailed, merchant: selection.merchant,
            allCategories: selection.allCategories, month: month, firstMonth: firstMonth
        )
    }

    private var title: String {
        switch scope {
        case .all: "All charges"
        case .merchant(let name): name
        case .category(let primary, let detailed):
            detailed.map { CategorySpendCalculator.displayName(forDetailed: $0, in: primary) } ?? CategorySpendCalculator.displayName(for: primary)
        }
    }
}
