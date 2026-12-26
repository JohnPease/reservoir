import Foundation

/// Checks what the model filled in against the words of the question, in Swift. A filter the
/// question never asked for would quietly cut the answer down (half the spending, a single day),
/// so each one is kept only when the question carries the words for it.
enum QuestionGrounding {
    private static let fixedVariableWords: Set<String> = [
        "bill", "bills", "fixed", "recurring", "subscription", "subscriptions", "everyday", "variable", "discretionary",
    ]
    private static let fixedVariablePhrases = ["day to day"]
    private static let manualWords: Set<String> = ["manual", "manually", "cash"]
    private static let manualPhrases = ["by hand", "added myself"]

    fileprivate static func words(_ question: String) -> [String] {
        NameMatcher.normalized(question).split(separator: " ").map(String.init)
    }

    private static func contains(_ question: String, words wanted: Set<String>, phrases: [String] = []) -> Bool {
        if !wanted.isDisjoint(with: words(question)) { return true }
        let padded = " " + NameMatcher.normalized(question) + " "
        return phrases.contains { padded.contains(" \($0) ") }
    }

    /// "bills", "fixed", "subscriptions", "everyday", "variable" and the like.
    static func mentionsFixedVariable(_ question: String) -> Bool {
        contains(question, words: fixedVariableWords, phrases: fixedVariablePhrases)
    }

    /// Any digit: an amount, count or date must be written down to be an amount.
    static func mentionsNumber(_ question: String) -> Bool {
        question.contains { $0.isNumber }
    }

    static func mentionsPending(_ question: String) -> Bool {
        contains(question, words: ["pending"])
    }

    static func mentionsManual(_ question: String) -> Bool {
        contains(question, words: manualWords, phrases: manualPhrases)
    }

    // MARK: - Explicit dates

    private static let monthNames = [
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december",
    ]

    /// The month and day of an explicit calendar date in the question ("December 3rd", "the 3rd of
    /// December", "12/3"), or nil. Relative words (yesterday, Tuesday, last month), a month alone
    /// ("in December") and numbers that are not dates ("3 coffees") give nil, as does a date whose
    /// text and detected value disagree. The system's date detector finds the candidates; the
    /// month and day are read from its matched text.
    static func explicitDay(in question: String, calendar: Calendar) -> (month: Int, day: Int)? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        let whole = NSRange(question.startIndex..., in: question)
        var found: (month: Int, day: Int)?
        for match in detector.matches(in: question, range: whole) {
            guard let range = Range(match.range, in: question), let date = match.date,
                  let parsed = monthAndDay(inText: String(question[range])) else { continue }
            var detectedCalendar = calendar
            detectedCalendar.timeZone = match.timeZone ?? calendar.timeZone
            let parts = detectedCalendar.dateComponents([.month, .day], from: date)
            guard parts.month == parsed.month, parts.day == parsed.day else { return nil }
            if let found, found != parsed { return nil }
            found = parsed
        }
        return found
    }

    /// Month and day from text such as "December 3rd", "3rd of Dec" or "12/3".
    static func monthAndDay(inText text: String) -> (month: Int, day: Int)? {
        let lower = text.lowercased()
        if let slash = lower.range(of: #"(?<![\d/])(\d{1,2})/(\d{1,2})(?![\d/])"#, options: .regularExpression) {
            let parts = lower[slash].split(separator: "/").compactMap { Int($0) }
            if parts.count == 2, (1...12).contains(parts[0]), (1...31).contains(parts[1]) { return (parts[0], parts[1]) }
            return nil
        }
        let tokens = lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard let month = tokens.compactMap({ token in
            monthNames.firstIndex { $0 == token || (token.count == 3 && $0.hasPrefix(token)) }
        }).first else { return nil }
        let days = tokens.compactMap { token -> Int? in
            let digits = token.prefix { $0.isNumber }
            let suffix = token.dropFirst(digits.count)
            guard !digits.isEmpty, digits.count <= 2, ["", "st", "nd", "rd", "th"].contains(String(suffix)) else { return nil }
            return Int(digits)
        }.filter { (1...31).contains($0) }
        guard days.count == 1 else { return nil }
        return (month + 1, days[0])
    }

    // MARK: - Day patterns

    /// Which way to split a day pattern, from the question's words; weekday when none says.
    static func dayPatternDimension(_ question: String) -> RawQuery.Dimension {
        let padded = " " + NameMatcher.normalized(question) + " "
        func has(_ phrases: [String]) -> Bool { phrases.contains { padded.contains(" \($0) ") } }
        if has(["half", "halves", "early or late in the month", "start or end of the month", "beginning or end of the month"]) {
            return .monthHalf
        }
        if has(["week of the month", "weeks of the month", "which week"]) { return .weekOfMonth }
        if has(["day of the month", "days of the month"]) { return .dayOfMonth }
        return .weekday
    }
}

