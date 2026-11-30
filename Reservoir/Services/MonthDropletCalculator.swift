import Foundation

/// The Today month droplet's figures (reservoir-kjk): what is left of this month's budget, where the
/// water should be by the end of today, and each day's spend as a step down. Pure; the inputs are
/// the ones `BudgetSummaryCalculator.insights` already resolves, so the droplet can't disagree
/// with the progress sentence under it.
///
/// - `capacity`: the full drop, the month's budget plus any carried surplus (a carried debt does not
///   shrink the drop; it starts the month partly empty).
/// - `startLevel`: the water when the window opened, the budget plus the carry (negative carry included).
/// - `left`: `startLevel - spent`; negative once the month is over.
/// - `paceLevel`: where the water should be by the end of today, `startLevel - budgetedToDate`, so
///   `left - paceLevel` is exactly the sentence's `paceDelta`.
enum MonthDropletCalculator {

    struct Month: Codable, Equatable {
        var capacity: Decimal
        var startLevel: Decimal
        var left: Decimal
        var paceLevel: Decimal
        var spent: Decimal
        var carryIn: Decimal
        var windowBudget: Decimal
        /// Set when the budget started mid-month, so the window is shorter than the month.
        var trackingSince: Date?
        /// "November", for the title and the tank's first row.
        var monthName: String
        /// One entry per day with counted spend, chronological; the merchant is the "MMM d" label.
        var days: [DayStepsCalculator.Purchase]

        var isOver: Bool { left < 0 }
        var fill: Double { DayStepsCalculator.fill(level: left, limit: capacity) }
        /// Over the budget nothing is left, so a sliver of deficit water keeps the drop from reading as empty.
        var displayFill: Double { isOver ? FillGaugeCalculator.deficitDisplayFloor : fill }
        var paceFill: Double { DayStepsCalculator.fill(level: paceLevel, limit: capacity) }
        /// The pace line hides at the very top or bottom of the drop, where it would sit on its edge.
        var showsPace: Bool { capacity > 0 && paceFill > 0 && paceFill < 1 }
        /// The month as `DayStepsCalculator` steps, starting from `startLevel`.
        var day: DayStepsCalculator.Day { DayStepsCalculator.day(limit: startLevel, purchases: days) }
    }

    /// - Parameters:
    ///   - spentByDay: counted spend per `startOfDay` (`BudgetCalculator.countedSpendByDay`).
    static func month(
        windowBudget: Decimal,
        budgetedToDate: Decimal,
        spent: Decimal,
        carryIn: Decimal,
        trackingSince: Date?,
        monthName: String,
        spentByDay: [Date: Decimal],
        calendar: Calendar
    ) -> Month {
        let startLevel = windowBudget + carryIn
        let days = spentByDay
            .filter { $0.value != 0 }
            .sorted { $0.key < $1.key }
            .map { day, amount in
                DayStepsCalculator.Purchase(
                    merchant: BudgetSummaryCalculator.monthDay(day, calendar: calendar), amount: amount, enteredAt: day
                )
            }
        return Month(
            capacity: windowBudget + max(carryIn, 0),
            startLevel: startLevel,
            left: startLevel - spent,
            paceLevel: startLevel - budgetedToDate,
            spent: spent,
            carryIn: carryIn,
            windowBudget: windowBudget,
            trackingSince: trackingSince,
            monthName: monthName,
            days: days
        )
    }

    /// "of $3,000", then " · $200 carried in" or " · $150 behind from last month" when the carry
    /// rounds to at least a dollar; "since Nov 12" after the budget for a mid-month start.
    static func subtext(_ month: Month, calendar: Calendar) -> String {
        var text = "of \(BudgetSummaryCalculator.whole(month.windowBudget))"
        if let since = month.trackingSince {
            text += " since \(BudgetSummaryCalculator.monthDay(since, calendar: calendar))"
        }
        let rounded = BudgetSummaryCalculator.wholeDollars(month.carryIn)
        if rounded > 0 { text += " · \(BudgetSummaryCalculator.whole(month.carryIn)) carried in" }
        if rounded < 0 { text += " · \(BudgetSummaryCalculator.whole(-month.carryIn)) behind from last month" }
        return text
    }
}
