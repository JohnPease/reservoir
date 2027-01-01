import XCTest
@testable import Reservoir

final class MonthlyTrendTests: XCTestCase {
    private typealias Support = SpendingTestSupport
    private typealias P = RawQuery.Period
    private typealias G = QuestionGrounding

    // MARK: Grounding

    func test_lastNMonthsReadsTheRangeFromTheWords() {
        let yes: [(String, Int)] = [
            ("How has my Amazon spending changed over 6 months?", 6), ("over the last six months", 6), ("in the past 3 months", 3),
            ("the past few months", 3), ("last couple of months", 2), ("previous 12 months", 12), ("over the last 36 months", 36),
            ("over a few months", 3), ("over the 6 months", 6), ("these 4 months", 4), ("spending in the last two months", 2),
        ]
        for (question, count) in yes { XCTAssertEqual(G.lastNMonths(question), count, question) }
        for question in [
            "6 months ago", "over 6 months ago", "the first six months of the year", "last month", "in 6 months", "over 1 months",
            "How much did I spend 6 months ago", "every 3 months", "", "months", "past months",
        ] {
            XCTAssertNil(G.lastNMonths(question), question)
        }
    }

    private func refine(_ raw: RawQuery, _ question: String, fromDate: Bool = false) -> RawQuery {
        G.refine(raw, question: question, periodFromDate: fromDate, now: SpendingTestSupport.now, calendar: SpendingTestSupport.utc)
    }

    func test_theRunSixFormBecomesAMonthByMonthBreakdown() {
        let model = RawQuery(intent: .compare, period: P(.monthsAgo, monthsAgo: 6), merchantText: "Amazon")
        let result = refine(model, "How has my Amazon spending changed over 6 months?")
        XCTAssertEqual(result.intent, .breakdown)
        XCTAssertEqual(result.period, P(.lastNMonths, nMonths: 6))
        XCTAssertEqual(result.groupBy, [.month])
        XCTAssertNil(result.comparePeriod)
        XCTAssertEqual(result.merchantText, "Amazon")
    }

    func test_trendWordsAndMonthGroupingMakeATrendForEveryShapeOfIntent() {
        for intent in [RawQuery.Intent.total, .breakdown, .compare] {
            for question in ["has my spending increased over the last 6 months", "my spending trend over the past 4 months", "monthly spending over the last 5 months", "spending month by month over the last 3 months"] {
                let result = refine(RawQuery(intent: intent), question)
                XCTAssertEqual(result.intent, .breakdown, "\(intent) \(question)")
                XCTAssertEqual(result.groupBy, [.month], question)
                XCTAssertEqual(result.period?.kind, .lastNMonths, question)
            }
        }
        XCTAssertEqual(refine(RawQuery(intent: .breakdown, groupBy: [.month]), "spending over the last 6 months").groupBy, [.month])
        XCTAssertEqual(refine(RawQuery(intent: .compare), "how does the past 6 months look").intent, .breakdown, "a compare with no against word")
    }

    func test_aTotalOrListOverSeveralMonthsKeepsItsShapeButGetsTheRange() {
        let total = refine(RawQuery(intent: .total, merchantText: "Amazon"), "How much did I spend at Amazon in the last 3 months")
        XCTAssertEqual(total.intent, .total)
        XCTAssertEqual(total.period, P(.lastNMonths, nMonths: 3))
        let list = refine(RawQuery(intent: .transactions), "show my purchases over the last 4 months")
        XCTAssertEqual(list.intent, .transactions)
        XCTAssertEqual(list.period, P(.lastNMonths, nMonths: 4))
        let count = refine(RawQuery(intent: .total, metric: .count), "how many purchases has my spending changed over 6 months")
        XCTAssertEqual(count.intent, .total, "a count is not a trend")
        XCTAssertEqual(count.period?.kind, .lastNMonths)
    }

    func test_aRealTwoRangeComparisonIsLeftAlone() {
        for question in ["is the last 6 months more than the 6 months before", "last 6 months versus the prior year", "the past 3 months vs last year", "last 6 months earlier than that"] {
            let result = refine(RawQuery(intent: .compare), question)
            XCTAssertEqual(result.intent, .compare, question)
            XCTAssertEqual(result.groupBy, [], question)
        }
    }

