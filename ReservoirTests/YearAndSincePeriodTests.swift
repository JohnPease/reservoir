import XCTest
@testable import Reservoir

/// The periods that come from a year or a date in the question: resolved, said, run as a trend and
/// checked against the data, in more than one time zone and across New Year.
final class YearAndSincePeriodTests: XCTestCase {
    private typealias Support = SpendingTestSupport
    private typealias P = RawQuery.Period

    private static func calendar(_ zone: String, firstWeekday: Int = 1) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    private let calendars = ["UTC", "America/Los_Angeles", "Asia/Tokyo"].map { YearAndSincePeriodTests.calendar($0) }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ calendar: Calendar, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func resolve(_ period: P, now: Date, _ calendar: Calendar) -> Swift.Result<PeriodResolver.Resolved, QueryRejection> {
        PeriodResolver.resolve(period, now: now, calendar: calendar)
    }

    private func resolved(_ period: P, now: Date, _ calendar: Calendar, file: StaticString = #filePath, line: UInt = #line) throws -> ResolvedPeriod {
        switch resolve(period, now: now, calendar) {
        case .success(let resolved): return resolved.period
        case .failure(let rejection): throw UnexpectedShape("rejected \(rejection) in \(file):\(line)")
        }
    }

    // MARK: Resolving

    func test_aNamedMonthWithAYearIsExactlyThatMonth() throws {
        for calendar in calendars {
            let now = date(2026, 12, 15, calendar)
            let october = try resolved(P(.namedMonth, month: 10, year: 2025), now: now, calendar)
            XCTAssertEqual(october.start, date(2025, 10, 1, calendar, hour: 0), calendar.timeZone.identifier)
            XCTAssertEqual(october.end, date(2025, 11, 1, calendar, hour: 0))
            XCTAssertFalse(october.isInProgress)
            let december = try resolved(P(.namedMonth, month: 12, year: 2026), now: now, calendar)
            XCTAssertTrue(december.isInProgress)
            XCTAssertEqual(resolve(P(.namedMonth, month: 1, year: 2027), now: now, calendar), .failure(.futurePeriod))
            // Without a year it is still the most recent one.
            XCTAssertEqual(try resolved(P(.namedMonth, month: 10), now: now, calendar).start, date(2026, 10, 1, calendar, hour: 0))
        }
    }

    func test_aNamedDayWithAYearIsExactlyThatDay() throws {
        for calendar in calendars {
            let now = date(2026, 12, 15, calendar)
            let day = try resolved(P(.namedDay, month: 12, day: 3, year: 2025), now: now, calendar)
            XCTAssertEqual(day.start, date(2025, 12, 3, calendar, hour: 0))
            XCTAssertEqual(day.end, date(2025, 12, 4, calendar, hour: 0))
            XCTAssertEqual(try resolved(P(.namedDay, month: 12, day: 15, year: 2026), now: now, calendar).start, date(2026, 12, 15, calendar, hour: 0))
            XCTAssertEqual(resolve(P(.namedDay, month: 12, day: 16, year: 2026), now: now, calendar), .failure(.futurePeriod))
            XCTAssertEqual(resolve(P(.namedDay, month: 2, day: 29, year: 2025), now: now, calendar), .failure(.impossibleDate), "no February 29 in 2025")
            XCTAssertEqual(try resolved(P(.namedDay, month: 2, day: 29, year: 2024), now: now, calendar).start, date(2024, 2, 29, calendar, hour: 0))
            XCTAssertEqual(resolve(P(.namedDay, month: 4, day: 31, year: 2026), now: now, calendar), .failure(.impossibleDate))
        }
    }

    func test_aWholeYear() throws {
        for calendar in calendars {
            let now = date(2026, 12, 15, calendar)
            let last = try resolved(P(.wholeYear, year: 2025), now: now, calendar)
            XCTAssertEqual(last.start, date(2025, 1, 1, calendar, hour: 0))
            XCTAssertEqual(last.end, date(2026, 1, 1, calendar, hour: 0))
            XCTAssertFalse(last.isInProgress)
            let this = try resolved(P(.wholeYear, year: 2026), now: now, calendar)
            XCTAssertTrue(this.isInProgress)
            XCTAssertEqual(resolve(P(.wholeYear, year: 2027), now: now, calendar), .failure(.futurePeriod))
            XCTAssertEqual(resolve(P(.wholeYear), now: now, calendar), .failure(.impossibleDate))
        }
    }

