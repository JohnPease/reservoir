import Foundation

/// What the on-device model produced for a spending question: a plain mirror of the `@Generable`
/// form (`QuerySpec`), before Swift has checked or resolved anything. Nothing here is a date or a
/// figure the model computed; periods are named ("last month", "October") and `QueryValidator`
/// turns them into concrete date ranges.
struct RawQuery: Equatable, Sendable {
    enum Intent: String, CaseIterable, Sendable {
        case total, breakdown, compare, transactions, lastPurchase, dayPattern, budget, unsupported
    }

    enum Metric: String, CaseIterable, Sendable {
        case sum, count, average, largest, smallest
    }

    enum PeriodKind: String, CaseIterable, Sendable {
        case thisMonth, monthsAgo, namedMonth, today, yesterday, namedDay, weekdayAgo
        case thisWeek, lastWeek, lastNDays, sinceMonthStart
        /// The current month and the ones before it, `nMonths` in all. Never offered to the model:
        /// the range is read from the question's words in Swift (`QuestionGrounding.lastNMonths`).
        case lastNMonths

        /// The kinds the model's form may name.
        static var modelValues: [String] { allCases.filter { $0 != .lastNMonths }.map(\.rawValue) }
    }

    /// A named period. Which numbers matter depends on `kind`: `monthsAgo` (0-23) for `.monthsAgo`,
    /// `month` (1-12) for `.namedMonth`, `month` and `day` (1-31) for `.namedDay`, `weekday`
    /// (1 = Sunday ... 7 = Saturday) for `.weekdayAgo`, `nDays` (1-90) for `.lastNDays`, `nMonths`
    /// (2-24) for `.lastNMonths`.
    struct Period: Equatable, Sendable {
        var kind: PeriodKind
        var monthsAgo: Int?
        var month: Int?
        var day: Int?
        var weekday: Int?
        var nDays: Int?
        var nMonths: Int?

        init(
            _ kind: PeriodKind, monthsAgo: Int? = nil, month: Int? = nil, day: Int? = nil,
            weekday: Int? = nil, nDays: Int? = nil, nMonths: Int? = nil
        ) {
            self.kind = kind
            self.monthsAgo = monthsAgo
            self.month = month
            self.day = day
            self.weekday = weekday
            self.nDays = nDays
            self.nMonths = nMonths
        }
    }

    enum Dimension: String, CaseIterable, Sendable {
        case category, detailedCategory, merchant, account, fixedVariable
        case day, weekday, dayOfMonth, weekOfMonth, monthHalf, month
    }

    enum FixedVariable: String, CaseIterable, Sendable {
        case fixed, variable
    }

    enum Sort: String, CaseIterable, Sendable {
        case largestFirst, newestFirst, oldestFirst
    }

    var intent: Intent
    var metric: Metric?
    var period: Period?
    var comparePeriod: Period?
    /// Up to two dimensions; `QueryValidator` drops ones that do not fit the intent.
    var groupBy: [Dimension]
    var merchantText: String?
    var categoryText: String?
    var accountText: String?
    var fixedVariable: FixedVariable?
    /// Dollar amounts the model read from the question ("that $84 charge").
    var approximateAmount: Double?
    var minAmount: Double?
    var maxAmount: Double?
    var pendingOnly: Bool?
    var manualOnly: Bool?
    var limit: Int?
    var sort: Sort?

    init(
        intent: Intent,
        metric: Metric? = nil,
        period: Period? = nil,
        comparePeriod: Period? = nil,
        groupBy: [Dimension] = [],
        merchantText: String? = nil,
        categoryText: String? = nil,
        accountText: String? = nil,
        fixedVariable: FixedVariable? = nil,
        approximateAmount: Double? = nil,
        minAmount: Double? = nil,
        maxAmount: Double? = nil,
        pendingOnly: Bool? = nil,
        manualOnly: Bool? = nil,
        limit: Int? = nil,
        sort: Sort? = nil
    ) {
        self.intent = intent
        self.metric = metric
        self.period = period
        self.comparePeriod = comparePeriod
        self.groupBy = groupBy
        self.merchantText = merchantText
        self.categoryText = categoryText
        self.accountText = accountText
        self.fixedVariable = fixedVariable
        self.approximateAmount = approximateAmount
        self.minAmount = minAmount
        self.maxAmount = maxAmount
        self.pendingOnly = pendingOnly
        self.manualOnly = manualOnly
        self.limit = limit
        self.sort = sort
    }
}

extension CaseIterable where Self: RawRepresentable, RawValue == String {
    /// Every case's raw value, for form fields that list the allowed words.
    static var rawValues: [String] { allCases.map(\.rawValue) }
}
