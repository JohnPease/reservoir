#if DEBUG
import Foundation

/// What a catalog phrasing should produce, written before the model is run. Only the fields set
/// here are compared; a nil field means "don't care". Periods are compared by the dates they
/// resolve to (so `monthsAgo 0` equals `thisMonth`), and name fields list every spelling accepted.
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
    var id: String { fixture.id }
    var passed: Bool { failure == nil && differences.isEmpty }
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
        check("pendingOnly", expected.pendingOnly, produced.pendingOnly)
        check("manualOnly", expected.manualOnly, produced.manualOnly)
        check("sort", expected.sort, produced.sort)
        check("limit", expected.limit, produced.limit)
        return found
    }

    /// Two periods agree when they resolve to the same dates today, whatever words named them.
    static func periodsAgree(_ want: RawQuery.Period, _ got: RawQuery.Period?, now: Date, calendar: Calendar) -> Bool {
        guard let got else { return false }
        if want == got { return true }
        guard case .success(let a) = PeriodResolver.resolve(want, now: now, calendar: calendar),
              case .success(let b) = PeriodResolver.resolve(got, now: now, calendar: calendar)
        else { return false }
        return a.period.start == b.period.start && a.period.end == b.period.end
    }

    /// Same name once case and punctuation are ignored, or one contains the other.
    static func namesAgree(_ lhs: String, _ rhs: String) -> Bool {
        let a = NameMatcher.normalized(lhs), b = NameMatcher.normalized(rhs)
        return !a.isEmpty && !b.isEmpty && (a == b || a.contains(b) || b.contains(a))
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

    static func score(_ outcomes: [HarnessOutcome]) -> HarnessScore {
        var score = HarnessScore()
        for outcome in outcomes {
            score.total += 1
            if outcome.passed { score.passed += 1 }
            if isCritical(outcome.fixture.expected) {
                score.criticalTotal += 1
                if outcome.passed { score.criticalPassed += 1 }
            }
            let expected = outcome.fixture.expected
            if expected.merchantText != nil || expected.categoryText != nil || expected.accountText != nil {
                score.nameTotal += 1
                if !outcome.differences.contains(where: { nameFields.contains($0.field) }) && outcome.produced != nil {
                    score.namePassed += 1
                }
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
