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
        @Guide(description: "monthsAgo only: 1 is last month", .range(0...23))
        var monthsAgo: Int?
        @Guide(description: "namedMonth or namedDay only", .range(1...12))
        var month: Int?
        @Guide(description: "namedDay only", .range(1...31))
        var day: Int?
        @Guide(description: "weekdayAgo only: the day's name", .anyOf(PeriodSpec.weekdayNames))
        var weekday: String?
        @Guide(description: "lastNDays only", .range(1...90))
        var nDays: Int?

        /// Sunday first, so a name's position plus one is `RawQuery.Period.weekday`.
        static let weekdayNames = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    }

    // Properties are generated in declaration order: intent, metric, period, then the names, so
    // the period is settled before the model reaches the fields that are usually absent.
    @Guide(description: "What the question asks", .anyOf(RawQuery.Intent.rawValues))
    var intent: String
    @Guide(description: "count, average, largest or smallest only when asked; absent means sum", .anyOf(RawQuery.Metric.rawValues))
    var metric: String?
    @Guide(description: "Only a period the question names")
    var period: PeriodSpec?
    @Guide(description: "compare only: the other period")
    var comparePeriod: PeriodSpec?
    @Guide(description: "Only when asked to split by something", .maximumCount(2), .element(.anyOf(RawQuery.Dimension.rawValues)))
    var groupBy: [String]?
    @Guide(description: "The business name the user said")
    var merchantText: String?
    @Guide(description: "The type of spending the user said")
    var categoryText: String?
    @Guide(description: "The bank or card the user said")
    var accountText: String?
    @Guide(description: "Only when bills, fixed, subscriptions, everyday or variable is said", .anyOf(RawQuery.FixedVariable.rawValues))
    var fixedVariable: String?
    @Guide(description: "A dollar amount the user said")
    var approximateAmount: Double?
    @Guide(description: "Only for an amount range such as over $50")
    var minAmount: Double?
    @Guide(description: "Only for an amount range such as under $50")
    var maxAmount: Double?
    @Guide(description: "Only if pending is said")
    var pendingOnly: Bool?
    @Guide(description: "Only if added by hand is said")
    var manualOnly: Bool?
    @Guide(description: "Only for a stated count such as top 3", .range(1...10))
    var limit: Int?
    @Guide(description: "Only for a list", .anyOf(RawQuery.Sort.rawValues))
    var sort: String?
}

@available(iOS 27.0, *)
extension QuerySpec {
    /// The form as plain values, checked against the question it answers; see `grounded`.
    func raw(question: String, calendar: Calendar = .current) -> RawQuery {
        grounded(question: question, calendar: calendar).raw
    }

    /// The form as plain values, with every filter tied to the question's words. A word outside the
    /// allowed list (the guides should prevent this) falls back to the safest meaning rather than
    /// failing: `unsupported` for the intent, no value elsewhere. Dropped as ungrounded: `false`
    /// flags, pending or manual without their words, fixed/variable without bills or everyday, amounts
    /// in a question with no digit, sort and limit outside a list, and names the question does not
    /// contain. An explicit date in the question replaces the period (`periodFromDate`), and a day
    /// pattern with no time grouping gets one from the question's words.
    func grounded(question: String, calendar: Calendar = .current) -> (raw: RawQuery, periodFromDate: Bool) {
        let intent = RawQuery.Intent(rawValue: intent) ?? .unsupported
        let hasNumber = QuestionGrounding.mentionsNumber(question)
        var groups = (groupBy ?? []).compactMap(RawQuery.Dimension.init(rawValue:))
        if intent == .dayPattern, !groups.contains(where: QueryValidator.timeDimensions.contains) {
            groups = [QuestionGrounding.dayPatternDimension(question)]
        }
        var period = period?.raw
        var periodFromDate = false
        if let day = QuestionGrounding.explicitDay(in: question, calendar: calendar),
           !(period?.kind == .namedDay && period?.month == day.month && period?.day == day.day) {
            period = RawQuery.Period(.namedDay, month: day.month, day: day.day)
            periodFromDate = true
        }
        let raw = RawQuery(
            intent: intent,
            metric: metric.flatMap(RawQuery.Metric.init(rawValue:)),
            period: period,
            comparePeriod: comparePeriod?.raw,
            groupBy: groups,
            merchantText: Self.name(merchantText, in: question),
            categoryText: Self.name(categoryText, in: question),
            accountText: Self.name(accountText, in: question),
            fixedVariable: QuestionGrounding.mentionsFixedVariable(question)
                ? fixedVariable.flatMap(RawQuery.FixedVariable.init(rawValue:)) : nil,
            approximateAmount: hasNumber ? approximateAmount : nil,
            minAmount: hasNumber ? minAmount : nil,
            maxAmount: hasNumber ? maxAmount : nil,
            pendingOnly: pendingOnly == true && QuestionGrounding.mentionsPending(question) ? true : nil,
            manualOnly: manualOnly == true && QuestionGrounding.mentionsManual(question) ? true : nil,
            limit: intent == .transactions ? limit : nil,
            sort: intent == .transactions ? sort.flatMap(RawQuery.Sort.init(rawValue:)) : nil
        )
        return (raw, periodFromDate)
    }

    /// Words the model writes instead of leaving a name field absent.
    private static let placeholders: Set<String> = ["unknown", "none", "n/a", "spending", "merchant", "category", "account"]

    /// A name as the user said it; nil for empty text or a placeholder.
    static func name(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty,
              !placeholders.contains(trimmed.lowercased()) else { return nil }
        return trimmed
    }

    /// `name(_:)`, and nil when the question does not contain it.
    static func name(_ text: String?, in question: String) -> String? {
        guard let cleaned = name(text), mentions(question, cleaned) else { return nil }
        return cleaned
    }

    /// Whether every word of `name` is in `question`, ignoring case, apostrophes and punctuation.
    /// Words also match when one starts the other ("restaurant" and "restaurants", "eat" and
    /// "eating") or share five letters ("groceries" and "grocery").
    static func mentions(_ question: String, _ name: String) -> Bool {
        let words = NameMatcher.normalized(question).split(separator: " ").map(String.init)
        let wanted = NameMatcher.normalized(name).split(separator: " ").map(String.init)
        guard !wanted.isEmpty else { return false }
        return wanted.allSatisfy { target in words.contains { wordsAgree($0, target) } }
    }

    private static func wordsAgree(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let shortest = min(a.count, b.count)
        guard shortest >= 3 else { return false }
        let shared = zip(a, b).prefix { $0 == $1 }.count
        return shared >= min(shortest, 5)
    }
}

@available(iOS 27.0, *)
extension QuerySpec.PeriodSpec {
    /// nil when `kind` is not a known period.
    var raw: RawQuery.Period? {
        RawQuery.PeriodKind(rawValue: kind).map {
            RawQuery.Period(
                $0, monthsAgo: monthsAgo, month: month, day: day,
                weekday: weekday.flatMap { Self.weekdayNames.firstIndex(of: $0.lowercased()) }.map { $0 + 1 },
                nDays: nDays
            )
        }
    }
}
