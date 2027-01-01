import XCTest
@testable import Reservoir

final class QueryValidatorTests: XCTestCase {
    private typealias Support = SpendingTestSupport
    private typealias P = RawQuery.Period

    private let dataset = Support.dataset()
    /// The sample rows plus a first transaction on January 5, 2025, so periods back to then have data.
    private let longHistory = Support.sampleRows + [Support.row(1, 5, 1, "Old", year: 2025)]

    private func date(_ month: Int, _ day: Int, year: Int = 2026, hour: Int = 0) -> Date {
        Support.date(year, month, day, hour: hour)
    }

    private func validate(_ raw: RawQuery, in dataset: SpendingDataset? = nil) -> QueryValidation {
        QueryValidator.validate(raw, in: dataset ?? self.dataset)
    }

    private func request(_ raw: RawQuery, in dataset: SpendingDataset? = nil, file: StaticString = #filePath, line: UInt = #line) throws -> QueryRequest {
        guard case .valid(let request) = validate(raw, in: dataset) else {
            XCTFail("expected a valid request", file: file, line: line)
            throw UnexpectedShape("rejected")
        }
        return request
    }

    private func period(_ period: P, now: Date? = nil, calendar: Calendar = Support.utc, file: StaticString = #filePath, line: UInt = #line) throws -> ResolvedPeriod {
        let data = Support.dataset(longHistory, now: now ?? Support.now, calendar: calendar)
        return try request(RawQuery(intent: .total, period: period), in: data, file: file, line: line).period
    }

    // MARK: Period kinds

    func test_thisMonthAndSinceMonthStartAreTheMonthInProgress() throws {
        for kind in [RawQuery.PeriodKind.thisMonth, .sinceMonthStart] {
            let resolved = try period(P(kind))
            XCTAssertEqual(resolved.start, date(12, 1))
            XCTAssertEqual(resolved.end, date(1, 1, year: 2027))
            XCTAssertTrue(resolved.isInProgress)
        }
    }

    func test_monthsAgo() throws {
        let last = try period(P(.monthsAgo, monthsAgo: 1))
        XCTAssertEqual(last.start, date(11, 1))
        XCTAssertEqual(last.end, date(12, 1))
        XCTAssertFalse(last.isInProgress)
        XCTAssertTrue(try period(P(.monthsAgo, monthsAgo: 0)).isInProgress)
        XCTAssertEqual(try period(P(.monthsAgo)).start, date(11, 1), "no number means last month")
    }

    func test_namedMonthIsTheMostRecentOneThatHasStarted() throws {
        XCTAssertEqual(try period(P(.namedMonth, month: 10)).start, date(10, 1))
        let current = try period(P(.namedMonth, month: 12))
        XCTAssertEqual(current.start, date(12, 1))
        XCTAssertTrue(current.isInProgress)
        // Asking in January about December means last year's December.
        let january = Support.date(2027, 1, 10)
        XCTAssertEqual(try period(P(.namedMonth, month: 12), now: january).start, date(12, 1))
        // And about next month means last year's.
        XCTAssertEqual(try period(P(.namedMonth, month: 2), now: january).start, date(2, 1, year: 2026))
    }

    func test_todayAndYesterday() throws {
        let today = try period(P(.today))
        XCTAssertEqual(today.start, date(12, 15))
        XCTAssertEqual(today.end, date(12, 16))
        XCTAssertTrue(today.isInProgress)
        let yesterday = try period(P(.yesterday))
        XCTAssertEqual(yesterday.start, date(12, 14))
        XCTAssertEqual(yesterday.end, date(12, 15))
        XCTAssertFalse(yesterday.isInProgress)
    }

    func test_namedDayIsTheMostRecentOneOnOrBeforeToday() throws {
        XCTAssertEqual(try period(P(.namedDay, month: 12, day: 3)).start, date(12, 3))
        XCTAssertEqual(try period(P(.namedDay, month: 12, day: 15)).start, date(12, 15), "today itself counts")
        XCTAssertEqual(try period(P(.namedDay, month: 12, day: 20)).start, date(12, 20, year: 2025), "later this year means last year")
        let january = Support.date(2027, 1, 10)
        XCTAssertEqual(try period(P(.namedDay, month: 1, day: 5), now: january).start, date(1, 5, year: 2027))
        XCTAssertEqual(try period(P(.namedDay, month: 1, day: 15), now: january).start, date(1, 15, year: 2026))
    }

    func test_weekdayAgoIsTheMostRecentPastOne() throws {
        // Today is a Tuesday (weekday 3).
        XCTAssertEqual(try period(P(.weekdayAgo, weekday: 7)).start, date(12, 12), "Saturday")
        XCTAssertEqual(try period(P(.weekdayAgo, weekday: 4)).start, date(12, 9), "Wednesday")
        XCTAssertEqual(try period(P(.weekdayAgo, weekday: 3)).start, date(12, 8), "Tuesday means a week ago, not today")
    }

    func test_weeks() throws {
        let this = try period(P(.thisWeek))
        XCTAssertEqual(this.start, date(12, 13))
        XCTAssertEqual(this.end, date(12, 20))
        XCTAssertTrue(this.isInProgress)
        let last = try period(P(.lastWeek))
        XCTAssertEqual(last.start, date(12, 6))
        XCTAssertEqual(last.end, date(12, 13))
    }

