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

    // MARK: End to end

    private func validated(_ raw: RawQuery) -> QueryValidation {
        QueryValidator.validate(raw, in: Support.dataset())
    }

    private func endToEnd(_ expected: RawQueryExpectation, _ raw: RawQuery) -> [String] {
        HarnessScoring.endToEndDifferences(expected: expected, validation: validated(raw), now: Support.now, calendar: Support.utc)
    }

    func test_endToEndComparesTheValidatedRequestAfterDefaulting() {
        let expected = RawQueryExpectation(
            intent: .breakdown, metric: .sum, period: P(.thisMonth), groupBy: [.category]
        )
        XCTAssertEqual(endToEnd(expected, RawQuery(intent: .breakdown)), [])
        XCTAssertEqual(endToEnd(expected, RawQuery(intent: .total)), ["intent", "groupBy"])
        XCTAssertEqual(endToEnd(RawQueryExpectation(period: P(.monthsAgo, monthsAgo: 1)), RawQuery(intent: .total)), ["period"])
        XCTAssertEqual(endToEnd(RawQueryExpectation(metric: .count), RawQuery(intent: .total)), ["metric"])
    }

    func test_endToEndComparePeriodIsComparedByResolvedDates() {
        let expected = RawQueryExpectation(intent: .compare, period: P(.thisMonth), comparePeriod: P(.monthsAgo, monthsAgo: 1))
        XCTAssertEqual(endToEnd(expected, RawQuery(intent: .compare, comparePeriod: P(.monthsAgo, monthsAgo: 1))), [])
        XCTAssertEqual(endToEnd(expected, RawQuery(intent: .compare, comparePeriod: P(.monthsAgo, monthsAgo: 3))), ["comparePeriod"])
    }

    func test_endToEndNamesPassByTheKindTheyResolvedTo() {
        let coffee = RawQueryExpectation(categoryText: ["coffee"])
        XCTAssertEqual(endToEnd(coffee, RawQuery(intent: .total, categoryText: "coffee")), [])
        XCTAssertEqual(endToEnd(coffee, RawQuery(intent: .total, merchantText: "coffee")), [], "swapped to a category")
        XCTAssertEqual(endToEnd(coffee, RawQuery(intent: .total, merchantText: "Starbucks")), ["categoryText"])
        let netflix = RawQueryExpectation(merchantText: ["netflix"])
        XCTAssertEqual(endToEnd(netflix, RawQuery(intent: .total, categoryText: "Netflix")), [])
        XCTAssertEqual(endToEnd(netflix, RawQuery(intent: .total)), ["merchantText"])
        let card = RawQueryExpectation(accountText: ["chase"])
        XCTAssertEqual(endToEnd(card, RawQuery(intent: .total, accountText: "my Chase card")), [])
        XCTAssertEqual(endToEnd(card, RawQuery(intent: .total)), ["accountText"])
    }

    func test_endToEndFlagsSortLimitAndAmounts() {
        let expected = RawQueryExpectation(
            fixedVariable: .fixed, approximateAmount: 84, pendingOnly: true, manualOnly: false, sort: .largestFirst, limit: 10
        )
        XCTAssertEqual(endToEnd(expected, RawQuery(
            intent: .transactions, fixedVariable: .fixed, approximateAmount: 84, pendingOnly: true
        )), [])
        XCTAssertEqual(endToEnd(expected, RawQuery(intent: .transactions, limit: 3, sort: .newestFirst)), [
            "fixedVariable", "approximateAmount", "pendingOnly", "sort", "limit",
        ])
    }

    func test_endToEndRejectionsFailExceptAnExpectedUnsupported() {
        XCTAssertEqual(endToEnd(RawQueryExpectation(intent: .total), RawQuery(intent: .unsupported)), ["rejected"])
        XCTAssertEqual(endToEnd(RawQueryExpectation(intent: .unsupported), RawQuery(intent: .unsupported)), [])
        XCTAssertEqual(endToEnd(RawQueryExpectation(intent: .total), RawQuery(intent: .total, merchantText: "Zzyzx")), ["rejected"])
        XCTAssertEqual(endToEnd(RawQueryExpectation(intent: .total), RawQuery(intent: .total, period: P(.namedDay, month: 2, day: 31))), ["rejected"])
    }

    func test_endToEndScoreCountsOutcomesByValidatedResult() {
        func outcome(_ expected: RawQueryExpectation, raw: RawQuery) -> HarnessOutcome {
            let fixture = HarnessFixture(item: 1, phrase: "p", expected: expected)
            return HarnessOutcome(
                fixture: fixture, produced: raw,
                differences: HarnessScoring.differences(expected: expected, produced: raw, now: Support.now, calendar: Support.utc),
                seconds: 1, failure: nil,
                endToEndDifferences: endToEnd(expected, raw)
            )
        }
        let coffee = RawQueryExpectation(intent: .total, categoryText: ["coffee"])
        let outcomes = [
            outcome(coffee, raw: RawQuery(intent: .total, merchantText: "coffee")),
            outcome(RawQueryExpectation(intent: .budget), raw: RawQuery(intent: .total)),
        ]
        let raw = HarnessScoring.score(outcomes)
        let end = HarnessScoring.score(outcomes, endToEnd: true)
        XCTAssertEqual(raw.passed, 0)
        XCTAssertEqual(end.passed, 1)
        XCTAssertEqual(end.nameTotal, 1)
        XCTAssertEqual(end.namePassed, 1)
        XCTAssertEqual(raw.namePassed, 0)
        XCTAssertEqual(end.criticalTotal, 1)
        XCTAssertEqual(end.criticalPassed, 0)
    }

    func test_anOutcomeWithoutAValidationFailsEndToEnd() {
        let outcome = HarnessOutcome(
            fixture: HarnessFixture(item: 1, phrase: "p", expected: RawQueryExpectation(intent: .total)),
            produced: nil, differences: [], seconds: nil, failure: "x"
        )
        XCTAssertFalse(outcome.endToEndPassed)
    }

    func test_aBudgetQuestionIsScoredLikeAnyOtherEndToEnd() {
        let expected = RawQueryExpectation(intent: .budget, period: P(.thisMonth), fixedVariable: nil, pendingOnly: false)
        XCTAssertEqual(endToEnd(expected, RawQuery(intent: .budget)), [])
        XCTAssertEqual(endToEnd(expected, RawQuery(intent: .total)), ["intent"])
        XCTAssertEqual(endToEnd(RawQueryExpectation(intent: .total, fixedVariable: .fixed), RawQuery(intent: .budget)), ["intent", "fixedVariable"])
        XCTAssertEqual(endToEnd(RawQueryExpectation(intent: .budget), RawQuery(intent: .budget, refusal: .budgetScope)), ["rejected"],
                       "a budget refused for its scope is not an answer to the question")
    }

    func test_aFixtureThatExpectsARefusalPassesOnlyWhenRefusedThatWay() {
        func score(_ raw: RawQuery, expects kind: QueryRejection.Kind?, orNameNotFound: Bool = false, intent: RawQuery.Intent = .budget) -> [String] {
            HarnessScoring.endToEndDifferences(
                expected: RawQueryExpectation(intent: intent), validation: validated(raw), rejection: kind,
                acceptsNameNotFound: orNameNotFound, now: Support.now, calendar: Support.utc
            )
        }
        XCTAssertEqual(score(RawQuery(intent: .budget, refusal: .budgetScope), expects: .budgetScope), [])
        XCTAssertEqual(score(RawQuery(intent: .budget, refusal: .unsupportedPeriod), expects: .budgetScope), ["rejected"])
        XCTAssertEqual(score(RawQuery(intent: .budget), expects: .budgetScope), ["notRejected"], "an answer where a refusal was expected fails")
        XCTAssertEqual(score(RawQuery(intent: .budget, merchantText: "Netflix"), expects: .budgetScope), [], "a store named in a budget question is refused")
        XCTAssertEqual(score(RawQuery(intent: .total, merchantText: "Zzyzx"), expects: .nameNotFound, intent: .total), [])
        XCTAssertEqual(score(RawQuery(intent: .total, period: P(.namedMonth, month: 5)), expects: .beforeData, intent: .total), [])
        XCTAssertEqual(score(RawQuery(intent: .total, merchantText: "Zzyzx"), expects: nil, intent: .total), ["rejected"])
        XCTAssertEqual(score(RawQuery(intent: .total, merchantText: "Zzyzx"), expects: nil, orNameNotFound: true, intent: .total), [],
                       "a name question may accept a name that the store lacks")
        XCTAssertEqual(score(RawQuery(intent: .total, refusal: .unsupportedPeriod), expects: nil, orNameNotFound: true, intent: .total), ["rejected"])
    }

    func test_anExpectedPeriodIsCutToTheWindowLikeTheValidatorDoes() {
        // On January 1, 2027 the window starts on February 1, 2025, so "in 2025" is right when it counts from there.
        let now = ReviewedData.dataset(now: (2027, 1, 1)).now
        let data = ReviewedData.dataset(now: (2027, 1, 1))
        let expected = RawQueryExpectation(intent: .total, period: P(.wholeYear, year: 2025), year: 2025)
        func score(_ raw: RawQuery) -> [String] {
            HarnessScoring.endToEndDifferences(
                expected: expected, validation: QueryValidator.validate(raw, in: data), now: now, calendar: Support.utc
            )
        }
        XCTAssertEqual(score(RawQuery(intent: .total, period: P(.wholeYear, year: 2025))), [])
        XCTAssertEqual(score(RawQuery(intent: .total, period: P(.wholeYear, year: 2026))), ["period", "year"])
        XCTAssertEqual(score(RawQuery(intent: .total, period: P(.namedMonth, month: 3, year: 2025))), ["period"],
                       "a month is not the part of the year inside the window")
        XCTAssertEqual(score(RawQuery(intent: .total, period: P(.sinceDay, month: 6, day: 1, year: 2025))), ["period"])
    }

    func test_aBroadenedNameCountsAsNameNotFoundOnlyWhenTheAnswerSaysSo() {
        let rows = Support.sampleRows + [Support.row(12, 5, 40, "Lowes", category: "HOME_IMPROVEMENT", detailed: "HOME_IMPROVEMENT_HARDWARE")]
        let data = Support.dataset(rows)
        func score(_ raw: RawQuery, rejection: QueryRejection.Kind?, orNameNotFound: Bool = false) -> [String] {
            HarnessScoring.endToEndDifferences(
                expected: RawQueryExpectation(intent: .total), validation: QueryValidator.validate(raw, in: data), rejection: rejection,
                acceptsNameNotFound: orNameNotFound, now: Support.now, calendar: Support.utc
            )
        }
        let broadened = RawQuery(intent: .total, merchantText: "Ace Hardware")
        XCTAssertEqual(score(broadened, rejection: .nameNotFound), [], "the answer says the name was not found")
        XCTAssertEqual(score(broadened, rejection: nil, orNameNotFound: true), [])
        XCTAssertEqual(score(broadened, rejection: nil), [], "an answer for what was found matches the expected fields")
        XCTAssertEqual(score(RawQuery(intent: .total, merchantText: "Starbucks"), rejection: .nameNotFound), ["notRejected"],
                       "an answer with no such note is not a refusal")
        XCTAssertEqual(score(RawQuery(intent: .total, categoryText: "Coffee"), rejection: .nameNotFound), ["notRejected"])
        XCTAssertEqual(score(RawQuery(intent: .total, merchantText: "Zzyzx"), rejection: .nameNotFound), [])
    }

    func test_endToEndChecksAmountsAndTheYearOfAPeriod() {
        let expected = RawQueryExpectation(intent: .transactions, minAmount: 500, maxAmount: 800, year: 2026)
        XCTAssertEqual(endToEnd(expected, RawQuery(intent: .transactions, minAmount: 500, maxAmount: 800)), [])
        XCTAssertEqual(endToEnd(expected, RawQuery(intent: .transactions, minAmount: 400)), ["minAmount", "maxAmount"])
        XCTAssertEqual(endToEnd(RawQueryExpectation(year: 2025), RawQuery(intent: .total)), ["year"])
        let produced = RawQuery(intent: .total, period: P(.namedMonth, month: 10, year: 2025))
        XCTAssertEqual(differences(RawQueryExpectation(year: 2025), produced), [])
        XCTAssertEqual(differences(RawQueryExpectation(year: 2024), produced).map(\.field), ["year"])
        XCTAssertEqual(differences(RawQueryExpectation(minAmount: 5, maxAmount: 6), RawQuery(intent: .total)).map(\.field), ["minAmount", "maxAmount"])
    }

    func test_aWholeYearWithNoYearMeansThisYear() {
        let expected = RawQueryExpectation(period: P(.wholeYear))
        let data = Support.dataset(Support.sampleRows + [Support.row(1, 5, 1, "Old", year: 2025)])
        func score(_ year: Int) -> [String] {
            HarnessScoring.endToEndDifferences(
                expected: expected, validation: QueryValidator.validate(RawQuery(intent: .total, period: P(.wholeYear, year: year)), in: data),
                now: Support.now, calendar: Support.utc
            )
        }
        XCTAssertEqual(score(2026), [])
        XCTAssertEqual(score(2025), ["period"])
        XCTAssertTrue(HarnessScoring.periodsAgree(P(.wholeYear), P(.wholeYear, year: 2026), now: Support.now, calendar: Support.utc))
    }

    func test_heldOutPhrasesAreDisjointFromTheCatalogAndExpectSomething() {
        let catalog = Set(AskHarnessFixtures.all.map { $0.phrase.lowercased() })
        let heldOut = AskHarnessFixtures.heldOut
        XCTAssertGreaterThanOrEqual(heldOut.count, 25)
        XCTAssertEqual(Set(heldOut.map(\.phrase)).count, heldOut.count)
        for fixture in heldOut {
            XCTAssertFalse(catalog.contains(fixture.phrase.lowercased()), fixture.phrase)
            XCTAssertNotEqual(fixture.expected, RawQueryExpectation(), fixture.phrase)
        }
    }

    func test_secondHeldOutSetIsDisjointFromTheFirstAndTheCatalog() {
        let first = Set(AskHarnessFixtures.heldOut.map { $0.phrase.lowercased() })
        let catalog = Set(AskHarnessFixtures.all.map { $0.phrase.lowercased() })
        let second = AskHarnessFixtures.heldOut2
        XCTAssertEqual(second.count, 30)
        XCTAssertEqual(Set(second.map(\.phrase)).count, second.count)
        for fixture in second {
            XCTAssertFalse(first.contains(fixture.phrase.lowercased()), fixture.phrase)
            XCTAssertFalse(catalog.contains(fixture.phrase.lowercased()), fixture.phrase)
            XCTAssertNotEqual(fixture.expected, RawQueryExpectation(), fixture.phrase)
        }
        XCTAssertEqual(HarnessSet.heldOut2.fixtures.count, 30)
        XCTAssertEqual(HarnessSet.heldOut2.reportFileName, "ask-harness-heldout2.json")
    }

    func test_theLastMonthBudgetAndDateRangeItemsAreAnnotatedAndNothingElseIsEdited() {
        let budgetItems = (AskHarnessFixtures.all + AskHarnessFixtures.heldOut + AskHarnessFixtures.heldOut2).filter { $0.item == 28 }
        XCTAssertEqual(budgetItems.map(\.phrase), [
            "Did I hit my budget last month?", "Did I stay within my budget last month?", "Did I go over budget last month?",
        ])
        for fixture in budgetItems {
            XCTAssertEqual(fixture.endToEndRejection, .budgetScope, fixture.phrase)
            XCTAssertEqual(fixture.expected, RawQueryExpectation(intent: .budget), "the raw expectation is untouched: \(fixture.phrase)")
        }
        let range = try? XCTUnwrap(AskHarnessFixtures.all.first { $0.item == 49 })
        XCTAssertEqual(range?.endToEndRejection, .unsupportedPeriod)
        XCTAssertEqual(range?.expected, RawQueryExpectation(intent: .compare))
        let annotated = (AskHarnessFixtures.all + AskHarnessFixtures.heldOut + AskHarnessFixtures.heldOut2).filter { $0.endToEndRejection != nil }
        XCTAssertEqual(annotated.count, 4, "only those four are annotated")
    }

    func test_theReviewedSetIsItsOwnSetWithItsOwnFile() throws {
        let reviewed = AskHarnessFixtures.reviewed
        XCTAssertGreaterThanOrEqual(reviewed.count, 24)
        XCTAssertLessThanOrEqual(reviewed.count, 32)
        XCTAssertEqual(Set(reviewed.map(\.phrase)).count, reviewed.count)
        let others = Set((AskHarnessFixtures.all + AskHarnessFixtures.heldOut + AskHarnessFixtures.heldOut2).map { $0.phrase.lowercased() })
        for fixture in reviewed {
            XCTAssertFalse(others.contains(fixture.phrase.lowercased()), fixture.phrase)
            XCTAssertNotEqual(fixture.expected, RawQueryExpectation(), fixture.phrase)
            for period in [fixture.expected.period, fixture.expected.comparePeriod].compactMap({ $0 }) {
                if case .failure = PeriodResolver.resolve(
                    period.kind == .wholeYear && period.year == nil ? P(.wholeYear, year: 2026) : period, now: Support.now, calendar: Support.utc
                ) { XCTFail("period of \(fixture.phrase) does not resolve") }
            }
        }
        XCTAssertEqual(HarnessSet.reviewed.fixtures, reviewed)
        XCTAssertEqual(HarnessSet.reviewed.reportFileName, "ask-harness-reviewed.json")
        let nameQuestions = reviewed.filter(\.acceptsNameNotFound)
        XCTAssertGreaterThanOrEqual(nameQuestions.count, 3, "a name question may be refused by name when the store lacks it")
        XCTAssertTrue(reviewed.contains { $0.endToEndRejection == .budgetScope })
        XCTAssertTrue(reviewed.contains { $0.endToEndRejection == .unsupportedPeriod })
        XCTAssertTrue(reviewed.contains { $0.endToEndRejection == .nameNotFound })
        let phrases = reviewed.map { $0.phrase.lowercased() }
        for needle in ["2025", "since", "week of", "this year", "120 days", "before", "between", "budget", "$500", "fifty dollars", "$20 charges",
                       "average", "most often", "seven eleven", "uber eats", "zzyzx", "start of the year", "first week of last month", "excluding rent",
                       "groceries at whole foods", "84 charge", "over $3,000"] {
            XCTAssertTrue(phrases.contains { $0.contains(needle) }, "the reviewed set should ask about \(needle)")
        }
    }

    func test_eachSetHasItsOwnFixturesAndFile() {
        XCTAssertEqual(HarnessSet.catalog.fixtures.count, AskHarnessFixtures.all.count)
        XCTAssertEqual(HarnessSet.heldOut.fixtures.count, AskHarnessFixtures.heldOut.count)
        XCTAssertEqual(HarnessSet.catalog.reportFileName, "ask-harness-results.json")
        XCTAssertEqual(HarnessSet.heldOut.reportFileName, "ask-harness-heldout.json")
    }
}
#endif
