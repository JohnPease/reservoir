import Foundation

/// Reads the time a question states in words the model's form has no room for: a year ("October
/// 2025", "in 2025"), "since December 3rd", "the week of December 7th", "last October", "this year",
/// and the stretches of time that cannot be answered (a range, a quarter, a holiday, "after
/// Christmas"). Pure and positive: a refusal needs a date-like word beside the word that makes it,
/// so ordinary questions never trip one. The model never writes a year or a date; this does.
enum QuestionPeriod {
    enum Reading: Equatable {
        /// Nothing here the model's own period or the older rules do not already handle.
        case none
        /// The period the words say, replacing the model's, and the one to compare it with when two are named.
        case period(RawQuery.Period, compare: RawQuery.Period?)
        /// The words state a time that cannot be answered.
        case refusal(QueryRejection)
        /// "This month compared with last month" in a form that is not a comparison: it becomes one over this period.
        case comparesWithBefore(RawQuery.Period)
    }

    static func read(_ question: String, intent: RawQuery.Intent, now: Date, calendar: Calendar) -> Reading {
        Reader(question: question, intent: intent, now: now, calendar: calendar).read()
    }

    /// The one relative period the words state ("last month", "yesterday"), for a form that left the period out; nil
    /// when they state none, or more than one.
    static func statedRelativePeriod(_ question: String, now: Date, calendar: Calendar) -> RawQuery.Period? {
        let found = Reader(question: question, intent: .total, now: now, calendar: calendar).relativePeriods()
        guard found.count == 1 else { return nil }
        switch found[0] {
        case "today": return RawQuery.Period(.today)
        case "yesterday": return RawQuery.Period(.yesterday)
        case "this week": return RawQuery.Period(.thisWeek)
        case "last week": return RawQuery.Period(.lastWeek)
        case "this month": return RawQuery.Period(.thisMonth)
        case "last month": return RawQuery.Period(.monthsAgo, monthsAgo: 1)
        default: return nil
        }
    }

    /// Whether a budget question names any time but today or this month: another month, a year, a
    /// week, "last", "since", a date. The only budget is this month's overall one.
    static func namesOtherThanThisMonth(_ question: String, now: Date, calendar: Calendar) -> Bool {
        let reader = Reader(question: question, intent: .budget, now: now, calendar: calendar)
        return reader.namesOtherThanThisMonth()
    }

    /// The months a question names with the token each sits at. "May" and "March" count only when
    /// capitalised after the first word, or when a year follows them.
    static func monthTokens(_ tokens: [QuestionToken]) -> [(index: Int, month: Int)] {
        tokens.indices.compactMap { index in monthNumber(tokens, at: index).map { (index, $0) } }
    }

    static func monthNumber(_ tokens: [QuestionToken], at index: Int) -> Int? {
        let token = tokens[index]
        guard !token.isNumber,
              let month = QuestionGrounding.months.first(where: { $0.names.contains(token.stem) })?.month else { return nil }
        if QuestionGrounding.ambiguousMonths.contains(token.stem) {
            let yearFollows = index + 1 < tokens.count && tokens[index + 1].yearNumber != nil && !tokens[index + 1].afterDollar
            guard (index > 0 && token.isCapitalised) || yearFollows else { return nil }
        }
        return month
    }

    static let weekdays: [String: Int] = [
        "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7,
        "sundays": 1, "mondays": 2, "tuesdays": 3, "wednesdays": 4, "thursdays": 5, "fridays": 6, "saturdays": 7,
    ]