    func test_aCategorySplitOverSeveralMonthsIsNotATrend() {
        let result = refine(RawQuery(intent: .breakdown, groupBy: [.category]), "which categories changed the most over 6 months")
        XCTAssertEqual(result.groupBy, [.category])
        XCTAssertEqual(result.period?.kind, .lastNMonths)
        let monthly = refine(RawQuery(intent: .breakdown, groupBy: [.category]), "which category by month over 6 months")
        XCTAssertEqual(monthly.groupBy, [.month])
    }

    func test_whichMonthClearsALargestMetricAndNeedsNoNumber() {
        let result = refine(RawQuery(intent: .total, metric: .largest, period: P(.thisMonth)), "which month did I spend the most")
        XCTAssertEqual(result.intent, .breakdown)
        XCTAssertEqual(result.groupBy, [.month])
        XCTAssertEqual(result.period, P(.lastNMonths, nMonths: 6))
        XCTAssertNil(result.metric)
        for question in ["month by month spending", "my spending by month", "what month cost the most"] {
            XCTAssertEqual(refine(RawQuery(intent: .total), question).period, P(.lastNMonths, nMonths: 6), question)
        }
        XCTAssertEqual(refine(RawQuery(intent: .dayPattern), "which month do I spend most").intent, .breakdown)
    }

    func test_noNumberLeavesNamedMonthsAndOtherPeriodsAlone() {
        XCTAssertEqual(refine(RawQuery(intent: .total, period: P(.namedMonth, month: 3)), "spending by month in March").period, P(.namedMonth, month: 3))
        XCTAssertEqual(refine(RawQuery(intent: .total, period: P(.yesterday)), "by month").period, P(.yesterday))
        XCTAssertEqual(refine(RawQuery(intent: .total, period: P(.thisMonth)), "How much this month").period, P(.thisMonth))
        XCTAssertEqual(refine(RawQuery(intent: .transactions), "which month").intent, .transactions)
    }

    func test_anExplicitDateKeepsItsPeriodAndBudgetsAreUntouched() {
        let model = RawQuery(intent: .total, period: P(.namedDay, month: 12, day: 3))
        XCTAssertEqual(refine(model, "spending over the last 6 months on December 3rd", fromDate: true).period, model.period)
        XCTAssertEqual(refine(RawQuery(intent: .budget), "budget over the last 6 months").period, nil)
    }

    func test_sixMonthsAgoStaysOneMonth() {
        let model = RawQuery(intent: .total, period: P(.monthsAgo, monthsAgo: 6))
        let result = refine(model, "how much did I spend 6 months ago")
        XCTAssertEqual(result, model)
    }

    // MARK: Resolver

    private func resolve(_ period: P, now: Date = Support.now) -> Swift.Result<PeriodResolver.Resolved, QueryRejection> {
        PeriodResolver.resolve(period, now: now, calendar: Support.utc)
    }

    func test_theRangeIsTheCurrentMonthAndTheOnesBefore() throws {
        let december = try resolve(P(.lastNMonths, nMonths: 6)).get()
        XCTAssertEqual(december.period.start, Support.date(2026, 7, 1, hour: 0))
        XCTAssertEqual(december.period.end, Support.date(2027, 1, 1, hour: 0))
        XCTAssertTrue(december.period.isInProgress)
        XCTAssertEqual(december.period.kind, .lastNMonths)
        XCTAssertEqual(december.clamps, [])
        let january = try resolve(P(.lastNMonths, nMonths: 3), now: Support.date(2027, 1, 20)).get()
        XCTAssertEqual(january.period.start, Support.date(2026, 11, 1, hour: 0))
        XCTAssertEqual(january.period.end, Support.date(2027, 2, 1, hour: 0))
        let twoMonths = try resolve(P(.lastNMonths, nMonths: 2)).get()
        XCTAssertEqual(twoMonths.period.start, Support.date(2026, 11, 1, hour: 0))
    }

    func test_theRangeIsLimitedToTheTwentyFourMonthWindow() throws {
        let full = try resolve(P(.lastNMonths, nMonths: 24)).get()
        XCTAssertEqual(full.period.start, Support.date(2025, 1, 1, hour: 0))
        XCTAssertEqual(full.clamps, [])
        let over = try resolve(P(.lastNMonths, nMonths: 36)).get()
        XCTAssertEqual(over.period.start, Support.date(2025, 1, 1, hour: 0))
        XCTAssertEqual(over.clamps, [.limitedTo24Months])
    }

