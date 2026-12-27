import XCTest
@testable import Reservoir

final class AnswerVisualBuilderTests: XCTestCase {
    private typealias Support = SpendingTestSupport
    private typealias P = RawQuery.Period
    private typealias Row = SpendingDataset.Row

    private func request(_ raw: RawQuery, in dataset: SpendingDataset) throws -> QueryRequest {
        guard case .valid(let request) = QueryValidator.validate(raw, in: dataset) else {
            XCTFail("rejected: \(raw)")
            throw UnexpectedShape("rejected")
        }
        return request
    }

    private func answer(_ raw: RawQuery, in dataset: SpendingDataset) throws -> SpendingAnswer {
        let request = try request(raw, in: dataset)
        return AnswerTemplates.answer(for: SpendingQueryExecutor.execute(request, in: dataset), request: request, dataset: dataset)
    }

    private func visual(_ raw: RawQuery, in dataset: SpendingDataset) throws -> AnswerVisual? {
        try answer(raw, in: dataset).card.visual
    }

    private func total(_ raw: RawQuery, in dataset: SpendingDataset) throws -> AnswerVisual.Total {
        guard case .total(let total) = try visual(raw, in: dataset) else { throw UnexpectedShape("not a total visual") }
        return total
    }

    /// Sep through Dec: November $2,100 (to the 15th $1,500), December $1,000 so far, on day 15.
    private var months: SpendingDataset {
        Support.dataset([
            Support.row(9, 15, 10, "Seed"),
            Support.row(11, 3, 1000, "Landlord"), Support.row(11, 10, 500, "Market"), Support.row(11, 20, 600, "Market"),
            Support.row(12, 2, 700, "Landlord"), Support.row(12, 9, 300, "Market"),
        ])
    }

    // MARK: Total

    func test_totalInProgressHasABarAgainstTheSameDaysOfLastMonth() throws {
        let card = try total(RawQuery(intent: .total, period: P(.thisMonth)), in: months)
        XCTAssertEqual(card.title, "December so far")
        XCTAssertEqual(card.big, "$1,000")
        XCTAssertEqual(card.sub, "2 purchases by day 15 of 31")
        XCTAssertNil(card.scope)
        let bar = try XCTUnwrap(card.bar)
        XCTAssertEqual(bar.fill, 1000.0 / 2100, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(bar.tick), 1500.0 / 2100, accuracy: 1e-9)
        XCTAssertEqual(bar.trackWidth, 1)
        XCTAssertEqual(bar.leftText, "$500 less than Nov 15")
        XCTAssertEqual(bar.rightText, "Nov $2,100")
    }

    func test_theBarsPriorFigureIsTheComparisonAnswersPreviousTotal() throws {
        let request = try request(RawQuery(intent: .compare, period: P(.thisMonth), groupBy: [.category]), in: months)
        guard case .comparison(let comparison) = SpendingQueryExecutor.execute(request, in: months) else { throw UnexpectedShape("not a comparison") }
        let prior = try XCTUnwrap(SpendingQueryExecutor.priorMonth(of: request.period, filters: request.filters, in: months))
        XCTAssertEqual(prior.toDate, comparison.previousTotal)
        XCTAssertEqual(prior.total, 2100)
    }

    func test_aMoreThanLastMonthBarScalesToThisMonth() throws {
        let data = Support.dataset([
            Support.row(9, 15, 10, "Seed"), Support.row(11, 3, 100, "A"), Support.row(11, 20, 100, "A"),
            Support.row(12, 2, 600, "B"),
        ])
        let bar = try XCTUnwrap(total(RawQuery(intent: .total, period: P(.thisMonth)), in: data).bar)
        XCTAssertEqual(bar.fill, 1)
        XCTAssertEqual(bar.trackWidth, 200.0 / 600, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(bar.tick), 100.0 / 600, accuracy: 1e-9)
        XCTAssertEqual(bar.leftText, "$500 more than Nov 15")
    }

    func test_equalToLastMonthSaysAboutTheSame() throws {
        let data = Support.dataset([Support.row(9, 15, 1, "Seed"), Support.row(11, 3, 400, "A"), Support.row(12, 3, 400, "A")])
        let bar = try XCTUnwrap(total(RawQuery(intent: .total, period: P(.thisMonth)), in: data).bar)
        XCTAssertEqual(bar.leftText, "About the same as Nov 15")
        // $400.20 and $400.40 are both said as "$400": never "$0 more".
        let close = Support.dataset([
            Support.row(9, 15, 1, "Seed"), Support.row(11, 3, Decimal(string: "400.20")!, "A"), Support.row(12, 3, Decimal(string: "400.40")!, "A"),
        ])
        XCTAssertEqual(try XCTUnwrap(total(RawQuery(intent: .total, period: P(.thisMonth)), in: close).bar).leftText, "About the same as Nov 15")
    }

