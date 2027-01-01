#if DEBUG
import Foundation

/// What a catalog phrasing should produce, written before the model is run. Only the fields set
/// here are compared; a nil field means "don't care". Periods are compared by the dates they
/// resolve to (so `monthsAgo 0` equals `thisMonth`; a `wholeYear` with no year is this year), and
/// name fields list every spelling accepted.
struct RawQueryExpectation: Equatable {
    var intent: RawQuery.Intent?
    var metric: RawQuery.Metric?
    var period: RawQuery.Period?
    var comparePeriod: RawQuery.Period?
    var groupBy: [RawQuery.Dimension]?
    var merchantText: [String]?
    var categoryText: [String]?
    var accountText: [String]?
    var fixedVariable: RawQuery.FixedVariable?
    var approximateAmount: Double?
    var minAmount: Double?
    var maxAmount: Double?
    /// The year of the period, when the question states one.
    var year: Int?
    var pendingOnly: Bool?
    var manualOnly: Bool?
    var sort: RawQuery.Sort?
    var limit: Int?
}

/// One field that did not match.
struct FieldDifference: Equatable {
    var field: String
    var expected: String
    var actual: String
}

/// The result of running one fixture.
struct HarnessOutcome: Identifiable {
    var fixture: HarnessFixture
    var produced: RawQuery?
    var differences: [FieldDifference]
    var seconds: Double?
    var failure: String?
    var inputTokens: Int?
    var outputTokens: Int?
    var schemaTokens: Int?
    var instructionTokens: Int?
    /// Field names where the validated request differs from the expectation; nil when the model
    /// gave no form. A question the validator refused is `["rejected"]` unless the fixture expects
    /// that refusal (`HarnessFixture.endToEndRejection`). Field names only: nothing resolved from
    /// the store is kept.
    var endToEndDifferences: [String]?
    /// The kind of refusal the validator gave, and the case names of the adjustments it made to the
    /// request. Names of cases only: no names, amounts or dates.
    var refusalKind: QueryRejection.Kind?
    var adjustments: [String] = []
    var passed: Bool { failure == nil && differences.isEmpty }
    /// Whether the question would have been answered as expected after the app's own validation.
    var endToEndPassed: Bool { failure == nil && endToEndDifferences?.isEmpty == true }
    var id: String { fixture.id }
}

struct HarnessScore: Equatable {
    var total = 0
    var passed = 0
    var criticalTotal = 0
    var criticalPassed = 0
    var nameTotal = 0
    var namePassed = 0
    var medianSeconds: Double?
    var maxSeconds: Double?

    var specAccuracy: Double? { total == 0 ? nil : Double(passed) / Double(total) }
    var criticalAccuracy: Double? { criticalTotal == 0 ? nil : Double(criticalPassed) / Double(criticalTotal) }
    var nameAccuracy: Double? { nameTotal == 0 ? nil : Double(namePassed) / Double(nameTotal) }
}

enum HarnessScoring {
    private static let nameFields: Set<String> = ["merchantText", "categoryText", "accountText"]

    /// The fields where `produced` differs from what `expected` sets.
    static func differences(
        expected: RawQueryExpectation, produced: RawQuery, now: Date, calendar: Calendar
    ) -> [FieldDifference] {
        var found: [FieldDifference] = []
        func check<T: Equatable>(_ field: String, _ want: T?, _ got: T?) {
            guard let want, want != got else { return }
            found.append(FieldDifference(field: field, expected: "\(want)", actual: got.map { "\($0)" } ?? "nil"))
        }
        func checkNames(_ field: String, _ accepted: [String]?, _ got: String?) {
            guard let accepted else { return }
            if let got, accepted.contains(where: { namesAgree($0, got) }) { return }
            found.append(FieldDifference(field: field, expected: accepted.joined(separator: " | "), actual: got ?? "nil"))
        }
        func checkPeriod(_ field: String, _ want: RawQuery.Period?, _ got: RawQuery.Period?) {
            guard let want, !periodsAgree(want, got, now: now, calendar: calendar) else { return }
            found.append(FieldDifference(field: field, expected: "\(want)", actual: got.map { "\($0)" } ?? "nil"))
        }
        check("intent", expected.intent, produced.intent)
        check("metric", expected.metric, produced.metric)
        checkPeriod("period", expected.period, produced.period)
        checkPeriod("comparePeriod", expected.comparePeriod, produced.comparePeriod)
        check("groupBy", expected.groupBy, produced.groupBy)
        checkNames("merchantText", expected.merchantText, produced.merchantText)
        checkNames("categoryText", expected.categoryText, produced.categoryText)
        checkNames("accountText", expected.accountText, produced.accountText)
        check("fixedVariable", expected.fixedVariable, produced.fixedVariable)
        check("approximateAmount", expected.approximateAmount, produced.approximateAmount)
        check("minAmount", expected.minAmount, produced.minAmount)
        check("maxAmount", expected.maxAmount, produced.maxAmount)
        check("year", expected.year, produced.period?.year)
        check("pendingOnly", expected.pendingOnly, produced.pendingOnly)
        check("manualOnly", expected.manualOnly, produced.manualOnly)
        check("sort", expected.sort, produced.sort)
        check("limit", expected.limit, produced.limit)
        return found
    }

