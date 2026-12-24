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

    private static func words(_ question: String) -> [String] {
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
        if has(["half", "halves"]) { return .monthHalf }
        if has(["week of the month", "weeks of the month", "which week"]) { return .weekOfMonth }
        if has(["day of the month", "days of the month"]) { return .dayOfMonth }
        return .weekday
    }
}