    /// Words after a number that make it money or a count, so it is not a year.
    private static let moneyUnits: Set<String> = ["dollars", "dollar", "bucks", "buck", "usd", "cents"]
    /// Words before a four-digit number that make it a year.
    private static let yearLeaders: Set<String> = [
        "in", "of", "for", "during", "since", "from", "before", "after", "until", "till", "through", "by", "between",
    ]
    private static let yearJoiners: Set<String> = ["and", "or", "vs", "versus", "than", "to"]
    /// Words after a four-digit number that make it the question's subject ("2025 spending").
    private static let yearSubjects: Set<String> = [
        "spending", "spend", "spent", "expenses", "expense", "purchases", "transactions", "total", "charges", "budget", "bills",
    ]
    private static let rangeLeaders: Set<String> = ["before", "after", "until", "till", "through", "by"]
    private static let rangeJoiners: Set<String> = ["to", "through", "until", "till"]
    private static let dateModifiers: Set<String> = ["the", "this", "last", "next"]
    private static let seasons: Set<String> = ["spring", "summer", "fall", "autumn", "winter"]
    private static let seasonLeaders: Set<String> = ["in", "this", "last", "during", "over", "next"]
    private static let holidays: Set<String> = ["christmas", "xmas", "thanksgiving", "halloween", "easter", "hanukkah", "kwanzaa"]
    private static let holidayPhrases: [[String]] = [
        ["black", "friday"], ["cyber", "monday"], ["new", "year"], ["new", "years"], ["valentines", "day"],
        ["memorial", "day"], ["labor", "day"], ["independence", "day"], ["fourth", "of", "july"],
        ["mothers", "day"], ["fathers", "day"], ["new", "years", "eve"],
    ]
    private static let agoCounts: Set<String> = ["a", "an", "couple", "few", "several", "of"]
    private static let partOfMonthLeaders: Set<String> = ["start", "end", "beginning", "middle", "half", "halves", "weeks", "days", "months", "mid"]
    private static let timesOfDay: Set<String> = ["morning", "mornings", "afternoon", "afternoons", "evening", "evenings", "tonight", "overnight"]
    private static let comparisonWords: Set<String> = ["compare", "compared", "comparing", "versus", "vs", "against", "than"]
    private static let ordinalWords: Set<String> = ["first", "second", "third", "fourth", "last", "final"]
    /// Words that may follow a bare day number after a month ("December 3 and ...") without making it a count.
    private static let dayFollowers: Set<String> = [
        "and", "or", "vs", "versus", "to", "through", "please", "than", "compared", "with", "on", "for", "last", "this", "so",
    ]

    // MARK: - The reader

    private struct Mention {
        var period: RawQuery.Period
        var month: Int?
        /// The words state which year (a number, "last year", "last October").
        var hasYear: Bool
        /// "this" or "last" directly before the month, with no year said: the year was worked out from it.
        var modifier: String?
    }

    private struct Reader {
        let question: String
        let tokens: [QuestionToken]
        let t: [String]
        let intent: RawQuery.Intent
        let nowYear: Int
        let nowMonth: Int
        let months: [Int: Int]
        let years: [Int: Int]

        init(question: String, intent: RawQuery.Intent, now: Date, calendar: Calendar) {
            let tokens = QuestionTokens.split(question)
            self.question = question
            self.tokens = tokens
            self.t = tokens.map(\.text)
            self.intent = intent
            let parts = calendar.dateComponents([.year, .month], from: now)
            nowYear = parts.year ?? 2000
            nowMonth = parts.month ?? 1
            let monthList = QuestionPeriod.monthTokens(tokens)
            let monthMap = Dictionary(uniqueKeysWithValues: monthList.map { ($0.index, $0.month) })
            months = monthMap
            years = Reader.readYears(tokens, months: monthMap)
        }

        var count: Int { tokens.count }

        func word(_ index: Int) -> String? { t.indices.contains(index) ? t[index] : nil }

