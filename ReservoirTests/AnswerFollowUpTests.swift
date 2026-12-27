import XCTest
@testable import Reservoir

final class AnswerFollowUpTests: XCTestCase {
    private typealias Support = SpendingTestSupport
    private typealias P = RawQuery.Period

    /// Sep seed, November $2,100 over three purchases, December $1,000 so far: every kind of
    /// follow-up has something to show.
    private var data: SpendingDataset {
        Support.dataset([
            Support.row(9, 15, 10, "Seed"),
            Support.row(11, 3, 1000, "Landlord", category: "RENT", detailed: nil), Support.row(11, 10, 500, "Market"),
            Support.row(11, 20, 600, "Market"),
            Support.row(12, 2, 700, "Landlord", category: "RENT", detailed: nil), Support.row(12, 9, 300, "Market"),
        ])
    }

    private func answer(_ raw: RawQuery, in dataset: SpendingDataset? = nil) throws -> SpendingAnswer {
        let dataset = dataset ?? data
        guard case .valid(let request) = QueryValidator.validate(raw, in: dataset) else {
            XCTFail("rejected: \(raw)")
            throw UnexpectedShape("rejected")
        }
        return AnswerTemplates.answer(for: SpendingQueryExecutor.execute(request, in: dataset), request: request, dataset: dataset)
    }

    private func offered(_ raw: RawQuery, in dataset: SpendingDataset? = nil) throws -> [AnswerFollowUp] {
        try answer(raw, in: dataset).context?.offers.map(\.followUp) ?? []
    }

    // MARK: The table

    func test_aTotalOffersByCategoryThenTheMonthBefore() throws {
        let context = try XCTUnwrap(answer(RawQuery(intent: .total, period: P(.thisMonth))).context)
        XCTAssertEqual(context.offers.map(\.followUp), [.byCategory, .versusMonthBefore])
        XCTAssertEqual(context.offers.map(\.label), ["By category", "vs November"])
        XCTAssertEqual(context.offers.map(\.accessibilityLabel), ["By category", "Compare with November"])
    }