    func test_aCompletedMonthComparesWithTheWholeMonthBefore() throws {
        let november = try total(RawQuery(intent: .total, period: P(.monthsAgo, monthsAgo: 1)), in: months)
        XCTAssertEqual(november.title, "November")
        XCTAssertEqual(november.big, "$2,100")
        XCTAssertEqual(november.sub, "3 purchases")
        XCTAssertNil(november.bar, "October has no spending")

        let data = Support.dataset([
            Support.row(9, 15, 10, "Seed"), Support.row(10, 5, 1000, "A"), Support.row(11, 3, 400, "B"),
        ])
        let less = try XCTUnwrap(total(RawQuery(intent: .total, period: P(.monthsAgo, monthsAgo: 1)), in: data).bar)
        XCTAssertEqual(less.leftText, "$600 less than October")
        XCTAssertEqual(less.rightText, "Oct $1,000")
        XCTAssertNil(less.tick, "no tick when the month did not outgrow the one before")
        XCTAssertEqual(less.fill, 0.4, accuracy: 1e-9)

        let more = Support.dataset([Support.row(9, 15, 10, "Seed"), Support.row(10, 5, 100, "A"), Support.row(11, 3, 400, "B")])
        let bigger = try XCTUnwrap(total(RawQuery(intent: .total, period: P(.monthsAgo, monthsAgo: 1)), in: more).bar)
        XCTAssertEqual(bigger.leftText, "$300 more than October")
        XCTAssertEqual(try XCTUnwrap(bigger.tick), 0.25, accuracy: 1e-9)
        XCTAssertEqual(bigger.trackWidth, 0.25, accuracy: 1e-9)
    }

    func test_noBarWhenTheMonthBeforeIsNotFullyInTheData() throws {
        let firstMonth = Support.dataset([Support.row(11, 3, 400, "B"), Support.row(12, 3, 100, "B")])
        XCTAssertNil(try total(RawQuery(intent: .total, period: P(.thisMonth)), in: firstMonth).bar)
        // Data starting at noon on the 1st does not cover that month's start.
        let partial = Support.dataset([Support.row(11, 1, 400, "B"), Support.row(12, 3, 100, "B")])
        XCTAssertNil(try total(RawQuery(intent: .total, period: P(.thisMonth)), in: partial).bar)
    }

    func test_noBarForAPartOfAMonthOrAnEmptyMonthBefore() throws {
        let yesterday = Support.dataset([Support.row(9, 15, 10, "Seed"), Support.row(11, 3, 100, "A"), Support.row(12, 14, 20, "B")])
        XCTAssertNil(try total(RawQuery(intent: .total, period: P(.yesterday)), in: yesterday).bar)
        let gap = Support.dataset([Support.row(9, 15, 10, "Seed"), Support.row(12, 3, 100, "B")])
        XCTAssertNil(try total(RawQuery(intent: .total, period: P(.thisMonth)), in: gap).bar)
    }

    func test_dayOneAndOnePurchase() throws {
        let now = Support.date(2026, 12, 1)
        let data = Support.dataset([Support.row(9, 15, 1, "Seed"), Support.row(11, 1, 50, "A"), Support.row(12, 1, 20, "B")], now: now)
        let card = try total(RawQuery(intent: .total, period: P(.thisMonth)), in: data)
        XCTAssertEqual(card.sub, "1 purchase by day 1 of 31")
        XCTAssertEqual(card.bar?.leftText, "$30 less than Nov 1")
    }

    func test_marchThirtiethAgainstFebruaryStopsAtTheTwentyEighth() throws {
        let now = Support.date(2027, 3, 30)
        let rows = [
            Support.row(9, 15, 1, "Seed", year: 2026), Support.row(2, 3, 300, "A", year: 2027), Support.row(2, 27, 200, "A", year: 2027),
            Support.row(3, 5, 100, "B", year: 2027),
        ]
        let data = Support.dataset(rows, now: now)
        let card = try total(RawQuery(intent: .total, period: P(.thisMonth)), in: data)
        XCTAssertEqual(card.sub, "1 purchase by day 30 of 31")
        XCTAssertEqual(card.bar?.leftText, "$400 less than Feb 28")
        XCTAssertEqual(card.bar?.rightText, "Feb $500")
        let compare = try answer(RawQuery(intent: .compare, period: P(.thisMonth), groupBy: [.category]), in: data)
        guard case .comparison(let comparison)? = compare.card.visual else { throw UnexpectedShape("no comparison visual") }
        XCTAssertEqual(comparison.title, "March 1\u{2013}30 vs February 1\u{2013}28")
    }

