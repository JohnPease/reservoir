import Foundation

/// How a resolved period is said aloud and titled on a card. The answer always states the dates
/// it used, because Swift, not the user, picked which occurrence of "Saturday" or "October". The
/// year is said whenever it is not this year, in speech and on the card alike.
struct PeriodPhrase {
    let calendar: Calendar
    let now: Date

    /// Fits after a verb: "so far this month", "in November", "last Saturday, December 20", "in 2025",
    /// "since December 3", "in the week of December 6".
    func inline(_ period: ResolvedPeriod) -> String {
        switch period.kind {
        case .thisMonth, .sinceMonthStart:
            return "so far this month"
        case .monthsAgo, .namedMonth:
            return period.isInProgress ? "so far this month" : "in " + monthName(period.start)
        case .today:
            return "today"
        case .yesterday:
            return "yesterday"
        case .weekdayAgo:
            return "last " + dayName(period.start)
        case .namedDay:
            return "on " + dayName(period.start)
        case .thisWeek:
            return "so far this week"
        case .lastWeek:
            return "last week"
        case .lastNDays:
            return "in the last \(dayCount(period)) days"
        case .lastNMonths:
            let day = BudgetSummaryCalculator.formatted(period.start, "MMMM d", calendar: calendar)
            return "since " + (isThisYear(period.start) ? day : day + ", " + BudgetSummaryCalculator.formatted(period.start, "yyyy", calendar: calendar))
        case .wholeYear:
            return (period.isInProgress ? "so far in " : "in ") + yearName(period.start)
        case .sinceDay:
            return "since " + monthDay(period.start)
        case .sinceWeekday:
            return "since " + dayName(period.start)
        case .weekOfDay:
            return "in the week of " + monthDay(period.start)
        }
    }

    /// The first words of a sentence: "So far this month", "In November".
    func leading(_ period: ResolvedPeriod) -> String {
        let text = inline(period)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// A card heading: "This month so far", "November", "Last Saturday, December 20".
    func title(_ period: ResolvedPeriod) -> String {
        switch period.kind {
        case .thisMonth, .sinceMonthStart:
            return "This month so far"
        case .monthsAgo, .namedMonth:
            return period.isInProgress ? "This month so far" : monthName(period.start)
        case .today:
            return "Today"
        case .yesterday:
            return "Yesterday"
        case .weekdayAgo:
            return "Last " + dayName(period.start)
        case .namedDay:
            return dayName(period.start)
        case .thisWeek:
            return "This week so far"
        case .lastWeek:
            return "Last week"
        case .lastNDays:
            return "Last \(dayCount(period)) days"
        case .lastNMonths:
            return "Last \(monthCount(period)) months"
        case .wholeYear:
            return isThisYear(period.start) ? "This year so far" : yearName(period.start)
        case .sinceDay:
            return "Since " + monthDay(period.start)
        case .sinceWeekday:
            return "Since " + dayName(period.start)
        case .weekOfDay:
            return "Week of " + monthDay(period.start)
        }
    }

    /// The heading of a visual card: "December so far" for the month in progress, otherwise `title`.
    func cardTitle(_ period: ResolvedPeriod) -> String {
        switch period.kind {
        case .thisMonth, .sinceMonthStart, .monthsAgo, .namedMonth:
            return period.isInProgress ? monthName(period.start, includingYear: false) + " so far" : title(period)
        default:
            return title(period)
        }
    }

    /// A period used as the other side of a comparison: "November", "the same days of November",
    /// "the previous 14 days".
    func comparisonName(_ period: ResolvedPeriod) -> String {
        let name: String
        switch period.kind {
        case .thisMonth, .sinceMonthStart, .monthsAgo, .namedMonth:
            name = monthName(period.start)
        case .thisWeek:
            name = "this week"
        case .lastWeek:
            name = "the week before"
        case .today, .yesterday, .namedDay, .weekdayAgo:
            name = dayName(period.start)
        case .lastNDays:
            name = "the previous \(dayCount(period)) days"
        case .lastNMonths:
            name = "the previous \(monthCount(period)) months"
        case .wholeYear:
            name = isThisYear(period.start) ? "this year" : yearName(period.start)
        case .sinceDay:
            name = "since " + monthDay(period.start)
        case .sinceWeekday:
            name = "since " + dayName(period.start)
        case .weekOfDay:
            name = "the week of " + monthDay(period.start)
        }
        return period.isSameDaysSlice ? "the same days of " + name : name
    }

    /// "November", with the year when it is not this year.
    func monthName(_ date: Date) -> String {
        monthName(date, includingYear: !isThisYear(date))
    }

    /// "November", or "November 2025" when `includingYear`.
    func monthName(_ date: Date, includingYear: Bool) -> String {
        let name = BudgetSummaryCalculator.formatted(date, "MMMM", calendar: calendar)
        return includingYear ? name + " " + BudgetSummaryCalculator.formatted(date, "yyyy", calendar: calendar) : name
    }

    /// "2025".
    func yearName(_ date: Date) -> String {
        BudgetSummaryCalculator.formatted(date, "yyyy", calendar: calendar)
    }

    /// "December 3", with the year when it is not this year: "October 1, 2025".
    func monthDay(_ date: Date) -> String {
        let name = BudgetSummaryCalculator.formatted(date, "MMMM d", calendar: calendar)
        return isThisYear(date) ? name : name + ", " + yearName(date)
    }

    /// "Jan", or "Jan 2025" when it is not this year: for a line with little room.
    func shortMonthName(_ date: Date) -> String {
        let name = BudgetSummaryCalculator.formatted(date, "MMM", calendar: calendar)
        return isThisYear(date) ? name : name + " " + yearName(date)
    }

    /// Whether `date` falls in the year of `now`.
    func isInCurrentYear(_ date: Date) -> Bool { isThisYear(date) }

    /// "Saturday, December 20", with the year when it is not this year.
    func dayName(_ date: Date) -> String {
        let name = BudgetSummaryCalculator.formatted(date, "EEEE, MMMM d", calendar: calendar)
        return isThisYear(date) ? name : name + ", " + BudgetSummaryCalculator.formatted(date, "yyyy", calendar: calendar)
    }

    /// How many months a `lastNMonths` period spans, from its own dates.
    func monthCount(_ period: ResolvedPeriod) -> Int {
        calendar.dateComponents([.month], from: period.start, to: period.end).month ?? 0
    }

    private func dayCount(_ period: ResolvedPeriod) -> Int {
        calendar.dateComponents([.day], from: period.start, to: period.end).day ?? 0
    }

    private func isThisYear(_ date: Date) -> Bool {
        calendar.component(.year, from: date) == calendar.component(.year, from: now)
    }
}