        /// Each four-digit year the words state, by token index.
        private static func readYears(_ tokens: [QuestionToken], months: [Int: Int]) -> [Int: Int] {
            var found: [Int: Int] = [:]
            for (index, token) in tokens.enumerated() {
                guard let year = token.yearNumber, !token.afterDollar, !token.beforePercent else { continue }
                if index + 1 < tokens.count, moneyUnits.contains(tokens[index + 1].text) { continue }
                let previous = index > 0 ? tokens[index - 1].text : ""
                let afterMonth = index > 0 && months[index - 1] != nil
                let afterDay = index >= 2 && months[index - 2] != nil && tokens[index - 1].dayNumber != nil
                let subject = index + 1 < tokens.count && yearSubjects.contains(tokens[index + 1].text)
                // "2024 and 2025": a second year joined to a first.
                let joined = index >= 2 && yearJoiners.contains(previous) && found[index - 2] != nil
                if yearLeaders.contains(previous) || afterMonth || afterDay || subject || joined { found[index] = year }
            }
            return found
        }

        // MARK: Date-like words

        func isDateLike(_ index: Int, bareYear: Bool = false) -> Bool {
            guard tokens.indices.contains(index) else { return false }
            let token = tokens[index]
            if months[index] != nil || QuestionPeriod.weekdays[token.text] != nil || years[index] != nil { return true }
            if token.slashDate != nil || token.isOrdinal { return true }
            if bareYear, token.yearNumber != nil, !token.afterDollar, !token.beforePercent,
               !(word(index + 1).map(QuestionPeriod.moneyUnits.contains) ?? false) { return true }
            return false
        }

        /// `index`, moved past "the", "this", "last" or "next".
        func skippingModifiers(_ index: Int) -> Int {
            var next = index
            while let word = word(next), QuestionPeriod.dateModifiers.contains(word) { next += 1 }
            return next
        }

        // MARK: Reading

        func read() -> Reading {
            if let future = futureRefusal() { return .refusal(future) }
            if refusesAStretch() { return .refusal(.unsupportedPeriod) }
            if intent != .budget, let relative = readRelativePeriods() { return relative }
            switch since() {
            case .refuse: return .refusal(.unsupportedPeriod)
            case .period(let period): return .period(period, compare: nil)
            case .leaveToModel, .absent: break
            }
            if let before = beforeLast() { return before }
            if let week = weekOf() { return .period(week, compare: nil) }
            if let pair = yearOverYear() { return .period(pair.0, compare: pair.1) }
            let mentioned = readMentions()
            if case .none = mentioned, let allTime = allTime() { return allTime }
            return mentioned
        }

        /// "The month before last" is two months ago; "the week before last" and "the year before last" cannot be read.
        private func beforeLast() -> Reading? {
            for index in t.indices where ["week", "month", "year"].contains(t[index]) && word(index + 1) == "before" && word(index + 2) == "last" {
                guard t[index] == "month" else { return .refusal(.unsupportedPeriod) }
                let twoAgo = RawQuery.Period(.monthsAgo, monthsAgo: 2)
                guard intent == .compare else { return .period(twoAgo, compare: nil) }
                // "More last month than the month before last": last month against two months ago.
                let hasLastMonth = t.indices.contains { word($0) == "last" && word($0 + 1) == "month" && $0 != index + 2 }
                return hasLastMonth ? .period(RawQuery.Period(.monthsAgo, monthsAgo: 1), compare: twoAgo) : .refusal(.unsupportedPeriod)
            }
            return nil
        }

        /// "Ever", "of all time", "in my whole history" with no other period stated: as far back as Reservoir looks, the
        /// 24 months, so the answer says since when. A last purchase looks as far back as it must.
        private func allTime() -> Reading? {
            guard [.total, .breakdown, .transactions].contains(intent) else { return nil }
            let allTime = t.contains("ever")
                || zip(t, t.dropFirst()).contains { ($0 == "all" && $1 == "time") || (["whole", "entire"].contains($0) && $1 == "history") }
            guard allTime, !QuestionGrounding.namesPeriod(question) else { return nil }
            return .period(RawQuery.Period(.lastNMonths, nMonths: PeriodResolver.windowMonths), compare: nil)
        }

