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

    // MARK: Routes that must not land on an empty month (reservoir-yfd)

    /// New Year's Day: the current month has nothing in it yet.
    private var newYear: SpendingDataset {
        Support.dataset([
            Support.row(8, 2, 5, "Seed"),
            Support.row(10, 4, 50, "Amazon"), Support.row(11, 6, 300, "Amazon"), Support.row(12, 9, 20, "Amazon"),
            Support.row(12, 20, 40, "Elsewhere"),
        ], now: Support.date(2027, 1, 1))
    }

    func test_biggestUnderASixMonthCardOpensEveryMonthOfItsPeriod() throws {
        let dataset = newYear
        let trend = RawQuery(intent: .breakdown, period: P(.lastNMonths, nMonths: 6), groupBy: [.month], merchantText: "Amazon")
        guard case .valid(let request) = QueryValidator.validate(trend, in: dataset) else { return XCTFail("rejected") }
        let amazon = AppRoute.ChargesScope.merchant("Amazon")
        let wholeRange = AppRoute.charges(month: .init(year: 2027, month: 1), from: .init(year: 2026, month: 8), scope: amazon)
        XCTAssertEqual(try route(trend, in: dataset), wholeRange)
        let biggest = try XCTUnwrap(AnswerFollowUps.request(for: .biggest, from: request, dataset: dataset))
        let result = SpendingQueryExecutor.execute(biggest, in: dataset)
        XCTAssertEqual(
            AnswerFollowUps.route(for: result, request: biggest, dataset: dataset), wholeRange,
            "Biggest keeps the six months, so its Open shows them all, not the empty January"
        )
    }

    func test_anAnswerOverSeveralMonthsOpensAllItsChargesOrTheLatestMonthWithMatchingOnes() throws {
        let dataset = newYear
        let december = AppRoute.MonthKey(year: 2026, month: 12)
        let sixMonths = P(.lastNMonths, nMonths: 6)
        XCTAssertEqual(
            try route(RawQuery(intent: .total, period: sixMonths, merchantText: "Amazon"), in: dataset),
            .charges(month: .init(year: 2027, month: 1), from: .init(year: 2026, month: 8), scope: .merchant("Amazon"))
        )
        XCTAssertEqual(try route(RawQuery(intent: .total, period: P(.lastNDays, nDays: 30)), in: dataset), .categories(month: december))
        XCTAssertEqual(try route(RawQuery(intent: .breakdown, period: sixMonths, groupBy: [.month]), in: dataset), .categories(month: december))
        XCTAssertEqual(try route(RawQuery(intent: .breakdown, period: sixMonths, groupBy: [.category]), in: dataset), .categories(month: december))
    }

    func test_aComparisonStillOpensTheMonthItIsAbout() throws {
        let rows = newYear.rows + [Support.row(1, 1, 5, "Elsewhere", year: 2027)]
        let dataset = Support.dataset(rows, now: Support.date(2027, 1, 1, hour: 18))
        let compare = RawQuery(intent: .compare, period: P(.thisMonth), groupBy: [.category], merchantText: "Amazon")
        guard case .valid(let request) = QueryValidator.validate(compare, in: dataset) else { return XCTFail("rejected") }
        let result = QueryResult.comparison(PeriodComparison(total: 0, previousTotal: 20, comparesPartialMonth: true, movers: []))
        XCTAssertEqual(
            AnswerFollowUps.route(for: result, request: request, dataset: dataset), .categories(month: .init(year: 2027, month: 1))
        )
    }

    /// The link must be one the app accepts: a charge dated ahead must not send it to a month to come.
    func test_aChargeDatedAheadDoesNotOpenAFutureMonth() throws {
        let dataset = Support.dataset(
            [Support.row(11, 1, 5, "Seed"), Support.row(12, 5, 10, "Cafe"), Support.row(1, 2, 90, "Cafe", year: 2027)],
            now: Support.date(2026, 12, 31)
        )
        let opened = try route(RawQuery(intent: .transactions, period: P(.thisWeek), merchantText: "Cafe"), in: dataset)
        XCTAssertNotNil(AppRoute(url: opened.url, now: dataset.now, calendar: dataset.calendar))
    }

    func test_aPeriodThatStartsInAnEarlierMonthOpensFromThatMonthAndOneMonthHasNoFrom() throws {
        let november = AppRoute.MonthKey(year: 2026, month: 11)
        let december = AppRoute.MonthKey(year: 2026, month: 12)
        XCTAssertEqual(
            try route(RawQuery(intent: .total, period: P(.lastNDays, nDays: 30), merchantText: "Market")),
            .charges(month: december, from: november, scope: .merchant("Market"))
        )
        XCTAssertEqual(
            try route(RawQuery(intent: .transactions, period: P(.lastNMonths, nMonths: 3), categoryText: "rent")),
            .charges(month: december, from: .init(year: 2026, month: 10), scope: .category(primary: "RENT", detailed: nil))
        )
        XCTAssertEqual(
            try route(RawQuery(intent: .transactions, period: P(.lastNMonths, nMonths: 2))),
            .charges(month: december, from: november, scope: .all)
        )
        XCTAssertEqual(
            try route(RawQuery(intent: .total, period: P(.monthsAgo, monthsAgo: 1), merchantText: "Market")),
            .charges(month: november, scope: .merchant("Market"))
        )
    }

    func test_aPeriodCrossingAYearEndOpensFromTheEarlierYear() throws {
        let january = Support.dataset(
            [Support.row(12, 22, 10, "Cafe"), Support.row(1, 1, 5, "Cafe", year: 2027)], now: Support.date(2027, 1, 2)
        )
        XCTAssertEqual(
            try route(RawQuery(intent: .total, period: P(.lastNDays, nDays: 30), merchantText: "Cafe"), in: january),
            .charges(month: .init(year: 2027, month: 1), from: .init(year: 2026, month: 12), scope: .merchant("Cafe"))
        )
    }

    func test_theCategoriesMonthIsTheLatestOneWithRowsMatchingTheFilters() throws {
        let dataset = Support.dataset(
            [
                Support.row(9, 3, 20, "Seed"), Support.row(10, 4, 30, "Cafe", category: "FOOD_AND_DRINK"),
                Support.row(11, 6, 70, "Shop", category: "GENERAL_MERCHANDISE"), Support.row(12, 6, 90, "Shop", category: "GENERAL_MERCHANDISE"),
            ]
        )
        // A breakdown opens the categories screen, for the latest month with food in it: it stops in October.
        let food = RawQuery(intent: .breakdown, period: P(.lastNMonths, nMonths: 4), groupBy: [.merchant], categoryText: "food")
        guard case .valid(let request) = QueryValidator.validate(food, in: dataset) else { return XCTFail("rejected") }
        let result = SpendingQueryExecutor.execute(request, in: dataset)
        XCTAssertEqual(
            AnswerFollowUps.route(for: result, request: request, dataset: dataset), .categories(month: .init(year: 2026, month: 10))
        )
    }
}