    func test_fewerThanTwoMonthsIsNotARange() {
        for months in [1, 0, -3, nil] as [Int?] {
            XCTAssertEqual(resolve(P(.lastNMonths, nMonths: months)), .failure(.impossibleDate))
        }
    }

    func test_theRangeHasNoPeriodBeforeIt() throws {
        let period = try resolve(P(.lastNMonths, nMonths: 6)).get().period
        XCTAssertNil(PeriodResolver.previousEquivalent(of: period, now: Support.now, calendar: Support.utc))
    }

    func test_theModelNeverSeesTheKindsOnlySwiftReads() {
        let swiftOnly: Set<String> = ["lastNMonths", "wholeYear", "sinceDay", "sinceWeekday", "weekOfDay"]
        XCTAssertEqual(Set(RawQuery.PeriodKind.swiftOnly.map(\.rawValue)), swiftOnly)
        for kind in swiftOnly { XCTAssertFalse(RawQuery.PeriodKind.modelValues.contains(kind), kind) }
        XCTAssertEqual(Set(RawQuery.PeriodKind.modelValues), Set(RawQuery.PeriodKind.rawValues).subtracting(swiftOnly))
        XCTAssertEqual(RawQuery.PeriodKind.modelValues.count, RawQuery.PeriodKind.rawValues.count - swiftOnly.count)
    }

    func test_periodWordsForTheRange() throws {
        let phrase = PeriodPhrase(calendar: Support.utc, now: Support.now)
        let period = try resolve(P(.lastNMonths, nMonths: 6)).get().period
        XCTAssertEqual(phrase.inline(period), "since July 1")
        XCTAssertEqual(phrase.title(period), "Last 6 months")
        XCTAssertEqual(phrase.cardTitle(period), "Last 6 months")
        XCTAssertEqual(phrase.comparisonName(period), "the previous 6 months")
        let crossing = try resolve(P(.lastNMonths, nMonths: 6), now: Support.date(2027, 2, 10)).get().period
        let later = PeriodPhrase(calendar: Support.utc, now: Support.date(2027, 2, 10))
        XCTAssertEqual(later.inline(crossing), "since September 1, 2026")
        XCTAssertEqual(later.title(crossing), "Last 6 months")
        XCTAssertEqual(SpendingQueryLog.summary(RawQuery(intent: .breakdown, period: P(.lastNMonths, nMonths: 6))).contains("nMonths=6"), true)
    }

    // MARK: Executor

    /// Seed in June, Amazon in July to December 15th.
    private func amazonData(_ extra: [SpendingDataset.Row] = []) -> SpendingDataset {
        Support.dataset([
            Support.row(6, 10, 5, "Corner Shop"),
            Support.row(7, 3, 100, "Amazon"), Support.row(7, 20, 50, "Amazon"), Support.row(7, 21, 70, "Elsewhere"),
            Support.row(8, 8, 80, "Amazon"),
            Support.row(10, 2, 410, "Amazon"),
            Support.row(11, 5, 310, "Amazon"),
            Support.row(12, 4, 220, "Amazon"),
        ] + extra)
    }

    private func execute(_ raw: RawQuery, in dataset: SpendingDataset) throws -> (request: QueryRequest, result: QueryResult) {
        guard case .valid(let request) = QueryValidator.validate(raw, in: dataset) else { throw UnexpectedShape("rejected \(raw)") }
        return (request, SpendingQueryExecutor.execute(request, in: dataset))
    }

    private var trendQuestion: RawQuery {
        RawQuery(intent: .breakdown, period: P(.lastNMonths, nMonths: 6), groupBy: [.month], merchantText: "Amazon")
    }

    private func trend(_ raw: RawQuery? = nil, in dataset: SpendingDataset) throws -> MonthlyTrend {
        guard case .monthlyTrend(let trend) = try execute(raw ?? trendQuestion, in: dataset).result else { throw UnexpectedShape("not a trend") }
        return trend
    }