    func test_theYearTurnsOverAtNewYear() throws {
        for calendar in calendars {
            let january = date(2027, 1, 10, calendar)
            XCTAssertFalse(try resolved(P(.wholeYear, year: 2026), now: january, calendar).isInProgress)
            let this = try resolved(P(.wholeYear, year: 2027), now: january, calendar)
            XCTAssertTrue(this.isInProgress)
            XCTAssertEqual(this.start, date(2027, 1, 1, calendar, hour: 0))
            let since = try resolved(P(.sinceDay, month: 12, day: 3), now: january, calendar)
            XCTAssertEqual(since.start, date(2026, 12, 3, calendar, hour: 0), "the most recent December 3 is last year's")
        }
    }

    func test_sinceADayRunsToTheEndOfToday() throws {
        for calendar in calendars {
            let now = date(2026, 12, 15, calendar)
            let since = try resolved(P(.sinceDay, month: 12, day: 3), now: now, calendar)
            XCTAssertEqual(since.start, date(2026, 12, 3, calendar, hour: 0))
            XCTAssertEqual(since.end, date(2026, 12, 16, calendar, hour: 0))
            XCTAssertTrue(since.isInProgress)
            XCTAssertEqual(try resolved(P(.sinceDay, month: 12, day: 3, year: 2025), now: now, calendar).start, date(2025, 12, 3, calendar, hour: 0))
            XCTAssertEqual(try resolved(P(.sinceDay, month: 12, day: 20), now: now, calendar).start, date(2025, 12, 20, calendar, hour: 0))
            XCTAssertEqual(resolve(P(.sinceDay, month: 12, day: 20, year: 2026), now: now, calendar), .failure(.futurePeriod))
            XCTAssertEqual(resolve(P(.sinceDay, month: 2, day: 30), now: now, calendar), .failure(.impossibleDate))
            XCTAssertEqual(try resolved(P(.sinceDay, month: 10, day: 1), now: now, calendar).start, date(2026, 10, 1, calendar, hour: 0))
        }
    }

    func test_sinceAWeekdayIsTheMostRecentPastOne() throws {
        for calendar in calendars {
            let now = date(2026, 12, 15, calendar)
            XCTAssertEqual(try resolved(P(.sinceWeekday, weekday: 7), now: now, calendar).start, date(2026, 12, 12, calendar, hour: 0), "Saturday")
            XCTAssertEqual(try resolved(P(.sinceWeekday, weekday: 3), now: now, calendar).start, date(2026, 12, 8, calendar, hour: 0), "a Tuesday is a week ago")
            let since = try resolved(P(.sinceWeekday, weekday: 7), now: now, calendar)
            XCTAssertEqual(since.end, date(2026, 12, 16, calendar, hour: 0))
            XCTAssertTrue(since.isInProgress)
            XCTAssertEqual(resolve(P(.sinceWeekday, weekday: 9), now: now, calendar), .failure(.impossibleDate))
        }
    }

    func test_theWeekOfADayIsTheCalendarWeekHoldingIt() throws {
        for calendar in calendars {
            let now = date(2026, 12, 15, calendar)
            let week = try resolved(P(.weekOfDay, month: 12, day: 7), now: now, calendar)
            XCTAssertEqual(week.start, date(2026, 12, 6, calendar, hour: 0), "Sunday first")
            XCTAssertEqual(week.end, date(2026, 12, 13, calendar, hour: 0))
            XCTAssertFalse(week.isInProgress)
            let current = try resolved(P(.weekOfDay, month: 12, day: 15), now: now, calendar)
            XCTAssertTrue(current.isInProgress)
            XCTAssertEqual(resolve(P(.weekOfDay, month: 12, day: 20, year: 2026), now: now, calendar), .failure(.futurePeriod))
            XCTAssertEqual(try resolved(P(.weekOfDay, month: 12, day: 20), now: now, calendar).start, date(2025, 12, 14, calendar, hour: 0),
                           "with no year, the most recent December 20 is last year's")
        }
        let monday = YearAndSincePeriodTests.calendar("UTC", firstWeekday: 2)
        let week = try resolved(P(.weekOfDay, month: 12, day: 7), now: date(2026, 12, 15, monday), monday)
        XCTAssertEqual(week.start, date(2026, 12, 7, monday, hour: 0), "Monday first: the 7th starts its own week")
        XCTAssertEqual(week.end, date(2026, 12, 14, monday, hour: 0))
        XCTAssertEqual(try resolved(P(.weekOfDay, month: 12, day: 7, year: 2025), now: date(2026, 12, 15, monday), monday).start, date(2025, 12, 1, monday, hour: 0))
    }