    func test_lastNDaysEndsTodayInclusive() throws {
        let week = try period(P(.lastNDays, nDays: 7))
        XCTAssertEqual(week.start, date(12, 9))
        XCTAssertEqual(week.end, date(12, 16))
        XCTAssertEqual(try period(P(.lastNDays)).start, date(12, 9), "no number means seven days")
    }

    // MARK: Rejections

    func test_impossibleDatesAreRejected() {
        for bad in [P(.namedMonth, month: 13), P(.namedMonth), P(.namedDay, month: 2, day: 31), P(.namedDay, month: 2),
                    P(.namedDay, month: 4, day: 31), P(.namedDay, month: 0, day: 5), P(.weekdayAgo, weekday: 8), P(.weekdayAgo)] {
            XCTAssertEqual(validate(RawQuery(intent: .total, period: bad)), .rejected(.impossibleDate), "\(bad)")
        }
    }

    func test_aFuturePeriodIsRejected() {
        XCTAssertEqual(validate(RawQuery(intent: .total, period: P(.monthsAgo, monthsAgo: -1))), .rejected(.futurePeriod))
    }

    func test_comparePeriodProblemsAreRejectedToo() {
        let raw = RawQuery(intent: .compare, period: P(.thisMonth), comparePeriod: P(.namedMonth, month: 14))
        XCTAssertEqual(validate(raw), .rejected(.impossibleDate))
    }

    func test_unsupportedQuestionIsRejected() {
        XCTAssertEqual(validate(RawQuery(intent: .unsupported)), .rejected(.unsupportedQuestion))
    }

    // MARK: Clamps

    func test_missingPeriodDefaultsToThisMonthAndSaysSo() throws {
        let request = try request(RawQuery(intent: .total))
        XCTAssertEqual(request.period.kind, .thisMonth)
        XCTAssertEqual(request.clamps, [.periodDefaulted])
    }

    func test_budgetQuestionsNeedNoPeriodAndNoNames() throws {
        let request = try request(RawQuery(intent: .budget, merchantText: "no such merchant"))
        XCTAssertEqual(request.clamps, [])
        XCTAssertTrue(request.filters.isEmpty)
    }

    func test_numbersOutsideTheirRangeAreMovedToTheEdge() throws {
        let data = Support.dataset(longHistory)
        let months = try request(RawQuery(intent: .total, period: P(.monthsAgo, monthsAgo: 99)), in: data)
        XCTAssertEqual(months.period.start, date(1, 1, year: 2025))
        XCTAssertTrue(months.clamps.contains(.numberLimited))
        let days = try request(RawQuery(intent: .total, period: P(.lastNDays, nDays: 120)), in: data)
        XCTAssertEqual(days.period.start, date(8, 18), "120 days ending December 15 is 120 days, not 90")
        XCTAssertFalse(days.clamps.contains(.numberLimited))
        let year = try request(RawQuery(intent: .total, period: P(.lastNDays, nDays: 365)), in: data)
        XCTAssertEqual(year.period.start, date(12, 16, year: 2025), "365 days is valid")
        XCTAssertFalse(year.clamps.contains(.numberLimited))
        let past = try request(RawQuery(intent: .total, period: P(.lastNDays, nDays: 900)), in: data)
        XCTAssertTrue(past.clamps.contains(.numberLimited), "above 730 days it is moved to the edge, and said")
        XCTAssertEqual(past.period.start, date(1, 1, year: 2025), "and the 24-month window cuts it")
        let none = try request(RawQuery(intent: .total, period: P(.lastNDays, nDays: 0)))
        XCTAssertEqual(none.period.start, date(12, 15))
    }

    func test_aPeriodThatStartsBeforeTheDataRecordsWhereTheDataBegins() throws {
        let request = try request(RawQuery(intent: .total, period: P(.monthsAgo, monthsAgo: 6)))
        XCTAssertEqual(request.period.start, date(6, 1), "the period itself is unchanged")
        XCTAssertTrue(request.clamps.contains(.startedAtEarliestData(date(6, 3))))
    }

    func test_aPeriodThatEndedBeforeTheDataStartsIsRefusedNotSaidToBeEmpty() {
        XCTAssertEqual(validate(RawQuery(intent: .total, period: P(.monthsAgo, monthsAgo: 8))), .rejected(.beforeData(date(6, 3))))
        XCTAssertEqual(validate(RawQuery(intent: .transactions, period: P(.namedMonth, month: 5))), .rejected(.beforeData(date(6, 3))))
        XCTAssertEqual(validate(RawQuery(intent: .breakdown, period: P(.namedMonth, month: 5, year: 2026))), .rejected(.beforeData(date(6, 3))))
        XCTAssertEqual(validate(RawQuery(intent: .total, period: P(.wholeYear, year: 2025))), .rejected(.beforeData(date(6, 3))))
        XCTAssertEqual(validate(RawQuery(intent: .lastPurchase, period: P(.namedMonth, month: 5))), .rejected(.beforeData(date(6, 3))))
        // The day the data starts is covered; nothing is refused until a period ends on or before it.
        XCTAssertNoThrow(try request(RawQuery(intent: .total, period: P(.namedDay, month: 6, day: 3))))
        XCTAssertEqual(validate(RawQuery(intent: .total, period: P(.namedDay, month: 6, day: 2))), .rejected(.beforeData(date(6, 3))))
    }

