import Foundation

/// What `SpendingQueryExecutor` found, in figures only; `AnswerTemplates` turns it into words.
enum QueryResult: Equatable, Sendable {
    /// Nothing matched in the period.
    case empty
    /// A well-formed question the spike does not run yet.
    case notYetSupported(RawQuery.Intent)
    case total(TotalResult)
    case breakdown(BreakdownResult)
    /// Spending month by month over a range of months.
    case monthlyTrend(MonthlyTrend)
    case comparison(PeriodComparison)
    case transactions(TransactionsResult)
    case budget(BudgetFacts)
}

/// A named share of the spending: a category, a merchant, fixed or variable.
struct SpendingGroup: Equatable, Sendable {
    var name: String
    var amount: Decimal
    var count: Int
}

struct TotalResult: Equatable, Sendable {
    var amount: Decimal
    var count: Int
    var metric: RawQuery.Metric
}

struct BreakdownResult: Equatable, Sendable {
    var dimension: RawQuery.Dimension
    /// Largest first, at most `SpendingQueryExecutor.maximumGroups`.
    var groups: [SpendingGroup]
    /// Everything beyond the listed groups, summed; nil when all groups are listed.
    var everythingElse: SpendingGroup?
    var total: Decimal
}

struct PeriodComparison: Equatable, Sendable {
    struct Mover: Equatable, Sendable {
        var name: String
        var amount: Decimal
        var previousAmount: Decimal
        /// The merchant that moved the most inside this category, if any.
        var topMerchant: String?
        var change: Decimal { amount - previousAmount }
    }

    var total: Decimal
    var previousTotal: Decimal
    /// True when only the same days of the earlier month were counted.
    var comparesPartialMonth: Bool
    /// Biggest change first.
    var movers: [Mover]
}

struct TransactionsResult: Equatable, Sendable {
    struct Line: Equatable, Sendable {
        var merchant: String
        var amount: Decimal
        var date: Date
        var isPending: Bool
        var categoryName: String
    }

    /// At most the request's limit, in the requested order.
    var lines: [Line]
    /// How many transactions matched in all, and their total.
    var matchedCount: Int
    var matchedTotal: Decimal
}

/// Spending per calendar month over a `.lastNMonths` period. Each month's figure comes from
/// `CategorySpendCalculator.month`, the path the category screen uses.
struct MonthlyTrend: Equatable, Sendable {
    struct Month: Equatable, Sendable {
        var start: Date
        var amount: Decimal
        var count: Int
        /// The month is over and the data reaches back to its first day, so its figure can be compared.
        var isComplete: Bool
        var isInProgress: Bool
    }

    /// Oldest first; months with no matching spending are present with 0. Months that ended before the
    /// data begins are not here: no data is not the same as no spending.
    var months: [Month]
    var total: Decimal
    var count: Int

    /// The oldest month that can be compared.
    var firstComplete: Month? { months.first(where: \.isComplete) }

    /// The newest month that can be compared; nil unless there are two different complete months.
    var lastComplete: Month? {
        let complete = months.filter(\.isComplete)
        return complete.count >= 2 ? complete.last : nil
    }

    /// The month with the most spending, the latest on a tie; nil when none is above zero.
    var highest: Month? {
        months.filter { $0.amount > 0 }.reduce(nil as Month?) { best, month in
            guard let best else { return month }
            return month.amount >= best.amount ? month : best
        }
    }
}