        private func futureRefusal() -> QueryRejection? {
            for index in t.indices {
                if t[index] == "tomorrow" { return .futurePeriod }
                if t[index] == "next", let after = word(index + 1), ["week", "month", "year"].contains(after) { return .futurePeriod }
            }
            return nil
        }

        // MARK: Stretches that cannot be answered

        private func refusesAStretch() -> Bool {
            let isComparison = intent == .compare
            for index in t.indices {
                let text = t[index]
                if QuestionPeriod.rangeLeaders.contains(text), isDateLike(skippingModifiers(index + 1), bareYear: false) { return true }
                if text == "between", !isComparison, (1...4).contains(where: { isDateLike(index + $0, bareYear: true) }) { return true }
                if QuestionPeriod.rangeJoiners.contains(text), !isComparison,
                   isDateLike(index - 1, bareYear: true), isDateLike(skippingModifiers(index + 1), bareYear: true) { return true }
                if isQuarter(index) || isSeason(index) || isHoliday(index) || isAgo(index) { return true }
                if !isDayPattern, isWeekend(index) || isRecurringDay(index) { return true }
                if isTimeOfDay(index) { return true }
                if text == "day", word(index + 1) == "before", word(index + 2) == "yesterday" { return true }
                if text == "time", index >= 1, t[index - 1] == "this", word(index + 1) == "last",
                   let unit = word(index + 2), ["year", "month", "week"].contains(unit) { return true }
            }
            return refusesPartOfAPeriod() || refusesSeveralPeriods()
        }

        /// A day pattern asks which half, week or weekday spending peaks; it is allowed to name them.
        private var isDayPattern: Bool { intent == .dayPattern || QuestionGrounding.impliesDayPattern(question) }

        /// "Thursdays", "weekdays", "a Friday", "every Friday": a recurring day, not one date.
        private func isRecurringDay(_ index: Int) -> Bool {
            let text = t[index]
            if ["weekday", "weekdays"].contains(text) { return true }
            guard QuestionPeriod.weekdays[text] != nil else { return false }
            if text.hasSuffix("s"), !tokens[index].isPossessive { return true }
            return index >= 1 && ["a", "an", "every", "each", "any"].contains(t[index - 1])
        }

        /// "in the morning", "at night", "tonight": a time of day.
        private func isTimeOfDay(_ index: Int) -> Bool {
            if QuestionPeriod.timesOfDay.contains(t[index]) { return true }
            return ["night", "nights"].contains(t[index]) && index >= 1 && ["at", "last", "every", "each", "this", "all"].contains(t[index - 1])
        }

        private func isQuarter(_ index: Int) -> Bool {
            if ["quarter", "quarters"].contains(t[index]) { return true }
            return t[index] == "q" && tokens.indices.contains(index + 1) && ["1", "2", "3", "4"].contains(t[index + 1])
        }

        private func isWeekend(_ index: Int) -> Bool { ["weekend", "weekends"].contains(t[index]) }

        /// "in the fall", "last winter": a season after a word that makes it one ("fall" the verb is not).
        private func isSeason(_ index: Int) -> Bool {
            guard QuestionPeriod.seasons.contains(t[index]), index >= 1 else { return false }
            if QuestionPeriod.seasonLeaders.contains(t[index - 1]) { return true }
            return t[index - 1] == "the" && index >= 2 && QuestionPeriod.seasonLeaders.contains(t[index - 2])
        }

        private func isHoliday(_ index: Int) -> Bool {
            if QuestionPeriod.holidays.contains(t[index]) { return true }
            return QuestionPeriod.holidayPhrases.contains { phrase in
                phrase.indices.allSatisfy { word(index + $0) == phrase[$0] }
            }
        }

        /// "3 weeks ago", "a year ago", "a couple of days ago": a count of days, weeks or years back.
        private func isAgo(_ index: Int) -> Bool {
            guard t[index] == "ago", index >= 2, ["day", "days", "week", "weeks", "year", "years"].contains(t[index - 1]) else { return false }
            let counted = t[index - 2]
            return tokens[index - 2].isNumber || QuestionGrounding.numberWords[counted] != nil
                || QuestionPeriod.agoCounts.contains(counted)
        }