    func test_aLastPurchaseWithNoPeriodIsNotRefusedForTheData() throws {
        let data = Support.dataset([Support.row(6, 3, 5, "Old Co", year: 2026)], now: Support.date(2026, 12, 15))
        XCTAssertNoThrow(try request(RawQuery(intent: .lastPurchase, merchantText: "Old Co"), in: data))
    }

    func test_noDataAtAllKeepsTheOldBehaviourAndBudgetsAreNeverChecked() throws {
        let empty = Support.dataset([])
        XCTAssertNoThrow(try request(RawQuery(intent: .total, period: P(.namedMonth, month: 5)), in: empty))
        XCTAssertNoThrow(try request(RawQuery(intent: .budget, period: P(.namedMonth, month: 5))))
    }

    func test_aPeriodBeforeTheWindowIsRefusedNotMovedToItsFirstDay() {
        let old = Support.row(1, 5, 10, "Old", year: 2023)
        let data = Support.dataset(Support.sampleRows + [old])
        XCTAssertEqual(
            validate(RawQuery(intent: .total, period: P(.namedDay, month: 2, day: 29, year: 2024)), in: data),
            .rejected(.beforeWindow(date(1, 1, year: 2025)))
        )
        XCTAssertEqual(
            validate(RawQuery(intent: .total, period: P(.namedMonth, month: 12, year: 2024)), in: data),
            .rejected(.beforeWindow(date(1, 1, year: 2025)))
        )
        XCTAssertEqual(
            validate(RawQuery(intent: .total, period: P(.wholeYear, year: 2023)), in: data),
            .rejected(.beforeWindow(date(1, 1, year: 2025)))
        )
    }

    func test_aPeriodPartlyBeforeTheWindowIsCutAndSaid() throws {
        let old = Support.row(1, 5, 10, "Old", year: 2023)
        let data = Support.dataset(Support.sampleRows + [old])
        let request = try request(RawQuery(intent: .total, period: P(.wholeYear, year: 2025)), in: data)
        XCTAssertEqual(request.period.start, date(1, 1, year: 2025), "2025 begins on the window's first day")
        let last = try self.request(RawQuery(intent: .total, period: P(.lastNMonths, nMonths: 36)), in: data)
        XCTAssertTrue(last.clamps.contains(.limitedTo24Months))
        XCTAssertEqual(last.period.start, date(1, 1, year: 2025))
    }

    func test_aPeriodWithinTheDataRecordsNoClamp() throws {
        XCTAssertEqual(try request(RawQuery(intent: .total, period: P(.monthsAgo, monthsAgo: 1))).clamps, [])
    }

    func test_aRefusalFromTheWordsComesBeforeAnythingElse() {
        for refusal in [QueryRejection.unsupportedPeriod, .budgetScope, .unclearAmount, .futurePeriod] {
            XCTAssertEqual(validate(RawQuery(intent: .total, merchantText: "Zzyzx", refusal: refusal)), .rejected(refusal))
            XCTAssertEqual(validate(RawQuery(intent: .budget, refusal: refusal)), .rejected(refusal))
        }
    }

    func test_minAndMaxAreSwappedWhenReversed() throws {
        let request = try request(RawQuery(intent: .transactions, minAmount: 50, maxAmount: 10))
        XCTAssertEqual(request.filters.minAmount, 10)
        XCTAssertEqual(request.filters.maxAmount, 50)
        XCTAssertTrue(request.clamps.contains(.amountRangeSwapped))
        let ordered = try self.request(RawQuery(intent: .transactions, minAmount: 10.456, maxAmount: 50))
        XCTAssertEqual(ordered.filters.minAmount, Decimal(string: "10.46"))
        XCTAssertFalse(ordered.clamps.contains(.amountRangeSwapped))
    }

    func test_limitIsKeptBetweenOneAndTen() throws {
        XCTAssertEqual(try request(RawQuery(intent: .transactions)).limit, 10)
        XCTAssertEqual(try request(RawQuery(intent: .transactions, limit: 3)).limit, 3)
        let high = try request(RawQuery(intent: .transactions, limit: 50))
        XCTAssertEqual(high.limit, 10)
        XCTAssertTrue(high.clamps.contains(.limitChanged(from: 50, to: 10)))
        let low = try request(RawQuery(intent: .transactions, limit: 0))
        XCTAssertEqual(low.limit, 1)
        XCTAssertTrue(low.clamps.contains(.limitChanged(from: 0, to: 1)))
    }

    func test_sortDefaultsToLargestExceptForLastPurchase() throws {
        XCTAssertEqual(try request(RawQuery(intent: .transactions)).sort, .largestFirst)
        XCTAssertEqual(try request(RawQuery(intent: .lastPurchase)).sort, .newestFirst)
        XCTAssertEqual(try request(RawQuery(intent: .transactions, sort: .oldestFirst)).sort, .oldestFirst)
    }

    func test_metricDefaultsToSum() throws {
        XCTAssertEqual(try request(RawQuery(intent: .total)).metric, .sum)
        XCTAssertEqual(try request(RawQuery(intent: .total, metric: .count)).metric, .count)
    }

    // MARK: Group by

