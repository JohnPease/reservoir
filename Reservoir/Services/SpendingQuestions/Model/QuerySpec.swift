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
        @Guide(description: "Which period", .anyOf(RawQuery.PeriodKind.rawValues))
        var kind: String
        @Guide(description: "For monthsAgo: 0 this month, 1 last month", .range(0...23))
        var monthsAgo: Int?
        @Guide(description: "Month number for namedMonth or namedDay", .range(1...12))
        var month: Int?
        @Guide(description: "Day of month for namedDay", .range(1...31))
        var day: Int?
        @Guide(description: "For weekdayAgo: 1 Sunday to 7 Saturday", .range(1...7))
        var weekday: Int?
        @Guide(description: "For lastNDays", .range(1...90))
        var nDays: Int?
    }

    @Guide(description: "What is asked. breakdown: where money went. total: one sum. compare: this vs another period. transactions: list of purchases. budget: budget status. unsupported: not about spending",
           .anyOf(RawQuery.Intent.rawValues))
    var intent: String
    @Guide(description: "sum or count", .anyOf(RawQuery.Metric.rawValues))
    var metric: String?
    var period: PeriodSpec?
    @Guide(description: "Only for compare: the period to compare with")
    var comparePeriod: PeriodSpec?
    @Guide(description: "Up to two ways to group a breakdown", .maximumCount(2))
    var groupBy: [String]?
    @Guide(description: "Merchant name exactly as said, for example Starbucks")
    var merchantText: String?
    @Guide(description: "Category as said, for example groceries")
    var categoryText: String?
    @Guide(description: "Account or card as said, for example Chase")
    var accountText: String?
    @Guide(description: "Only fixed bills or only variable spending", .anyOf(RawQuery.FixedVariable.rawValues))
    var fixedVariable: String?
    @Guide(description: "A dollar amount the user mentioned, about this much")
    var approximateAmount: Double?
    var minAmount: Double?
    var maxAmount: Double?
    var pendingOnly: Bool?
    @Guide(description: "Only purchases added by hand")
    var manualOnly: Bool?
    @Guide(description: "How many to list", .range(1...10))
    var limit: Int?
    @Guide(description: "Order of a list", .anyOf(RawQuery.Sort.rawValues))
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
            merchantText: merchantText,
            categoryText: categoryText,
            accountText: accountText,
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
extension QuerySpec.PeriodSpec {
    /// nil when `kind` is not a known period.
    var raw: RawQuery.Period? {
        RawQuery.PeriodKind(rawValue: kind).map {
            RawQuery.Period($0, monthsAgo: monthsAgo, month: month, day: day, weekday: weekday, nDays: nDays)
        }
    }
}