        /// Whether `index` (after "the", "this" or "last") is a month, a year, a week or a month's name.
        private func isPeriodWord(_ index: Int) -> Bool {
            months[index] != nil || ["month", "year", "week"].contains(word(index) ?? "")
        }

        /// "the first two weeks of December", "first half of last month", "end of the year", "the first six
        /// months of the year", "mid December", "early this year": a part of a month or a year.
        private func refusesPartOfAPeriod() -> Bool {
            if isDayPattern { return false }
            for index in t.indices {
                if ["early", "late", "mid"].contains(t[index]), isPeriodWord(skippingModifiers(index + 1)) { return true }
                guard t[index] == "of", index >= 1 else { continue }
                let target = skippingModifiers(index + 1)
                guard isPeriodWord(target) else { continue }
                let lead = t[index - 1]
                // "since the start of last month" is a day to count from, read by `since`.
                if word(index - 2) == "since" || (word(index - 2) == "the" && word(index - 3) == "since") { continue }
                // The end of this month is where a budget question asks to be answered.
                if intent == .budget, lead == "end", word(target) == "month" { continue }
                if QuestionPeriod.partOfMonthLeaders.contains(lead) { return true }
                if ["week", "day", "month"].contains(lead), index >= 2, QuestionPeriod.ordinalWords.contains(t[index - 2]) { return true }
            }
            return false
        }

        /// "Last month and this month", "today and yesterday": more than one relative period at once.
        func relativePeriods() -> [String] {
            var found: [String] = []
            for index in t.indices {
                var name: String?
                if ["today", "yesterday"].contains(t[index]) {
                    name = t[index]
                } else if ["week", "month", "year"].contains(t[index]), index >= 1, ["this", "last"].contains(t[index - 1]) {
                    name = t[index - 1] + " " + t[index]
                }
                if let name, !found.contains(name) { found.append(name) }
            }
            return found
        }

        private func readRelativePeriods() -> Reading? {
            let found = relativePeriods()
            guard found.count > 1, intent != .compare else { return nil }
            let compares = t.contains { QuestionPeriod.comparisonWords.contains($0) }
            let current: [String: RawQuery.Period] = [
                "today": RawQuery.Period(.today), "this week": RawQuery.Period(.thisWeek), "this month": RawQuery.Period(.thisMonth),
                "this year": RawQuery.Period(.wholeYear, year: nowYear),
            ]
            let before: Set<String> = ["yesterday", "last week", "last month", "last year"]
            if found.count == 2, compares, let first = current[found[0]], before.contains(found[1]) {
                return .comparesWithBefore(first)
            }
            return .refusal(.unsupportedPeriod)
        }

        // MARK: Since

        private enum SinceReading {
            case absent, leaveToModel, refuse
            case period(RawQuery.Period)
        }