    func test_eachMonthHasItsFigureAndAZeroMonthIsPresent() throws {
        let trend = try trend(in: amazonData())
        XCTAssertEqual(trend.months.map(\.start), [7, 8, 9, 10, 11, 12].map { Support.date(2026, $0, 1, hour: 0) })
        XCTAssertEqual(trend.months.map(\.amount), [150, 80, 0, 410, 310, 220])
        XCTAssertEqual(trend.months.map(\.count), [2, 1, 0, 1, 1, 1])
        XCTAssertEqual(trend.months.map(\.isComplete), [true, true, true, true, true, false])
        XCTAssertEqual(trend.months.map(\.isInProgress), [false, false, false, false, false, true])
        XCTAssertEqual(trend.total, 1170)
        XCTAssertEqual(trend.count, 6)
    }

    func test_monthAmountsAreTheCategoryScreensFigures() throws {
        let data = amazonData()
        let request = try execute(trendQuestion, in: data).request
        let entries = SpendingQueryExecutor.rows(matching: request.filters, data).map(\.entry)
        let trend = try trend(in: data)
        for month in trend.months {
            let screen = CategorySpendCalculator.month(containing: month.start, entries: entries, now: data.now, calendar: Support.utc)
            XCTAssertEqual(month.amount, screen.total)
        }
    }

    func test_theRangeTotalEqualsTheTotalAnswerForTheSamePeriod() throws {
        let data = amazonData()
        let range = P(.lastNMonths, nMonths: 6)
        let trend = try trend(in: data)
        guard case .total(let total) = try execute(RawQuery(intent: .total, period: range, merchantText: "Amazon"), in: data).result else { return XCTFail("no total") }
        XCTAssertEqual(total.amount, trend.total)
        XCTAssertEqual(total.count, trend.count)
    }

    func test_monthsBeforeTheDataStartAreLeftOutAndTheStartingMonthIsPartial() throws {
        let data = Support.dataset([Support.row(11, 20, 90, "Amazon"), Support.row(12, 4, 220, "Amazon")])
        let trend = try trend(in: data)
        XCTAssertEqual(trend.months.map(\.start), [Support.date(2026, 11, 1, hour: 0), Support.date(2026, 12, 1, hour: 0)])
        XCTAssertEqual(trend.months.map(\.isComplete), [false, false])
        XCTAssertNil(trend.firstComplete)
        XCTAssertNil(trend.lastComplete)
    }

    func test_aFirstMonthTheDataReachesBackToIsComplete() throws {
        let midnight = SpendingDataset.Row(date: Support.date(2026, 11, 1, hour: 0), amount: 40, category: "X", merchant: "Amazon")
        let data = Support.dataset([midnight, Support.row(12, 4, 220, "Amazon")])
        let trend = try trend(in: data)
        XCTAssertEqual(trend.months.first?.isComplete, true)
        XCTAssertEqual(trend.firstComplete?.amount, 40)
        XCTAssertNil(trend.lastComplete, "one complete month is not a comparison")
    }

    func test_aRefundMonthCanBeNegative() throws {
        let data = amazonData([Support.row(9, 9, -30, "Amazon")])
        let trend = try trend(in: data)
        XCTAssertEqual(trend.months[2].amount, -30)
        XCTAssertEqual(trend.months[2].count, 1)
        XCTAssertEqual(trend.total, 1140)
        XCTAssertEqual(trend.highest?.amount, 410)
    }

    func test_nothingMatchedInTheWholeRangeIsEmpty() throws {
        // "Corner Shop" has one purchase in June, before the range starts in July.
        let raw = RawQuery(intent: .breakdown, period: P(.lastNMonths, nMonths: 6), groupBy: [.month], merchantText: "Corner")
        XCTAssertEqual(try execute(raw, in: amazonData()).result, .empty)
    }

