import Foundation
import FoundationModels

/// The form the on-device model fills in for a question. It mirrors `RawQuery` field for field;
/// `raw` converts it. The model names a period ("last month") rather than writing a date, and it
/// never does arithmetic. Allowed words come from the `RawQuery` enums so the two cannot drift.
@available(iOS 27.0, *)
@Generable(description: "A question about the user's spending, as a form")
struct QuerySpec {
    @Generable(description: "A period of time, named, never a date")
    struct PeriodSpec {
        @Guide(description: """
            Which period. thisMonth: this month so far. monthsAgo: a whole month, set monthsAgo. \
            namedMonth: a month by name, set month. today. yesterday. namedDay: a date, set month and day. \
            weekdayAgo: a day of the week by name, set weekday. thisWeek. lastWeek. \
            lastNDays: the last N days, set nDays. sinceMonthStart: since the 1st of this month
            """, .anyOf(RawQuery.PeriodKind.rawValues))
        var kind: String
        @Guide(description: "Only for monthsAgo: 0 this month, 1 last month, 2 two months ago", .range(0...23))
        var monthsAgo: Int?
        @Guide(description: "Only for namedMonth or namedDay: month number, 1 January to 12 December", .range(1...12))
        var month: Int?
        @Guide(description: "Only for namedDay: day of the month", .range(1...31))
        var day: Int?
        @Guide(description: "Only for weekdayAgo: 1 Sunday, 2 Monday, 3 Tuesday, 4 Wednesday, 5 Thursday, 6 Friday, 7 Saturday", .range(1...7))
        var weekday: Int?
        @Guide(description: "Only for lastNDays: how many days", .range(1...90))
        var nDays: Int?
    }

    // Properties are generated in declaration order: intent, metric, period, then the names, so
    // the period is settled before the model reaches the fields that are usually absent.
    @Guide(description: """
        What is asked. total: one sum. breakdown: where money went, or a split by something. \
        compare: one period against another. transactions: a list of purchases. \
        lastPurchase: when something was last paid, or what a recurring bill costs. \
        dayPattern: which half, week, day of the month or weekday spending peaks. \
        budget: on track, going over, money left, can spend today, hit the budget. \
        unsupported: not about spending
        """, .anyOf(RawQuery.Intent.rawValues))
    var intent: String
    @Guide(description: "Only for how many (count), average, biggest single (largest) or smallest single (smallest). Absent means sum",
           .anyOf(RawQuery.Metric.rawValues))
    var metric: String?
    @Guide(description: "Only when the question names a period. Absent otherwise")
    var period: PeriodSpec?
    @Guide(description: "Only for compare: the period to compare with")
    var comparePeriod: PeriodSpec?
    @Guide(description: """
        Only when asked to split by something, at most two. category, detailedCategory, merchant, \
        account, fixedVariable, day (each calendar day), weekday (day of the week), \
        dayOfMonth (1st to 31st), weekOfMonth, monthHalf (first or second half), month
        """, .maximumCount(2), .element(.anyOf(RawQuery.Dimension.rawValues)))
    var groupBy: [String]?
    @Guide(description: "A business or brand name exactly as said, for example Starbucks. Never a type of spending. Absent if none")
    var merchantText: String?
    @Guide(description: "A type of spending as said, for example groceries or gas. Never a business name. Absent if none")
    var categoryText: String?
    @Guide(description: "A bank or card as said, for example Chase. Absent if none")
    var accountText: String?
    @Guide(description: "Only if asked about fixed bills (fixed) or everyday spending (variable)", .anyOf(RawQuery.FixedVariable.rawValues))
    var fixedVariable: String?
    @Guide(description: "A dollar amount the user mentioned, about this much. Absent if none")
    var approximateAmount: Double?
    @Guide(description: "Only for at least this many dollars. Absent otherwise")
    var minAmount: Double?
    @Guide(description: "Only for at most this many dollars. Absent otherwise")
    var maxAmount: Double?
    @Guide(description: "True only if the user asks about pending purchases. Absent otherwise")
    var pendingOnly: Bool?
    @Guide(description: "True only if the user asks about purchases added by hand. Absent otherwise")
    var manualOnly: Bool?
    @Guide(description: "Only if the user gives a count of purchases to list. Absent otherwise", .range(1...10))
    var limit: Int?
    @Guide(description: "Order of a list. largestFirst: biggest or priciest first. newestFirst: most recent first. oldestFirst. Absent if not asked",
           .anyOf(RawQuery.Sort.rawValues))
    var sort: String?
}

@available(iOS 27.0, *)
extension QuerySpec {
    /// The form as plain values. A word outside the allowed list (the guides should prevent
    /// this) falls back to the safest meaning rather than failing: `unsupported` for the intent,
    /// no value elsewhere.
    var raw: RawQuery {
        RawQuery(
            intent: RawQuery.Intent(rawValue: intent) ?? .unsupported,
            metric: metric.flatMap(RawQuery.Metric.init(rawValue:)),
            period: period?.raw,
            comparePeriod: comparePeriod?.raw,
            groupBy: (groupBy ?? []).compactMap(RawQuery.Dimension.init(rawValue:)),
            merchantText: Self.name(merchantText),
            categoryText: Self.name(categoryText),
            accountText: Self.name(accountText),
            fixedVariable: fixedVariable.flatMap(RawQuery.FixedVariable.init(rawValue:)),
            approximateAmount: approximateAmount,
            minAmount: minAmount,
            maxAmount: maxAmount,
            pendingOnly: pendingOnly,
            manualOnly: manualOnly,
            limit: limit,
            sort: sort.flatMap(RawQuery.Sort.init(rawValue:))
        )
    }
}

@available(iOS 27.0, *)
extension QuerySpec {
    /// Words the model writes instead of leaving a name field absent.
    private static let placeholders: Set<String> = ["unknown", "none", "n/a", "spending", "merchant", "category", "account"]

    /// A name as the user said it; nil for empty text or a placeholder.
    static func name(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty,
              !placeholders.contains(trimmed.lowercased()) else { return nil }
        return trimmed
    }
}

@available(iOS 27.0, *)
extension QuerySpec.PeriodSpec {
    /// nil when `kind` is not a known period.
    var raw: RawQuery.Period? {
        RawQuery.PeriodKind(rawValue: kind).map {
            RawQuery.Period($0, monthsAgo: monthsAgo, month: month, day: day, weekday: weekday, nDays: nDays)
        }
    }
}
