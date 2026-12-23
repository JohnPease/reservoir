import Foundation
import SwiftData

/// Day-by-day figures for one month of the monthly budget (reservoir-h2k's "month strip"):
/// each day's base, spend, the limit it started with and the carry it left behind. Imports
/// SwiftData for the model types only (STANDARDS.md §4's `*Calculator` exception); never
/// SwiftUI.
///
/// The walk mirrors `DailyLimitCalculator.carryForward` (same `startOfDay` stepping, same
/// reset-on-the-1st rule for "Start fresh"), so the last past day's `carryOut` equals the
/// carry the Today hero adds to today's base. `BudgetMonthStripCalculatorTests` pins that.
enum BudgetMonthStripCalculator {

    struct Day: Equatable, Identifiable {
        var date: Date
        var base: Decimal
        var spent: Decimal
        /// Carry brought into the day (0 on the 1st in "Start fresh" mode).
        var carryIn: Decimal
        var isToday: Bool
        var isFuture: Bool

        var id: Date { date }
        /// What the day could spend: base plus carry in.
        var limit: Decimal { base + carryIn }
        /// Carry the day leaves for tomorrow; future days carry nothing forward yet.
        var carryOut: Decimal { isFuture ? carryIn : carryIn + base - spent }
        /// Spent more than the day's limit. Zero-spend days are never over.
        var isOver: Bool { spent > 0 && spent > limit }
        /// Spent more than the base alone (the red bars on the strip).
        var isOverBase: Bool { spent > base }
    }

    struct Strip: Equatable {
        var monthStart: Date
        var days: [Day]
        /// Carry banked so far: after the last finished day (today's spend is not counted yet).
        var carryNow: Decimal
        /// Whether an earlier month exists to page back to.
        var hasPrevious: Bool
        var hasNext: Bool
        /// The day the month's spending went past what the month had (its budget plus the carry
        /// in), or `nil` while it is within that. Same rule as the Today banner's level 3
        /// (`BudgetRecoveryCalculator.warning`: `isOver(by: spent - (windowBudget + C))`, $1
        /// tolerance), so for the current month the strip and the banner agree; a past month has no
        /// banner and keeps its own crossing. A refund that brings the month back under clears it,
        /// and a later re-cross moves it to the later day.
        var overBudget: OverBudget?
    }

    /// The crossing day and how far over the month stands through the last non-future day
    /// (so "so far" for the current month, the month's end for a past one).
    struct OverBudget: Equatable {
        var date: Date
        var overBy: Decimal
    }

    /// `nil` when the month is before the budget starts or after `referenceDate`'s month.
    static func strip(
        budget: Budget,
        transactions: [SpendTransaction],
        month: Date,
        referenceDate: Date,
        calendar: Calendar = .current
    ) -> Strip? {
        guard let monthInterval = calendar.dateInterval(of: .month, for: month),
              let currentMonthStart = calendar.dateInterval(of: .month, for: referenceDate)?.start
        else { return nil }
        let startDay = calendar.startOfDay(for: budget.startDate)
        let firstMonthStart = calendar.dateInterval(of: .month, for: startDay)?.start ?? startDay
        guard monthInterval.start >= firstMonthStart, monthInterval.start <= currentMonthStart else { return nil }

        let spentByDay = BudgetCalculator.countedSpendByDay(transactions, for: budget, calendar: calendar)

        let schedule = BaseSchedule.monthly(budget.monthlyAmount)
        let resetsOnFirst = !budget.carriesAcrossMonths
        let today = calendar.startOfDay(for: referenceDate)

        var carry: Decimal = 0
        var days: [Day] = []
        // Days before the budget starts (a partial first month) are not tracked at all.
        var day = max(monthInterval.start, startDay)
        if monthInterval.start > startDay {
            // Walk from the budget start to the month start to get the carry into this month.
            var walk = startDay
            while walk < monthInterval.start {
                if resetsOnFirst && calendar.component(.day, from: walk) == 1 { carry = 0 }
                carry += schedule.base(on: walk, calendar: calendar) - (spentByDay[walk] ?? 0)
                guard let next = calendar.date(byAdding: .day, value: 1, to: walk) else { break }
                walk = calendar.startOfDay(for: next)
            }
        }
        var carryNow = carry
        while day < monthInterval.end {
            if resetsOnFirst && calendar.component(.day, from: day) == 1 { carry = 0 }
            let isFuture = day > today
            let entry = Day(
                date: day,
                base: schedule.base(on: day, calendar: calendar),
                spent: isFuture ? 0 : (spentByDay[day] ?? 0),
                carryIn: carry,
                isToday: day == today,
                isFuture: isFuture
            )
            days.append(entry)
            // Today's own spend is not banked yet, matching the Today hero's carried-forward figure.
            if !isFuture { carryNow = entry.isToday ? entry.carryIn : entry.carryOut }
            carry = entry.carryOut
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = calendar.startOfDay(for: next)
        }
        return Strip(
            monthStart: monthInterval.start,
            days: days,
            carryNow: carryNow,
            hasPrevious: monthInterval.start > firstMonthStart,
            hasNext: monthInterval.start < currentMonthStart,
            overBudget: overBudget(days)
        )
    }

    /// Walks the non-future days (today included, as the banner's `spent` includes it) keeping
    /// the month-to-date spend; the crossing day is the first of the final unbroken run over.
    private static func overBudget(_ days: [Day]) -> OverBudget? {
        // The banner's `windowBudget + C`: the month's bases plus the carry into its first day.
        let available = days.reduce(Decimal(0)) { $0 + $1.base } + (days.first?.carryIn ?? 0)
        var cumulative: Decimal = 0
        var crossing: Date?
        for day in days where !day.isFuture {
            cumulative += day.spent
            if BudgetSummaryCalculator.isOver(by: cumulative - available) {
                crossing = crossing ?? day.date
            } else {
                crossing = nil
            }
        }
        return crossing.map { OverBudget(date: $0, overBy: cumulative - available) }
    }
}