    func test_decemberAgainstJanuaryCrossesTheYear() throws {
        let now = Support.date(2027, 1, 20)
        let rows = [
            Support.row(9, 15, 1, "Seed", year: 2026), Support.row(12, 5, 300, "A", year: 2026), Support.row(12, 28, 100, "A", year: 2026),
            Support.row(1, 5, 150, "B", year: 2027),
        ]
        let data = Support.dataset(rows, now: now)
        let card = try total(RawQuery(intent: .total, period: P(.thisMonth)), in: data)
        XCTAssertEqual(card.title, "January so far")
        XCTAssertEqual(card.bar?.leftText, "$150 less than Dec 20")
        XCTAssertEqual(card.bar?.rightText, "Dec $400")
        let compare = try answer(RawQuery(intent: .compare, period: P(.thisMonth), groupBy: [.category]), in: data)
        guard case .comparison(let comparison)? = compare.card.visual else { throw UnexpectedShape("no comparison visual") }
        XCTAssertEqual(comparison.title, "January 1\u{2013}20 vs December 1\u{2013}20, 2026")
        XCTAssertEqual(comparison.previous.name, "December 2026")
    }

    func test_countMetricHasNoBar() throws {
        let card = try total(RawQuery(intent: .total, metric: .count, period: P(.thisMonth)), in: months)
        XCTAssertEqual(card.big, "2")
        XCTAssertEqual(card.sub, "purchases, $1,000 in total")
        XCTAssertNil(card.bar)
        let one = Support.dataset([Support.row(12, 3, 40, "Solo")])
        let single = try total(RawQuery(intent: .total, metric: .count, period: P(.thisMonth)), in: one)
        XCTAssertEqual(single.big, "1")
        XCTAssertEqual(single.sub, "purchase, $40 in total")
    }

    func test_refundsCanMakeTheTotalNegativeWithAnEmptyBar() throws {
        let data = Support.dataset([Support.row(9, 15, 1, "Seed"), Support.row(11, 3, 400, "A"), Support.row(12, 3, -50, "Refund")])
        let card = try total(RawQuery(intent: .total, period: P(.thisMonth)), in: data)
        XCTAssertEqual(card.big, "-$50")
        XCTAssertEqual(card.bar?.fill, 0)
        XCTAssertEqual(card.bar?.leftText, "$450 less than Nov 15")
    }

    func test_nothingFoundHasNoVisual() throws {
        XCTAssertNil(try visual(RawQuery(intent: .total, period: P(.yesterday), merchantText: "Landlord"), in: months))
    }

    // MARK: Scope

    func test_scopeNamesWhatTheAnswerIsLimitedTo() {
        func scope(_ filters: ResolvedFilters) -> String? { AnswerVisualBuilder.scope(filters) }
        XCTAssertNil(scope(ResolvedFilters()))
        XCTAssertEqual(scope(ResolvedFilters(merchants: ["Whole Foods"])), "Whole Foods")
        XCTAssertEqual(scope(ResolvedFilters(merchants: ["A", "B", "C"])), "A, B and 1 more")
        XCTAssertEqual(scope(ResolvedFilters(categories: [.init(name: "Food and drink", primary: "FOOD_AND_DRINK", detailed: nil)])), "Food and drink")
        XCTAssertEqual(scope(ResolvedFilters(accountNames: ["Chase Freedom"])), "Chase Freedom")
        XCTAssertEqual(scope(ResolvedFilters(accountNames: ["a", "b"], accountInstitution: "Chase")), "2 Chase accounts")
        XCTAssertEqual(scope(ResolvedFilters(fixedVariable: .fixed)), "Fixed bills")
        XCTAssertEqual(scope(ResolvedFilters(fixedVariable: .variable)), "Variable spending")
        XCTAssertEqual(scope(ResolvedFilters(pendingOnly: true)), "Pending")
        XCTAssertEqual(scope(ResolvedFilters(manualOnly: true)), "Added by hand")
        XCTAssertEqual(scope(ResolvedFilters(approximateAmount: 50)), "About $50")
        XCTAssertEqual(scope(ResolvedFilters(minAmount: 50)), "Over $50")
        XCTAssertEqual(scope(ResolvedFilters(maxAmount: 50)), "Under $50")
        XCTAssertEqual(scope(ResolvedFilters(minAmount: 20, maxAmount: 50)), "Between $20 and $50")
        XCTAssertEqual(
            scope(ResolvedFilters(merchants: ["Whole Foods"], minAmount: 5, pendingOnly: true)), "Whole Foods, Pending, Over $5"
        )
    }