    func test_groupByIsDroppedWhenItDoesNotFitTheIntent() throws {
        for intent in [RawQuery.Intent.total, .transactions, .lastPurchase, .budget] {
            let request = try request(RawQuery(intent: intent, groupBy: [.category]))
            XCTAssertEqual(request.groupBy, [], "\(intent)")
            XCTAssertTrue(request.clamps.contains(.groupByDropped), "\(intent)")
        }
    }

    func test_breakdownKeepsUpToTwoDistinctDimensions() throws {
        XCTAssertEqual(try request(RawQuery(intent: .breakdown, groupBy: [.category, .account])).groupBy, [.category, .account])
        let many = try request(RawQuery(intent: .breakdown, groupBy: [.category, .category, .merchant, .account]))
        XCTAssertEqual(many.groupBy, [.category, .merchant])
        XCTAssertTrue(many.clamps.contains(.groupByDropped))
    }

    func test_breakdownKeepsTimeDimensions() throws {
        XCTAssertEqual(try request(RawQuery(intent: .breakdown, groupBy: [.month])).groupBy, [.month])
    }

    func test_breakdownAndCompareDefaultToCategoryAndCompareDropsTimeDimensions() throws {
        let none = try request(RawQuery(intent: .breakdown))
        XCTAssertEqual(none.groupBy, [.category])
        XCTAssertEqual(none.clamps, [.periodDefaulted, .groupByDefaulted])
        let time = try request(RawQuery(intent: .compare, groupBy: [.weekday]))
        XCTAssertEqual(time.groupBy, [.category])
        XCTAssertTrue(time.clamps.contains(.groupByDropped))
    }

    func test_dayPatternKeepsOnlyTimeDimensions() throws {
        XCTAssertEqual(try request(RawQuery(intent: .dayPattern, groupBy: [.monthHalf, .category])).groupBy, [.monthHalf])
        XCTAssertEqual(try request(RawQuery(intent: .dayPattern)).groupBy, [.weekday])
    }

    // MARK: Compare period

    func test_comparePeriodDefaultsToTheSameDaysOfTheMonthBefore() throws {
        let request = try request(RawQuery(intent: .compare, period: P(.thisMonth)))
        let compare = try XCTUnwrap(request.comparePeriod)
        XCTAssertEqual(compare.start, date(11, 1))
        XCTAssertEqual(compare.end, date(11, 16), "November 1 through 15, like December so far")
        XCTAssertTrue(compare.isSameDaysSlice)
        XCTAssertFalse(compare.isInProgress)
    }

    func test_comparePeriodForACompleteMonthIsTheWholeMonthBefore() throws {
        let compare = try XCTUnwrap(try request(RawQuery(intent: .compare, period: P(.monthsAgo, monthsAgo: 1))).comparePeriod)
        XCTAssertEqual(compare.start, date(10, 1))
        XCTAssertEqual(compare.end, date(11, 1))
        XCTAssertFalse(compare.isSameDaysSlice)
    }

    func test_comparePeriodOnTheLastDayOfAMonthIsTheWholeMonthBefore() throws {
        let data = Support.dataset(now: Support.date(2026, 12, 31))
        let compare = try XCTUnwrap(try request(RawQuery(intent: .compare, period: P(.thisMonth)), in: data).comparePeriod)
        XCTAssertEqual(compare.end, date(12, 1), "31 days of December against all 30 of November")
        XCTAssertFalse(compare.isSameDaysSlice)
    }

    func test_comparePeriodIsTheSameShapeForOtherPeriods() throws {
        func compare(_ period: P) throws -> ResolvedPeriod {
            try XCTUnwrap(try request(RawQuery(intent: .compare, period: period)).comparePeriod)
        }
        let week = try compare(P(.thisWeek))
        XCTAssertEqual(week.start, date(12, 6))
        XCTAssertEqual(week.end, date(12, 9), "Sunday through Tuesday of the week before")
        XCTAssertTrue(week.isSameDaysSlice)
        let lastWeek = try compare(P(.lastWeek))
        XCTAssertEqual(lastWeek.start, date(11, 29))
        XCTAssertEqual(lastWeek.end, date(12, 6))
        XCTAssertEqual(try compare(P(.yesterday)).start, date(12, 13))
        XCTAssertEqual(try compare(P(.today)).start, date(12, 14))
        let days = try compare(P(.lastNDays, nDays: 7))
        XCTAssertEqual(days.start, date(12, 2))
        XCTAssertEqual(days.end, date(12, 9))
    }

    func test_anExplicitComparePeriodIsResolvedLikeAnyOther() throws {
        let raw = RawQuery(intent: .compare, period: P(.namedMonth, month: 11), comparePeriod: P(.namedMonth, month: 10))
        let request = try request(raw)
        XCTAssertEqual(request.comparePeriod?.start, date(10, 1))
        XCTAssertEqual(request.comparePeriod?.isSameDaysSlice, false)
    }

    func test_nonCompareQuestionsHaveNoComparePeriod() throws {
        XCTAssertNil(try request(RawQuery(intent: .total, period: P(.thisMonth), comparePeriod: P(.monthsAgo, monthsAgo: 1))).comparePeriod)
    }

    // MARK: Names

