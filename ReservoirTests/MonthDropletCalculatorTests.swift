import XCTest
@testable import Reservoir

final class MonthDropletCalculatorTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func date(_ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
    }

    /// $3,000 budget, 10 days in at $100 a day pace unless overridden.
    private func month(
        windowBudget: Decimal = 3000, budgetedToDate: Decimal = 1000, spent: Decimal = 800, carryIn: Decimal = 0,
        trackingSince: Date? = nil, spentByDay: [Date: Decimal] = [:]
    ) -> MonthDropletCalculator.Month {
        MonthDropletCalculator.month(
            windowBudget: windowBudget, budgetedToDate: budgetedToDate, spent: spent, carryIn: carryIn,
            trackingSince: trackingSince, monthName: "November", spentByDay: spentByDay, calendar: calendar
        )
    }

    func testResetModeLeftIsBudgetMinusSpent() {
        let m = month()
        XCTAssertEqual(m.capacity, 3000)
        XCTAssertEqual(m.startLevel, 3000)
        XCTAssertEqual(m.left, 2200)
        XCTAssertEqual(m.paceLevel, 2000)
        XCTAssertFalse(m.isOver)
    }

    func testCarryInSurplusRaisesCapacityAndStart() {
        let m = month(carryIn: 200)
        XCTAssertEqual(m.capacity, 3200)
        XCTAssertEqual(m.startLevel, 3200)
        XCTAssertEqual(m.left, 2400)
    }

    func testCarryInDebtKeepsCapacityAndLowersStart() {
        let m = month(carryIn: -150)
        XCTAssertEqual(m.capacity, 3000)
        XCTAssertEqual(m.startLevel, 2850)
        XCTAssertEqual(m.left, 2050)
    }

    func testLeftMinusPaceLevelEqualsPaceDelta() {
        for (budgeted, spent, carry) in [(1000, 800, 0), (1000, 1300, 0), (1000, 800, 200), (1000, 1300, -150), (0, 0, 75)] as [(Decimal, Decimal, Decimal)] {
            let m = month(budgetedToDate: budgeted, spent: spent, carryIn: carry)
            XCTAssertEqual(m.left - m.paceLevel, budgeted - spent, "\(budgeted) \(spent) \(carry)")
        }
    }

    func testOverMonthUsesDeficitFloor() {
        let m = month(spent: 3500)
        XCTAssertTrue(m.isOver)
        XCTAssertEqual(m.left, -500)
        XCTAssertEqual(m.fill, 0)
        XCTAssertEqual(m.displayFill, FillGaugeCalculator.deficitDisplayFloor)
    }

    func testFillClampsToOneAndZero() {
        XCTAssertEqual(month(spent: 0).fill, 1)
        XCTAssertEqual(month(spent: 0).displayFill, 1)
        XCTAssertEqual(month(spent: 3000).fill, 0)
        // An unspent carry-in debt never pushes the fill past full.
        XCTAssertEqual(month(spent: 0, carryIn: -100).fill, 2900.0 / 3000.0, accuracy: 1e-9)
        XCTAssertEqual(month(spent: 1500).fill, 0.5, accuracy: 1e-9)
    }

    func testZeroCapacityFillsNothingAndHidesPace() {
        let m = month(windowBudget: 0, budgetedToDate: 0, spent: 0)
        XCTAssertEqual(m.capacity, 0)
        XCTAssertEqual(m.fill, 0)
        XCTAssertFalse(m.showsPace)
    }

    func testPaceHiddenAtTopAndBottom() {
        XCTAssertTrue(month().showsPace)
        // Nothing budgeted yet: the line would sit on the rim.
        XCTAssertFalse(month(budgetedToDate: 0, spent: 0).showsPace)
        // Whole month budgeted (last day, reset mode): the line would sit on the bottom.
        XCTAssertFalse(month(budgetedToDate: 3000, spent: 2900).showsPace)
    }

    func testMidMonthStartUsesWindowBudget() {
        let m = month(windowBudget: 1600, budgetedToDate: 400, spent: 100, trackingSince: date(11, 12))
        XCTAssertEqual(m.capacity, 1600)
        XCTAssertEqual(m.left, 1500)
        XCTAssertEqual(m.paceLevel, 1200)
    }

    func testDaysAreChronologicalWithMonthDayLabels() {
        let m = month(spentByDay: [date(11, 5): 45, date(11, 3): 20, date(11, 4): 0])
        XCTAssertEqual(m.days.map(\.merchant), ["Nov 3", "Nov 5"])
        XCTAssertEqual(m.days.map(\.amount), [20, 45])
    }

    func testDayStepsLevelsEndAtLeft() {
        let m = month(spent: 65, spentByDay: [date(11, 5): 45, date(11, 3): 20])
        XCTAssertEqual(m.day.steps.map(\.levelAfter), [2980, 2935])
        XCTAssertEqual(m.day.remaining, m.left)
    }

    func testSubtextCopy() {
        XCTAssertEqual(MonthDropletCalculator.subtext(month(), calendar: calendar), "of $3,000")
        XCTAssertEqual(MonthDropletCalculator.subtext(month(carryIn: 200), calendar: calendar), "of $3,000 · $200 carried in")
        XCTAssertEqual(MonthDropletCalculator.subtext(month(carryIn: -150), calendar: calendar), "of $3,000 · $150 behind from last month")
        XCTAssertEqual(
            MonthDropletCalculator.subtext(month(windowBudget: 1600, trackingSince: date(11, 12)), calendar: calendar),
            "of $1,600 since Nov 12"
        )
        // A carry that rounds to under a dollar is left out.
        XCTAssertEqual(MonthDropletCalculator.subtext(month(carryIn: Decimal(string: "0.4")!), calendar: calendar), "of $3,000")
        XCTAssertEqual(MonthDropletCalculator.subtext(month(carryIn: Decimal(string: "-0.4")!), calendar: calendar), "of $3,000")
    }

    func testPurchaseAndMonthRoundTripThroughJSON() throws {
        let m = month(carryIn: 50, spentByDay: [date(11, 3): 20])
        let decoded = try JSONDecoder().decode(MonthDropletCalculator.Month.self, from: JSONEncoder().encode(m))
        XCTAssertEqual(decoded, m)
    }
}