    func test_lastNDaysReachesBackSevenHundredThirtyDays() throws {
        let now = date(2026, 12, 15, Support.utc)
        let long = try resolved(P(.lastNDays, nDays: 120), now: now, Support.utc)
        XCTAssertEqual(long.start, date(2026, 8, 18, Support.utc, hour: 0))
        guard case .success(let over) = resolve(P(.lastNDays, nDays: 900), now: now, Support.utc) else { return XCTFail() }
        XCTAssertEqual(over.clamps, [.numberLimited])
        XCTAssertEqual(PeriodResolver.maximumDays, 730)
    }

    func test_theWeekBeforeAWeekOfADayAndNothingBeforeTheOthers() throws {
        let calendar = Support.utc
        let now = date(2026, 12, 15, calendar)
        let week = try resolved(P(.weekOfDay, month: 12, day: 7), now: now, calendar)
        let before = try XCTUnwrap(PeriodResolver.previousEquivalent(of: week, now: now, calendar: calendar))
        XCTAssertEqual(before.start, date(2026, 11, 29, calendar, hour: 0))
        XCTAssertEqual(before.end, date(2026, 12, 6, calendar, hour: 0))
        XCTAssertFalse(before.isSameDaysSlice)
        let current = try resolved(P(.weekOfDay, month: 12, day: 15), now: now, calendar)
        let slice = try XCTUnwrap(PeriodResolver.previousEquivalent(of: current, now: now, calendar: calendar))
        XCTAssertTrue(slice.isSameDaysSlice, "a week in progress is set against the same days of the one before")
        for period in [P(.wholeYear, year: 2025), P(.sinceDay, month: 12, day: 3), P(.sinceWeekday, weekday: 7)] {
            XCTAssertNil(PeriodResolver.previousEquivalent(of: try resolved(period, now: now, calendar), now: now, calendar: calendar), "\(period.kind)")
        }
    }

    // MARK: Words

    func test_everyKindHasItsWords() throws {
        let calendar = Support.utc
        let now = Support.now
        let phrase = PeriodPhrase(calendar: calendar, now: now)
        func words(_ period: P) throws -> (inline: String, title: String, card: String, comparison: String) {
            let resolved = try resolved(period, now: now, calendar)
            return (phrase.inline(resolved), phrase.title(resolved), phrase.cardTitle(resolved), phrase.comparisonName(resolved))
        }
        let last = try words(P(.wholeYear, year: 2025))
        XCTAssertEqual([last.inline, last.title, last.card, last.comparison], ["in 2025", "2025", "2025", "2025"])
        let this = try words(P(.wholeYear, year: 2026))
        XCTAssertEqual([this.inline, this.title, this.card, this.comparison], ["so far in 2026", "This year so far", "This year so far", "this year"])
        let since = try words(P(.sinceDay, month: 12, day: 3))
        XCTAssertEqual([since.inline, since.title, since.card, since.comparison], ["since December 3", "Since December 3", "Since December 3", "since December 3"])
        let older = try words(P(.sinceDay, month: 10, day: 1, year: 2025))
        XCTAssertEqual([older.inline, older.title], ["since October 1, 2025", "Since October 1, 2025"])
        let weekday = try words(P(.sinceWeekday, weekday: 7))
        XCTAssertEqual([weekday.inline, weekday.title, weekday.card, weekday.comparison],
                       ["since Saturday, December 12", "Since Saturday, December 12", "Since Saturday, December 12", "since Saturday, December 12"])
        let week = try words(P(.weekOfDay, month: 12, day: 7))
        XCTAssertEqual([week.inline, week.title, week.card, week.comparison],
                       ["in the week of December 6", "Week of December 6", "Week of December 6", "the week of December 6"])
        let oldWeek = try words(P(.weekOfDay, month: 12, day: 7, year: 2025))
        XCTAssertEqual(oldWeek.inline, "in the week of December 7, 2025", "the year shows whenever it is not this year")
        let month = try words(P(.namedMonth, month: 10, year: 2025))
        XCTAssertEqual([month.inline, month.title, month.card], ["in October 2025", "October 2025", "October 2025"])
        let day = try words(P(.namedDay, month: 12, day: 3, year: 2025))
        XCTAssertEqual(day.inline, "on Wednesday, December 3, 2025")
    }