    /// The fields where what the validator made of the form differs from what `expected` sets
    /// (names compared by the kind they resolved to, so a category word the model put in the
    /// merchant field still counts). Field names only, so nothing from the store leaks into a report.
    ///
    /// A fixture that expects a refusal (`rejection`) passes only when the question is refused that
    /// way; one that `acceptsNameNotFound` also passes when the store has no such name. Any other
    /// refusal fails, except the unsupported-question refusal of a fixture that expects `.unsupported`.
    static func endToEndDifferences(
        expected: RawQueryExpectation, validation: QueryValidation, rejection: QueryRejection.Kind? = nil,
        acceptsNameNotFound: Bool = false, now: Date, calendar: Calendar
    ) -> [String] {
        guard case .valid(let request) = validation else {
            guard case .rejected(let actual) = validation else { return ["rejected"] }
            if let rejection { return actual.kind == rejection ? [] : ["rejected"] }
            if acceptsNameNotFound, actual.kind == .nameNotFound { return [] }
            if actual == .unsupportedQuestion, expected.intent == .unsupported { return [] }
            return ["rejected"]
        }
        // A name that was not found and is answered with "I didn't find X, so this is for Y" was still said.
        let saysNameNotFound = request.clamps.contains { if case .nameBroadened = $0 { true } else { false } }
        if saysNameNotFound, rejection == .nameNotFound || acceptsNameNotFound { return [] }
        if rejection != nil { return ["notRejected"] }
        var found: [String] = []
        func check<T: Equatable>(_ field: String, _ want: T?, _ got: T) {
            if let want, want != got { found.append(field) }
        }
        /// The validator starts a period no earlier than the window, so "in 2025" is right when it covers what of 2025 is inside.
        func cutToWindow(_ start: Date) -> Date {
            QueryValidator.windowStart(now: now, calendar: calendar).map { max(start, $0) } ?? start
        }
        func checkPeriod(_ field: String, _ want: RawQuery.Period?, _ got: ResolvedPeriod?) {
            guard let want else { return }
            if case .success(let resolved) = PeriodResolver.resolve(thisYear(want, now: now, calendar: calendar), now: now, calendar: calendar),
               let got, cutToWindow(resolved.period.start) == got.start, resolved.period.end == got.end { return }
            found.append(field)
        }
        func checkNames(_ field: String, _ accepted: [String]?, _ resolved: [String]) {
            guard let accepted else { return }
            if !accepted.contains(where: { word in resolved.contains { namesAgree(word, $0) } }) { found.append(field) }
        }
        func checkAmount(_ field: String, _ want: Double?, _ got: Decimal?) {
            guard let want else { return }
            if got.map({ abs(NSDecimalNumber(decimal: $0).doubleValue - want) < 0.005 }) != true { found.append(field) }
        }
        check("intent", expected.intent, request.intent)
        check("metric", expected.metric, request.metric)
        checkPeriod("period", expected.period, request.period)
        checkPeriod("comparePeriod", expected.comparePeriod, request.comparePeriod)
        check("year", expected.year, calendar.component(.year, from: request.period.start))
        check("groupBy", expected.groupBy, request.groupBy)
        checkNames("merchantText", expected.merchantText, request.filters.merchants)
        checkNames("categoryText", expected.categoryText, request.filters.categories.map(\.name))
        checkNames("accountText", expected.accountText, request.filters.accountNames)
        check("fixedVariable", expected.fixedVariable, request.filters.fixedVariable)
        checkAmount("approximateAmount", expected.approximateAmount, request.filters.approximateAmount)
        checkAmount("minAmount", expected.minAmount, request.filters.minAmount)
        checkAmount("maxAmount", expected.maxAmount, request.filters.maxAmount)
        check("pendingOnly", expected.pendingOnly, request.filters.pendingOnly)
        check("manualOnly", expected.manualOnly, request.filters.manualOnly)
        check("sort", expected.sort, request.sort)
        check("limit", expected.limit, request.limit)
        return found
    }