    func test_averageOrMonthOverAnotherPeriodIsNotSupported() throws {
        let data = amazonData()
        let average = RawQuery(intent: .breakdown, metric: .average, period: P(.lastNMonths, nMonths: 6), groupBy: [.month], merchantText: "Amazon")
        XCTAssertEqual(try execute(average, in: data).result, .notYetSupported(.breakdown))
        let thisMonth = RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.month], merchantText: "Amazon")
        XCTAssertEqual(try execute(thisMonth, in: data).result, .notYetSupported(.breakdown))
    }

    func test_highestIsTheLargestAndTheLatestOnATie() {
        func month(_ number: Int, _ amount: Decimal) -> MonthlyTrend.Month {
            .init(start: Support.date(2026, number, 1), amount: amount, count: 1, isComplete: true, isInProgress: false)
        }
        XCTAssertEqual(MonthlyTrend(months: [month(1, 5), month(2, 9), month(3, 9), month(4, 1)], total: 24, count: 4).highest?.start, Support.date(2026, 3, 1))
        XCTAssertNil(MonthlyTrend(months: [month(1, 0), month(2, -5)], total: -5, count: 2).highest)
        XCTAssertNil(MonthlyTrend(months: [], total: 0, count: 0).highest)
        let two = MonthlyTrend(months: [month(1, 5), month(2, 6)], total: 11, count: 2)
        XCTAssertEqual(two.firstComplete?.start, Support.date(2026, 1, 1))
        XCTAssertEqual(two.lastComplete?.start, Support.date(2026, 2, 1))
    }

    // MARK: Spoken answer

    private func answer(_ raw: RawQuery? = nil, in dataset: SpendingDataset) throws -> SpendingAnswer {
        let (request, result) = try execute(raw ?? trendQuestion, in: dataset)
        return AnswerTemplates.answer(for: result, request: request, dataset: dataset)
    }

    func test_theRunSixFormIsAnsweredWithTheTrendSentence() throws {
        // The model's form from the phone run, refined, validated, executed and worded.
        let model = RawQuery(intent: .compare, period: P(.monthsAgo, monthsAgo: 6), merchantText: "Amazon")
        let refined = refine(model, "How has my Amazon spending changed over 6 months?")
        let answer = try answer(refined, in: amazonData())
        XCTAssertEqual(
            answer.spoken,
            "Your spending at Amazon went up from $150 in July to $310 in November, and is $220 so far in December. "
                + "The highest month was October at $410. That's $1,170 in total since July 1."
        )
        XCTAssertEqual(answer.card.title, "Last 6 months")
        XCTAssertEqual(answer.card.rows.map(\.label), ["July", "August", "September", "October", "November", "December so far"])
        XCTAssertEqual(answer.card.rows.last?.amountText, "$220")
        XCTAssertEqual(answer.card.totalText, "$1,170 in total")
    }

    /// A June seed and Amazon spending in July to December 2026, one purchase a month where non-zero.
    private func monthly(_ amounts: [Decimal], merchant: String = "Amazon") -> SpendingDataset {
        var rows = [Support.row(6, 10, 1, "Corner Shop")]
        for (offset, amount) in amounts.enumerated() where amount != 0 { rows.append(Support.row(7 + offset, 5, amount, merchant)) }
        return Support.dataset(rows)
    }

    func test_downAndEqualAndHighestEitherWay() throws {
        XCTAssertEqual(
            try answer(in: monthly([300, 200, 200, 250, 100, 40])).spoken,
            "Your spending at Amazon went down from $300 in July to $100 in November, and is $40 so far in December. "
                + "July was the highest month. That's $1,090 in total since July 1."
        )
        XCTAssertEqual(
            try answer(in: monthly([150, 10, 10, 10, 150.4, 20])).spoken,
            "Your spending at Amazon was $150 in both July and November, and is $20 so far in December. "
                + "November was the highest month. That's $350 in total since July 1."
        )
        XCTAssertTrue(try answer(in: monthly([100, 50, 60, 70, 300, 40])).spoken.contains(" November was the highest month."))
        XCTAssertTrue(try answer(in: monthly([400, 50, 60, 70, 300, 40])).spoken.contains(" July was the highest month."))
        XCTAssertTrue(try answer(in: monthly([100, 50, 500, 70, 300, 40])).spoken.contains(" The highest month was September at $500."))
        XCTAssertTrue(
            try answer(in: monthly([100, 50, 60, 70, 300, 900])).spoken.contains(", and is $900 so far in December. December is already the highest month.")
        )
    }

    func test_twoCompleteMonthsPlusTheMonthInProgressStillNameTheHighest() throws {
        // Data starting at midnight on October 1st: October and November are whole, December is in progress.
        let first = SpendingDataset.Row(date: Support.date(2026, 10, 1, hour: 0), amount: 300, category: "X", merchant: "Amazon")
        let data = Support.dataset([first, Support.row(11, 5, 100, "Amazon"), Support.row(12, 5, 50, "Amazon")])
        XCTAssertEqual(
            try answer(in: data).spoken,
            "Your spending at Amazon went down from $300 in October to $100 in November, and is $50 so far in December. "
                + "October was the highest month. That's $450 in total since July 1. Your data starts on Oct 1."
        )
    }

    func test_fewerThanTwoCompleteMonthsAreListedPlainly() throws {
        let partial = Support.dataset([Support.row(11, 20, 90, "Amazon"), Support.row(12, 4, 220, "Amazon")])
        let two = try answer(in: partial)
        XCTAssertEqual(two.spoken, "You spent $90 at Amazon in November and $220 so far in December, $310 in total. Your data starts on Nov 20.")
        let single = try answer(in: Support.dataset([Support.row(12, 4, 220, "Amazon")]))
        XCTAssertEqual(single.spoken, "You spent $220 at Amazon so far in December. Your data starts on Dec 4.")
    }

    func test_aRangeAcrossTheYearNamesTheYear() throws {
        let now = Support.date(2027, 2, 10)
        let data = Support.dataset([
            Support.row(6, 10, 1, "Corner Shop", year: 2026), Support.row(9, 5, 80, "Amazon", year: 2026),
            Support.row(10, 5, 100, "Amazon", year: 2026), Support.row(11, 5, 10, "Amazon", year: 2026),
            Support.row(12, 5, 10, "Amazon", year: 2026), Support.row(1, 5, 300, "Amazon", year: 2027),
            Support.row(2, 4, 20, "Amazon", year: 2027),
        ], now: now)
        XCTAssertEqual(
            try answer(in: data).spoken,
            "Your spending at Amazon went up from $80 in September 2026 to $300 in January, and is $20 so far in February. "
                + "January was the highest month. That's $520 in total since September 1, 2026."
        )
    }

    func test_anUnfilteredTrendSaysYourSpending() throws {
        let raw = RawQuery(intent: .breakdown, period: P(.lastNMonths, nMonths: 6), groupBy: [.month])
        XCTAssertTrue(try answer(raw, in: monthly([300, 10, 10, 10, 100, 5])).spoken.hasPrefix("Your spending went down from $300 in July to $100 in November"))
    }

    func test_aLongRangeKeepsEveryMonthOnTheTextCard() throws {
        var rows = [Support.row(1, 5, 1, "Seed", year: 2025)]
        for month in 1...12 { rows.append(Support.row(month, 5, Decimal(month * 10), "Amazon", year: 2026)) }
        let raw = RawQuery(intent: .breakdown, period: P(.lastNMonths, nMonths: 24), groupBy: [.month], merchantText: "Amazon")
        let answer = try answer(raw, in: Support.dataset(rows))
        XCTAssertEqual(answer.card.rows.count, 24)
        XCTAssertEqual(answer.card.rows.last?.label, "December so far")
    }

    func test_theClampNoteIsSpokenForAnOverlongRange() throws {
        let data = amazonData()
        let raw = RawQuery(intent: .breakdown, period: P(.lastNMonths, nMonths: 36), groupBy: [.month], merchantText: "Amazon")
        XCTAssertTrue(try answer(raw, in: data).spoken.contains("I can only look back 24 months."))
    }

    // MARK: Card

    private func visual(_ dataset: SpendingDataset, _ raw: RawQuery? = nil) throws -> AnswerVisual.Trend {
        guard case .trend(let trend)? = try answer(raw, in: dataset).card.visual else { throw UnexpectedShape("no trend card") }
        return trend
    }

    func test_theCardHeadlineSubAndBars() throws {
        let card = try visual(amazonData())
        XCTAssertEqual(card.title, "Last 6 months")
        XCTAssertEqual(card.scope, "Amazon")
        XCTAssertEqual(card.headline, "Up $160")
        XCTAssertEqual(card.sub, "July to November. $1,170 in 6 months")
        XCTAssertEqual(card.bars.map(\.label), ["Jul", "Aug", "Sep", "Oct", "Nov", "Dec"])
        XCTAssertEqual(card.bars.map(\.name), ["July", "August", "September", "October", "November", "December so far"])
        XCTAssertEqual(card.bars.map(\.amountText), ["$150", "$80", "$0", "$410", "$310", "$220"])
        XCTAssertEqual(card.bars[3].fraction, 1)
        XCTAssertEqual(card.bars[0].fraction, 150.0 / 410, accuracy: 1e-9)
        XCTAssertEqual(card.bars[2].fraction, 0)
        XCTAssertEqual(card.bars.map(\.isSoFar), [false, false, false, false, false, true])
        XCTAssertEqual(card.bars.map(\.isHighest), [false, false, false, true, false, false])
        XCTAssertEqual(card.caption, "Lighter bar: month in progress")
    }

    func test_headlineWhenDownOrTheSameOrNotComparable() throws {
        XCTAssertEqual(try visual(monthly([300, 10, 10, 10, 100, 5])).headline, "Down $200")
        XCTAssertEqual(try visual(monthly([100, 10, 10, 10, 100.2, 5])).headline, "No change")
        // $150 to $151 as spoken, though the exact difference is 20 cents.
        XCTAssertEqual(try visual(monthly([150.4, 10, 10, 10, 150.6, 5])).headline, "Up $1")
        let partial = try visual(Support.dataset([Support.row(11, 20, 90, "Amazon"), Support.row(12, 4, 220, "Amazon")]))
        XCTAssertEqual(partial.headline, "$310")
        XCTAssertEqual(partial.sub, "in total")
        XCTAssertEqual(partial.bars.map(\.isSoFar), [true, true])
        XCTAssertEqual(partial.bars.first?.name, "November, part of the month")
        XCTAssertEqual(partial.caption, "Lighter bars: part of a month")
    }

    private func trendCard(bars count: Int, highest: Int? = nil) -> AnswerVisual.Trend {
        let bars = (0..<count).map { index in
            AnswerVisual.Trend.Bar(
                label: "M\(index)", name: "Month \(index)", amountText: "$\(index)", fraction: 0.5, isSoFar: index == count - 1, isHighest: index == highest
            )
        }
        return AnswerVisual.Trend(title: "t", scope: nil, headline: "h", sub: "s", bars: bars)
    }

    func test_amountsShowForUpToSixBarsAtRegularSizeOtherwiseTheHighestAndLast() {
        let two = trendCard(bars: 2, highest: 0)
        XCTAssertTrue((0..<2).allSatisfy { two.showsAmount(at: $0, isCompact: false) })
        XCTAssertEqual((0..<2).map { two.showsAmount(at: $0, isCompact: true) }, [true, true])
        let six = trendCard(bars: 6, highest: 2)
        XCTAssertTrue((0..<6).allSatisfy { six.showsAmount(at: $0, isCompact: false) })
        XCTAssertEqual((0..<6).map { six.showsAmount(at: $0, isCompact: true) }, [false, false, true, false, false, true])
        for count in [12, 24] {
            let many = trendCard(bars: count, highest: 3)
            XCTAssertEqual((0..<count).filter { many.showsAmount(at: $0, isCompact: false) }, [3, count - 1])
        }
        XCTAssertFalse(six.showsAmount(at: 99, isCompact: true))
        // The last bar next to the highest would collide with it, so only the highest is shown.
        let crowded = trendCard(bars: 12, highest: 10)
        XCTAssertEqual((0..<12).filter { crowded.showsAmount(at: $0, isCompact: false) }, [10])
        // The last amount ends at the card's edge, so two bars apart it still touches the highest one.
        let twoApart = trendCard(bars: 12, highest: 9)
        XCTAssertEqual((0..<12).filter { twoApart.showsAmount(at: $0, isCompact: false) }, [9])
        let threeApart = trendCard(bars: 12, highest: 8)
        XCTAssertEqual((0..<12).filter { threeApart.showsAmount(at: $0, isCompact: false) }, [8, 11])
        XCTAssertEqual((0..<12).filter { threeApart.showsAmount(at: $0, isCompact: true) }, [8], "at larger text three bars apart is too close")
        let fourApart = trendCard(bars: 12, highest: 7)
        XCTAssertEqual((0..<12).filter { fourApart.showsAmount(at: $0, isCompact: true) }, [7, 11])
        XCTAssertEqual(trendCard(bars: 24).minimumAmountGap, 6)
        XCTAssertEqual(trendCard(bars: 12).minimumAmountGap, 3)
        XCTAssertEqual(trendCard(bars: 12).minimumAmountGap(isCompact: true), 4, "wider figures at larger text need more room")
        XCTAssertEqual(trendCard(bars: 6).minimumAmountGap(isCompact: true), 2)
        let lastIsHighest = trendCard(bars: 12, highest: 11)
        XCTAssertEqual((0..<12).filter { lastIsHighest.showsAmount(at: $0, isCompact: false) }, [11])
    }

    func test_labelsShowForUpToTwelveBarsThenEveryThirdFromTheLast() {
        for count in [2, 6, 12] {
            let card = trendCard(bars: count)
            XCTAssertTrue((0..<count).allSatisfy(card.showsLabel(at:)), "\(count)")
        }
        let thirteen = trendCard(bars: 13)
        XCTAssertEqual((0..<13).filter(thirteen.showsLabel(at:)), [0, 3, 6, 9, 12])
        let twentyFour = trendCard(bars: 24)
        XCTAssertEqual((0..<24).filter(twentyFour.showsLabel(at:)), [2, 5, 8, 11, 14, 17, 20, 23])
    }

    func test_captionsForTheLighterBars() {
        XCTAssertNil(AnswerVisual.Trend(title: "", scope: nil, headline: "", sub: "", bars: [
            .init(label: "", name: "", amountText: "", fraction: 0, isSoFar: false, isHighest: false),
        ]).caption)
        var oneEarly = trendCard(bars: 3)
        oneEarly.bars[2].isSoFar = false
        oneEarly.bars[0].isSoFar = true
        XCTAssertEqual(oneEarly.caption, "Lighter bar: part of a month")
    }

    // MARK: Buttons and Open

    func test_aTrendOffersByCategoryAndBiggestOverTheWholeRange() throws {
        let data = amazonData()
        let (request, result) = try execute(RawQuery(intent: .breakdown, period: P(.lastNMonths, nMonths: 6), groupBy: [.month]), in: data)
        let offers = AnswerFollowUps.offers(for: result, request: request, dataset: data)
        XCTAssertEqual(offers.map(\.followUp), [.byCategory, .biggest])
        for offer in offers {
            let next = try XCTUnwrap(AnswerFollowUps.request(for: offer.followUp, from: request, dataset: data))
            XCTAssertEqual(next.period, request.period, "the whole range")
            switch SpendingQueryExecutor.execute(next, in: data) {
            case .empty, .notYetSupported: XCTFail("\(offer.followUp) runs to nothing")
            default: break
            }
        }
    }

    func test_byCategoryDropsForAMerchantAndTheMonthBeforeIsNeverOffered() throws {
        let data = amazonData()
        let (request, result) = try execute(trendQuestion, in: data)
        XCTAssertEqual(AnswerFollowUps.offers(for: result, request: request, dataset: data).map(\.followUp), [.biggest])
        XCTAssertNil(AnswerFollowUps.request(for: .versusMonthBefore, from: request, dataset: data))
        let (totalRequest, totalResult) = try execute(RawQuery(intent: .total, period: P(.lastNMonths, nMonths: 3)), in: data)
        let followUps = AnswerFollowUps.offers(for: totalResult, request: totalRequest, dataset: data).map(\.followUp)
        XCTAssertFalse(followUps.contains(.versusMonthBefore))
        XCTAssertEqual(followUps, [.byCategory])
    }

    func test_openShowsEveryMonthOfTheTrendForOneMerchantElseTheLatestMonthWithCharges() throws {
        let data = Support.dataset([
            Support.row(6, 10, 5, "Corner Shop"), Support.row(9, 3, 100, "Amazon"), Support.row(10, 4, 50, "Amazon"),
            Support.row(11, 6, 70, "Elsewhere"), Support.row(12, 6, 90, "Elsewhere"),
        ])
        let merchant = try answer(in: data).context?.route
        XCTAssertEqual(
            merchant, .charges(month: .init(year: 2026, month: 12), from: .init(year: 2026, month: 7), scope: .merchant("Amazon")),
            "July to December, so the December with no Amazon charge is not where it lands"
        )
        let all = try answer(RawQuery(intent: .breakdown, period: P(.lastNMonths, nMonths: 6), groupBy: [.month]), in: data).context?.route
        XCTAssertEqual(all, .categories(month: .init(year: 2026, month: 12)))
        let total = try answer(RawQuery(intent: .total, period: P(.lastNMonths, nMonths: 3)), in: data).context?.route
        XCTAssertEqual(total, .categories(month: .init(year: 2026, month: 12)))
    }
}