    func test_aFilteredAnswerCarriesItsScopeAndItsOwnBar() throws {
        let card = try total(RawQuery(intent: .total, period: P(.thisMonth), merchantText: "Market"), in: months)
        XCTAssertEqual(card.scope, "Market")
        XCTAssertEqual(card.big, "$300")
        XCTAssertEqual(card.bar?.rightText, "Nov $1,100")
        XCTAssertEqual(card.bar?.leftText, "$200 less than Nov 15")
    }

    // MARK: Breakdown

    private func breakdown(_ raw: RawQuery, in dataset: SpendingDataset) throws -> AnswerVisual.Breakdown {
        guard case .breakdown(let breakdown) = try visual(raw, in: dataset) else { throw UnexpectedShape("not a breakdown visual") }
        return breakdown
    }

    private func categories(_ count: Int) -> SpendingDataset {
        let names = ["A", "B", "C", "D", "E", "F", "G", "H"]
        let rows = (0..<count).map { index in
            Support.row(12, 3 + index, Decimal(100 * (count - index)), "M\(index)", category: "CAT_\(names[index])", detailed: nil)
        }
        return Support.dataset(rows)
    }

    func test_fiveGroupsAreAllShownByName() throws {
        let card = try breakdown(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.category]), in: categories(5))
        XCTAssertEqual(card.title, "December so far")
        XCTAssertEqual(card.totalText, "$1,500")
        let rows = card.rows(limit: 5)
        XCTAssertEqual(rows.map(\.name), ["Cat a", "Cat b", "Cat c", "Cat d", "Cat e"])
        XCTAssertTrue(rows.allSatisfy { !$0.isRest })
        XCTAssertEqual(rows.map(\.share), ["33%", "27%", "20%", "13%", "7%"])
        XCTAssertEqual(rows.first?.fraction, 1)
        XCTAssertEqual(rows.last?.fraction ?? 0, 100.0 / 500, accuracy: 1e-9)
    }

    func test_sixGroupsShowFourAndEverythingElse() throws {
        let card = try breakdown(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.category]), in: categories(6))
        let rows = card.rows(limit: 5)
        XCTAssertEqual(rows.count, 5)
        XCTAssertEqual(rows.last?.name, "Everything else")
        XCTAssertEqual(rows.last?.isRest, true)
        XCTAssertEqual(rows.last?.amountText, "$300")
        let compact = card.rows(limit: 4)
        XCTAssertEqual(compact.map(\.name), ["Cat a", "Cat b", "Cat c", "Everything else"])
        XCTAssertEqual(compact.last?.amountText, "$600")
    }

    func test_everyRowSetAddsUpToTheTotal() throws {
        for count in [2, 5, 6, 8] {
            let card = try breakdown(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.category]), in: categories(count))
            for limit in [2, 3, 4, 5] {
                let sum = card.rows(limit: limit).map(\.amountText).compactMap { Decimal(string: $0.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "")) }.reduce(0, +)
                XCTAssertEqual(sum, card.total, "\(count) groups, \(limit) rows")
            }
        }
    }

    func test_groupsBeyondTheListedEightFoldIntoEverythingElse() throws {
        let nine = Array(repeating: 0, count: 10).enumerated().map { index, _ in
            Support.row(12, 3, Decimal(100 - index), "M\(index)", category: "CAT_\(index)", detailed: nil)
        }
        let card = try breakdown(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.category]), in: Support.dataset(nine))
        XCTAssertEqual(card.groups.count, 8)
        XCTAssertNotNil(card.everythingElse)
        let rows = card.rows(limit: 5)
        XCTAssertEqual(rows.last?.name, "Everything else")
        let sum = rows.map(\.amountText).compactMap { Decimal(string: $0.replacingOccurrences(of: "$", with: "")) }.reduce(0, +)
        XCTAssertEqual(sum, card.total)
    }

    func test_shareRoundsAndHandlesTheEdges() {
        XCTAssertEqual(AnswerVisual.share(28, of: 100), "28%")
        XCTAssertEqual(AnswerVisual.share(0.4, of: 100), "<1%")
        XCTAssertEqual(AnswerVisual.share(0.5, of: 100), "1%")
        XCTAssertEqual(AnswerVisual.share(-5, of: 100), "")
        XCTAssertEqual(AnswerVisual.share(0, of: 100), "")
        XCTAssertEqual(AnswerVisual.share(5, of: 0), "")
        XCTAssertEqual(AnswerVisual.share(5, of: -10), "")
        XCTAssertEqual(AnswerVisual.fraction(5, of: 10), 0.5)
        XCTAssertEqual(AnswerVisual.fraction(-5, of: 10), 0)
        XCTAssertEqual(AnswerVisual.fraction(15, of: 10), 1)
        XCTAssertEqual(AnswerVisual.fraction(5, of: 0), 0)
    }

    func test_refundGroupsGetNoShareAndNoBar() throws {
        let data = Support.dataset([
            Support.row(12, 3, 100, "A", category: "CAT_A", detailed: nil), Support.row(12, 4, -30, "B", category: "CAT_B", detailed: nil),
        ])
        let rows = try breakdown(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.category]), in: data).rows(limit: 5)
        XCTAssertEqual(rows.map(\.share), ["143%", ""])
        XCTAssertEqual(rows.last?.fraction, 0)
    }

    func test_aMerchantBreakdownIsTheSameCardWithItsScope() throws {
        let card = try breakdown(
            RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.merchant], categoryText: "food"), in: months
        )
        XCTAssertEqual(card.scope, "Food and drink")
        XCTAssertEqual(card.rows(limit: 5).map(\.name), ["Landlord", "Market"])
    }

    // MARK: Comparison

    private func comparison(_ raw: RawQuery, in dataset: SpendingDataset) throws -> AnswerVisual.Comparison {
        guard case .comparison(let comparison) = try visual(raw, in: dataset) else { throw UnexpectedShape("not a comparison visual") }
        return comparison
    }

    private var twoCategories: SpendingDataset {
        Support.dataset([
            Support.row(9, 15, 1, "Seed"),
            Support.row(11, 3, 800, "Landlord", category: "RENT", detailed: nil), Support.row(11, 4, 300, "Cafe", category: "FOOD", detailed: nil),
            Support.row(11, 20, 100, "Cafe", category: "FOOD", detailed: nil),
            Support.row(12, 3, 500, "Landlord", category: "RENT", detailed: nil), Support.row(12, 4, 450, "Cafe", category: "FOOD", detailed: nil),
            Support.row(12, 5, 20, "Bus", category: "TRAVEL", detailed: nil),
        ])
    }

    func test_comparisonInProgress() throws {
        let card = try comparison(RawQuery(intent: .compare, period: P(.thisMonth), groupBy: [.category]), in: twoCategories)
        XCTAssertEqual(card.title, "December 1\u{2013}15 vs November 1\u{2013}15")
        XCTAssertEqual(card.headline, "$130 less")
        XCTAssertEqual(card.percent, "down 12%")
        XCTAssertEqual(card.current.name, "December")
        XCTAssertEqual(card.current.amountText, "$970")
        XCTAssertEqual(card.previous.name, "November")
        XCTAssertEqual(card.previous.amountText, "$1,100")
        XCTAssertEqual(card.current.fraction, 970.0 / 1100, accuracy: 1e-9)
        XCTAssertEqual(card.previous.fraction, 1)
    }

    func test_comparisonMoversUseATrueMinusAndScaleToTheLargest() throws {
        let card = try comparison(RawQuery(intent: .compare, period: P(.thisMonth), groupBy: [.category]), in: twoCategories)
        XCTAssertEqual(card.movers.map(\.name), ["Rent", "Food", "Travel"])
        XCTAssertEqual(card.movers.map(\.changeText), ["\u{2212}$300", "+$150", "+$20"])
        XCTAssertEqual(card.movers.map(\.isUp), [false, true, true])
        XCTAssertEqual(card.movers.first?.fraction, 1)
        XCTAssertEqual(card.movers[1].fraction, 0.5, accuracy: 1e-9)
        XCTAssertEqual(card.movers(limit: 2).count, 2)
    }

    func test_aCompletedMonthComparison() throws {
        let card = try comparison(RawQuery(intent: .compare, period: P(.monthsAgo, monthsAgo: 1), groupBy: [.category]), in: twoCategories)
        XCTAssertEqual(card.title, "November vs October")
        XCTAssertEqual(card.headline, "$1,200 more")
        XCTAssertNil(card.percent, "October had no spending")
    }

    func test_noMoversWhenTheQuestionNamesAMerchantOrOneCategory() throws {
        let byMerchant = try comparison(
            RawQuery(intent: .compare, period: P(.thisMonth), groupBy: [.category], merchantText: "Cafe"), in: twoCategories
        )
        XCTAssertTrue(byMerchant.movers.isEmpty)
        XCTAssertEqual(byMerchant.scope, "Cafe")
        let oneCategory = try comparison(
            RawQuery(intent: .compare, period: P(.thisMonth), groupBy: [.category], categoryText: "food"), in: twoCategories
        )
        XCTAssertTrue(oneCategory.movers.isEmpty)
    }

    func test_comparisonHeadlineAndPercentEdges() throws {
        let same = Support.dataset([Support.row(9, 15, 1, "Seed"), Support.row(11, 3, 100, "A"), Support.row(12, 3, 100, "A")])
        let card = try comparison(RawQuery(intent: .compare, period: P(.thisMonth), groupBy: [.category]), in: same)
        XCTAssertEqual(card.headline, "About the same")
        XCTAssertNil(card.percent)
        let tiny = Support.dataset([Support.row(9, 15, 1, "Seed"), Support.row(11, 3, 100000, "A"), Support.row(12, 3, 100001, "A")])
        XCTAssertNil(try comparison(RawQuery(intent: .compare, period: P(.thisMonth), groupBy: [.category]), in: tiny).percent)
    }

    func test_comparisonOnTheFirstDay() throws {
        let now = Support.date(2026, 12, 1)
        let data = Support.dataset([Support.row(9, 15, 1, "Seed"), Support.row(11, 1, 50, "A"), Support.row(12, 1, 20, "A")], now: now)
        let card = try comparison(RawQuery(intent: .compare, period: P(.thisMonth), groupBy: [.category]), in: data)
        XCTAssertEqual(card.title, "December 1 vs November 1")
        XCTAssertEqual(card.headline, "$30 less")
        XCTAssertEqual(card.percent, "down 60%")
    }

    // MARK: Budget

    private func droplet(
        isOver: Bool = false, display: Decimal = 816, subtext: String = "of $3,000", paceDelta: Decimal = 235, showsPace: Bool = true
    ) -> BudgetFacts.Droplet {
        BudgetFacts.Droplet(
            monthName: "December", dayOfMonth: 25, daysInMonth: 31, displayAmount: display, isOver: isOver, subtext: subtext,
            fill: 0.27, paceFill: 0.19, showsPace: showsPace, windowBudget: 3000, paceDelta: paceDelta, spent: 3142
        )
    }

    private func budget(_ droplet: BudgetFacts.Droplet?, projection: String? = "At this pace you'll finish about $236 under budget.") throws -> AnswerVisual.Budget {
        let facts = BudgetFacts(
            isSet: true, isActive: droplet != nil, statusSentence: "Day 25 of 31. You've spent $2,184.", projectionText: projection,
            spentTowardBudget: 2184, droplet: droplet
        )
        let data = Support.dataset(budget: facts)
        guard case .budget(let card) = try visual(RawQuery(intent: .budget), in: data) else { throw UnexpectedShape("not a budget visual") }
        return card
    }

    func test_budgetUnderPace() throws {
        let card = try budget(droplet())
        XCTAssertEqual(card.title, "December budget, day 25 of 31")
        XCTAssertEqual(card.big, "$816")
        XCTAssertFalse(card.isOver)
        XCTAssertEqual(card.sub, "left of $3,000")
        XCTAssertEqual(card.paceText, "About $235 under pace")
        XCTAssertEqual(card.bottom, "At this pace you'll finish about $236 under budget.")
        XCTAssertEqual(card.fill, 0.27)
        XCTAssertEqual(card.paceFill, 0.19)
        XCTAssertEqual(card.spokenSummary, "December budget, day 25 of 31. $816 left of $3,000. About $235 under pace. At this pace you'll finish about $236 under budget.")
    }

    func test_budgetOverPaceRightOnPaceAndHiddenPace() throws {
        XCTAssertEqual(try budget(droplet(paceDelta: -80)).paceText, "About $80 over pace")
        XCTAssertEqual(try budget(droplet(paceDelta: 0.5)).paceText, "Right on pace")
        XCTAssertEqual(try budget(droplet(paceDelta: -0.5)).paceText, "Right on pace")
        XCTAssertNil(try budget(droplet(showsPace: false)).paceFill)
        XCTAssertNil(try budget(droplet(), projection: nil).bottom)
    }

    func test_budgetCarryInBothDirectionsIsPassedThrough() throws {
        XCTAssertEqual(try budget(droplet(subtext: "of $3,000 \u{00B7} $200 carried in")).sub, "left of $3,000 \u{00B7} $200 carried in")
        XCTAssertEqual(
            try budget(droplet(subtext: "of $3,000 \u{00B7} $150 behind from last month")).sub, "left of $3,000 \u{00B7} $150 behind from last month"
        )
    }

    func test_overBudgetHasNoPaceAndNoProjection() throws {
        let card = try budget(droplet(isOver: true, display: -142, subtext: "of $3,000 \u{00B7} $200 carried in"))
        XCTAssertEqual(card.big, "$142")
        XCTAssertTrue(card.isOver)
        XCTAssertEqual(card.sub, "over $3,000 \u{00B7} $200 carried in")
        XCTAssertNil(card.paceText)
        XCTAssertNil(card.paceFill)
        XCTAssertEqual(card.bottom, "You've spent $3,142 of your $3,000 budget.")
    }

    func test_anInactiveOrUnsetBudgetKeepsThePlainCard() throws {
        XCTAssertNil(try visual(RawQuery(intent: .budget), in: Support.dataset(budget: BudgetFacts(isSet: true, isActive: false))))
        XCTAssertNil(try visual(RawQuery(intent: .budget), in: Support.dataset()))
    }

    func test_theBudgetFactsCarryTheCalculatorsDropletFigures() {
        let month = MonthDropletCalculator.month(
            windowBudget: 3000, budgetedToDate: 1000, spent: 400, carryIn: 200, trackingSince: nil, monthName: "December",
            spentByDay: [Support.date(2026, 12, 2): 400], calendar: Support.utc
        )
        let insights = BudgetSummaryCalculator.BudgetInsights(
            dayOfMonth: 10, daysInMonth: 31, trackingSince: nil, spent: 400, budgetedToDate: 1000, paceDelta: 600,
            sentence: .init(lead: "Day 10 of 31.", deficitPhrase: nil, tail: ""), projection: nil, breakdown: nil,
            monthResult: BudgetSummaryCalculator.MonthResult(budgeted: 3000, spent: 400, delta: 2600, endingCarry: 0), recovery: nil, month: month
        )
        let facts = BudgetFacts(budgetExists: true, insights: insights)
        let droplet = facts.droplet
        XCTAssertEqual(droplet?.monthName, "December")
        XCTAssertEqual(droplet?.dayOfMonth, 10)
        XCTAssertEqual(droplet?.daysInMonth, 31)
        XCTAssertEqual(droplet?.displayAmount, month.displayAmount)
        XCTAssertEqual(droplet?.subtext, month.subtext)
        XCTAssertEqual(droplet?.fill, month.fill)
        XCTAssertEqual(droplet?.paceFill, month.paceFill)
        XCTAssertEqual(droplet?.showsPace, month.showsPace)
        XCTAssertEqual(droplet?.windowBudget, 3000)
        XCTAssertEqual(droplet?.paceDelta, 600)
        XCTAssertEqual(droplet?.spent, 400)
        XCTAssertNil(BudgetFacts(budgetExists: true, insights: nil).droplet)
    }

    // MARK: Purchases

    private func purchases(_ raw: RawQuery, in dataset: SpendingDataset) throws -> AnswerVisual.Purchases {
        guard case .purchases(let purchases) = try visual(raw, in: dataset) else { throw UnexpectedShape("not a purchases visual") }
        return purchases
    }

    private var manyPurchases: SpendingDataset {
        Support.dataset((1...8).map { Support.row(12, $0, Decimal($0 * 10), "Shop \($0)", pending: $0 == 7) })
    }

    func test_biggestPurchasesTitleLinesAndFooter() throws {
        let card = try purchases(RawQuery(intent: .transactions, period: P(.thisMonth), limit: 10, sort: .largestFirst), in: manyPurchases)
        XCTAssertEqual(card.title, "Biggest purchases, December so far")
        XCTAssertEqual(card.lines.count, 5)
        XCTAssertEqual(card.lines.first, AnswerVisual.Purchases.Line(merchant: "Shop 8", dateText: "Dec 8", amountText: "$80.00", isPending: false))
        XCTAssertEqual(card.lines[1].isPending, true)
        XCTAssertEqual(card.footer(limit: 5), "3 more, $360 in total")
        XCTAssertEqual(card.footer(limit: 4), "4 more, $360 in total")
        XCTAssertEqual(card.lines(limit: 3).count, 3)
    }

    func test_latestAndEarliestTitlesAndAllShownFooter() throws {
        let data = Support.dataset([Support.row(12, 3, 10, "A"), Support.row(12, 4, 20, "B"), Support.row(12, 5, 30, "C")])
        let latest = try purchases(RawQuery(intent: .transactions, period: P(.thisMonth), sort: .newestFirst), in: data)
        XCTAssertEqual(latest.title, "Latest purchases, December so far")
        XCTAssertEqual(latest.footer(limit: 5), "$60 in total")
        let earliest = try purchases(RawQuery(intent: .transactions, period: P(.thisMonth), sort: .oldestFirst), in: data)
        XCTAssertEqual(earliest.title, "Earliest purchases, December so far")
        XCTAssertEqual(earliest.lines.first?.merchant, "A")
    }

    func test_onePurchaseHasASingularTitleAndNoFooter() throws {
        let data = Support.dataset([Support.row(12, 3, 82.15, "")])
        let card = try purchases(RawQuery(intent: .transactions, period: P(.thisMonth)), in: data)
        XCTAssertEqual(card.title, "Purchase, December so far")
        XCTAssertNil(card.footer(limit: 5))
        XCTAssertEqual(card.lines.first?.merchant, "an unnamed merchant")
        XCTAssertEqual(card.lines.first?.amountText, "$82.15")
    }

    func test_purchaseTitlesReadAfterTheComma() throws {
        let data = Support.dataset([Support.row(12, 14, 10, "A"), Support.row(12, 15, 20, "B")])
        XCTAssertEqual(try purchases(RawQuery(intent: .transactions, period: P(.yesterday)), in: data).title, "Purchase, yesterday")
        XCTAssertEqual(try purchases(RawQuery(intent: .transactions, period: P(.today)), in: data).title, "Purchase, today")
        XCTAssertEqual(try purchases(RawQuery(intent: .transactions, period: P(.lastNDays, nDays: 7)), in: data).title, "Biggest purchases, last 7 days")
    }

    func test_aFilteredPurchaseListHasAScope() throws {
        let card = try purchases(RawQuery(intent: .transactions, period: P(.thisMonth), pendingOnly: true), in: manyPurchases)
        XCTAssertEqual(card.scope, "Pending")
        XCTAssertEqual(card.matchedCount, 1)
    }

    // MARK: Spoken text is untouched

    func test_theVisualAddsToTheCardWithoutChangingWhatIsSpoken() throws {
        let data = months
        let raw = RawQuery(intent: .total, period: P(.thisMonth))
        let answer = try answer(raw, in: data)
        XCTAssertEqual(answer.spoken, "You spent $1,000 in total so far this month.")
        XCTAssertEqual(answer.card.title, "This month so far")
        XCTAssertEqual(answer.card.rows, [.init(label: "Spent", amountText: "$1,000"), .init(label: "Purchases", amountText: "2")])
        XCTAssertNotNil(answer.card.visual)
    }

    func test_fixedLinesHaveNoVisualOrContext() {
        XCTAssertNil(AnswerTemplates.storeUnavailable.card.visual)
        XCTAssertNil(AnswerTemplates.storeUnavailable.context)
        XCTAssertNil(AnswerTemplates.notYetSupported.context)
    }

    func test_cardTitleSaysTheMonthSoFarOnlyForTheMonthInProgress() throws {
        let phrase = PeriodPhrase(calendar: Support.utc, now: Support.now)
        func period(_ raw: P) throws -> ResolvedPeriod {
            guard case .success(let resolved) = PeriodResolver.resolve(raw, now: Support.now, calendar: Support.utc) else { throw UnexpectedShape("unresolved") }
            return resolved.period
        }
        XCTAssertEqual(phrase.cardTitle(try period(P(.thisMonth))), "December so far")
        XCTAssertEqual(phrase.cardTitle(try period(P(.monthsAgo, monthsAgo: 0))), "December so far")
        XCTAssertEqual(phrase.cardTitle(try period(P(.monthsAgo, monthsAgo: 1))), "November")
        XCTAssertEqual(phrase.cardTitle(try period(P(.yesterday))), phrase.title(try period(P(.yesterday))))
        XCTAssertEqual(phrase.cardTitle(try period(P(.thisWeek))), "This week so far")
        XCTAssertEqual(phrase.title(try period(P(.thisMonth))), "This month so far", "the existing title is unchanged")
    }
}