    // MARK: The data

    private func history(_ rows: [SpendingDataset.Row], now: Date = Support.now) -> SpendingDataset { Support.dataset(rows, now: now) }

    func test_theComparisonRuleAndTheMonthBeforeButtonShareOneRule() throws {
        let starts: [(month: Int, day: Int)] = [(6, 3), (11, 1), (11, 2), (10, 31), (12, 1)]
        for (month, day) in starts {
            let data = history([Support.row(month, day, 10, "A"), Support.row(12, 3, 20, "A")])
            // priorMonth wants the whole month before in the data; the comparison check must agree.
            let period = try PeriodResolver.resolve(P(.thisMonth), now: Support.now, calendar: Support.utc).get().period
            let prior = SpendingQueryExecutor.priorMonth(of: period, filters: ResolvedFilters(), in: data)
            let validation = QueryValidator.validate(RawQuery(intent: .compare, period: P(.thisMonth)), in: data)
            if prior == nil {
                guard case .rejected(.comparisonBeforeData(let first)) = validation else { return XCTFail("\(month)/\(day): \(validation)") }
                XCTAssertEqual(first, Support.utc.startOfDay(for: Support.date(2026, month, day)))
            } else {
                guard case .valid = validation else { return XCTFail("\(month)/\(day): \(validation)") }
            }
        }
    }

    func test_aComparisonWithAMonthBeforeTheDataIsRefusedByName() {
        let data = Support.dataset()
        XCTAssertEqual(
            QueryValidator.validate(RawQuery(intent: .compare, period: P(.namedMonth, month: 6), comparePeriod: P(.namedMonth, month: 5)), in: data),
            .rejected(.comparisonBeforeData(Support.date(2026, 6, 3, hour: 0)))
        )
        XCTAssertEqual(
            QueryValidator.validate(RawQuery(intent: .compare, period: P(.namedMonth, month: 7)), in: data),
            .rejected(.comparisonBeforeData(Support.date(2026, 6, 3, hour: 0))),
            "June 3 does not cover June 1"
        )
        XCTAssertEqual(
            QueryValidator.validate(RawQuery(intent: .compare, period: P(.namedMonth, month: 8)), in: data).isValid, true
        )
        XCTAssertEqual(
            QueryValidator.validate(RawQuery(intent: .compare, period: P(.namedMonth, month: 12, year: 2026), comparePeriod: P(.namedMonth, month: 12, year: 2025)), in: data),
            .rejected(.comparisonBeforeData(Support.date(2026, 6, 3, hour: 0))), "December of last year is before the data"
        )
    }

    func test_aSameDaysSliceThatStartsBeforeTheDataIsRefused() {
        let data = history([Support.row(11, 5, 10, "A"), Support.row(12, 3, 20, "A")])
        XCTAssertEqual(
            QueryValidator.validate(RawQuery(intent: .compare, period: P(.thisMonth)), in: data),
            .rejected(.comparisonBeforeData(Support.date(2026, 11, 5, hour: 0)))
        )
        let week = history([Support.row(12, 9, 10, "A")])
        XCTAssertEqual(
            QueryValidator.validate(RawQuery(intent: .compare, period: P(.thisWeek)), in: week),
            .rejected(.comparisonBeforeData(Support.date(2026, 12, 9, hour: 0)))
        )
    }

    func test_aComparisonBeyondTheWindowIsRefused() {
        let data = history(Support.sampleRows + [Support.row(1, 5, 1, "Old", year: 2023)])
        XCTAssertEqual(
            QueryValidator.validate(RawQuery(intent: .compare, period: P(.namedMonth, month: 1, year: 2025), comparePeriod: P(.namedMonth, month: 12, year: 2024)), in: data),
            .rejected(.beforeWindow(Support.date(2025, 1, 1, hour: 0)))
        )
    }

