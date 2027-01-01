import Foundation

/// A validated question: concrete date ranges, real names, and a record of everything the
/// validator had to adjust. Produced only by `QueryValidator`.
struct QueryRequest: Equatable, Sendable {
    var intent: RawQuery.Intent
    var metric: RawQuery.Metric
    var period: ResolvedPeriod
    /// What the period is compared with (only for `.compare`).
    var comparePeriod: ResolvedPeriod?
    var groupBy: [RawQuery.Dimension]
    var filters: ResolvedFilters
    /// How many groups or transactions to list, 1-10.
    var limit: Int
    var sort: RawQuery.Sort
    var clamps: [Clamp]
}

/// A period as a half-open date range, plus what is needed to say it aloud.
struct ResolvedPeriod: Equatable, Sendable {
    /// The period as the user named it, so it can be phrased ("last week", "so far this month").
    var kind: RawQuery.PeriodKind
    var start: Date
    /// Exclusive.
    var end: Date
    /// True when `now` falls inside the period, so its figures are so-far figures.
    var isInProgress: Bool
    /// True for the same-days slice of an earlier month or week used to compare with a period in
    /// progress ("same days of November").
    var isSameDaysSlice: Bool = false
    var isEmpty: Bool { start >= end }
}

/// The names and flags a question narrows the data by, with the real names they matched.
struct ResolvedFilters: Equatable, Sendable {
    struct CategoryMatch: Hashable, Sendable {
        var name: String
        /// Plaid primary category; nil matches uncategorized spend (or, with `detailed`, is unused).
        var primary: String?
        /// Set when the match is a detailed label such as `FOOD_AND_DRINK_COFFEE`.
        var detailed: String?
    }

    var merchants: [String] = []
    var merchantMatch: NameMatcher.Kind?
    var categories: [CategoryMatch] = []
    var categoryMatch: NameMatcher.Kind?
    var accountIDs: [String] = []
    /// One label per matched account, such as "Chase Sapphire ending 1234".
    var accountNames: [String] = []
    /// The bank when several matched accounts share it, so they can be spoken as one group.
    var accountInstitution: String?
    var accountMatch: NameMatcher.Kind?
    var fixedVariable: RawQuery.FixedVariable?
    var approximateAmount: Decimal?
    var minAmount: Decimal?
    var maxAmount: Decimal?
    var pendingOnly = false
    var manualOnly = false

    /// True when nothing narrows the data.
    var isEmpty: Bool {
        merchants.isEmpty && categories.isEmpty && accountIDs.isEmpty && fixedVariable == nil
            && approximateAmount == nil && minAmount == nil && maxAmount == nil && !pendingOnly && !manualOnly
    }
}

/// Something the validator changed to make a question answerable. Each can be said aloud.
enum Clamp: Equatable, Sendable {
    /// No period was given; this month was assumed.
    case periodDefaulted
    /// The period began before the oldest transaction, so it starts at `Date`.
    case startedAtEarliestData(Date)
    /// The period reached back past the 24-month window.
    case limitedTo24Months
    /// The period began before the 24-month window, so it counts from `Date`, the window's first day.
    case startedAtWindow(Date)
    /// The month offset or day count was outside its range and was moved to the nearest edge.
    case numberLimited
    case amountRangeSwapped
    case limitChanged(from: Int, to: Int)
    /// A grouping that does not fit the question was dropped.
    case groupByDropped
    /// No grouping was given for a breakdown or comparison, so categories were used.
    case groupByDefaulted
    /// The model put a business name where a type of spending belongs (or the reverse); the other
    /// kind of name matched, so that was used.
    case nameKindSwapped
    /// No merchant is called what was asked, but one whose name is inside it is; the answer is for that one.
    case nameBroadened(asked: String, used: String)
}

enum QueryRejection: Error, Equatable, Sendable {
    /// The question is not about spending or the budget.
    case unsupportedQuestion
    case futurePeriod
    case impossibleDate
    /// `text` is what the user said; it is spoken back but never logged.
    case nameNotFound(NameKind, text: String)
    /// A stretch of time the question states but Reservoir cannot read (a range, a quarter, a holiday).
    case unsupportedPeriod
    /// The period ended before the first transaction; `Date` is where the data starts.
    case beforeData(Date)
    /// The earlier period of a comparison starts before the data does.
    case comparisonBeforeData(Date)
    /// The period ended before the 24-month window; `Date` is where the window starts.
    case beforeWindow(Date)
    /// A budget question about anything but this month's overall budget.
    case budgetScope
    /// The question states an amount, or amounts, that could not be placed.
    case unclearAmount
    /// The question leaves something out ("excluding rent"), which a total cannot do.
    case exclusion
    /// A well-formed question that cannot be run yet, found before it is run (two names to compare).
    case notYetSupported

    enum NameKind: String, Sendable {
        case merchant, category, account
    }

    /// The rejection without what it carries, for logs and the harness: never a name or a date.
    enum Kind: String, CaseIterable, Sendable {
        case unsupportedQuestion, futurePeriod, impossibleDate, nameNotFound, unsupportedPeriod
        case beforeData, comparisonBeforeData, beforeWindow, budgetScope, unclearAmount, exclusion, notYetSupported
    }

    var kind: Kind {
        switch self {
        case .unsupportedQuestion: .unsupportedQuestion
        case .futurePeriod: .futurePeriod
        case .impossibleDate: .impossibleDate
        case .nameNotFound: .nameNotFound
        case .unsupportedPeriod: .unsupportedPeriod
        case .beforeData: .beforeData
        case .comparisonBeforeData: .comparisonBeforeData
        case .beforeWindow: .beforeWindow
        case .budgetScope: .budgetScope
        case .unclearAmount: .unclearAmount
        case .exclusion: .exclusion
        case .notYetSupported: .notYetSupported
        }
    }
}

enum QueryValidation: Equatable, Sendable {
    case valid(QueryRequest)
    case rejected(QueryRejection)
}
