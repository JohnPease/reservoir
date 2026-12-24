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

        // Two named months compared: first mentioned is the period.
        let named = monthsMentioned(question)
        if raw.intent == .compare, named.count == 2, !periodFromDate {
            raw.period = RawQuery.Period(.namedMonth, month: named[0])
            raw.comparePeriod = RawQuery.Period(.namedMonth, month: named[1])
        }

        // "That $84 charge" is a list of transactions.
        if raw.approximateAmount != nil, raw.intent == .lastPurchase || raw.intent == .total, hasWord(question, chargeWords) {
            raw.intent = .transactions
        }

        // "What do I pay for Spotify" asks for the last charge.
        if raw.intent == .total, raw.merchantText != nil, raw.period == nil, asksWhatItCosts(question) {
            raw.intent = .lastPurchase
        }
        return raw
    }

    private static func asksWhatItCosts(_ question: String) -> Bool {
        let text = NameMatcher.normalized(question)
        return [#"\bdo i pay for\b"#, #"\bdoes (?:\w+ ){0,3}cost me\b"#, #"\bwhats my (?:\w+ ){0,3}subscription\b"#]
            .contains { text.range(of: $0, options: .regularExpression) != nil }
    }
}