    func test_namesAreMatchedToTheRealOnes() throws {
        let raw = RawQuery(
            intent: .total, period: P(.thisMonth), merchantText: "whole foods", categoryText: "coffee", accountText: "my Chase card"
        )
        let filters = try request(raw).filters
        XCTAssertEqual(filters.merchants, ["Whole Foods"])
        XCTAssertEqual(filters.merchantMatch, .exact)
        XCTAssertEqual(filters.categories.map(\.name), ["Coffee"])
        XCTAssertEqual(filters.categories.first?.detailed, "FOOD_AND_DRINK_COFFEE")
        XCTAssertEqual(filters.accountIDs, ["acct1"])
        XCTAssertEqual(filters.accountNames, ["Chase Freedom"])
        XCTAssertEqual(filters.accountMatch, .prefix)
    }

    func test_aNameThatMatchesNothingIsRejectedWithWhatWasAsked() {
        XCTAssertEqual(validate(RawQuery(intent: .total, merchantText: "Zzyzx")), .rejected(.nameNotFound(.merchant, text: "Zzyzx")))
        XCTAssertEqual(validate(RawQuery(intent: .total, categoryText: "Yachts")), .rejected(.nameNotFound(.category, text: "Yachts")))
        XCTAssertEqual(validate(RawQuery(intent: .total, accountText: "Wells")), .rejected(.nameNotFound(.account, text: "Wells")))
    }

    func test_aCategoryWordInTheMerchantFieldIsUsedAsACategory() throws {
        let request = try request(RawQuery(intent: .total, merchantText: "coffee"))
        XCTAssertEqual(request.filters.categories.map(\.name), ["Coffee"])
        XCTAssertTrue(request.filters.merchants.isEmpty)
        XCTAssertTrue(request.clamps.contains(.nameKindSwapped))
    }

    func test_aMerchantInTheCategoryFieldIsUsedAsAMerchant() throws {
        let request = try request(RawQuery(intent: .total, categoryText: "Netflix"))
        XCTAssertEqual(request.filters.merchants, ["Netflix"])
        XCTAssertTrue(request.filters.categories.isEmpty)
        XCTAssertTrue(request.clamps.contains(.nameKindSwapped))
    }

    func test_nameKindIsNotSwappedWhenItMatchesOrWhenTheOtherFieldIsTaken() throws {
        XCTAssertFalse(try request(RawQuery(intent: .total, merchantText: "Starbucks")).clamps.contains(.nameKindSwapped))
        XCTAssertFalse(try request(RawQuery(intent: .total, categoryText: "coffee")).clamps.contains(.nameKindSwapped))
        XCTAssertEqual(
            validate(RawQuery(intent: .total, merchantText: "coffee", categoryText: "Yachts")),
            .rejected(.nameNotFound(.merchant, text: "coffee"))
        )
        XCTAssertEqual(
            validate(RawQuery(intent: .total, merchantText: "Zzyzx", categoryText: "groceries")),
            .rejected(.nameNotFound(.merchant, text: "Zzyzx"))
        )
    }

    func test_aMerchantInTheAccountFieldAndAnAccountInTheMerchantFieldSwap() throws {
        let account = try request(RawQuery(intent: .total, merchantText: "Amex"))
        XCTAssertEqual(account.filters.accountIDs, ["acct2"])
        XCTAssertTrue(account.filters.merchants.isEmpty)
        XCTAssertTrue(account.clamps.contains(.nameKindSwapped))
        let merchant = try request(RawQuery(intent: .total, accountText: "Netflix"))
        XCTAssertEqual(merchant.filters.merchants, ["Netflix"])
        XCTAssertTrue(merchant.filters.accountIDs.isEmpty)
        XCTAssertTrue(merchant.clamps.contains(.nameKindSwapped))
        XCTAssertEqual(
            validate(RawQuery(intent: .total, merchantText: "Amex", accountText: "Zzyzx")),
            .rejected(.nameNotFound(.merchant, text: "Amex"))
        )
        XCTAssertEqual(
            validate(RawQuery(intent: .total, merchantText: "Netflix", accountText: "Zzyzx")),
            .rejected(.nameNotFound(.account, text: "Zzyzx"))
        )
    }

    func test_severalCategoriesInOneTextAreTheirUnion() throws {
        XCTAssertFalse(try request(RawQuery(intent: .total, categoryText: "food, drink")).filters.categories.isEmpty)
        XCTAssertFalse(try request(RawQuery(intent: .total, categoryText: "food and drink")).filters.categories.isEmpty)
        for text in ["groceries and gas", "gas & groceries", "gas/groceries"] {
            let filters = try request(RawQuery(intent: .total, categoryText: text)).filters
            XCTAssertGreaterThanOrEqual(filters.categories.count, 2, text)
        }
        let names = try request(RawQuery(intent: .total, categoryText: "groceries and gas")).filters.categories.map(\.name)
        XCTAssertEqual(Set(names), ["Groceries", "Gas"])
        XCTAssertEqual(
            validate(RawQuery(intent: .total, categoryText: "groceries and yachts")),
            .rejected(.nameNotFound(.category, text: "groceries and yachts"))
        )
        XCTAssertEqual(
            validate(RawQuery(intent: .total, categoryText: "yachts, boats")),
            .rejected(.nameNotFound(.category, text: "yachts, boats"))
        )
    }

    // MARK: Spoken names and widened names