        /// "since December 3rd", "since October", "since Saturday", "since last month", "since the start of
        /// the year": the day it starts from. Anything else after "since" cannot be read ("since payday").
        /// "Since the 1st", "since the start of the month" and "since this month" are the month so far, set here
        /// whatever the model wrote.
        private func since() -> SinceReading {
            guard let start = t.firstIndex(of: "since") else { return .absent }
            var j = start + 1
            if word(j) == "the" { j += 1 }
            guard j < count else { return .refuse }
            if ["start", "beginning", "first", "1st"].contains(t[j]) { return sinceTheStart(from: j) }
            if t[j] == "this", word(j + 1) == "month" { return .period(RawQuery.Period(.sinceMonthStart)) }
            if t[j] == "this", word(j + 1) == "week" { return .period(RawQuery.Period(.thisWeek)) }
            if word(j) == "last" {
                if let weekday = word(j + 1).flatMap({ QuestionPeriod.weekdays[$0] }) {
                    return .period(RawQuery.Period(.sinceWeekday, weekday: weekday))
                }
                if word(j + 1) == "month" { return .period(lastMonthStart()) }
                return .refuse
            }
            if let weekday = QuestionPeriod.weekdays[t[j]] { return .period(RawQuery.Period(.sinceWeekday, weekday: weekday)) }
            if let slash = tokens[j].slashDate {
                return .period(RawQuery.Period(.sinceDay, month: slash.month, day: slash.day, year: slash.year))
            }
            if let month = months[j] {
                if let year = years[j + 1] { return .period(RawQuery.Period(.sinceDay, month: month, day: 1, year: year)) }
                if let day = tokens.indices.contains(j + 1) ? tokens[j + 1].dayNumber : nil {
                    return .period(RawQuery.Period(.sinceDay, month: month, day: day, year: years[j + 2]))
                }
                return .period(RawQuery.Period(.sinceDay, month: month, day: 1))
            }
            if let day = tokens[j].dayNumber, word(j + 1) == "of", let month = months[j + 2] {
                return .period(RawQuery.Period(.sinceDay, month: month, day: day, year: years[j + 3]))
            }
            return .refuse
        }

        private func lastMonthStart() -> RawQuery.Period {
            let (month, year) = nowMonth == 1 ? (12, nowYear - 1) : (nowMonth - 1, nowYear)
            return RawQuery.Period(.sinceDay, month: month, day: 1, year: year)
        }

        /// What follows "since the start / beginning / first / 1st": "of the year", "of last month", "of October",
        /// or nothing (the month so far).
        private func sinceTheStart(from lead: Int) -> SinceReading {
            guard word(lead + 1) == "of" else { return .period(RawQuery.Period(.sinceMonthStart)) }
            var target = lead + 2
            var modifier = ""
            if let word = word(target), ["the", "this", "last"].contains(word) {
                modifier = word
                target += 1
            }
            if let month = months[target], modifier.isEmpty || modifier == "the" {
                return .period(RawQuery.Period(.sinceDay, month: month, day: 1, year: years[target + 1]))
            }
            switch (modifier, word(target)) {
            case ("the", "year"), ("this", "year"): return .period(RawQuery.Period(.wholeYear, year: nowYear))
            case ("last", "year"): return .period(RawQuery.Period(.sinceDay, month: 1, day: 1, year: nowYear - 1))
            case ("the", "month"), ("this", "month"): return .period(RawQuery.Period(.sinceMonthStart))
            case ("last", "month"): return .period(lastMonthStart())
            case ("the", "week"), ("this", "week"): return .period(RawQuery.Period(.thisWeek))
            default: return .refuse
            }
        }

        // MARK: The week of a day

        /// "the week of December 7th [2025]": the calendar week holding that day.
        private func weekOf() -> RawQuery.Period? {
            for index in t.indices where t[index] == "week" && word(index + 1) == "of" {
                var j = index + 2
                if word(j) == "the" { j += 1 }
                if let slash = tokens.indices.contains(j) ? tokens[j].slashDate : nil {
                    return RawQuery.Period(.weekOfDay, month: slash.month, day: slash.day, year: slash.year)
                }
                if let month = months[j], let day = tokens.indices.contains(j + 1) ? tokens[j + 1].dayNumber : nil {
                    return RawQuery.Period(.weekOfDay, month: month, day: day, year: years[j + 2])
                }
                if let day = tokens.indices.contains(j) ? tokens[j].dayNumber : nil, word(j + 1) == "of", let month = months[j + 2] {
                    return RawQuery.Period(.weekOfDay, month: month, day: day, year: years[j + 3])
                }
            }
            return nil
        }

        // MARK: Several periods

        /// More than one different period in a question that is not a comparison ("in March and April 2025").
        private func refusesSeveralPeriods() -> Bool {
            guard intent != .compare else { return false }
            let found = mentions()
            var distinct: [RawQuery.Period] = []
            for mention in found where !distinct.contains(mention.period) { distinct.append(mention.period) }
            return distinct.count > 1
        }