    func test_aCategoryBreakdownOffersTheMonthBeforeAndBiggest() throws {
        let context = try XCTUnwrap(answer(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.category])).context)
        XCTAssertEqual(context.offers.map(\.followUp), [.versusMonthBefore, .biggest])
        XCTAssertEqual(context.offers.map(\.label), ["vs November", "Biggest"])
        XCTAssertEqual(context.offers.last?.accessibilityLabel, "Biggest purchases")
    }

    func test_anyOtherBreakdownOffersByCategoryAndTheMonthBefore() throws {
        for dimension in [RawQuery.Dimension.merchant, .fixedVariable] {
            XCTAssertEqual(
                try offered(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [dimension])), [.byCategory, .versusMonthBefore],
                "\(dimension)"
            )
        }
    }

    func test_aComparisonAndAPurchaseListOfferByCategory() throws {
        XCTAssertEqual(try offered(RawQuery(intent: .compare, period: P(.thisMonth), groupBy: [.category])), [.byCategory])
        XCTAssertEqual(try offered(RawQuery(intent: .transactions, period: P(.thisMonth))), [.byCategory])
    }

    func test_anActiveBudgetOffersByCategoryAndAnInactiveOneNothing() throws {
        let active = BudgetFacts(isSet: true, isActive: true, statusSentence: "Day 15 of 31.", spentTowardBudget: 1000)
        XCTAssertEqual(try offered(RawQuery(intent: .budget), in: Support.dataset(data.rows, budget: active)), [.byCategory])
        let inactive = BudgetFacts(isSet: true, isActive: false)
        XCTAssertEqual(try offered(RawQuery(intent: .budget), in: Support.dataset(data.rows, budget: inactive)), [])
        XCTAssertEqual(try offered(RawQuery(intent: .budget), in: Support.dataset(data.rows)), [])
    }

    func test_nothingFoundOffersNothing() throws {
        let answer = try answer(RawQuery(intent: .total, period: P(.yesterday), merchantText: "Landlord"))
        XCTAssertEqual(answer.context?.offers, [])
        XCTAssertEqual(answer.context?.route, .today)
    }

    // MARK: Dropped follow-ups

    func test_byCategoryIsDroppedWhenTheQuestionNamesAMerchantOrOneCategory() throws {
        XCTAssertEqual(try offered(RawQuery(intent: .total, period: P(.thisMonth), merchantText: "Market")), [.versusMonthBefore])
        XCTAssertEqual(try offered(RawQuery(intent: .total, period: P(.thisMonth), categoryText: "rent")), [.versusMonthBefore])
        XCTAssertEqual(try offered(RawQuery(intent: .compare, period: P(.thisMonth), groupBy: [.category], merchantText: "Market")), [])
    }

    func test_theMonthBeforeIsDroppedForAPartOfAMonthOrMissingHistory() throws {
        let withYesterday = Support.dataset(data.rows + [Support.row(12, 14, 20, "Cafe")])
        XCTAssertEqual(try offered(RawQuery(intent: .total, period: P(.yesterday)), in: withYesterday), [.byCategory])
        let firstMonth = Support.dataset([Support.row(11, 3, 100, "A"), Support.row(12, 3, 100, "A")])
        XCTAssertEqual(try offered(RawQuery(intent: .total, period: P(.thisMonth)), in: firstMonth), [.byCategory])
        XCTAssertEqual(try offered(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.category]), in: firstMonth), [.biggest])
    }

    func test_aFollowUpThatWouldFindNothingIsDropped() throws {
        // November had no spending at the matched merchant, so "vs November" would be empty.
        let rows = [Support.row(9, 15, 10, "Seed"), Support.row(11, 3, 100, "Other"), Support.row(12, 3, 40, "Cafe")]
        XCTAssertEqual(try offered(RawQuery(intent: .total, period: P(.thisMonth), merchantText: "Cafe"), in: Support.dataset(rows)), [.versusMonthBefore])
        // An active budget with nothing spent yet this month: "By category" would be empty.
        let active = BudgetFacts(isSet: true, isActive: true, statusSentence: "Day 15 of 31.", spentTowardBudget: 0)
        let quiet = Support.dataset([Support.row(11, 3, 100, "Other")], budget: active)
        XCTAssertEqual(try offered(RawQuery(intent: .budget), in: quiet), [])
    }

    func test_everyOfferedFollowUpRunsToSomething() throws {
        let dataset = data
        let questions = [
            RawQuery(intent: .total, period: P(.thisMonth)),
            RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.category]),
            RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.merchant]),
            RawQuery(intent: .compare, period: P(.thisMonth), groupBy: [.category]),
            RawQuery(intent: .transactions, period: P(.monthsAgo, monthsAgo: 1)),
            RawQuery(intent: .total, period: P(.thisMonth), merchantText: "Market"),
        ]
        for question in questions {
            guard case .valid(let request) = QueryValidator.validate(question, in: dataset) else { return XCTFail("rejected") }
            let context = try XCTUnwrap(answer(question).context)
            XCTAssertFalse(context.offers.isEmpty, "\(question.intent)")
            for offer in context.offers {
                let next = try XCTUnwrap(AnswerFollowUps.request(for: offer.followUp, from: request, dataset: dataset))
                switch SpendingQueryExecutor.execute(next, in: dataset) {
                case .empty, .notYetSupported: XCTFail("\(question.intent) offered \(offer.followUp) with nothing behind it")
                default: break
                }
            }
        }
    }

    func test_followUpsAreAtMostTwo() {
        XCTAssertEqual(AnswerFollowUps.maximumOffers, 2)
    }

    // MARK: The requests

    func test_byCategoryKeepsThePeriodAndFilters() throws {
        let dataset = data
        guard case .valid(let request) = QueryValidator.validate(
            RawQuery(intent: .total, period: P(.monthsAgo, monthsAgo: 1), merchantText: "Market", sort: .oldestFirst), in: dataset
        ) else { return XCTFail("rejected") }
        var tagged = request
        tagged.clamps = [.periodDefaulted]
        let next = try XCTUnwrap(AnswerFollowUps.request(for: .byCategory, from: tagged, dataset: dataset))
        XCTAssertEqual(next.intent, .breakdown)
        XCTAssertEqual(next.metric, .sum)
        XCTAssertEqual(next.groupBy, [.category])
        XCTAssertEqual(next.period, request.period)
        XCTAssertEqual(next.filters, request.filters)
        XCTAssertEqual(next.clamps, [])
        XCTAssertNil(next.comparePeriod)
    }

    func test_byCategoryFromABudgetIsThisMonthWithNoFilters() throws {
        let dataset = data
        guard case .valid(let request) = QueryValidator.validate(RawQuery(intent: .budget, fixedVariable: .fixed), in: dataset) else { return XCTFail("rejected") }
        XCTAssertEqual(request.filters.fixedVariable, .fixed)
        let next = try XCTUnwrap(AnswerFollowUps.request(for: .byCategory, from: request, dataset: dataset))
        XCTAssertEqual(next.intent, .breakdown)
        XCTAssertTrue(next.filters.isEmpty)
        XCTAssertEqual(next.period.kind, .thisMonth)
        XCTAssertEqual(next.period.start, Support.date(2026, 12, 1, hour: 0))
        XCTAssertNil(AnswerFollowUps.request(for: .versusMonthBefore, from: request, dataset: dataset))
        XCTAssertNil(AnswerFollowUps.request(for: .biggest, from: request, dataset: dataset))
    }

    func test_theMonthBeforeRequestComparesByCategoryWithTheSliceOfTheMonthBefore() throws {
        let dataset = data
        guard case .valid(let request) = QueryValidator.validate(RawQuery(intent: .total, period: P(.thisMonth)), in: dataset) else { return XCTFail("rejected") }
        let next = try XCTUnwrap(AnswerFollowUps.request(for: .versusMonthBefore, from: request, dataset: dataset))
        XCTAssertEqual(next.intent, .compare)
        XCTAssertEqual(next.groupBy, [.category])
        XCTAssertEqual(next.limit, 10)
        XCTAssertEqual(next.comparePeriod?.start, Support.date(2026, 11, 1, hour: 0))
        XCTAssertEqual(next.comparePeriod?.isSameDaysSlice, true)
        guard case .comparison = SpendingQueryExecutor.execute(next, in: dataset) else { return XCTFail("not a comparison") }
    }

    func test_biggestIsFiveLargestPurchases() throws {
        let dataset = data
        guard case .valid(let request) = QueryValidator.validate(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.category]), in: dataset) else { return XCTFail("rejected") }
        let next = try XCTUnwrap(AnswerFollowUps.request(for: .biggest, from: request, dataset: dataset))
        XCTAssertEqual(next.intent, .transactions)
        XCTAssertEqual(next.sort, .largestFirst)
        XCTAssertEqual(next.limit, 5)
        XCTAssertEqual(next.groupBy, [])
        XCTAssertEqual(next.period, request.period)
    }

    func test_followUpKindsRoundTripTheirRawValues() {
        XCTAssertEqual(AnswerFollowUp.allCases.map(\.rawValue), ["byCategory", "versusMonthBefore", "biggest"])
        for kind in AnswerFollowUp.allCases { XCTAssertEqual(AnswerFollowUp(rawValue: kind.rawValue), kind) }
        XCTAssertNil(AnswerFollowUp(rawValue: "nonsense"))
    }

    // MARK: Routes

    private func route(_ raw: RawQuery, in dataset: SpendingDataset? = nil) throws -> AppRoute {
        try XCTUnwrap(answer(raw, in: dataset).context?.route)
    }

    func test_routesFollowTheTable() throws {
        let december = AppRoute.MonthKey(year: 2026, month: 12)
        XCTAssertEqual(try route(RawQuery(intent: .total, period: P(.thisMonth))), .categories(month: december))
        XCTAssertEqual(try route(RawQuery(intent: .total, period: P(.monthsAgo, monthsAgo: 1))), .categories(month: .init(year: 2026, month: 11)))
        XCTAssertEqual(
            try route(RawQuery(intent: .total, period: P(.thisMonth), merchantText: "Market")),
            .charges(month: december, scope: .merchant("Market"))
        )
        XCTAssertEqual(
            try route(RawQuery(intent: .total, period: P(.thisMonth), categoryText: "rent")),
            .charges(month: december, scope: .category(primary: "RENT", detailed: nil))
        )
        XCTAssertEqual(try route(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.category])), .categories(month: december))
        XCTAssertEqual(try route(RawQuery(intent: .compare, period: P(.thisMonth), groupBy: [.category])), .categories(month: december))
        XCTAssertEqual(try route(RawQuery(intent: .transactions, period: P(.thisMonth))), .charges(month: december, scope: .all))
        XCTAssertEqual(
            try route(RawQuery(intent: .transactions, period: P(.thisMonth), merchantText: "Market")),
            .charges(month: december, scope: .merchant("Market"))
        )
    }

    func test_budgetOpensTheBudgetMonthPageAndFixedLinesOpenToday() throws {
        let active = BudgetFacts(isSet: true, isActive: true, statusSentence: "Day 15 of 31.", spentTowardBudget: 1000)
        XCTAssertEqual(try route(RawQuery(intent: .budget), in: Support.dataset(data.rows, budget: active)), .budgetMonth)
        XCTAssertEqual(try route(RawQuery(intent: .budget), in: Support.dataset(data.rows)), .today)
    }

    func test_theMonthIsTheOneHoldingThePeriodsLastDay() throws {
        XCTAssertEqual(
            try route(RawQuery(intent: .total, period: P(.lastNDays, nDays: 30))), .categories(month: .init(year: 2026, month: 12))
        )
        let january = Support.dataset(
            [Support.row(12, 22, 10, "A", year: 2026), Support.row(1, 1, 5, "A", year: 2027)], now: Support.date(2027, 1, 2)
        )
        XCTAssertEqual(try route(RawQuery(intent: .total, period: P(.lastWeek)), in: january), .categories(month: .init(year: 2026, month: 12)))
        XCTAssertEqual(try route(RawQuery(intent: .total, period: P(.thisWeek)), in: january), .categories(month: .init(year: 2027, month: 1)))
    }
}