    func test_aMonthAgainstTheSameMonthLastYearIsNotComparedWithTheMonthBefore() throws {
        let rows = Support.sampleRows + [Support.row(12, 5, 700, "Last Year Co", year: 2025), Support.row(1, 5, 1, "Seed", year: 2025)]
        let data = history(rows)
        let raw = RawQuery(intent: .compare, period: P(.namedMonth, month: 12, year: 2026), comparePeriod: P(.namedMonth, month: 12, year: 2025))
        guard case .valid(let request) = QueryValidator.validate(raw, in: data) else { return XCTFail() }
        XCTAssertEqual(request.comparePeriod?.start, Support.date(2025, 12, 1, hour: 0))
        XCTAssertEqual(SpendingQueryExecutor.execute(request, in: data), .notYetSupported(.compare))
    }

    // MARK: A year as a trend

    private func yearData(now: Date) -> SpendingDataset {
        var rows: [SpendingDataset.Row] = []
        for year in [2025, 2026] {
            for month in 1...(year == 2026 ? 6 : 12) { rows.append(Support.row(month, 2, Decimal(month * 10), "Corner", year: year)) }
        }
        return Support.dataset(rows, now: now)
    }

    func test_aYearInProgressStopsAtTheCurrentMonth() throws {
        let data = yearData(now: Support.date(2026, 6, 20))
        guard case .valid(let request) = QueryValidator.validate(
            RawQuery(intent: .breakdown, period: P(.wholeYear, year: 2026), groupBy: [.month]), in: data
        ) else { return XCTFail() }
        guard case .monthlyTrend(let trend) = SpendingQueryExecutor.execute(request, in: data) else { return XCTFail("not a trend") }
        XCTAssertEqual(trend.months.count, 6, "January to June: no bars for months to come")
        XCTAssertEqual(trend.months.last?.isInProgress, true)
        XCTAssertEqual(trend.months.map(\.amount), [10, 20, 30, 40, 50, 60])
        let answer = AnswerTemplates.answer(for: .monthlyTrend(trend), request: request, dataset: data)
        XCTAssertTrue(answer.spoken.hasSuffix("That's $210 in total so far in 2026."), answer.spoken)
        XCTAssertEqual(answer.card.title, "This year so far")
        guard case .trend(let card)? = answer.card.visual else { return XCTFail() }
        XCTAssertEqual(card.title, "This year so far")
        XCTAssertEqual(card.bars.count, 6)
    }

    func test_aPastYearHasEveryMonth() throws {
        let data = yearData(now: Support.date(2026, 6, 20))
        guard case .valid(let request) = QueryValidator.validate(
            RawQuery(intent: .breakdown, period: P(.wholeYear, year: 2025), groupBy: [.month]), in: data
        ) else { return XCTFail() }
        guard case .monthlyTrend(let trend) = SpendingQueryExecutor.execute(request, in: data) else { return XCTFail("not a trend") }
        XCTAssertEqual(trend.months.count, 12)
        XCTAssertFalse(trend.months.contains(where: \.isInProgress))
        let answer = AnswerTemplates.answer(for: .monthlyTrend(trend), request: request, dataset: data)
        XCTAssertTrue(answer.spoken.contains("That's $780 in total in 2025."), answer.spoken)
        XCTAssertEqual(answer.card.title, "2025")
        guard case .trend(let card)? = answer.card.visual else { return XCTFail() }
        XCTAssertEqual(card.title, "2025")
        XCTAssertEqual(card.sub, "Feb 2025 to Dec 2025. $780 in 12 months", "January is only part of a month: the data starts on the 2nd")
    }