// MARK: - Intent and shape rules

extension QuestionGrounding {
    private static let splitWords: Set<String> = ["which", "by", "per", "each", "breakdown", "split", "broken"]
    private static let fixedWords: Set<String> = ["bill", "bills", "fixed", "recurring", "subscription", "subscriptions"]
    private static let variableWords: Set<String> = ["everyday", "variable", "discretionary"]
    private static let superlativeWords: Set<String> = ["most", "more", "least", "less", "highest", "lowest", "biggest"]
    private static let chargeWords: Set<String> = [
        "charge", "charges", "purchase", "purchases", "transaction", "transactions", "payment", "payments",
    ]
    private static let averageWords: Set<String> = ["average", "avg", "averages", "typical"]

    private static let numberWords: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
        "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60,
        "seventy": 70, "eighty": 80, "ninety": 90,
    ]
    /// Words that make a named month only part of one ("the first two weeks of December").
    private static let partOfMonthWords: Set<String> = [
        "week", "weeks", "day", "days", "half", "first", "second", "early", "late", "end", "start", "beginning",
    ]
    private static let thingWords: Set<String> = [
        "purchase", "purchases", "transaction", "transactions", "charge", "charges", "thing", "things", "item", "items", "buy", "buys",
    ]
    private static let actionWords: Set<String> = [
        "send", "transfer", "move", "venmo", "zelle", "wire", "set", "remind", "schedule", "cancel",
    ]
    /// After "pay", these mean it is a question about a bill, not a payment to a person.
    private static let notAPerson: Set<String> = [
        "for", "off", "down", "back", "my", "the", "a", "an", "this", "that", "our", "your", "it", "them", "up", "in", "on",
    ]
    private static let periodWords: Set<String> = [
        "today", "yesterday", "tonight", "tomorrow", "week", "weeks", "month", "months", "year", "years", "last", "past", "since", "ago",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "mondays", "tuesdays", "wednesdays", "thursdays", "fridays", "saturdays", "sundays",
    ]

    private static let months: [(month: Int, names: [String])] = [
        (1, ["january", "jan"]), (2, ["february", "feb"]), (3, ["march", "mar"]), (4, ["april", "apr"]),
        (5, ["may"]), (6, ["june", "jun"]), (7, ["july", "jul"]), (8, ["august", "aug"]),
        (9, ["september", "sept", "sep"]), (10, ["october", "oct"]), (11, ["november", "nov"]), (12, ["december", "dec"]),
    ]
    /// Month names that are also ordinary words: counted only when capitalised after the first word.
    private static let ambiguousMonths: Set<String> = ["may", "march", "mar"]

    private static func padded(_ question: String) -> String { " " + NameMatcher.normalized(question) + " " }

    private static func hasPhrase(_ question: String, _ phrases: [String]) -> Bool {
        let text = padded(question)
        return phrases.contains { text.contains(" \($0) ") }
    }

    private static func hasWord(_ question: String, _ wanted: Set<String>) -> Bool {
        !wanted.isDisjoint(with: words(question))
    }

    /// The months a question names, in order of mention, each once. "May" and "March" count only
    /// when capitalised after the first word, so "may I spend" and "march" the verb do not.
    static func monthsMentioned(_ question: String) -> [Int] {
        let tokens = question.split(whereSeparator: { !$0.isLetter }).map(String.init)
        var found: [Int] = []
        for (index, token) in tokens.enumerated() {
            let lower = token.lowercased()
            guard let month = months.first(where: { $0.names.contains(lower) })?.month else { continue }
            if ambiguousMonths.contains(lower), index == 0 || !(token.first?.isUppercase ?? false) { continue }
            if !found.contains(month) { found.append(month) }
        }
        return found
    }

    /// Fixes the shape of a grounded form with rules the question's words settle, whatever the model
    /// chose: split words and counts, averages, two named months, day patterns, card splits,
    /// bills versus everyday, a charge with an amount, and "what do I pay for X". `periodFromDate`
    /// is true when an explicit date already set the period.
    static func refine(_ input: RawQuery, question: String, periodFromDate: Bool) -> RawQuery {
        var raw = input
        if asksForAnAction(question) {
            raw.intent = .unsupported
            return raw
        }
        let answersNothingElse = raw.intent == .budget || raw.intent == .unsupported
        guard !answersNothingElse else { return raw }
        let hasSplitWord = hasWord(question, splitWords)

        // Day patterns: "which half", "week of the month", "day of the week ... most".
        let wantsWeekday = hasPhrase(question, ["day of the week", "days of the week", "weekday", "weekdays"])
            && hasWord(question, superlativeWords) && !hasWord(question, splitWords.subtracting(["which"]))
        let dayPhrases = ["half of the month", "first half", "second half", "early or late in the month", "start or end of the month",
                          "week of the month", "weeks of the month", "day of the month", "days of the month"]
        if raw.intent != .lastPurchase, raw.intent != .dayPattern, hasPhrase(question, dayPhrases) || wantsWeekday {
            raw.intent = .dayPattern
        }
        if raw.intent == .dayPattern, !raw.groupBy.contains(where: QueryValidator.timeDimensions.contains) {
            raw.groupBy = [dayPatternDimension(question)]
        }

        // Bills versus everyday spending is a split, not a filter.
        if hasWord(question, fixedWords), hasWord(question, variableWords) || hasPhrase(question, ["day to day"]) {
            raw.intent = .breakdown
            raw.groupBy = [.fixedVariable]
            raw.fixedVariable = nil
        }

        // Bills or everyday spending named as a category is a filter.
        if !(hasWord(question, fixedWords) && (hasWord(question, variableWords) || hasPhrase(question, ["day to day"]))) {
            let kind = fixedVariableKind(of: raw.categoryText) ?? fixedVariableKind(of: raw.merchantText)
            if let kind {
                if fixedVariableKind(of: raw.categoryText) != nil { raw.categoryText = nil }
                if fixedVariableKind(of: raw.merchantText) != nil { raw.merchantText = nil }
                raw.fixedVariable = kind
                let text = NameMatcher.normalized(question)
                if raw.intent == .breakdown, !hasSplitWord, !hasWord(question, superlativeWords),
                   ["how much ", "what did ", "what do "].contains(where: text.hasPrefix) {
                    raw.intent = .total
                    raw.groupBy = []
                }
            }
        }

        // Bills or everyday spending in a plain total is the matching filter, unless a name says what it is
        // ("my Netflix subscription" is a merchant).
        if raw.intent == .total || raw.intent == .compare, raw.fixedVariable == nil,
           raw.merchantText == nil, raw.categoryText == nil, raw.accountText == nil {
            let fixed = hasWord(question, fixedWords)
            let variable = hasWord(question, variableWords) || hasPhrase(question, ["day to day"])
            if fixed != variable { raw.fixedVariable = fixed ? .fixed : .variable }
        }

        // Which card or account.
        if hasPhrase(question, ["which card", "which account", "what card", "by card", "by account", "per card", "per account"]),
           [.total, .breakdown, .compare].contains(raw.intent) {
            if raw.intent == .total { raw.intent = .breakdown }
            if !raw.groupBy.contains(.account) { raw.groupBy.append(.account) }
        }

        // "How many restaurant purchases" is one number, not a breakdown.
        if raw.metric == .count, raw.intent == .breakdown, !hasSplitWord {
            raw.intent = .total
            raw.groupBy = []
        }

        if hasWord(question, averageWords) { raw.metric = .average }

        // "The five biggest purchases", "top 10 charges": a counted list.
        if let count = countedList(question) {
            raw.limit = count
            if raw.intent == .transactions {
                if raw.sort == nil { raw.sort = .largestFirst }
            } else if raw.intent == .total || raw.intent == .breakdown, hasWord(question, thingWords) {
                raw.intent = .transactions
                raw.sort = .largestFirst
                raw.groupBy = []
            }
        }

        // "The last 7 days" is the days just gone, not last calendar week.
        if !periodFromDate, let days = lastNDays(question) {
            raw.period = RawQuery.Period(.lastNDays, nDays: days)
        }

        if !periodFromDate { applyMonthRange(to: &raw, question: question) }

        // Two named months compared: first mentioned is the period.
        let named = monthsMentioned(question)
        if raw.intent == .compare, named.count == 2, !periodFromDate, !hasWord(question, partOfMonthWords) {
            raw.period = RawQuery.Period(.namedMonth, month: named[0])
            raw.comparePeriod = RawQuery.Period(.namedMonth, month: named[1])
        }

        // "That $84 charge" is a list of transactions.
        if raw.approximateAmount != nil, raw.intent == .lastPurchase || raw.intent == .total, hasWord(question, chargeWords) {
            raw.intent = .transactions
        }

        // "What do I pay for Spotify" asks for the last charge.
        // A period of this month only comes from the model's default when the question names none.
        if raw.intent == .total, raw.merchantText != nil, raw.period == nil || raw.period?.kind == .thisMonth,
           asksWhatItCosts(question), !namesPeriod(question) {
            raw.intent = .lastPurchase
            raw.period = nil
        }
        return raw
    }

    /// A request to do something ("send twenty dollars to Alex", "set a reminder") rather than ask
    /// about spending. The first word decides, after "please", "hey", "can you" or "could you".
    static func asksForAnAction(_ question: String) -> Bool {
        var tokens = words(question)
        var skipping = true
        while skipping, let first = tokens.first {
            if ["please", "hey"].contains(first) {
                tokens.removeFirst()
            } else if ["can", "could"].contains(first), tokens.count > 1, tokens[1] == "you" {
                tokens.removeFirst(2)
            } else {
                skipping = false
            }
        }
        guard let first = tokens.first else { return false }
        if actionWords.contains(first) { return true }
        // "pay Alex" is a payment; "pay for", "pay my" and the like are questions about a bill.
        return first == "pay" && tokens.count > 1 && !notAPerson.contains(tokens[1])
    }

    /// The number in "five biggest", "top 10", "my three largest", "two most expensive", 1 to 50.
    static func countedList(_ question: String) -> Int? {
        let tokens = words(question)
        func number(_ index: Int) -> Int? {
            guard tokens.indices.contains(index) else { return nil }
            let value = Int(tokens[index]) ?? numberWords[tokens[index]]
            return value.flatMap { (1...50).contains($0) ? $0 : nil }
        }
        for (index, token) in tokens.enumerated() {
            let isMarker = ["biggest", "largest", "top"].contains(token)
                || (token == "most" && tokens.indices.contains(index + 1) && tokens[index + 1] == "expensive")
            guard isMarker else { continue }
            if token == "top", let value = number(index + 1) { return value }
            if let value = number(index - 1) ?? number(index - 2) { return value }
        }
        return nil
    }

    private static let trendWords: Set<String> = [
        "changed", "change", "changing", "trend", "trending", "trended", "increased", "decreased", "risen", "fallen", "grown", "monthly",
    ]
    private static let trendPhrases = [
        "over time", "month by month", "month to month", "by month", "per month", "each month", "every month", "a month",
        "going up", "going down", "gone up", "gone down", "which month", "what month",
    ]
    /// Phrases that say the question is about months as the unit, so a category split alongside is not
    /// the point ("which categories changed the most over 6 months" is).
    private static let monthUnitPhrases = [
        "month by month", "month to month", "by month", "per month", "each month", "every month", "a month", "which month", "what month",
    ]
    private static let againstWords: Set<String> = ["before", "prior", "earlier", "than", "versus", "vs"]
    private static let rangeLeaders: Set<String> = ["last", "past", "previous", "over", "these"]
    /// The months a question with no number still means: six.
    static let defaultTrendMonths = 6

    /// N from "over 6 months", "the last six months", "the past few months", "last couple of months";
    /// nil for "6 months ago", "in 6 months", "the first six months", "last month" and for a single month.
    /// Not clamped: the resolver does that, so the note is spoken.
    static func lastNMonths(_ question: String) -> Int? {
        let tokens = words(question)
        for (index, token) in tokens.enumerated() where token == "months" {
            if tokens.indices.contains(index + 1), tokens[index + 1] == "ago" { continue }
            var numberIndex = index - 1
            var value: Int?
            if numberIndex >= 1, tokens[numberIndex] == "of", tokens[numberIndex - 1] == "couple" {
                value = 2
                numberIndex -= 1
            } else if numberIndex >= 0 {
                let word = tokens[numberIndex]
                value = Int(word) ?? numberWords[word] ?? (word == "few" ? 3 : word == "couple" ? 2 : nil)
            }
            guard let count = value, count >= 2, numberIndex >= 1 else { continue }
            var leader = numberIndex - 1
            if ["the", "a"].contains(tokens[leader]), leader >= 1 { leader -= 1 }
            if rangeLeaders.contains(tokens[leader]) { return count }
        }
        return nil
    }

    /// "Over the last 6 months", "month by month": the period becomes a month range, and a question about
    /// how spending changed becomes a month-by-month breakdown. Leaves a real two-range comparison
    /// ("this month against the six before") and a category split alone.
    private static func applyMonthRange(to raw: inout RawQuery, question: String) {
        let shapes: [RawQuery.Intent] = [.total, .breakdown, .compare]
        let months = lastNMonths(question)
        if let months { raw.period = RawQuery.Period(.lastNMonths, nMonths: months) }

        let hasTrend = hasWord(question, trendWords) || hasPhrase(question, trendPhrases)
        let asksWhichMonth = hasPhrase(question, ["which month", "what month"])
        var isTrend = false
        if months != nil {
            let against = raw.intent == .compare && hasWord(question, againstWords)
            let otherSplit = raw.groupBy.contains { $0 != .month } && hasWord(question, splitWords)
                && !hasPhrase(question, monthUnitPhrases)
            isTrend = shapes.contains(raw.intent) && raw.metric != .count
                && (hasTrend || raw.groupBy.contains(.month) || raw.intent == .compare)
                && !against && !otherSplit
        } else if hasPhrase(question, ["month by month", "by month", "which month", "what month"]),
                  (shapes + [.dayPattern]).contains(raw.intent), monthsMentioned(question).isEmpty,
                  raw.period == nil || raw.period?.kind == .thisMonth {
            raw.period = RawQuery.Period(.lastNMonths, nMonths: defaultTrendMonths)
            isTrend = true
        }
        guard isTrend else { return }
        raw.intent = .breakdown
        raw.groupBy = [.month]
        raw.comparePeriod = nil
        if asksWhichMonth, raw.metric == .largest || raw.metric == .smallest { raw.metric = nil }
    }

    /// N from "last N days", "past N days" or "previous N days", clamped to 1 to 90.
    static func lastNDays(_ question: String) -> Int? {
        let tokens = words(question)
        for index in tokens.indices.dropLast(2) where ["last", "past", "previous"].contains(tokens[index]) && tokens[index + 2] == "days" {
            if let value = Int(tokens[index + 1]) ?? numberWords[tokens[index + 1]], value > 0 { return min(value, 90) }
        }
        return nil
    }

    /// `.fixed` or `.variable` when the text is only bill-type or everyday-type words; nil otherwise.
    private static func fixedVariableKind(of text: String?) -> RawQuery.FixedVariable? {
        guard let text else { return nil }
        let tokens = words(text).filter { !["my", "the", "spending"].contains($0) }
        guard !tokens.isEmpty else { return nil }
        if tokens.allSatisfy(fixedWords.contains) { return .fixed }
        if tokens.allSatisfy(variableWords.contains) { return .variable }
        return nil
    }

    /// Whether the question says when: a month, day, week, year, "last", "past", "since", "ago" or a date.
    static func namesPeriod(_ question: String) -> Bool {
        if !periodWords.isDisjoint(with: words(question)) || !monthsMentioned(question).isEmpty { return true }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return false }
        return detector.firstMatch(in: question, range: NSRange(question.startIndex..., in: question)) != nil
    }

    private static func asksWhatItCosts(_ question: String) -> Bool {
        let text = NameMatcher.normalized(question)
        return [#"\bdo i pay for\b"#, #"\bdoes (?:\w+ ){0,3}cost me\b"#, #"\bwhats my (?:\w+ ){0,3}subscription\b"#]
            .contains { text.range(of: $0, options: .regularExpression) != nil }
    }
}
