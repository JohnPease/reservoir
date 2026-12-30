import FoundationModels
import XCTest
@testable import Reservoir

#if DEBUG
/// Every phrase of the catalog and both held-out lists, with the form the model should give for it
/// (written by hand from each fixture's expectation), through grounding. The words must neither refuse
/// an ordinary question nor add or drop a name: a rule that does is wrong in general and gets fixed
/// as a rule, never for one phrase. The only refusals are the ones the fixtures themselves say they expect.
@available(iOS 27.0, *)
final class FixtureGroundingTests: XCTestCase {
    private typealias Support = SpendingTestSupport

    override func setUpWithError() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("needs the iOS 27 FoundationModels API") }
    }

    private static let weekdays = QuerySpec.PeriodSpec.weekdayNames

    private func periodSpec(_ period: RawQuery.Period) -> QuerySpec.PeriodSpec {
        if period.kind == .lastNMonths { return .init(kind: "monthsAgo", monthsAgo: period.nMonths) }
        return .init(
            kind: period.kind.rawValue, monthsAgo: period.monthsAgo, month: period.month, day: period.day,
            weekday: period.weekday.map { Self.weekdays[$0 - 1] }, nDays: period.nDays
        )
    }

    /// The form the model should give for `fixture`.
    private func spec(for fixture: HarnessFixture) -> QuerySpec {
        let expected = fixture.expected
        return QuerySpec(
            intent: (expected.intent ?? .total).rawValue, metric: expected.metric?.rawValue,
            period: expected.period.map(periodSpec), comparePeriod: expected.comparePeriod.map(periodSpec),
            groupBy: expected.groupBy?.map(\.rawValue),
            merchantText: expected.merchantText?.first, categoryText: expected.categoryText?.first, accountText: expected.accountText?.first,
            fixedVariable: expected.fixedVariable?.rawValue, approximateAmount: expected.approximateAmount,
            minAmount: expected.minAmount, maxAmount: expected.maxAmount, pendingOnly: expected.pendingOnly, manualOnly: expected.manualOnly,
            limit: expected.limit, sort: expected.sort?.rawValue
        )
    }

    func test_noFixturePhraseIsRefusedAndNoNameIsAddedOrDropped() {
        let fixtures = AskHarnessFixtures.all + AskHarnessFixtures.heldOut + AskHarnessFixtures.heldOut2
        XCTAssertGreaterThan(fixtures.count, 100)
        for fixture in fixtures {
            let form = spec(for: fixture)
            let raw = form.raw(question: fixture.phrase)
            let refused: QueryRejection.Kind? = fixture.endToEndRejection
            // Only the fixtures that say they are refused are refused; budget items 28 are refused by the budget rule
            // and item 49 by the period rule, and both leave the form's own fields alone.
            XCTAssertEqual(raw.refusal?.kind, refused, fixture.phrase)
            XCTAssertEqual(raw.intent, RawQuery.Intent(rawValue: form.intent), fixture.phrase)
            XCTAssertEqual(raw.merchantText, form.merchantText, "merchant: \(fixture.phrase)")
            XCTAssertEqual(raw.categoryText, form.categoryText, "category: \(fixture.phrase)")
            XCTAssertEqual(raw.accountText, form.accountText, "account: \(fixture.phrase)")
            XCTAssertEqual(raw.otherNames, [], "other names: \(fixture.phrase)")
            XCTAssertEqual(raw.approximateAmount, fixture.expected.approximateAmount, "amount: \(fixture.phrase)")
            XCTAssertEqual(raw.minAmount, fixture.expected.minAmount, fixture.phrase)
            XCTAssertEqual(raw.maxAmount, fixture.expected.maxAmount, fixture.phrase)
            if let metric = fixture.expected.metric { XCTAssertEqual(raw.metric, metric, "metric: \(fixture.phrase)") }
        }
    }

    func test_theReviewedPhrasesGroundTheWayTheirExpectationsSay() {
        for fixture in AskHarnessFixtures.reviewed {
            let raw = spec(for: fixture).raw(question: fixture.phrase)
            // A budget for a named category is refused once the name is found in the data: grounding only reads it.
            let namedBudget = fixture.endToEndRejection == .budgetScope && raw.refusal == nil
            if namedBudget {
                XCTAssertNotNil(raw.merchantText ?? raw.categoryText ?? raw.accountText, fixture.phrase)
            } else {
                XCTAssertEqual(raw.refusal?.kind, fixture.endToEndRejection == .nameNotFound ? nil : fixture.endToEndRejection, fixture.phrase)
            }
            if let intent = fixture.expected.intent, fixture.endToEndRejection == nil { XCTAssertEqual(raw.intent, intent, fixture.phrase) }
            let differences = HarnessScoring.differences(expected: fixture.expected, produced: raw, now: Support.now, calendar: Support.utc)
            // Raw names come from the model; the rest the words settle.
            XCTAssertEqual(differences.filter { !["merchantText", "categoryText", "accountText", "period", "comparePeriod"].contains($0.field) }, [], fixture.phrase)
        }
    }
}
#endif
