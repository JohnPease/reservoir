import SwiftUI

/// The screens an `AppRoute` pushes on Today: the categories for a month, or a list of charges.
struct RouteDestination: View {
    let route: AppRoute
    let calendar: Calendar

    var body: some View {
        switch route {
        case .categories(let month):
            CategoryBreakdownView(initialMonth: month.start(calendar: calendar))
        case .charges(let month, let scope):
            RouteChargesView(month: month.start(calendar: calendar) ?? .now, scope: scope)
        case .today, .budgetMonth:
            EmptyView()
        }
    }
}

/// A month's charges for an answer card: all of them, one merchant's, or one category's, titled by
/// what they are.
struct RouteChargesView: View {
    let month: Date
    let scope: AppRoute.ChargesScope

    var body: some View {
        switch scope {
        case .all:
            CategoryChargesView(title: "All charges", category: nil, allCategories: true, month: month)
        case .merchant(let name):
            CategoryChargesView(title: name, category: nil, merchant: name, allCategories: true, month: month)
        case .category(let primary, let detailed):
            if let detailed {
                // A detailed label identifies its charges whatever the primary category says.
                CategoryChargesView(
                    title: CategorySpendCalculator.displayName(forDetailed: detailed, in: primary),
                    category: primary, detailed: .some(detailed), allCategories: true, month: month
                )
            } else {
                CategoryChargesView(title: CategorySpendCalculator.displayName(for: primary), category: primary, month: month)
            }
        }
    }
}