    func test_sinceTheFirstOfAMonthIsATrendAndSinceAnotherDayIsNot() throws {
        let data = yearData(now: Support.date(2026, 6, 20))
        guard case .valid(let first) = QueryValidator.validate(
            RawQuery(intent: .breakdown, period: P(.sinceDay, month: 10, day: 1, year: 2025), groupBy: [.month]), in: data
        ) else { return XCTFail() }
        guard case .monthlyTrend(let trend) = SpendingQueryExecutor.execute(first, in: data) else { return XCTFail("not a trend") }
        XCTAssertEqual(trend.months.count, 9, "October 2025 to June 2026")
        let answer = AnswerTemplates.answer(for: .monthlyTrend(trend), request: first, dataset: data)
        XCTAssertTrue(answer.spoken.contains("since October 1, 2025"), answer.spoken)
        guard case .valid(let mid) = QueryValidator.validate(
            RawQuery(intent: .breakdown, period: P(.sinceDay, month: 10, day: 15, year: 2025), groupBy: [.month]), in: data
        ) else { return XCTFail() }
        XCTAssertEqual(SpendingQueryExecutor.execute(mid, in: data), .notYetSupported(.breakdown))
    }

    func test_aTotalSinceADayCountsFromThatDayToToday() throws {
        let data = Support.dataset()
        guard case .valid(let request) = QueryValidator.validate(RawQuery(intent: .total, period: P(.sinceDay, month: 12, day: 3)), in: data) else { return XCTFail() }
        let result = SpendingQueryExecutor.execute(request, in: data)
        let answer = AnswerTemplates.answer(for: result, request: request, dataset: data)
        XCTAssertEqual(answer.spoken, "You spent $176 in total since December 3.")
        XCTAssertEqual(answer.card.title, "Since December 3")
        guard case .total(let card)? = answer.card.visual else { return XCTFail() }
        XCTAssertEqual(card.title, "Since December 3")
        XCTAssertNil(card.bar, "no month before to set it against")
        XCTAssertEqual(answer.context?.route, .categories(month: .init(containing: Support.now, calendar: Support.utc)))
    }

    func test_aYearInProgressOpensThisMonthNotDecember() throws {
        let data = yearData(now: Support.date(2026, 6, 20))
        guard case .valid(let request) = QueryValidator.validate(RawQuery(intent: .total, period: P(.wholeYear, year: 2026)), in: data) else { return XCTFail() }
        let result = SpendingQueryExecutor.execute(request, in: data)
        let context = AnswerTemplates.answer(for: result, request: request, dataset: data).context
        XCTAssertEqual(context?.route, .categories(month: .init(containing: Support.date(2026, 6, 20), calendar: Support.utc)))
    }

    func test_aPurchaseListNamesItsPeriodInItsTitle() throws {
        let data = Support.dataset(Support.sampleRows + [Support.row(1, 5, 1, "Old", year: 2025), Support.row(10, 5, 12, "Fall Co", year: 2025)])
        func title(_ period: P) throws -> String {
            guard case .valid(let request) = QueryValidator.validate(RawQuery(intent: .transactions, period: period, limit: 3), in: data) else {
                throw UnexpectedShape("rejected")
            }
            let answer = AnswerTemplates.answer(for: SpendingQueryExecutor.execute(request, in: data), request: request, dataset: data)
            guard case .purchases(let card)? = answer.card.visual else { throw UnexpectedShape("no purchases card") }
            return card.title
        }
        XCTAssertEqual(try title(P(.sinceDay, month: 12, day: 3)), "Biggest purchases, since December 3")
        XCTAssertEqual(try title(P(.wholeYear, year: 2026)), "Biggest purchases, this year so far")
        XCTAssertEqual(try title(P(.weekOfDay, month: 12, day: 7)), "Biggest purchases, week of December 6")
        XCTAssertEqual(try title(P(.sinceWeekday, weekday: 7)), "Biggest purchases, since Saturday, December 12")
        XCTAssertEqual(try title(P(.namedMonth, month: 10, year: 2025)), "Purchase, October 2025")
    }

    func test_wholeYearTotalsAndPhrasing() throws {
        let data = yearData(now: Support.date(2026, 6, 20))
        guard case .valid(let request) = QueryValidator.validate(RawQuery(intent: .total, period: P(.wholeYear, year: 2025)), in: data) else { return XCTFail() }
        let answer = AnswerTemplates.answer(for: SpendingQueryExecutor.execute(request, in: data), request: request, dataset: data)
        XCTAssertEqual(answer.spoken, "You spent $780 in total in 2025. Your data starts on Jan 2.")
        XCTAssertEqual(answer.card.title, "2025")
    }
}

private extension QueryValidation {
    var isValid: Bool {
        if case .valid = self { return true }
        return false
    }
}
