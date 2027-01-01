import XCTest
@testable import Reservoir

final class TransactionsScreenCalculatorTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private var today: Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: 9))!
    }

    private func day(_ offset: Int, hour: Int = 9) -> Date {
        let base = calendar.date(byAdding: .day, value: offset, to: today)!
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: base)!
    }

    // MARK: - filtered

    func testFilteredAllReturnsEverything() {
        let variableTx = SpendTransaction(amount: 10, date: today, merchantName: "A", type: .variable, entryMethod: .manual)
        let fixedTx = SpendTransaction(amount: 20, date: today, merchantName: "B", type: .fixed, entryMethod: .manual)
        let result = TransactionsScreenCalculator.filtered([variableTx, fixedTx], by: .all)
        XCTAssertEqual(result.count, 2)
    }

    func testFilteredVariableExcludesFixed() {
        let variableTx = SpendTransaction(amount: 10, date: today, merchantName: "A", type: .variable, entryMethod: .manual)
        let fixedTx = SpendTransaction(amount: 20, date: today, merchantName: "B", type: .fixed, entryMethod: .manual)
        let result = TransactionsScreenCalculator.filtered([variableTx, fixedTx], by: .variable)
        XCTAssertEqual(result, [variableTx])
    }

    func testFilteredFixedExcludesVariable() {
        let variableTx = SpendTransaction(amount: 10, date: today, merchantName: "A", type: .variable, entryMethod: .manual)
        let fixedTx = SpendTransaction(amount: 20, date: today, merchantName: "B", type: .fixed, entryMethod: .manual)
        let result = TransactionsScreenCalculator.filtered([variableTx, fixedTx], by: .fixed)
        XCTAssertEqual(result, [fixedTx])
    }

    // MARK: - groupedByDay

    func testGroupedByDaySeparatesDistinctDays() {
        let tx1 = SpendTransaction(amount: 10, date: day(0), merchantName: "A", type: .variable, entryMethod: .manual)
        let tx2 = SpendTransaction(amount: 20, date: day(-1), merchantName: "B", type: .variable, entryMethod: .manual)

        let sections = TransactionsScreenCalculator.groupedByDay([tx1, tx2], calendar: calendar)
        XCTAssertEqual(sections.count, 2)
        XCTAssertEqual(sections[0].transactions, [tx1])
        XCTAssertEqual(sections[1].transactions, [tx2])
    }

    func testGroupedByDayCombinesSameDayTransactions() {
        let tx1 = SpendTransaction(amount: 10, date: day(0, hour: 9), merchantName: "A", type: .variable, entryMethod: .manual)
        let tx2 = SpendTransaction(amount: 20, date: day(0, hour: 18), merchantName: "B", type: .variable, entryMethod: .manual)

        let sections = TransactionsScreenCalculator.groupedByDay([tx1, tx2], calendar: calendar)
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections[0].transactions, [tx1, tx2])
    }

    func testGroupedByDayEmptyInputReturnsEmpty() {
        let sections = TransactionsScreenCalculator.groupedByDay([], calendar: calendar)
        XCTAssertTrue(sections.isEmpty)
    }

    // MARK: - groupedByMonth (reservoir-yfd)

    private func charge(_ amount: Decimal, _ year: Int, _ month: Int, _ day: Int) -> SpendTransaction {
        SpendTransaction(
            amount: amount, date: calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!,
            merchantName: "A", type: .variable, entryMethod: .manual
        )
    }

    private func monthStart(_ year: Int, _ month: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: 1))!
    }

    func testGroupedByMonthKeepsTheIncomingOrderNewestMonthFirstWithCountsAndTotals() {
        let a = charge(10, 2026, 12, 20), b = charge(5.5, 2026, 12, 2), c = charge(100, 2026, 10, 30), d = charge(1, 2026, 10, 1)
        let sections = TransactionsScreenCalculator.groupedByMonth([a, b, c, d], calendar: calendar)
        XCTAssertEqual(sections.map(\.month), [monthStart(2026, 12), monthStart(2026, 10)], "November has nothing, so no section")
        XCTAssertEqual(sections.map(\.transactions), [[a, b], [c, d]])
        XCTAssertEqual(sections.map(\.count), [2, 2])
        XCTAssertEqual(sections.map(\.total), [15.5, 101])
    }

    func testGroupedByMonthAcrossAYearEnd() {
        let jan = charge(3, 2027, 1, 1), dec = charge(4, 2026, 12, 31), earlier = charge(5, 2026, 1, 31)
        let sections = TransactionsScreenCalculator.groupedByMonth([jan, dec, earlier], calendar: calendar)
        XCTAssertEqual(sections.map(\.month), [monthStart(2027, 1), monthStart(2026, 12), monthStart(2026, 1)])
        XCTAssertEqual(sections.map(\.count), [1, 1, 1])
    }

    func testGroupedByMonthPutsTheLastAndFirstInstantsInTheirOwnMonths() {
        let lastInstant = SpendTransaction(
            amount: 1, date: calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 23, minute: 59, second: 59))!,
            merchantName: "A", type: .variable, entryMethod: .manual
        )
        let firstInstant = SpendTransaction(amount: 2, date: monthStart(2026, 12), merchantName: "A", type: .variable, entryMethod: .manual)
        let sections = TransactionsScreenCalculator.groupedByMonth([firstInstant, lastInstant], calendar: calendar)
        XCTAssertEqual(sections.map(\.month), [monthStart(2026, 12), monthStart(2026, 11)])
    }

    func testGroupedByMonthOfNothingIsNothing() {
        XCTAssertTrue(TransactionsScreenCalculator.groupedByMonth([], calendar: calendar).isEmpty)
    }

    // MARK: - The range a charges screen covers (reservoir-yfd)

    func testTheIntervalOfOneMonthIsThatMonth() {
        let interval = TransactionsScreenCalculator.interval(from: nil, through: monthStart(2026, 12), calendar: calendar)
        XCTAssertEqual(interval, DateInterval(start: monthStart(2026, 12), end: monthStart(2027, 1)))
    }

    func testTheIntervalOfARangeRunsFromTheFirstMonthsStartToTheLastMonthsEnd() {
        let interval = TransactionsScreenCalculator.interval(from: monthStart(2026, 8), through: monthStart(2027, 1), calendar: calendar)
        XCTAssertEqual(interval, DateInterval(start: monthStart(2026, 8), end: monthStart(2027, 2)))
    }

    func testAFirstMonthAfterTheLastIsTreatedAsTheLastMonthAlone() {
        let interval = TransactionsScreenCalculator.interval(from: monthStart(2027, 3), through: monthStart(2027, 1), calendar: calendar)
        XCTAssertEqual(interval, DateInterval(start: monthStart(2027, 1), end: monthStart(2027, 2)))
    }

    func testThePeriodTitleNamesOneMonthOrTheRange() {
        let locale = Locale(identifier: "en_US")
        XCTAssertEqual(
            TransactionsScreenCalculator.periodTitle(from: nil, through: monthStart(2027, 1), calendar: calendar, locale: locale),
            "January 2027"
        )
        XCTAssertEqual(
            TransactionsScreenCalculator.periodTitle(from: monthStart(2026, 8), through: monthStart(2027, 1), calendar: calendar, locale: locale),
            "August 2026 to January 2027"
        )
        XCTAssertEqual(
            TransactionsScreenCalculator.periodTitle(from: monthStart(2027, 1), through: monthStart(2027, 1), calendar: calendar, locale: locale),
            "January 2027"
        )
    }

    func testTheEmptyTextNamesThePeriod() {
        let locale = Locale(identifier: "en_US")
        XCTAssertEqual(
            TransactionsScreenCalculator.emptyText(from: nil, through: monthStart(2027, 1), calendar: calendar, locale: locale),
            "No charges in January 2027"
        )
        XCTAssertEqual(
            TransactionsScreenCalculator.emptyText(from: monthStart(2026, 8), through: monthStart(2027, 1), calendar: calendar, locale: locale),
            "No charges from August 2026 to January 2027"
        )
    }

    func testTheSummaryCountsAndTotals() {
        XCTAssertEqual(TransactionsScreenCalculator.summary(count: 12, total: 345.67), "12 charges, $345.67")
        XCTAssertEqual(TransactionsScreenCalculator.summary(count: 1, total: 5), "1 charge, $5.00")
    }

    // MARK: - sectionTitle

    func testSectionTitleForTodayIsToday() {
        let title = TransactionsScreenCalculator.sectionTitle(
            for: calendar.startOfDay(for: today), referenceDate: today, calendar: calendar
        )
        XCTAssertEqual(title, "Today")
    }

    func testSectionTitleForYesterdayIsYesterday() {
        let title = TransactionsScreenCalculator.sectionTitle(
            for: calendar.startOfDay(for: day(-1)), referenceDate: today, calendar: calendar
        )
        XCTAssertEqual(title, "Yesterday")
    }

    func testSectionTitleForOlderDayIsFullDate() {
        let title = TransactionsScreenCalculator.sectionTitle(
            for: calendar.startOfDay(for: day(-5)), referenceDate: today, calendar: calendar
        )
        XCTAssertNotEqual(title, "Today")
        XCTAssertNotEqual(title, "Yesterday")
        XCTAssertFalse(title.isEmpty)
    }

    // MARK: - emptyStateKind (reservoir-xle)

    func test_emptyStateKind_importingWinsOverPending() {
        XCTAssertEqual(TransactionsScreenCalculator.emptyStateKind(isInitialImport: true, isInitialDataPending: true), .importing)
        XCTAssertEqual(TransactionsScreenCalculator.emptyStateKind(isInitialImport: true, isInitialDataPending: false), .importing)
    }

    func test_emptyStateKind_pendingWhenNotImporting() {
        XCTAssertEqual(TransactionsScreenCalculator.emptyStateKind(isInitialImport: false, isInitialDataPending: true), .stillFetching)
    }

    func test_emptyStateKind_noneWhenNothingInFlight() {
        XCTAssertEqual(TransactionsScreenCalculator.emptyStateKind(isInitialImport: false, isInitialDataPending: false), .none)
    }

    // MARK: - Categories (reservoir-473)

    private func categorized(_ merchant: String, _ category: String?, detailed: String? = nil, offset: Int = 0, amount: Decimal = 10) -> SpendTransaction {
        SpendTransaction(
            amount: amount, date: day(offset), merchantName: merchant, type: .variable, entryMethod: .imported,
            category: category, categoryDetailed: detailed
        )
    }

    func testCategoryFilterNarrowsByPrimaryOrUncategorized() {
        let food = categorized("Cafe", "FOOD_AND_DRINK")
        let travel = categorized("Hotel", "TRAVEL")
        let none = categorized("Cash", nil)
        let all = [food, travel, none]
        XCTAssertEqual(TransactionsScreenCalculator.filtered(all, by: .all, category: .all).count, 3)
        XCTAssertEqual(TransactionsScreenCalculator.filtered(all, by: .all, category: .category("TRAVEL")), [travel])
        XCTAssertEqual(TransactionsScreenCalculator.filtered(all, by: .all, category: .uncategorized), [none])
    }

    func testCategoryFilterComposesWithTypeFilter() {
        let variable = categorized("Cafe", "FOOD_AND_DRINK")
        let fixed = SpendTransaction(amount: 1, date: today, merchantName: "Gym", type: .fixed, entryMethod: .imported, category: "FOOD_AND_DRINK")
        XCTAssertEqual(TransactionsScreenCalculator.filtered([variable, fixed], by: .fixed, category: .category("FOOD_AND_DRINK")), [fixed])
    }

    func testCategoryChoicesAreEmptyWhenNothingIsCategorized() {
        XCTAssertTrue(TransactionsScreenCalculator.categoryChoices([categorized("Cash", nil)]).isEmpty)
        XCTAssertTrue(TransactionsScreenCalculator.categoryChoices([]).isEmpty)
    }

    func testCategoryChoicesAreSortedByNameWithUncategorizedLast() {
        let choices = TransactionsScreenCalculator.categoryChoices([
            categorized("a", "TRAVEL"), categorized("b", "FOOD_AND_DRINK"), categorized("c", nil), categorized("d", "TRAVEL"),
        ])
        XCTAssertEqual(choices, [.all, .category("FOOD_AND_DRINK"), .category("TRAVEL"), .uncategorized])
        XCTAssertEqual(choices.map(\.title), ["All categories", "Food and drink", "Travel", "Uncategorized"])
    }

    func testChargesFilterByCategoryDetailedAndMonthNewestFirst() {
        let interval = calendar.dateInterval(of: .month, for: today)!
        let old = categorized("Old", "FOOD_AND_DRINK", detailed: "FOOD_AND_DRINK_COFFEE", offset: -1)
        let new = categorized("New", "FOOD_AND_DRINK", detailed: "FOOD_AND_DRINK_COFFEE", offset: 0)
        let other = categorized("Other", "FOOD_AND_DRINK", detailed: "FOOD_AND_DRINK_RESTAURANT", offset: 1)
        let lastMonth = categorized("Last", "FOOD_AND_DRINK", detailed: "FOOD_AND_DRINK_COFFEE", offset: -40)
        let travel = categorized("Hotel", "TRAVEL", offset: 0)
        let all = [old, other, lastMonth, travel, new]
        XCTAssertEqual(TransactionsScreenCalculator.charges(all, category: "FOOD_AND_DRINK", in: interval).map(\.merchantName), ["Other", "New", "Old"])
        XCTAssertEqual(
            TransactionsScreenCalculator.charges(all, category: "FOOD_AND_DRINK", detailed: .some("FOOD_AND_DRINK_COFFEE"), in: interval).map(\.merchantName),
            ["New", "Old"]
        )
    }

    func testChargesWithNilDetailedMatchOnlyUnlabeled() {
        let interval = calendar.dateInterval(of: .month, for: today)!
        let unlabeled = categorized("Plain", "FOOD_AND_DRINK", detailed: nil)
        let labeled = categorized("Coffee", "FOOD_AND_DRINK", detailed: "FOOD_AND_DRINK_COFFEE")
        XCTAssertEqual(TransactionsScreenCalculator.charges([unlabeled, labeled], category: "FOOD_AND_DRINK", detailed: .some(nil), in: interval), [unlabeled])
    }

    func testChargesCanBeNarrowedToOneMerchantCaseInsensitively() {
        let interval = calendar.dateInterval(of: .month, for: today)!
        let a = categorized("Blue Bottle", "FOOD_AND_DRINK")
        let b = categorized("BLUE BOTTLE ", "FOOD_AND_DRINK", offset: 1)
        let c = categorized("Trader Joe's", "FOOD_AND_DRINK")
        XCTAssertEqual(TransactionsScreenCalculator.charges([a, b, c], category: "FOOD_AND_DRINK", merchant: "blue bottle", in: interval).count, 2)
    }
}