    /// An expected `wholeYear` with no year is this year, as of `now`.
    private static func thisYear(_ period: RawQuery.Period, now: Date, calendar: Calendar) -> RawQuery.Period {
        guard period.kind == .wholeYear, period.year == nil else { return period }
        var named = period
        named.year = calendar.component(.year, from: now)
        return named
    }

    /// Two periods agree when they resolve to the same dates today, whatever words named them.
    static func periodsAgree(_ want: RawQuery.Period, _ got: RawQuery.Period?, now: Date, calendar: Calendar) -> Bool {
        guard let got else { return false }
        if want == got { return true }
        guard case .success(let a) = PeriodResolver.resolve(thisYear(want, now: now, calendar: calendar), now: now, calendar: calendar),
              case .success(let b) = PeriodResolver.resolve(got, now: now, calendar: calendar)
        else { return false }
        return a.period.start == b.period.start && a.period.end == b.period.end
    }

    /// Same name once case and punctuation are ignored, or one contains the other, or they are the same
    /// name spoken and written ("seven eleven" and "7-Eleven").
    static func namesAgree(_ lhs: String, _ rhs: String) -> Bool {
        let a = NameMatcher.normalized(lhs), b = NameMatcher.normalized(rhs)
        guard !a.isEmpty, !b.isEmpty else { return false }
        return a == b || a.contains(b) || b.contains(a) || NameMatcher.respelled(a) == NameMatcher.respelled(b)
    }

    /// Whether a fixture belongs to the must-be-100% group: budget questions and those about this
    /// month, last month or yesterday.
    static func isCritical(_ expected: RawQueryExpectation) -> Bool {
        if expected.intent == .budget { return true }
        guard let period = expected.period else { return false }
        switch period.kind {
        case .thisMonth, .yesterday: return true
        case .monthsAgo: return period.monthsAgo == 0 || period.monthsAgo == 1
        default: return false
        }
    }

    /// The raw score (the model's form as written) or, with `endToEnd`, the score of what the
    /// validator made of it.
    static func score(_ outcomes: [HarnessOutcome], endToEnd: Bool = false) -> HarnessScore {
        var score = HarnessScore()
        for outcome in outcomes {
            let passed = endToEnd ? outcome.endToEndPassed : outcome.passed
            score.total += 1
            if passed { score.passed += 1 }
            if isCritical(outcome.fixture.expected) {
                score.criticalTotal += 1
                if passed { score.criticalPassed += 1 }
            }
            let expected = outcome.fixture.expected
            if expected.merchantText != nil || expected.categoryText != nil || expected.accountText != nil {
                score.nameTotal += 1
                let missed = endToEnd
                    ? (outcome.endToEndDifferences ?? ["rejected"]).contains(where: { nameFields.contains($0) })
                    : outcome.differences.contains(where: { nameFields.contains($0.field) })
                if !missed && outcome.produced != nil && outcome.failure == nil { score.namePassed += 1 }
            }
        }
        let times = outcomes.compactMap(\.seconds).sorted()
        score.maxSeconds = times.last
        if !times.isEmpty {
            let mid = times.count / 2
            score.medianSeconds = times.count % 2 == 1 ? times[mid] : (times[mid - 1] + times[mid]) / 2
        }
        return score
    }
}
#endif
