import Foundation

/// What `SpendingQueryExecutor` found, in figures only; `AnswerTemplates` turns it into words.
enum QueryResult: Equatable, Sendable {
    /// Nothing matched in the period.
    case empty
    /// A well-formed question the spike does not run yet.
    case notYetSupported(RawQuery.Intent)
    case total(TotalResult)
    case breakdown(BreakdownResult)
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