    private var storeData: SpendingDataset {
        Support.dataset([
            Support.row(12, 3, 9, "7-Eleven", category: "GENERAL_MERCHANDISE"), Support.row(12, 4, 30, "DoorDash"),
            Support.row(12, 5, 18, "Uber", category: "TRANSPORTATION"), Support.row(12, 6, 45, "Whole Foods Market", detailed: "FOOD_AND_DRINK_GROCERIES"),
        ])
    }

    func test_aSpokenNameMatchesTheWrittenOne() throws {
        for (said, written) in [("seven eleven", "7-Eleven"), ("7 eleven", "7-Eleven"), ("door dash", "DoorDash"), ("Door Dash", "DoorDash")] {
            let filters = try request(RawQuery(intent: .total, merchantText: said), in: storeData).filters
            XCTAssertEqual(filters.merchants, [written], said)
            XCTAssertEqual(filters.merchantMatch, said == "7 eleven" ? .exact : .respelled, said)
        }
        XCTAssertEqual(validate(RawQuery(intent: .total, merchantText: "seven twelve"), in: storeData), .rejected(.nameNotFound(.merchant, text: "seven twelve")))
    }

    func test_aMerchantFoundOnlyInsideTheAskedNameIsSaidToBeWidened() throws {
        let uber = try request(RawQuery(intent: .total, merchantText: "Uber Eats"), in: storeData)
        XCTAssertEqual(uber.filters.merchants, ["Uber"])
        XCTAssertEqual(uber.filters.merchantMatch, .contains)
        XCTAssertTrue(uber.clamps.contains(.nameBroadened(asked: "Uber Eats", used: "Uber")), "\(uber.clamps)")
        // The other way round (the asked name inside the store's) is just a short way of saying it.
        for asked in ["Whole Foods", "whole", "foods market"] {
            let found = try request(RawQuery(intent: .total, merchantText: asked), in: storeData)
            XCTAssertEqual(found.filters.merchants, ["Whole Foods Market"], asked)
            XCTAssertFalse(found.clamps.contains { if case .nameBroadened = $0 { true } else { false } }, asked)
        }
        let exact = Support.dataset(storeData.rows + [Support.row(12, 7, 25, "Uber Eats")])
        XCTAssertFalse(try request(RawQuery(intent: .total, merchantText: "Uber Eats"), in: exact).clamps.contains { if case .nameBroadened = $0 { true } else { false } })
        // A category word the model put in the merchant field that is found as a merchant inside it is widened too.
        let moved = try request(RawQuery(intent: .total, categoryText: "Uber Eats"), in: storeData)
        XCTAssertTrue(moved.clamps.contains(.nameBroadened(asked: "Uber Eats", used: "Uber")))
    }

    func test_aBudgetNamingSomethingInTheDataIsRefusedAndOneNamingNothingIsNot() {
        XCTAssertEqual(validate(RawQuery(intent: .budget, merchantText: "Whole Foods")), .rejected(.budgetScope))
        XCTAssertEqual(validate(RawQuery(intent: .budget, categoryText: "groceries")), .rejected(.budgetScope))
        XCTAssertEqual(validate(RawQuery(intent: .budget, accountText: "Chase")), .rejected(.budgetScope))
        XCTAssertEqual(validate(RawQuery(intent: .budget, merchantText: "coffee")), .rejected(.budgetScope), "a category word in the merchant field")
        XCTAssertEqual(validate(RawQuery(intent: .budget, merchantText: "seven eleven"), in: storeData), .rejected(.budgetScope))
        for text in ["monthly", "the month", "overall"] {
            guard case .valid = validate(RawQuery(intent: .budget, merchantText: text)) else { return XCTFail(text) }
        }
    }

    // MARK: Other names the question states

    func test_otherNamesAreLookedUpAndAddedToTheFilters() throws {
        let data = Support.dataset(Support.sampleRows)
        let both = try request(RawQuery(intent: .total, categoryText: "groceries", otherNames: ["Whole Foods"]), in: data).filters
        XCTAssertEqual(both.merchants, ["Whole Foods"])
        XCTAssertEqual(both.categories.map(\.name), ["Groceries"])
        // Two of one kind are a union.
        let union = try request(RawQuery(intent: .total, merchantText: "Starbucks", otherNames: ["Shell"]), in: data).filters
        XCTAssertEqual(Set(union.merchants), ["Starbucks", "Shell"])
        // A category or an account name is found when no merchant has it.
        let kinds = try request(RawQuery(intent: .total, merchantText: "Starbucks", otherNames: ["coffee", "Amex"]), in: data).filters
        XCTAssertEqual(kinds.merchants, ["Starbucks"])
        XCTAssertEqual(kinds.categories.map(\.name), ["Coffee"])
        XCTAssertEqual(kinds.accountIDs, ["acct2"])
        XCTAssertEqual(
            validate(RawQuery(intent: .total, merchantText: "Starbucks", otherNames: ["Zzyzx"]), in: data),
            .rejected(.nameNotFound(.merchant, text: "Zzyzx"))
        )
        XCTAssertEqual(
            validate(RawQuery(intent: .total, categoryText: "groceries", otherNames: ["Costco"]), in: data),
            .rejected(.nameNotFound(.merchant, text: "Costco"))
        )
    }

