import Foundation

/// Turns a named period ("last month", "October", "Saturday") into a concrete date range. The
/// model never supplies a year or a date; a year comes only from the question's words
/// (`QuestionPeriod`), and with none, every choice about which occurrence is meant is made here:
/// the most recent one that has already started.
enum PeriodResolver {
    /// Months back a period may reach: the current month and the 23 before it.
    static let windowMonths = 24
    /// Days a `lastNDays` period may reach back: the 24-month window.
    static let maximumDays = 730
    /// Years to search back for a valid occurrence of a month and day (a February 29 needs up to 8).
    private static let yearSearchLimit = 8

    struct Resolved: Equatable {
        var period: ResolvedPeriod
        var clamps: [Clamp]
    }

    static func resolve(
        _ raw: RawQuery.Period, now: Date, calendar: Calendar
    ) -> Swift.Result<Resolved, QueryRejection> {
        let today = calendar.startOfDay(for: now)
        guard let tomorrow = dayStart(today, plus: 1, calendar) else { return .failure(.impossibleDate) }
        var clamps: [Clamp] = []

        func monthPeriod(_ kind: RawQuery.PeriodKind, containing date: Date) -> Swift.Result<Resolved, QueryRejection> {
            guard let interval = calendar.dateInterval(of: .month, for: date) else { return .failure(.impossibleDate) }
            return .success(make(kind, interval.start, interval.end, now: now, clamps: clamps))
        }
        func dayPeriod(_ kind: RawQuery.PeriodKind, _ day: Date) -> Swift.Result<Resolved, QueryRejection> {
            guard let next = dayStart(day, plus: 1, calendar) else { return .failure(.impossibleDate) }
            return .success(make(kind, day, next, now: now, clamps: clamps))
        }

        switch raw.kind {
        case .thisMonth, .sinceMonthStart:
            return monthPeriod(raw.kind, containing: now)
        case .monthsAgo:
            let requested = raw.monthsAgo ?? 1
            if requested < 0 { return .failure(.futurePeriod) }
            let back = min(requested, windowMonths - 1)
            if back != requested { clamps.append(.numberLimited) }
            guard let date = calendar.date(byAdding: .month, value: -back, to: now) else { return .failure(.impossibleDate) }
            return monthPeriod(raw.kind, containing: date)
        case .namedMonth:
            guard let month = raw.month, (1...12).contains(month) else { return .failure(.impossibleDate) }
            if let year = raw.year {
                guard let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)) else { return .failure(.impossibleDate) }
                return start > now ? .failure(.futurePeriod) : monthPeriod(raw.kind, containing: start)
            }
            let nowParts = calendar.dateComponents([.year, .month], from: now)
            guard let nowYear = nowParts.year, let nowMonth = nowParts.month,
                  let start = calendar.date(from: DateComponents(year: month <= nowMonth ? nowYear : nowYear - 1, month: month, day: 1))
            else { return .failure(.impossibleDate) }
            return monthPeriod(raw.kind, containing: start)
        case .today:
            return dayPeriod(raw.kind, today)
        case .yesterday:
            guard let day = dayStart(today, plus: -1, calendar) else { return .failure(.impossibleDate) }
            return dayPeriod(raw.kind, day)
        case .namedDay:
            switch namedDate(raw, today: today, calendar: calendar) {
            case .success(let day): return dayPeriod(raw.kind, day)
            case .failure(let rejection): return .failure(rejection)
            }
        case .weekdayAgo:
            guard let day = lastWeekday(raw.weekday, today: today, calendar: calendar) else { return .failure(.impossibleDate) }
            return dayPeriod(raw.kind, day)
        case .thisWeek:
            guard let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return .failure(.impossibleDate) }
            return .success(make(raw.kind, week.start, week.end, now: now, clamps: clamps))
        case .lastWeek:
            guard let week = calendar.dateInterval(of: .weekOfYear, for: now),
                  let before = dayStart(week.start, plus: -1, calendar),
                  let previous = calendar.dateInterval(of: .weekOfYear, for: before)
            else { return .failure(.impossibleDate) }
            return .success(make(raw.kind, previous.start, previous.end, now: now, clamps: clamps))
        case .lastNDays:
            let requested = raw.nDays ?? 7
            let days = min(max(requested, 1), maximumDays)
            if days != requested { clamps.append(.numberLimited) }
            guard let start = dayStart(today, plus: -(days - 1), calendar) else { return .failure(.impossibleDate) }
            return .success(make(raw.kind, start, tomorrow, now: now, clamps: clamps))
        case .wholeYear:
            guard let year = raw.year, let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
                  let end = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1))
            else { return .failure(.impossibleDate) }
            return start > now ? .failure(.futurePeriod) : .success(make(raw.kind, start, end, now: now, clamps: clamps))
        case .sinceDay:
            switch namedDate(raw, today: today, calendar: calendar) {
            case .success(let day): return .success(make(raw.kind, day, tomorrow, now: now, clamps: clamps))
            case .failure(let rejection): return .failure(rejection)
            }
        case .sinceWeekday:
            guard let day = lastWeekday(raw.weekday, today: today, calendar: calendar) else { return .failure(.impossibleDate) }
            return .success(make(raw.kind, day, tomorrow, now: now, clamps: clamps))
        case .weekOfDay:
            switch namedDate(raw, today: today, calendar: calendar) {
            case .success(let day):
                guard let week = calendar.dateInterval(of: .weekOfYear, for: day) else { return .failure(.impossibleDate) }
                return .success(make(raw.kind, week.start, week.end, now: now, clamps: clamps))
            case .failure(let rejection): return .failure(rejection)
            }
        case .lastNMonths:
            guard let requested = raw.nMonths, requested >= 2 else { return .failure(.impossibleDate) }
            let months = min(requested, windowMonths)
            if months != requested { clamps.append(.limitedTo24Months) }
            guard let current = calendar.dateInterval(of: .month, for: now),
                  let start = calendar.date(byAdding: .month, value: -(months - 1), to: current.start)
            else { return .failure(.impossibleDate) }
            return .success(make(raw.kind, start, current.end, now: now, clamps: clamps))
        }
    }

    /// The period to compare `period` with when the question names none: the one before, of the
    /// same length. A period still in progress is compared with the same days of the one before,
    /// so half a month is not set against a whole one (the rule `CategorySpendCalculator` applies
    /// to months).
    static func previousEquivalent(of period: ResolvedPeriod, now: Date, calendar: Calendar) -> ResolvedPeriod? {
        switch period.kind {
        case .thisMonth, .sinceMonthStart, .monthsAgo, .namedMonth:
            guard let before = dayStart(period.start, plus: -1, calendar),
                  let prior = calendar.dateInterval(of: .month, for: before)
            else { return nil }
            return sliced(prior: prior, of: period, kind: .monthsAgo, now: now, calendar: calendar)
        case .thisWeek, .lastWeek, .weekOfDay:
            guard let before = dayStart(period.start, plus: -1, calendar),
                  let prior = calendar.dateInterval(of: .weekOfYear, for: before)
            else { return nil }
            return sliced(prior: prior, of: period, kind: .lastWeek, now: now, calendar: calendar)
        case .today, .yesterday, .namedDay, .weekdayAgo:
            guard let start = dayStart(period.start, plus: -1, calendar) else { return nil }
            return ResolvedPeriod(kind: .namedDay, start: start, end: period.start, isInProgress: false)
        case .lastNDays:
            let days = calendar.dateComponents([.day], from: period.start, to: period.end).day ?? 0
            guard days > 0, let start = dayStart(period.start, plus: -days, calendar) else { return nil }
            return ResolvedPeriod(kind: .lastNDays, start: start, end: period.start, isInProgress: false)
        case .lastNMonths, .wholeYear, .sinceDay, .sinceWeekday:
            return nil
        }
    }

    /// `prior`, cut to the days `period` has covered so far when `period` is in progress.
    private static func sliced(
        prior: DateInterval, of period: ResolvedPeriod, kind: RawQuery.PeriodKind, now: Date, calendar: Calendar
    ) -> ResolvedPeriod {
        var end = prior.end
        var partial = false
        if period.isInProgress {
            let elapsed = (calendar.dateComponents([.day], from: period.start, to: calendar.startOfDay(for: now)).day ?? 0) + 1
            if let sameDays = dayStart(prior.start, plus: elapsed, calendar), sameDays < prior.end {
                end = sameDays
                partial = true
            }
        }
        return ResolvedPeriod(kind: kind, start: prior.start, end: end, isInProgress: false, isSameDaysSlice: partial)
    }

    /// The start of the day `days` days from `date`'s day. Plain date arithmetic would keep the clock
    /// time, which lands at 01:00 on days that start late because clocks moved forward at midnight.
    private static func dayStart(_ date: Date, plus days: Int, _ calendar: Calendar) -> Date? {
        calendar.date(byAdding: .day, value: days, to: date).map(calendar.startOfDay(for:))
    }

    private static func make(
        _ kind: RawQuery.PeriodKind, _ start: Date, _ end: Date, now: Date, clamps: [Clamp]
    ) -> Resolved {
        Resolved(
            period: ResolvedPeriod(kind: kind, start: start, end: end, isInProgress: start <= now && now < end),
            clamps: clamps
        )
    }

    /// The day a period names: with a year, exactly that day (a future one is `.futurePeriod`, one that
    /// never exists such as February 29 in 2025 is `.impossibleDate`); with none, the latest one on or
    /// before today.
    private static func namedDate(
        _ raw: RawQuery.Period, today: Date, calendar: Calendar
    ) -> Swift.Result<Date, QueryRejection> {
        guard let month = raw.month, let day = raw.day else { return .failure(.impossibleDate) }
        guard let year = raw.year else {
            return mostRecent(month: month, day: day, today: today, calendar: calendar).map { .success($0) } ?? .failure(.impossibleDate)
        }
        guard (1...12).contains(month), (1...31).contains(day),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.dateComponents([.month, .day], from: date) == DateComponents(month: month, day: day)
        else { return .failure(.impossibleDate) }
        let start = calendar.startOfDay(for: date)
        return start > today ? .failure(.futurePeriod) : .success(start)
    }

    /// The most recent `weekday` (1 = Sunday) before today; a week ago when today is that day.
    private static func lastWeekday(_ weekday: Int?, today: Date, calendar: Calendar) -> Date? {
        guard let weekday, (1...7).contains(weekday) else { return nil }
        var back = (calendar.component(.weekday, from: today) - weekday + 7) % 7
        if back == 0 { back = 7 }
        return dayStart(today, plus: -back, calendar)
    }

    /// The latest date on or before `today` with this month and day; nil when the combination
    /// never exists (February 30, month 13).
    private static func mostRecent(month: Int, day: Int, today: Date, calendar: Calendar) -> Date? {
        guard (1...12).contains(month), (1...31).contains(day), let year = calendar.dateComponents([.year], from: today).year else { return nil }
        for offset in 0...yearSearchLimit {
            let parts = DateComponents(year: year - offset, month: month, day: day)
            guard let date = calendar.date(from: parts),
                  calendar.dateComponents([.month, .day], from: date) == DateComponents(month: month, day: day),
                  date <= today
            else { continue }
            return calendar.startOfDay(for: date)
        }
        return nil
    }
}
