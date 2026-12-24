#if DEBUG
import XCTest
@testable import Reservoir

final class AskHarnessScoringTests: XCTestCase {
    private typealias Support = SpendingTestSupport
    private typealias P = RawQuery.Period

    private func differences(_ expected: RawQueryExpectation, _ produced: RawQuery) -> [FieldDifference] {
        HarnessScoring.differences(expected: expected, produced: produced, now: Support.now, calendar: Support.utc)
    }

    // MARK: Comparison

    func test_anExpectationOnlyComparesTheFieldsItSets() {
        let produced = RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.category], merchantText: "whatever", limit: 4)
        XCTAssertEqual(differences(RawQueryExpectation(intent: .breakdown), produced), [])
        XCTAssertEqual(differences(RawQueryExpectation(), produced), [])
    }

    func test_aWrongFieldIsReportedWithBothValues() {
        let produced = RawQuery(intent: .total, metric: .count, groupBy: [.merchant], sort: .oldestFirst)
        let found = differences(
            RawQueryExpectation(intent: .breakdown, metric: .sum, groupBy: [.category], sort: .newestFirst), produced
        )
        XCTAssertEqual(found.map(\.field), ["intent", "metric", "groupBy", "sort"])
        XCTAssertEqual(found.first, FieldDifference(field: "intent", expected: "breakdown", actual: "total"))
    }

    func test_aMissingFieldIsReportedAsNil() {
        let found = differences(RawQueryExpectation(metric: .count, fixedVariable: .fixed, approximateAmount: 84, pendingOnly: true, manualOnly: true, limit: 3), RawQuery(intent: .total))
        XCTAssertEqual(found.map(\.field), ["metric", "fixedVariable", "approximateAmount", "pendingOnly", "manualOnly", "limit"])
        XCTAssertTrue(found.allSatisfy { $0.actual == "nil" })
    }

    func test_periodsAgreeWhenTheyResolveToTheSameDates() {
        let thisMonth = P(.thisMonth)
        XCTAssertTrue(HarnessScoring.periodsAgree(thisMonth, P(.monthsAgo, monthsAgo: 0), now: Support.now, calendar: Support.utc))
        XCTAssertTrue(HarnessScoring.periodsAgree(thisMonth, P(.sinceMonthStart), now: Support.now, calendar: Support.utc))
        XCTAssertTrue(HarnessScoring.periodsAgree(P(.namedMonth, month: 10), P(.monthsAgo, monthsAgo: 2), now: Support.now, calendar: Support.utc))
        XCTAssertTrue(HarnessScoring.periodsAgree(P(.yesterday), P(.yesterday), now: Support.now, calendar: Support.utc))
        XCTAssertFalse(HarnessScoring.periodsAgree(thisMonth, P(.monthsAgo, monthsAgo: 1), now: Support.now, calendar: Support.utc))
        XCTAssertFalse(HarnessScoring.periodsAgree(thisMonth, nil, now: Support.now, calendar: Support.utc))
        XCTAssertFalse(HarnessScoring.periodsAgree(thisMonth, P(.namedMonth, month: 13), now: Support.now, calendar: Support.utc))
    }

    func test_aPeriodDifferenceIsReported() {
        let found = differences(RawQueryExpectation(period: P(.monthsAgo, monthsAgo: 1), comparePeriod: P(.namedMonth, month: 10)), RawQuery(intent: .compare, period: P(.thisMonth)))
        XCTAssertEqual(found.map(\.field), ["period", "comparePeriod"])
    }

    func test_namesAgreeIgnoringCaseAndPunctuationOrWhenOneContainsTheOther() {
        XCTAssertTrue(HarnessScoring.namesAgree("Trader Joe's", "trader joes"))
        XCTAssertTrue(HarnessScoring.namesAgree("whole foods", "Whole Foods Market"))
        XCTAssertFalse(HarnessScoring.namesAgree("Netflix", "Spotify"))
        XCTAssertFalse(HarnessScoring.namesAgree("", "Netflix"))
    }

    func test_namesMayBeSpelledAnyAcceptedWay() {
        let expected = RawQueryExpectation(categoryText: ["restaurants", "eating out"])
        XCTAssertEqual(differences(expected, RawQuery(intent: .total, categoryText: "Eating Out")), [])
        XCTAssertEqual(differences(expected, RawQuery(intent: .total, categoryText: "groceries")).map(\.field), ["categoryText"])
        XCTAssertEqual(differences(expected, RawQuery(intent: .total)).first?.actual, "nil")
    }

    // MARK: Score

    private func outcome(_ expected: RawQueryExpectation, passed: Bool, seconds: Double? = nil, name: Bool = false, produced: Bool = true) -> HarnessOutcome {
        let fixture = HarnessFixture(item: 1, phrase: UUID().uuidString, expected: expected)
        var differences: [FieldDifference] = passed ? [] : [FieldDifference(field: name ? "merchantText" : "intent", expected: "a", actual: "b")]
        if !produced { differences = [] }
        return HarnessOutcome(
            fixture: fixture, produced: produced ? RawQuery(intent: .total) : nil, differences: differences, seconds: seconds,
            failure: produced ? nil : "no form"
        )
    }

    func test_criticalQuestionsAreBudgetThisMonthLastMonthAndYesterday() {
        XCTAssertTrue(HarnessScoring.isCritical(RawQueryExpectation(intent: .budget)))
        XCTAssertTrue(HarnessScoring.isCritical(RawQueryExpectation(period: P(.thisMonth))))
        XCTAssertTrue(HarnessScoring.isCritical(RawQueryExpectation(period: P(.yesterday))))
        XCTAssertTrue(HarnessScoring.isCritical(RawQueryExpectation(period: P(.monthsAgo, monthsAgo: 1))))
        XCTAssertTrue(HarnessScoring.isCritical(RawQueryExpectation(period: P(.monthsAgo, monthsAgo: 0))))
        XCTAssertFalse(HarnessScoring.isCritical(RawQueryExpectation(period: P(.monthsAgo, monthsAgo: 2))))
        XCTAssertFalse(HarnessScoring.isCritical(RawQueryExpectation(period: P(.namedMonth, month: 10))))
        XCTAssertFalse(HarnessScoring.isCritical(RawQueryExpectation(intent: .breakdown)))
    }

    func test_scoreCountsAccuracyCriticalAccuracyNamesAndLatency() {
        let outcomes = [
            outcome(RawQueryExpectation(intent: .budget), passed: true, seconds: 1),
            outcome(RawQueryExpectation(intent: .budget), passed: false, seconds: 5),
            outcome(RawQueryExpectation(intent: .total, merchantText: ["a"]), passed: true, seconds: 3),
            outcome(RawQueryExpectation(intent: .total, merchantText: ["a"]), passed: false, seconds: 2, name: true),
            outcome(RawQueryExpectation(intent: .total), passed: true),
            outcome(RawQueryExpectation(intent: .total, categoryText: ["a"]), passed: false, produced: false),
        ]
        let score = HarnessScoring.score(outcomes)
        XCTAssertEqual(score.total, 6)
        XCTAssertEqual(score.passed, 3)
        XCTAssertEqual(score.specAccuracy, 0.5)
        XCTAssertEqual(score.criticalTotal, 2)
        XCTAssertEqual(score.criticalPassed, 1)
        XCTAssertEqual(score.criticalAccuracy, 0.5)
        XCTAssertEqual(score.nameTotal, 3)
        XCTAssertEqual(score.namePassed, 1, "a name only counts when the model produced a form that agreed")
        XCTAssertEqual(try XCTUnwrap(score.nameAccuracy), 1.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(score.medianSeconds, 2.5)
        XCTAssertEqual(score.maxSeconds, 5)
    }

    func test_scoreOfNothingHasNoPercentages() {
        let score = HarnessScoring.score([])
        XCTAssertNil(score.specAccuracy)
        XCTAssertNil(score.criticalAccuracy)
        XCTAssertNil(score.nameAccuracy)
        XCTAssertNil(score.medianSeconds)
        XCTAssertNil(score.maxSeconds)
    }

    func test_medianOfAnOddCountIsTheMiddleOne() {
        let outcomes = [3.0, 1.0, 2.0].map { outcome(RawQueryExpectation(intent: .total), passed: true, seconds: $0) }
        XCTAssertEqual(HarnessScoring.score(outcomes).medianSeconds, 2)
    }

    func test_anOutcomeFailsWhenTheModelProducedNoForm() {
        XCTAssertFalse(outcome(RawQueryExpectation(intent: .total), passed: true, produced: false).passed)
        XCTAssertTrue(outcome(RawQueryExpectation(intent: .total), passed: true).passed)
    }

    // MARK: Fixtures

    func test_theCatalogCoversTheRequiredPlanItemsWithUniquePhrasings() {
        let required = Set([Array(1...16), Array(25...31), [35, 36, 37, 38, 42], Array(44...53)].flatMap { $0 })
        let covered = Set(AskHarnessFixtures.all.map(\.item))
        XCTAssertEqual(covered, required)
        XCTAssertEqual(Set(AskHarnessFixtures.all.map(\.phrase)).count, AskHarnessFixtures.all.count)
        XCTAssertGreaterThanOrEqual(AskHarnessFixtures.all.count, 40)
    }

    func test_everyFixtureExpectsSomethingAndItsPeriodsResolve() {
        for fixture in AskHarnessFixtures.all {
            XCTAssertNotEqual(fixture.expected, RawQueryExpectation(), fixture.phrase)
            for period in [fixture.expected.period, fixture.expected.comparePeriod].compactMap({ $0 }) {
                if case .failure = PeriodResolver.resolve(period, now: Support.now, calendar: Support.utc) {
                    XCTFail("period of \(fixture.phrase) does not resolve")
                }
            }
        }
    }

    func test_theMustBeExactGroupHasEnoughFixtures() {
        let critical = AskHarnessFixtures.all.filter { HarnessScoring.isCritical($0.expected) }
        XCTAssertGreaterThanOrEqual(critical.count, 10)
    }
}
#endif
