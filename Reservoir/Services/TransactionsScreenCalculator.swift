import Foundation
import SwiftData

/// Business logic for the Transactions tab (adq.3): the All/Variable/Fixed filter and the
/// day-grouping the list renders as `Section`s. Kept out of `TransactionsView` per
/// STANDARDS.md §3 so the exact filtering/grouping/section-title rules are unit-testable
/// without driving SwiftUI.
enum TransactionsScreenCalculator {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case variable = "Variable"
        case fixed = "Fixed"

        var id: String { rawValue }
    }

    /// Which empty-list state the Transactions tab shows (reservoir-xle).
    enum EmptyStateKind: Equatable {
        /// A post-link import is in flight.
        case importing
        /// Plaid hasn't finished the first pull (post-link poll gave up, or a refresh found
        /// the item still not ready) — not an error; offers a Refresh button.
        case stillFetching
        /// Nothing imported, nothing pending: the plain "No transactions yet".
        case none
    }

    static func emptyStateKind(isInitialImport: Bool, isInitialDataPending: Bool) -> EmptyStateKind {
        if isInitialImport { return .importing }
        if isInitialDataPending { return .stillFetching }
        return .none
    }

    static func filtered(_ transactions: [SpendTransaction], by filter: Filter) -> [SpendTransaction] {
        switch filter {
        case .all:
            return transactions
        case .variable:
            return transactions.filter { $0.type == .variable }
        case .fixed:
            return transactions.filter { $0.type == .fixed }
        }
    }

    /// The category menu's selection (reservoir-473): every charge, one Plaid primary category,
    /// or charges with no category (manual entries and anything Plaid did not label).
    enum CategoryFilter: Hashable {
        case all
        case category(String)
        case uncategorized

        var title: String {
            switch self {
            case .all: return "All categories"
            case .category(let category): return CategorySpendCalculator.displayName(for: category)
            case .uncategorized: return CategorySpendCalculator.uncategorizedName
            }
        }
    }

    static func filtered(_ transactions: [SpendTransaction], by filter: Filter, category: CategoryFilter) -> [SpendTransaction] {
        let byType = filtered(transactions, by: filter)
        switch category {
        case .all: return byType
        case .category(let name): return byType.filter { $0.category == name }
        case .uncategorized: return byType.filter { $0.category == nil }
        }
    }

    /// The choices for the category menu: only categories that exist in `transactions`, by name,
    /// with "Uncategorized" last and only when some charge has none. Empty when nothing is
    /// categorized, so manual-only users never see the menu.
    static func categoryChoices(_ transactions: [SpendTransaction]) -> [CategoryFilter] {
        let names = Set(transactions.compactMap(\.category))
        guard !names.isEmpty else { return [] }
        var choices: [CategoryFilter] = [.all]
        choices += names
            .sorted { CategorySpendCalculator.displayName(for: $0) < CategorySpendCalculator.displayName(for: $1) }
            .map(CategoryFilter.category)
        if transactions.contains(where: { $0.category == nil }) { choices.append(.uncategorized) }
        return choices
    }

    /// The charges behind one category row (reservoir-473): `category` (nil = uncategorized),
    /// optionally narrowed to one detailed label and/or merchant, inside `interval`; newest first.
    /// With `allCategories` the category is not looked at at all (every charge, uncategorized
    /// included), which an answer card's "Open" uses for "all charges" and for one merchant.
    static func charges(
        _ transactions: [SpendTransaction],
        category: String?,
        detailed: String?? = nil,
        merchant: String? = nil,
        allCategories: Bool = false,
        in interval: DateInterval
    ) -> [SpendTransaction] {
        transactions
            .filter { transaction in
                guard allCategories || transaction.category == category, transaction.date >= interval.start, transaction.date < interval.end
                else { return false }
                if let merchant, CategorySpendCalculator.merchantKey(transaction.merchantName) != CategorySpendCalculator.merchantKey(merchant) {
                    return false
                }
                if let detailed { return transaction.categoryDetailed == detailed }
                return true
            }
            .sorted {
                $0.date != $1.date ? $0.date > $1.date : $0.createdAt > $1.createdAt
            }
    }

    /// One day's worth of transactions for the day-grouped list. `day` is the calendar
    /// start-of-day, used both as the section identity and as `sectionTitle`'s input.
    struct DaySection: Identifiable, Equatable {
        let day: Date
        let transactions: [SpendTransaction]
        var id: Date { day }

        static func == (lhs: DaySection, rhs: DaySection) -> Bool {
            lhs.day == rhs.day && lhs.transactions.map(\.persistentModelID) == rhs.transactions.map(\.persistentModelID)
        }
    }

    /// Groups `transactions` into day sections, preserving the incoming order both across
    /// sections (assumes `transactions` is already sorted date-descending, matching
    /// `TransactionsView`'s `@Query` sort) and within each section.
    static func groupedByDay(_ transactions: [SpendTransaction], calendar: Calendar = .current) -> [DaySection] {
        var order: [Date] = []
        var buckets: [Date: [SpendTransaction]] = [:]

        for transaction in transactions {
            let day = calendar.startOfDay(for: transaction.date)
            if buckets[day] == nil {
                buckets[day] = []
                order.append(day)
            }
            buckets[day]?.append(transaction)
        }

        return order.map { day in DaySection(day: day, transactions: buckets[day] ?? []) }
    }

    /// One calendar month's worth of charges for the range list: `month` is the first day of the
    /// month, used as the section identity and for its title.
    struct MonthSection: Identifiable, Equatable {
        let month: Date
        let transactions: [SpendTransaction]
        let total: Decimal
        var count: Int { transactions.count }
        var id: Date { month }

        static func == (lhs: MonthSection, rhs: MonthSection) -> Bool {
            lhs.month == rhs.month && lhs.transactions.map(\.persistentModelID) == rhs.transactions.map(\.persistentModelID)
        }
    }

    /// Groups `transactions` into month sections, only for months that have charges, in the incoming
    /// order (already newest first, as `charges` returns them).
    static func groupedByMonth(_ transactions: [SpendTransaction], calendar: Calendar = .current) -> [MonthSection] {
        var order: [Date] = []
        var buckets: [Date: [SpendTransaction]] = [:]
        for transaction in transactions {
            let month = calendar.dateInterval(of: .month, for: transaction.date)?.start ?? calendar.startOfDay(for: transaction.date)
            if buckets[month] == nil {
                buckets[month] = []
                order.append(month)
            }
            buckets[month]?.append(transaction)
        }
        return order.map { month in
            let group = buckets[month] ?? []
            return MonthSection(month: month, transactions: group, total: group.reduce(Decimal(0)) { $0 + $1.amount })
        }
    }

    /// From the start of `firstMonth` (or of `month` when there is none, or it is not earlier) to the
    /// end of `month`. Both are the first day of a month.
    static func interval(from firstMonth: Date?, through month: Date, calendar: Calendar = .current) -> DateInterval {
        let last = calendar.dateInterval(of: .month, for: month) ?? DateInterval(start: month, duration: 0)
        guard let firstMonth, firstMonth < month, let first = calendar.dateInterval(of: .month, for: firstMonth) else { return last }
        return DateInterval(start: first.start, end: last.end)
    }

    /// "January 2027", or "August 2026 to January 2027" for a range.
    static func periodTitle(from firstMonth: Date?, through month: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        func name(_ date: Date) -> String {
            date.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.wide).year())
        }
        guard let firstMonth, firstMonth < month else { return name(month) }
        return "\(name(firstMonth)) to \(name(month))"
    }

    /// What an empty list says, naming the period: "No charges in January 2027" or "No charges from
    /// August 2026 to January 2027".
    static func emptyText(from firstMonth: Date?, through month: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let title = periodTitle(from: firstMonth, through: month, calendar: calendar, locale: locale)
        return firstMonth.map { $0 < month } == true ? "No charges from \(title)" : "No charges in \(title)"
    }

    /// "12 charges, $345.67".
    static func summary(count: Int, total: Decimal) -> String {
        "\(count) \(count == 1 ? "charge" : "charges"), \(total.formatted(.currency(code: "USD")))"
    }

    /// `charges`' arguments for what a route's list is narrowed to.
    struct Selection {
        var category: String?
        var detailed: String?? = nil
        var merchant: String?
        var allCategories = false
    }

    static func selection(for scope: AppRoute.ChargesScope) -> Selection {
        switch scope {
        case .all:
            Selection(category: nil, allCategories: true)
        case .merchant(let name):
            Selection(category: nil, merchant: name, allCategories: true)
        case .category(let primary, let detailed):
            // A detailed label identifies its charges whatever the primary category says.
            detailed.map { Selection(category: primary, detailed: .some($0), allCategories: true) }
                ?? Selection(category: primary)
        }
    }

    /// The charges a route's list shows: those in `interval` that fit `scope`.
    static func charges(_ transactions: [SpendTransaction], scope: AppRoute.ChargesScope, in interval: DateInterval) -> [SpendTransaction] {
        let selection = selection(for: scope)
        return charges(
            transactions, category: selection.category, detailed: selection.detailed, merchant: selection.merchant,
            allCategories: selection.allCategories, in: interval
        )
    }

    /// "Today" / "Yesterday" / a full date, for a day section's header — `day` must
    /// already be a calendar start-of-day (as produced by `groupedByDay`).
    static func sectionTitle(for day: Date, referenceDate: Date, calendar: Calendar = .current) -> String {
        let today = calendar.startOfDay(for: referenceDate)
        if calendar.isDate(day, inSameDayAs: today) {
            return "Today"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), calendar.isDate(day, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        return day.formatted(.dateTime.month(.wide).day().year())
    }
}