        // MARK: Mentions

        /// Every month, date and year the words name, in order, each with the year they say.
        private func mentions() -> [Mention] {
            var found: [Mention] = []
            var consumed = Set<Int>()
            for index in tokens.indices where !consumed.contains(index) {
                if let slash = tokens[index].slashDate {
                    found.append(Mention(
                        period: RawQuery.Period(.namedDay, month: slash.month, day: slash.day, year: slash.year),
                        month: slash.month, hasYear: slash.year != nil
                    ))
                } else if let month = months[index] {
                    found.append(monthMention(month, at: index, consumed: &consumed))
                } else if let year = years[index], !consumed.contains(index) {
                    found.append(Mention(period: RawQuery.Period(.wholeYear, year: year), month: nil, hasYear: true))
                } else if t[index] == "year", let year = yearPhrase(at: index) {
                    found.append(Mention(period: RawQuery.Period(.wholeYear, year: year), month: nil, hasYear: true))
                }
            }
            // "This December" and "last December" in the same question are two Decembers, a year apart, even in
            // January, when the December just gone is both.
            for last in found.indices where found[last].modifier == "last" {
                guard let this = found.firstIndex(where: { $0.modifier == "this" && $0.period == found[last].period }),
                      let year = found[this].period.year else { continue }
                found[last].period.year = year - 1
            }
            return found
        }

        /// The latest `month` that has started: "this December" asked in January is the December just gone.
        private func latestStarted(_ month: Int) -> Int { month <= nowMonth ? nowYear : nowYear - 1 }

        private func monthMention(_ month: Int, at index: Int, consumed: inout Set<Int>) -> Mention {
            var day: Int?
            var next = index + 1
            if word(index - 1) == "of", index >= 2, let before = tokens[index - 2].dayNumber {
                day = before
                consumed.insert(index - 2)
                consumed.insert(index - 1)
            } else if tokens.indices.contains(next), let after = tokens[next].dayNumber,
                      tokens[next].isOrdinal || next + 1 >= count || years[next + 1] != nil
                        || QuestionPeriod.dayFollowers.contains(t[next + 1]) {
                day = after
                consumed.insert(next)
                next += 1
            }
            if word(next) == "of", years[next + 1] != nil || (["last", "this"].contains(word(next + 1) ?? "") && word(next + 2) == "year") {
                next += 1
            }
            var year = years[next]
            var modifier: String?
            if year != nil {
                consumed.insert(next)
            } else if let modifier = word(next), ["last", "this"].contains(modifier), word(next + 1) == "year" {
                year = modifier == "this" ? nowYear : nowYear - 1
                consumed.insert(next)
                consumed.insert(next + 1)
            } else if day == nil, word(index - 1) == "last" {
                year = month < nowMonth ? nowYear : nowYear - 1
                modifier = "last"
            } else if word(index - 1) == "this" {
                year = latestStarted(month)
                modifier = "this"
            }
            let period = day.map { RawQuery.Period(.namedDay, month: month, day: $0, year: year) }
                ?? RawQuery.Period(.namedMonth, month: month, year: year)
            return Mention(period: period, month: month, hasYear: year != nil, modifier: modifier)
        }

        /// "this year", "so far this year", "year to date", "last year": the year they name; nil for
        /// "the last year" and "the past year", which are the twelve months just gone.
        private func yearPhrase(at index: Int) -> Int? {
            if word(index + 1) == "to", word(index + 2) == "date" { return nowYear }
            // "for the year", "the year so far", "so far in the year".
            if word(index - 1) == "the" {
                if word(index - 2) == "for" || (word(index - 2) == "in" && word(index - 3) == "far") { return nowYear }
                if word(index + 1) == "so", word(index + 2) == "far" { return nowYear }
            }
            guard index >= 1 else { return nil }
            switch t[index - 1] {
            case "this": return nowYear
            case "last": return word(index - 2) == "the" ? nil : nowYear - 1
            default: return nil
            }
        }