    func test_twoNamesOfOneKindAreNotComparedBySumming() {
        let data = Support.dataset(Support.sampleRows)
        XCTAssertEqual(
            validate(RawQuery(intent: .compare, merchantText: "Starbucks", otherNames: ["Shell"]), in: data), .rejected(.notYetSupported)
        )
        XCTAssertEqual(
            validate(RawQuery(intent: .compare, merchantText: "Starbucks", otherNames: ["Shell", "Netflix"]), in: data), .rejected(.notYetSupported)
        )
        guard case .valid = validate(RawQuery(intent: .compare, categoryText: "groceries", otherNames: ["Starbucks"]), in: data) else {
            return XCTFail("names of different kinds are fine")
        }
    }

    func test_theWidenedNoteIsNotSaidWhenTheNamesFoundSayEveryAskedWord() throws {
        let data = Support.dataset(Support.sampleRows)
        let both = try request(RawQuery(intent: .total, merchantText: "Starbucks and Shell"), in: data)
        XCTAssertEqual(Set(both.filters.merchants), ["Starbucks", "Shell"])
        XCTAssertFalse(both.clamps.contains { if case .nameBroadened = $0 { true } else { false } })
        let broadened = try request(RawQuery(intent: .total, merchantText: "Starbucks Reserve"), in: Support.dataset(Support.sampleRows))
        XCTAssertTrue(broadened.clamps.contains(.nameBroadened(asked: "Starbucks Reserve", used: "Starbucks")))
    }

    // MARK: Accounts by bank, official name and last four digits

    private var bankDataset: SpendingDataset {
        let rows = [
            Support.row(12, 2, 10, "Cafe", account: "s1", accountName: "Sapphire Preferred"),
            Support.row(12, 3, 20, "Cafe", account: "f1", accountName: "Freedom Unlimited"),
            Support.row(12, 4, 30, "Cafe", account: "g1", accountName: "Gold Card"),
        ]
        let accounts = [
            SpendingDataset.Account(id: "s1", name: "Sapphire Preferred", officialName: "Chase Sapphire Preferred Card", institutionName: "Chase", mask: "1234"),
            SpendingDataset.Account(id: "f1", name: "Freedom Unlimited", institutionName: "Chase", mask: "5678"),
            SpendingDataset.Account(id: "g1", name: "Gold Card", institutionName: "American Express", mask: "0001"),
        ]
        return Support.dataset(rows, accounts: accounts)
    }

    private func accountFilters(_ text: String, asMerchant: Bool = false) throws -> ResolvedFilters {
        let raw = asMerchant ? RawQuery(intent: .total, merchantText: text) : RawQuery(intent: .total, accountText: text)
        return try request(raw, in: bankDataset).filters
    }

    func test_aBankNameMatchesEveryAccountAtThatBank() throws {
        let filters = try accountFilters("my Chase card")
        XCTAssertEqual(Set(filters.accountIDs), ["s1", "f1"])
        XCTAssertEqual(filters.accountIDs.count, 2, "each account once")
        XCTAssertEqual(filters.accountInstitution, "Chase")
        XCTAssertEqual(filters.accountMatch, .exact)
        XCTAssertEqual(filters.accountNames, ["Chase Sapphire Preferred ending 1234", "Chase Freedom Unlimited ending 5678"])
    }

    func test_lastFourDigitsMatchOneAccount() throws {
        for text in ["1234", "card ending in 1234", "my card ending 1234"] {
            let filters = try accountFilters(text)
            XCTAssertEqual(filters.accountIDs, ["s1"], text)
            XCTAssertNil(filters.accountInstitution)
        }
        XCTAssertEqual(try accountFilters("Chase 5678").accountIDs, ["f1"])
    }

    func test_officialAndFullNamesMatch() throws {
        XCTAssertEqual(try accountFilters("Chase Sapphire Preferred Card").accountIDs, ["s1"])
        XCTAssertEqual(try accountFilters("Chase Freedom Unlimited").accountIDs, ["f1"])
        XCTAssertEqual(try accountFilters("sapphire").accountIDs, ["s1"])
        XCTAssertEqual(try accountFilters("American Express").accountNames, ["American Express Gold Card ending 0001"])
    }

    func test_aBankInTheMerchantFieldSwapsToAccounts() throws {
        let filters = try accountFilters("Chase", asMerchant: true)
        XCTAssertEqual(Set(filters.accountIDs), ["s1", "f1"])
    }

    func test_anUnknownAccountStillRejects() {
        XCTAssertEqual(
            validate(RawQuery(intent: .total, accountText: "Wells Fargo"), in: bankDataset),
            .rejected(.nameNotFound(.account, text: "Wells Fargo"))
        )
        XCTAssertEqual(
            validate(RawQuery(intent: .total, accountText: "9999"), in: bankDataset),
            .rejected(.nameNotFound(.account, text: "9999"))
        )
    }

    func test_accountsNamedOnlyByRowsStillMatch() throws {
        XCTAssertEqual(try request(RawQuery(intent: .total, accountText: "Amex")).filters.accountIDs, ["acct2"])
    }

    func test_blankNamesAreIgnored() throws {
        XCTAssertTrue(try request(RawQuery(intent: .total, merchantText: "  ", categoryText: "")).filters.isEmpty)
    }

    func test_flagsAndFixedVariablePassThrough() throws {
        let filters = try request(RawQuery(intent: .transactions, fixedVariable: .fixed, approximateAmount: 84, pendingOnly: true, manualOnly: true)).filters
        XCTAssertEqual(filters.fixedVariable, .fixed)
        XCTAssertEqual(filters.approximateAmount, 84)
        XCTAssertTrue(filters.pendingOnly)
        XCTAssertTrue(filters.manualOnly)
        XCTAssertFalse(filters.isEmpty)
    }

