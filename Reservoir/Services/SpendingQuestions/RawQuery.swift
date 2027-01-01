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
        /// A whole calendar year (`year`), a day or weekday up to today, and the week holding a day.
        /// Never offered to the model either: `QuestionPeriod` reads them from the question's words.
        case wholeYear, sinceDay, sinceWeekday, weekOfDay

        /// The kinds only Swift may name, from the question's words.
        static let swiftOnly: Set<PeriodKind> = [.lastNMonths, .wholeYear, .sinceDay, .sinceWeekday, .weekOfDay]

        /// The kinds the model's form may name.
        static var modelValues: [String] { allCases.filter { !swiftOnly.contains($0) }.map(\.rawValue) }
    }

    /// A named period. Which numbers matter depends on `kind`: `monthsAgo` (0-23) for `.monthsAgo`,
    /// `month` (1-12) for `.namedMonth`, `month` and `day` (1-31) for `.namedDay`, `.sinceDay` and
    /// `.weekOfDay`, `weekday` (1 = Sunday ... 7 = Saturday) for `.weekdayAgo` and `.sinceWeekday`,
    /// `nDays` for `.lastNDays` (1-90 from the model's form, any number from the question's words, clamped to 730 by the
    /// resolver), `nMonths` (2-24 or more, clamped later) for `.lastNMonths`.
    /// `year` (2000-2099) is set only by Swift, from a year in the question's words: it fixes
    /// `.namedMonth`, `.namedDay`, `.sinceDay` and `.weekOfDay` to that year and is the year of `.wholeYear`.
    struct Period: Equatable, Sendable {
        var kind: PeriodKind
        var monthsAgo: Int?
        var month: Int?
        var day: Int?
        var weekday: Int?
        var nDays: Int?
        var nMonths: Int?
        var year: Int?

        init(
            _ kind: PeriodKind, monthsAgo: Int? = nil, month: Int? = nil, day: Int? = nil,
            weekday: Int? = nil, nDays: Int? = nil, nMonths: Int? = nil, year: Int? = nil
        ) {
            self.kind = kind
            self.monthsAgo = monthsAgo
            self.month = month
            self.day = day
            self.weekday = weekday
            self.nDays = nDays
            self.nMonths = nMonths
            self.year = year
        }
    }

    /// A name the question states that the form does not hold.
    struct OtherName: Equatable, Sendable, ExpressibleByStringLiteral {
        var text: String
        /// Joined to another name by and / or / & / versus / a comma ("Starbucks and Uber"), or by "and at": the
        /// filters add up and must be of one kind. One with a preposition of its own ("groceries at Whole Foods")
        /// narrows instead.
        var isJoined: Bool
        /// It follows "with my" or "on my": when nothing matches it, it is an account that was not found.
        var afterMy: Bool

        init(_ text: String, isJoined: Bool = false, afterMy: Bool = false) {
            self.text = text
            self.isJoined = isJoined
            self.afterMy = afterMy
        }

        init(stringLiteral value: String) { self.init(value) }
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
    /// What the question's own words say cannot be answered (a stretch of time Reservoir cannot
    /// read, a budget for last month, an amount it cannot place). Set by grounding; the validator
    /// rejects with it before anything else.
    var refusal: QueryRejection?
    /// Names the question states beyond the ones the form holds ("at Starbucks and Uber", "groceries at
    /// Whole Foods"), in order. The validator looks each up and adds it to the filters; never logged as text.
    var otherNames: [OtherName]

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
        sort: Sort? = nil,
        refusal: QueryRejection? = nil,
        otherNames: [OtherName] = []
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
        self.refusal = refusal
        self.otherNames = otherNames
    }
}

extension CaseIterable where Self: RawRepresentable, RawValue == String {
    /// Every case's raw value, for form fields that list the allowed words.
    static var rawValues: [String] { allCases.map(\.rawValue) }
}