        private func readMentions() -> Reading {
            var found = mentions()
            guard !found.isEmpty, found.contains(where: \.hasYear) else { return .none }
            var distinct: [Mention] = []
            for mention in found where !distinct.contains(where: { $0.period == mention.period }) { distinct.append(mention) }
            found = distinct
            guard found.count <= 2 else { return .refusal(.unsupportedPeriod) }
            if found.count == 1 { return .period(found[0].period, compare: nil) }
            guard intent == .compare else { return .refusal(.unsupportedPeriod) }
            var (first, second) = (found[0], found[1])
            // "October and November 2025": a trailing year belongs to both months.
            if !first.hasYear, first.period.kind == .namedMonth, second.period.kind == .namedMonth, second.hasYear,
               !isModified(first) {
                first.period.year = second.period.year
            }
            return .period(first.period, compare: second.period)
        }

        private func isModified(_ mention: Mention) -> Bool {
            guard let month = mention.month, let index = months.first(where: { $0.value == month })?.key else { return false }
            return index >= 1 && ["last", "this"].contains(t[index - 1])
        }

        // MARK: A month against the same month a year before

        /// "this December than last", "December this year versus last year": that month this year,
        /// and the same month a year before.
        private func yearOverYear() -> (RawQuery.Period, RawQuery.Period)? {
            guard intent == .compare, months.count == 1, years.isEmpty, let (index, month) = months.first.map({ ($0.key, $0.value) })
            else { return nil }
            let hasThis = word(index - 1) == "this" || zip(t, t.dropFirst()).contains { $0 == "this" && $1 == "year" }
            let hasLast = t.indices.contains { position in
                guard t[position] == "last" else { return false }
                guard let next = word(position + 1) else { return true }
                return next == "year" || next == t[index]
            }
            guard hasThis, hasLast else { return nil }
            // "This December" is the latest one that has started; "December this year" is this year's, as said.
            let year = word(index - 1) == "this" ? latestStarted(month) : nowYear
            return (
                RawQuery.Period(.namedMonth, month: month, year: year),
                RawQuery.Period(.namedMonth, month: month, year: year - 1)
            )
        }

        // MARK: Budget

        /// "(the) end of the/this month", "the month is over": where a budget question may look up to.
        private func endsTheMonth(at index: Int) -> Bool {
            var next = index
            if word(next) == "the" { next += 1 }
            if word(next) == "end", word(next + 1) == "of" {
                var target = next + 2
                if ["the", "this"].contains(word(target) ?? "") { target += 1 }
                return word(target) == "month"
            }
            return word(next) == "month" && word(next + 1) == "is" && ["over", "up", "done"].contains(word(next + 2) ?? "")
        }

        func namesOtherThanThisMonth() -> Bool {
            let always: Set<String> = [
                "yesterday", "tomorrow", "week", "weeks", "year", "years", "past", "previous", "next", "since", "ago",
                "after", "between", "weekend", "weekends",
            ]
            let upTo: Set<String> = ["before", "until", "till", "through", "by"]
            for index in t.indices {
                let text = t[index]
                if always.contains(text) || QuestionPeriod.weekdays[text] != nil { return true }
                if upTo.contains(text), !endsTheMonth(at: index + 1) { return true }
                // "last month", "last year", "last Tuesday", "last October": not "will my budget last the month".
                if text == "last", let after = word(index + 1), ["month", "week", "year"].contains(after) || QuestionPeriod.weekdays[after] != nil
                    || months[index + 1] != nil { return true }
            }
            if months.values.contains(where: { $0 != nowMonth }) || !years.isEmpty { return true }
            if tokens.contains(where: { $0.slashDate != nil || $0.isOrdinal }) { return true }
            if case .none = read() { return false }
            return true
        }
    }
}
