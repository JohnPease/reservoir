import XCTest
import SwiftData
@testable import Reservoir

final class BudgetMonthStripCalculatorTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUpWithError() throws {
        let schema = Schema(versionedSchema: SchemaV12.self)
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        container = try ModelContainer(for: schema, migrationPlan: ReservoirMigrationPlan.self, configurations: [configuration])
        context = ModelContext(container)
    }

    override func tearDownWithError() throws {
        context = nil
        container = nil
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func budget(start: Date, carries: Bool = true, amount: Decimal = 3100) -> Budget {
        let budget = Budget(monthlyAmount: amount, startDate: start, carriesAcrossMonths: carries, selectedAccountIDs: ["a"])
        context.insert(budget)
        return budget
    }

    @discardableResult
    private func spend(_ amount: Decimal, on when: Date) -> SpendTransaction {
        let transaction = SpendTransaction(
            amount: amount, date: when, merchantName: "M", type: .variable, entryMethod: .imported, plaidAccountID: "a"
        )
        context.insert(transaction)
        return transaction
    }

    private func strip(_ budget: Budget, _ transactions: [SpendTransaction], month: Date, now: Date) -> BudgetMonthStripCalculator.Strip? {
        BudgetMonthStripCalculator.strip(
            budget: budget, transactions: transactions, month: month, referenceDate: now, calendar: calendar
        )
    }

    func testDaysCarryAndFlagsForTheCurrentMonth() throws {
        // $3,100 over 31 days is a $100 base.
        let b = budget(start: date(2026, 10, 1))
        let rows = [spend(60, on: date(2026, 10, 1)), spend(150, on: date(2026, 10, 2)), spend(30, on: date(2026, 10, 4))]
        let result = try XCTUnwrap(strip(b, rows, month: date(2026, 10, 1), now: date(2026, 10, 5)))
        XCTAssertEqual(result.days.count, 31)
        XCTAssertEqual(result.days[0].carryOut, 40)
        XCTAssertEqual(result.days[1].carryIn, 40)
        XCTAssertEqual(result.days[1].carryOut, -10)
        XCTAssertTrue(result.days[1].isOverBase)
        XCTAssertTrue(result.days[1].isOver, "150 against a 140 limit")
        XCTAssertFalse(result.days[0].isOver)
        XCTAssertTrue(result.days[4].isToday)
        XCTAssertTrue(result.days[5].isFuture)
        XCTAssertEqual(result.days[5].spent, 0)
    }

    func testCarryNowMatchesTheTodayHeroCarry() throws {
        let b = budget(start: date(2026, 10, 1))
        let rows = [spend(60, on: date(2026, 10, 1)), spend(150, on: date(2026, 10, 2)), spend(30, on: date(2026, 10, 4)), spend(20, on: date(2026, 10, 5))]
        let now = date(2026, 10, 5)
        let result = try XCTUnwrap(strip(b, rows, month: now, now: now))
        let hero = try XCTUnwrap(BudgetCalculator.summary(budget: b, allTransactions: rows, referenceDate: now, calendar: calendar))
        XCTAssertEqual(result.carryNow, hero.carriedForward, "today's spend is not banked yet")
        XCTAssertEqual(result.days[4].limit, hero.limit)
    }

    func testPartialFirstMonthStartsOnTheBudgetStartDay() throws {
        let b = budget(start: date(2026, 10, 20))
        let result = try XCTUnwrap(strip(b, [], month: date(2026, 10, 1), now: date(2026, 10, 22)))
        XCTAssertEqual(result.days.first?.date, calendar.startOfDay(for: date(2026, 10, 20)))
        XCTAssertEqual(result.days.count, 12)
        XCTAssertFalse(result.hasPrevious)
    }

    func testPreviousMonthCarriesIntoTheNext() throws {
        let b = budget(start: date(2026, 9, 1), amount: 3000)  // $100/day in 30-day September
        let rows = [spend(40, on: date(2026, 9, 30))]
        let result = try XCTUnwrap(strip(b, rows, month: date(2026, 10, 1), now: date(2026, 10, 3)))
        let september = try XCTUnwrap(strip(b, rows, month: date(2026, 9, 1), now: date(2026, 10, 3)))
        XCTAssertEqual(result.days[0].carryIn, september.days.last?.carryOut)
        XCTAssertTrue(result.hasPrevious)
        XCTAssertFalse(result.hasNext)
        XCTAssertTrue(september.hasNext)
    }

    func testStartFreshZeroesCarryOnTheFirst() throws {
        let b = budget(start: date(2026, 9, 1), carries: false, amount: 3000)
        let result = try XCTUnwrap(strip(b, [], month: date(2026, 10, 1), now: date(2026, 10, 3)))
        XCTAssertEqual(result.days[0].carryIn, 0)
    }

    func testMonthsOutsideTheBudgetReturnNil() {
        let b = budget(start: date(2026, 9, 1))
        XCTAssertNil(strip(b, [], month: date(2026, 8, 1), now: date(2026, 10, 3)))
        XCTAssertNil(strip(b, [], month: date(2026, 11, 1), now: date(2026, 10, 3)))
    }

    func testBudgetStartingTodayHasOnePastlessDay() throws {
        let b = budget(start: date(2026, 10, 5))
        let result = try XCTUnwrap(strip(b, [], month: date(2026, 10, 5), now: date(2026, 10, 5)))
        XCTAssertEqual(result.days.first?.date, calendar.startOfDay(for: date(2026, 10, 5)))
        XCTAssertTrue(result.days.first?.isToday ?? false)
        XCTAssertEqual(result.carryNow, 0)
    }

    func testBudgetStartingAfterTheMonthReturnsNil() {
        let b = budget(start: date(2026, 11, 3))
        XCTAssertNil(strip(b, [], month: date(2026, 10, 1), now: date(2026, 11, 5)))
    }

    func testFutureDatedTransactionIsNotCounted() throws {
        let b = budget(start: date(2026, 10, 1))
        let rows = [spend(500, on: date(2026, 10, 20))]
        let result = try XCTUnwrap(strip(b, rows, month: date(2026, 10, 1), now: date(2026, 10, 5)))
        XCTAssertEqual(result.days[19].spent, 0)
        XCTAssertEqual(result.carryNow, 400, "four finished days of $100 base, nothing spent")
    }

    func testStartFreshCarryNowOnTheFirstIsZero() throws {
        let b = budget(start: date(2026, 9, 1), carries: false, amount: 3000)
        let rows = [spend(20, on: date(2026, 9, 30))]
        let result = try XCTUnwrap(strip(b, rows, month: date(2026, 10, 1), now: date(2026, 10, 1)))
        XCTAssertEqual(result.carryNow, 0)
        XCTAssertEqual(result.days[0].carryIn, 0)
    }

    func testSkippedMidnightDayKeepsItsSpend() throws {
        // Sao Paulo skipped midnight on 2018-11-04, so that day starts at 01:00.
        var sp = Calendar(identifier: .gregorian)
        sp.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        let b = Budget(
            monthlyAmount: 3000,
            startDate: sp.date(from: DateComponents(year: 2018, month: 10, day: 28))!,
            carriesAcrossMonths: true, selectedAccountIDs: ["a"]
        )
        context.insert(b)
        let rows = [
            spend(50, on: sp.date(from: DateComponents(year: 2018, month: 11, day: 4, hour: 15))!),
            spend(70, on: sp.date(from: DateComponents(year: 2018, month: 11, day: 5, hour: 9))!)
        ]
        let now = sp.date(from: DateComponents(year: 2018, month: 11, day: 8, hour: 12))!
        let result = try XCTUnwrap(BudgetMonthStripCalculator.strip(
            budget: b, transactions: rows, month: now, referenceDate: now, calendar: sp
        ))
        XCTAssertEqual(result.days.count, 30)
        XCTAssertEqual(result.days[3].spent, 50, "Nov 4")
        XCTAssertEqual(result.days[4].spent, 70, "Nov 5")
        let hero = try XCTUnwrap(BudgetCalculator.summary(budget: b, allTransactions: rows, referenceDate: now, calendar: sp))
        XCTAssertEqual(result.carryNow, hero.carriedForward)
    }

    // MARK: - Over budget (reservoir-nka.4)

    func testUnderBudgetHasNoOverBudgetDay() throws {
        let b = budget(start: date(2026, 10, 1))
        let rows = [spend(500, on: date(2026, 10, 2))]
        XCTAssertNil(try XCTUnwrap(strip(b, rows, month: date(2026, 10, 1), now: date(2026, 10, 5))).overBudget)
    }

    func testOverBudgetIsTheDayTheMonthToDateSpendCrossedWhatTheMonthHad() throws {
        // $3,100 available in October; 3,000 through the 2nd, then 150 on the 4th goes 50 past it.
        let b = budget(start: date(2026, 10, 1))
        let rows = [spend(3000, on: date(2026, 10, 2)), spend(150, on: date(2026, 10, 4))]
        let result = try XCTUnwrap(strip(b, rows, month: date(2026, 10, 1), now: date(2026, 10, 5)))
        XCTAssertEqual(result.overBudget, .init(date: calendar.startOfDay(for: date(2026, 10, 4)), overBy: 50))
    }

    func testOverBudgetNeedsAtLeastOneDollar() throws {
        let b = budget(start: date(2026, 10, 1))
        let now = date(2026, 10, 5)
        let almost = [spend(Decimal(string: "3100.99")!, on: date(2026, 10, 2))]
        XCTAssertNil(try XCTUnwrap(strip(b, almost, month: now, now: now)).overBudget)
        let exactly = [spend(3101, on: date(2026, 10, 2))]
        let result = try XCTUnwrap(strip(b, exactly, month: now, now: now))
        XCTAssertEqual(result.overBudget?.overBy, 1)
    }

    func testCarriedSurplusPushesTheCrossingLaterAndDebtPullsItEarlier() throws {
        // September base is 310, October 300 ($9,300 a month); spending 9,000 or 9,600 in September
        // carries +300 or -300 into October.
        func october() -> [SpendTransaction] {
            [spend(9500, on: date(2026, 10, 2)), spend(150, on: date(2026, 10, 3))]
        }
        let now = date(2026, 10, 5)

        let surplus = budget(start: date(2026, 9, 1), amount: 9300)
        let surplusRows = [spend(9000, on: date(2026, 9, 15))] + october()
        let later = try XCTUnwrap(strip(surplus, surplusRows, month: now, now: now)).overBudget
        XCTAssertEqual(later, .init(date: calendar.startOfDay(for: date(2026, 10, 3)), overBy: 50))

        let debt = budget(start: date(2026, 9, 1), amount: 9300)
        let debtRows = [spend(9600, on: date(2026, 9, 15))] + october()
        let earlier = try XCTUnwrap(strip(debt, debtRows, month: now, now: now)).overBudget
        XCTAssertEqual(earlier, .init(date: calendar.startOfDay(for: date(2026, 10, 2)), overBy: 650))
    }

    func testStartFreshIgnoresLastMonthsCarry() throws {
        let b = budget(start: date(2026, 9, 1), carries: false, amount: 9300)
        let rows = [spend(9000, on: date(2026, 9, 15)), spend(9500, on: date(2026, 10, 2)), spend(150, on: date(2026, 10, 3))]
        let now = date(2026, 10, 5)
        let result = try XCTUnwrap(strip(b, rows, month: now, now: now))
        XCTAssertEqual(result.overBudget, .init(date: calendar.startOfDay(for: date(2026, 10, 2)), overBy: 350))
    }

    func testRefundBackUnderBudgetClearsIt() throws {
        let b = budget(start: date(2026, 10, 1))
        let rows = [spend(3200, on: date(2026, 10, 2)), spend(-200, on: date(2026, 10, 4))]
        XCTAssertNil(try XCTUnwrap(strip(b, rows, month: date(2026, 10, 1), now: date(2026, 10, 5))).overBudget)
    }

    func testReCrossingAfterARefundMovesItToTheLaterDay() throws {
        let b = budget(start: date(2026, 10, 1))
        let rows = [
            spend(3200, on: date(2026, 10, 2)), spend(-200, on: date(2026, 10, 3)), spend(150, on: date(2026, 10, 4)),
        ]
        let result = try XCTUnwrap(strip(b, rows, month: date(2026, 10, 1), now: date(2026, 10, 5)))
        XCTAssertEqual(result.overBudget, .init(date: calendar.startOfDay(for: date(2026, 10, 4)), overBy: 50))
    }

    func testPastMonthKeepsItsCrossingDayAndReportsTheOverageAtMonthEnd() throws {
        let b = budget(start: date(2026, 9, 1), amount: 9300)
        let rows = [spend(9400, on: date(2026, 9, 10)), spend(50, on: date(2026, 9, 20))]
        let result = try XCTUnwrap(strip(b, rows, month: date(2026, 9, 1), now: date(2026, 10, 5)))
        XCTAssertEqual(result.overBudget, .init(date: calendar.startOfDay(for: date(2026, 9, 10)), overBy: 150))
    }

    func testMidMonthStartMeasuresAgainstThePartialWindow() throws {
        // Oct 21-31 is 11 days of $100: 1,100 available.
        let b = budget(start: date(2026, 10, 21))
        let rows = [spend(5000, on: date(2026, 10, 10)), spend(1150, on: date(2026, 10, 22))]
        let result = try XCTUnwrap(strip(b, rows, month: date(2026, 10, 1), now: date(2026, 10, 25)))
        XCTAssertEqual(result.overBudget, .init(date: calendar.startOfDay(for: date(2026, 10, 22)), overBy: 50))
    }

    func testFutureDaysNeverCountTowardOverBudget() throws {
        let b = budget(start: date(2026, 10, 1))
        let rows = [spend(5000, on: date(2026, 10, 20))]
        XCTAssertNil(try XCTUnwrap(strip(b, rows, month: date(2026, 10, 1), now: date(2026, 10, 5))).overBudget)
    }

    // MARK: - Consistency with the Today banner's level 3

    private struct Scenario {
        var start: (Int, Int, Int)
        var carries: Bool
        var spends: [(Decimal, Int, Int)]
        var now: (Int, Int)
    }

    /// Runs each scenario through the strip and the Today banner with `calendar` and checks they
    /// agree on whether the month is over and by how much. Dates are noon in `calendar`'s zone;
    /// a budget starting in September is $9,300 a month, otherwise $3,100.
    private func assertStripMatchesBanner(_ scenarios: [Scenario], year: Int = 2026, calendar: Calendar) throws {
        func day(_ month: Int, _ day: Int, in year: Int = year) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
        }
        for scenario in scenarios {
            let b = Budget(
                monthlyAmount: scenario.start.1 == 9 ? 9300 : 3100,
                startDate: day(scenario.start.1, scenario.start.2, in: scenario.start.0),
                carriesAcrossMonths: scenario.carries, selectedAccountIDs: ["a"]
            )
            context.insert(b)
            let rows = scenario.spends.map { spend($0.0, on: day($0.1, $0.2)) }
            let now = day(scenario.now.0, scenario.now.1)
            let stripResult = try XCTUnwrap(BudgetMonthStripCalculator.strip(
                budget: b, transactions: rows, month: now, referenceDate: now, calendar: calendar
            ))
            let insights = try XCTUnwrap(BudgetSummaryCalculator.insights(
                budget: b, transactions: rows, isAccountBackfillComplete: true, referenceDate: now,
                linkedAccounts: [], linkedItems: [], includeRecovery: true, calendar: calendar
            ))
            let warning = try XCTUnwrap(insights.recovery, "\(scenario)").warning
            XCTAssertEqual(stripResult.overBudget != nil, warning.level == .pointOfNoReturn, "\(scenario)")
            XCTAssertEqual(stripResult.overBudget?.overBy, warning.overBy, "\(scenario)")
        }
    }

    func testOverBudgetMatchesTheBannersPointOfNoReturn() throws {
        let scenarios = [
            Scenario(start: (2026, 10, 1), carries: true, spends: [(3000, 10, 2)], now: (10, 5)),
            Scenario(start: (2026, 10, 1), carries: true, spends: [(3000, 10, 2), (150, 10, 4)], now: (10, 5)),
            Scenario(start: (2026, 10, 1), carries: true, spends: [(3100, 10, 5)], now: (10, 5)),
            Scenario(start: (2026, 10, 1), carries: true, spends: [(3101, 10, 5)], now: (10, 5)),
            Scenario(start: (2026, 9, 1), carries: true, spends: [(9000, 9, 15), (9550, 10, 3)], now: (10, 5)),
            Scenario(start: (2026, 9, 1), carries: true, spends: [(9600, 9, 15), (9100, 10, 1)], now: (10, 5)),
            Scenario(start: (2026, 9, 1), carries: false, spends: [(9000, 9, 15), (9350, 10, 3)], now: (10, 5)),
            Scenario(start: (2026, 9, 1), carries: false, spends: [(9600, 9, 15), (100, 10, 3)], now: (10, 5)),
            Scenario(start: (2026, 10, 21), carries: true, spends: [(1150, 10, 22)], now: (10, 25)),
            Scenario(start: (2026, 10, 1), carries: true, spends: [(3200, 10, 2), (-200, 10, 3)], now: (10, 5)),
        ]
        try assertStripMatchesBanner(scenarios, calendar: calendar)
    }

    func testOverBudgetMatchesTheBannerOnTheFirstOfTheMonth() throws {
        // September carries -300 or +300 into October; the 1st is both the window's first day and today.
        try assertStripMatchesBanner([
            Scenario(start: (2026, 9, 1), carries: true, spends: [(9600, 9, 15), (9100, 10, 1)], now: (10, 1)),
            Scenario(start: (2026, 9, 1), carries: true, spends: [(9600, 9, 15), (8900, 10, 1)], now: (10, 1)),
            Scenario(start: (2026, 9, 1), carries: true, spends: [(9000, 9, 15), (9500, 10, 1)], now: (10, 1)),
            Scenario(start: (2026, 9, 1), carries: true, spends: [(9000, 9, 15)], now: (10, 1)),
            Scenario(start: (2026, 9, 1), carries: false, spends: [(9600, 9, 15), (9350, 10, 1)], now: (10, 1)),
        ], calendar: calendar)
    }

    func testOverBudgetMatchesTheBannerForAMidMonthStartInAnEarlierMonth() throws {
        // Sept 20-30 is 11 days of $310: 3,410, so spending 3,000 carries +410 and 4,000 carries -590.
        try assertStripMatchesBanner([
            Scenario(start: (2026, 9, 20), carries: true, spends: [(3000, 9, 25), (9800, 10, 3)], now: (10, 5)),
            Scenario(start: (2026, 9, 20), carries: true, spends: [(3000, 9, 25), (9600, 10, 3)], now: (10, 5)),
            Scenario(start: (2026, 9, 20), carries: true, spends: [(4000, 9, 25), (8800, 10, 3)], now: (10, 5)),
            Scenario(start: (2026, 9, 20), carries: false, spends: [(4000, 9, 25), (9350, 10, 3)], now: (10, 5)),
        ], calendar: calendar)
    }

    func testOverBudgetMatchesTheBannerAcrossADaylightSavingChange() throws {
        // Sao Paulo skipped midnight on 2018-11-04, so that day is 23 hours long. Oct 28-31 is four
        // days of $100, so spending 200 carries +200 into November's 3,100.
        var sp = Calendar(identifier: .gregorian)
        sp.timeZone = TimeZone(identifier: "America/Sao_Paulo")!
        try assertStripMatchesBanner([
            Scenario(start: (2018, 10, 28), carries: true, spends: [(200, 10, 30), (3400, 11, 4)], now: (11, 8)),
            Scenario(start: (2018, 10, 28), carries: true, spends: [(200, 10, 30), (3000, 11, 4)], now: (11, 8)),
            Scenario(start: (2018, 10, 28), carries: true, spends: [(3600, 11, 3), (-300, 11, 4)], now: (11, 4)),
            Scenario(start: (2018, 10, 28), carries: true, spends: [(3600, 11, 3)], now: (11, 4)),
            Scenario(start: (2018, 10, 28), carries: false, spends: [(3150, 11, 4)], now: (11, 5)),
        ], year: 2018, calendar: sp)
    }
}