    // MARK: Time zones

    func test_aDayThatStartsAtOneAMBecauseOfDaylightSavingIsStillOneDay() throws {
        // São Paulo moved its clocks forward at midnight on 2018-11-04, so that day began at 01:00.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        let now = calendar.date(from: DateComponents(year: 2018, month: 11, day: 15, hour: 12))!
        let data = Support.dataset([], now: now, calendar: calendar)
        let resolved = try request(RawQuery(intent: .total, period: P(.namedDay, month: 11, day: 4)), in: data).period
        XCTAssertEqual(resolved.start, calendar.startOfDay(for: calendar.date(from: DateComponents(year: 2018, month: 11, day: 4, hour: 5))!))
        XCTAssertEqual(calendar.component(.hour, from: resolved.start), 1)
        XCTAssertEqual(resolved.end.timeIntervalSince(resolved.start), 23 * 3600)
        let month = try request(RawQuery(intent: .total, period: P(.thisMonth)), in: data).period
        XCTAssertEqual(calendar.component(.day, from: month.start), 1)
        let compare = try XCTUnwrap(try request(RawQuery(intent: .compare, period: P(.thisMonth)), in: data).comparePeriod)
        XCTAssertEqual(calendar.component(.month, from: compare.start), 10)
        XCTAssertTrue(compare.isSameDaysSlice)
    }
}

// MARK: - Round three: joined names and the kind a loosely matched word is

extension QueryValidatorTests {
    func test_aJoinedNameIsTriedAsTheKindOfTheNamesItJoins() throws {
        let data = Support.dataset(Support.sampleRows)
        // "Rent" is a category and also the start of the merchant "Rent Co": joined to a category it is the category.
        let sum = try request(RawQuery(intent: .total, categoryText: "groceries", otherNames: [RawQuery.OtherName("Rent", isJoined: true)]), in: data).filters
        XCTAssertEqual(Set(sum.categories.map(\.name)), ["Groceries", "Rent"])
        XCTAssertTrue(sum.merchants.isEmpty)
        // With a preposition of its own the usual order holds: merchant first.
        let narrowed = try request(RawQuery(intent: .total, categoryText: "groceries", otherNames: [RawQuery.OtherName("Rent")]), in: data).filters
        XCTAssertEqual(narrowed.merchants, ["Rent Co"])
    }

    func test_aJoinedNameOfAnotherKindIsNotYetSupported() {
        let data = Support.dataset(Support.sampleRows)
        XCTAssertEqual(
            validate(RawQuery(intent: .total, categoryText: "groceries", otherNames: [RawQuery.OtherName("Netflix", isJoined: true)]), in: data),
            .rejected(.notYetSupported)
        )
        XCTAssertEqual(
            validate(RawQuery(intent: .total, merchantText: "Starbucks", otherNames: [RawQuery.OtherName("groceries", isJoined: true)]), in: data),
            .rejected(.notYetSupported)
        )
        guard case .valid = validate(RawQuery(intent: .total, merchantText: "Starbucks", otherNames: [RawQuery.OtherName("Netflix", isJoined: true)]), in: data) else {
            return XCTFail("two merchants add up")
        }
    }

    func test_aNameAfterMyThatMatchesNothingIsAnAccountNotFound() {
        let data = Support.dataset(Support.sampleRows)
        XCTAssertEqual(
            validate(RawQuery(intent: .total, merchantText: "Starbucks", otherNames: [RawQuery.OtherName("Discover", afterMy: true)]), in: data),
            .rejected(.nameNotFound(.account, text: "Discover"))
        )
        XCTAssertEqual(
            validate(RawQuery(intent: .total, merchantText: "Starbucks", otherNames: [RawQuery.OtherName("Discover")]), in: data),
            .rejected(.nameNotFound(.merchant, text: "Discover"))
        )
        let found = try? request(RawQuery(intent: .total, merchantText: "Starbucks", otherNames: [RawQuery.OtherName("Chase", afterMy: true)]), in: data)
        XCTAssertEqual(found?.filters.accountIDs, ["acct1"])
    }

    func test_aWordThatIsACategorysOwnNameIsNotAMerchantItIsFoundInside() throws {
        let data = Support.dataset(Support.sampleRows + [Support.row(12, 4, 5, "Rent Bros")])
        // "Rent" is exactly a category and only the start of "Rent Co": the category.
        let rent = try request(RawQuery(intent: .total, merchantText: "rent"), in: data).filters
        XCTAssertEqual(rent.categories.map(\.name), ["Rent"])
        XCTAssertTrue(rent.merchants.isEmpty)
        // A merchant found exactly stays a merchant even when a category is also called that.
        let exact = try request(RawQuery(intent: .total, merchantText: "Rent Co"), in: data).filters
        XCTAssertEqual(exact.merchants, ["Rent Co"])
        XCTAssertEqual(try request(RawQuery(intent: .total, merchantText: "food"), in: data).filters.categories.map(\.name), ["Food and drink"])
        XCTAssertEqual(try request(RawQuery(intent: .total, merchantText: "whole"), in: data).filters.merchants, ["Whole Foods"])
    }
}
