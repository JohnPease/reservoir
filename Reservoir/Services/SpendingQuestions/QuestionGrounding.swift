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

    static func words(_ question: String) -> [String] {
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
    /// December", "12/3"), with its year when it states one ("December 3rd, 2025", "12/3/25"), or
    /// nil. Relative words (yesterday, Tuesday, last month), a month alone ("in December") and
    /// numbers that are not dates ("3 coffees") give nil, as does a date whose text and detected
    /// value disagree. The system's date detector finds the candidates; the month, day and year are
    /// read from its matched text.
    static func explicitDay(in question: String, calendar: Calendar) -> (month: Int, day: Int, year: Int?)? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        let whole = NSRange(question.startIndex..., in: question)
        var found: (month: Int, day: Int, year: Int?)?
        for match in detector.matches(in: question, range: whole) {
            guard let range = Range(match.range, in: question), let date = match.date,
                  let parsed = monthAndDay(inText: String(question[range])) else { continue }
            var detectedCalendar = calendar
            detectedCalendar.timeZone = match.timeZone ?? calendar.timeZone
            let parts = detectedCalendar.dateComponents([.month, .day], from: date)
            guard parts.month == parsed.month, parts.day == parsed.day else { return nil }
            let candidate = (month: parsed.month, day: parsed.day, year: year(inText: String(question[range])))
            if let found, found != candidate { return nil }
            found = candidate
        }
        return found
    }

    /// The year a date's text states: "2025" in "December 3rd, 2025" and the "25" of "12/3/25".
    static func year(inText text: String) -> Int? {
        let tokens = QuestionTokens.split(text)
        return tokens.lazy.compactMap { $0.slashDate?.year ?? $0.yearNumber }.first
    }

    /// Month and day from text such as "December 3rd", "3rd of Dec" or "12/3".
    static func monthAndDay(inText text: String) -> (month: Int, day: Int)? {
        let lower = text.lowercased()
        if let slash = lower.range(of: #"(?<![\d/])(\d{1,2})/(\d{1,2})(?:/\d{2}|/\d{4})?(?![\d/])"#, options: .regularExpression) {
            let parts = lower[slash].split(separator: "/").compactMap { Int($0) }
            if parts.count >= 2, (1...12).contains(parts[0]), (1...31).contains(parts[1]) { return (parts[0], parts[1]) }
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
    private static let averageWords: Set<String> = ["average", "avg", "averages", "typical", "usually", "normally", "typically", "generally"]

    static let numberWords: [String: Int] = [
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

    static let months: [(month: Int, names: [String])] = [
        (1, ["january", "jan"]), (2, ["february", "feb"]), (3, ["march", "mar"]), (4, ["april", "apr"]),
        (5, ["may"]), (6, ["june", "jun"]), (7, ["july", "jul"]), (8, ["august", "aug"]),
        (9, ["september", "sept", "sep"]), (10, ["october", "oct"]), (11, ["november", "nov"]), (12, ["december", "dec"]),
    ]
    /// Month names that are also ordinary words: counted only when capitalised after the first word.
    static let ambiguousMonths: Set<String> = ["may", "march", "mar"]

    private static func padded(_ question: String) -> String { " " + NameMatcher.normalized(question) + " " }

    static func hasPhrase(_ question: String, _ phrases: [String]) -> Bool {
        let text = padded(question)
        return phrases.contains { text.contains(" \($0) ") }
    }

    static func hasWord(_ question: String, _ wanted: Set<String>) -> Bool {
        !wanted.isDisjoint(with: words(question))
    }

    /// The months a question names, in order of mention, each once. "May" and "March" count only
    /// when capitalised after the first word (or followed by a year), so "may I spend" and "march"
    /// the verb do not.
    static func monthsMentioned(_ question: String) -> [Int] {
        var found: [Int] = []
        for (_, month) in QuestionPeriod.monthTokens(QuestionTokens.split(question)) where !found.contains(month) {
            found.append(month)
        }
        return found
    }

    private static let dayPatternPhrases = [
        "half of the month", "early or late in the month", "start or end of the month",
        "week of the month", "weeks of the month", "day of the month", "days of the month",
    ]

    /// Whether the words ask which half, week, day of the month or day of the week spending peaks: a
    /// choice ("or", "which") or a superlative, not just a part of one period ("the first half of last month").
    static func impliesDayPattern(_ question: String) -> Bool {
        let wantsWeekday = hasPhrase(question, ["day of the week", "days of the week", "weekday", "weekdays"])
            && hasWord(question, superlativeWords) && !hasWord(question, splitWords.subtracting(["which"]))
        let choice = hasWord(question, ["or", "which"]) || hasWord(question, superlativeWords)
        return (hasPhrase(question, dayPatternPhrases) && choice) || wantsWeekday
    }

    private static let exclusionWords: Set<String> = ["except", "excluding", "exclude", "excludes", "besides", "without", "minus", "ignoring"]
    private static let exclusionPhrases = [
        "not counting", "not including", "other than", "apart from", "aside from", "leaving out", "but not", "everything but", "all but",
    ]

    /// "Excluding rent", "without bills", "everything except groceries": a total cannot leave things out.
    static func leavesThingsOut(_ question: String) -> Bool {
        hasWord(question, exclusionWords) || hasPhrase(question, exclusionPhrases)
    }

    /// "Have I spent over $3,000?", "Did I spend more than $500 on groceries?": a yes-or-no about the total,
    /// where the limit is on the total and not on each purchase. A charge word, "times" or "how many" says
    /// the limit is on purchases.
    static func asksIfTotalPassed(_ question: String) -> Bool {
        var tokens = words(question)
        while let first = tokens.first, ["hey", "so", "please"].contains(first) { tokens.removeFirst() }
        guard let first = tokens.first, ["have", "has", "did", "do", "am", "are"].contains(first),
              !hasWord(question, chargeWords), !hasWord(question, ["times"]), !hasPhrase(question, ["how many"]),
              let spend = tokens.firstIndex(where: { ["spend", "spent", "spending"].contains($0) }),
              tokens.indices.contains(spend + 1) else { return false }
        return ["over", "above", "under", "below", "more", "less", "between", "at", "up"].contains(tokens[spend + 1])
    }

    private static let percentWords: Set<String> = ["percent", "percentage", "proportion"]
    private static let percentPhrases = ["share of", "fraction of", "proportion of"]

    /// "What percent of my spending is rent?": a share, which the app does not work out.
    static func asksForAShare(_ question: String, grounded: [String]) -> Bool {
        let tokens = QuestionTokens.split(question)
        let inside = QuestionNames.nameWordIndices(in: tokens, grounded: grounded)
        if tokens.indices.contains(where: { !inside.contains($0) && (percentWords.contains(tokens[$0].text) || tokens[$0].beforePercent) }) { return true }
        return hasPhrase(question, percentPhrases)
    }

    private static let moneyWords: Set<String> = [
        "earn", "earned", "earns", "earning", "earnings", "income", "balance", "owe", "owed", "owes", "refund", "refunds", "refunded",
    ]
    private static let savingWords: Set<String> = ["save", "saved", "saving"]
    private static let madeSomethingWords: Set<String> = [
        "purchase", "purchases", "transaction", "transactions", "charge", "charges", "payment", "payments", "thing", "things",
        "item", "items", "buy", "buys", "trip", "trips", "order", "orders", "visit", "visits",
    ]

    /// "How much did I earn", "my income", "what do I owe", "how much did I save", "my net worth": money the app does
    /// not hold. A budget question may ask whether you will save. A word inside a name ("at Save Mart") is a store.
    static func asksAboutOtherMoney(_ question: String, grounded: [String], isBudget: Bool) -> Bool {
        let tokens = QuestionTokens.split(question)
        let inside = QuestionNames.nameWordIndices(in: tokens, grounded: grounded)
        let words = tokens.map(\.text)
        let hasPurchaseWord = words.contains(where: madeSomethingWords.contains) || hasPhrase(question, ["how many"])
        for index in words.indices where !inside.contains(index) {
            let word = words[index]
            if moneyWords.contains(word) { return true }
            if !isBudget, savingWords.contains(word) { return true }
            if word == "net", words.indices.contains(index + 1), words[index + 1] == "worth" { return true }
            // "How much did I get back", not "how do I get back on track".
            if ["get", "got", "gets"].contains(word), words.indices.contains(index + 1), words[index + 1] == "back",
               !words.indices.contains(index + 2) || !["on", "to", "into", "in", "at", "from", "home"].contains(words[index + 2]) { return true }
            if word == "make", !hasPurchaseWord, index >= 1, words[index - 1] == "i" || (index >= 2 && words[index - 2] == "i") { return true }
        }
        return false
    }

    /// "What are my cheapest purchases?": the smallest ones, which the app does not list (it would say the biggest).
    static func asksForTheSmallestPurchases(_ question: String, intent: RawQuery.Intent) -> Bool {
        let ranking = question.replacingOccurrences(of: "at least", with: "", options: .caseInsensitive)
        guard hasWord(ranking, smallestWords) else { return false }
        return intent == .transactions || hasWord(question, thingWords)
    }

    private static let nthWords: Set<String> = ["second", "third", "fourth", "fifth", "2nd", "3rd", "4th", "5th"]

    /// "What's my second biggest purchase?": not the biggest.
    static func asksForTheNthBiggest(_ question: String) -> Bool {
        let tokens = words(question)
        for index in tokens.indices where nthWords.contains(tokens[index]) && tokens.indices.contains(index + 1) {
            if ["biggest", "largest", "highest", "priciest"].contains(tokens[index + 1]) { return true }
            if tokens[index + 1] == "most", tokens.indices.contains(index + 2), tokens[index + 2] == "expensive" { return true }
        }
        return false
    }

    /// "When did I last go over budget?", "how often have I gone over budget?": the budget has no history.
    static func asksForBudgetHistory(_ question: String) -> Bool {
        hasPhrase(question, ["when did i last", "last time", "how often", "how many times"])
    }

    /// "How much do I spend per day / a week / each month": a rate, which is an average.
    static func asksForARate(_ question: String) -> Bool {
        let tokens = words(question)
        for index in tokens.indices where ["per", "a", "each", "every"].contains(tokens[index]) {
            guard tokens.indices.contains(index + 1), ["day", "week", "month"].contains(tokens[index + 1]) else { continue }
            if tokens.indices.contains(index + 2), tokens[index + 2] == "ago" { continue }
            let before = tokens[max(0, index - 4)..<index]
            if before.contains(where: { ["spend", "spent", "spending", "spends", "much", "pay", "cost"].contains($0) }) { return true }
        }
        return false
    }

    /// Fixes the shape of a grounded form with rules the question's words settle, whatever the model
    /// chose: the time and amounts the words state, what a budget question may ask, the measure,
    /// split words and counts, two named months, day patterns, card splits, bills versus everyday, a
    /// charge with an amount, "what do I pay for X", and a name the question puts in a slot the model
    /// left empty. What the words say cannot be answered is set as `refusal`. `periodFromDate` is
    /// true when an explicit date already set the period; `now` and `calendar` are the dataset's
    /// clock, so "last year" is a year.
    static func refine(_ input: RawQuery, question: String, periodFromDate: Bool, now: Date, calendar: Calendar) -> RawQuery {
        var raw = input
        if asksForAnAction(question) {
            raw.intent = .unsupported
            return raw
        }
        if raw.intent == .unsupported { return raw }
        if leavesThingsOut(question) {
            raw.refusal = .exclusion
            return raw
        }
        let groundedNames = [raw.merchantText, raw.categoryText, raw.accountText].compactMap { $0 }
        if asksAboutOtherMoney(question, grounded: groundedNames, isBudget: raw.intent == .budget) {
            raw.intent = .unsupported
            return raw
        }
        if asksForAShare(question, grounded: groundedNames) {
            raw.refusal = .notYetSupported
            return raw
        }
        if raw.intent == .budget { return refineBudget(raw, question: question, now: now, calendar: calendar) }
        if asksForTheSmallestPurchases(question, intent: raw.intent) || asksForTheNthBiggest(question) {
            raw.refusal = .notYetSupported
            return raw
        }

        var periodIsFixed = periodFromDate
        switch QuestionPeriod.read(question, intent: raw.intent, now: now, calendar: calendar) {
        case .none:
            break
        case .refusal(let refusal):
            raw.refusal = refusal
            return raw
        case .period(let period, let compare):
            raw.period = period
            if let compare { raw.comparePeriod = compare }
            periodIsFixed = true
        case .comparesWithBefore(let period):
            // "This month compared with last month", in a form that is not a comparison.
            guard raw.intent == .total || raw.intent == .breakdown else {
                raw.refusal = .unsupportedPeriod
                return raw
            }
            raw.intent = .compare
            raw.period = period
            raw.comparePeriod = nil
            raw.groupBy = []
            periodIsFixed = true
        }
        // A form that left the period out still says "last month" or "yesterday" in the question.
        if raw.period == nil, !periodIsFixed, raw.intent != .compare,
           let stated = QuestionPeriod.statedRelativePeriod(question, now: now, calendar: calendar) {
            raw.period = stated
        }
        let names = [raw.merchantText, raw.categoryText, raw.accountText].compactMap { $0 }
        let modelHadAnAmount = raw.approximateAmount != nil || raw.minAmount != nil || raw.maxAmount != nil
        switch QuestionAmounts.read(question, intent: raw.intent, names: names) {
        case .unclear:
            raw.refusal = .unclearAmount
            return raw
        case .amounts(var amounts):
            // The form had an amount and the words gave none, yet the question has a number nothing else used.
            if modelHadAnAmount, amounts == QuestionAmounts.Amounts(), QuestionAmounts.hasUnusedNumber(question, names: names) {
                raw.refusal = .unclearAmount
                return raw
            }
            // "Have I spent over $3,000?" limits the total, not each purchase: answer the total.
            if raw.intent == .total, asksIfTotalPassed(question) { amounts = QuestionAmounts.Amounts() }
            raw.approximateAmount = amounts.about
            raw.minAmount = amounts.min
            raw.maxAmount = amounts.max
        }
        raw.metric = measure(raw.metric, intent: raw.intent, question: question)
        let hasSplitWord = hasWord(question, splitWords)

        // Day patterns: "which half", "week of the month", "day of the week ... most".
        if raw.intent != .lastPurchase, raw.intent != .dayPattern, impliesDayPattern(question) {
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
        if !periodIsFixed, let days = lastNDays(question) {
            raw.period = RawQuery.Period(.lastNDays, nDays: days)
        }

        applyMonthRange(to: &raw, question: question, periodIsFixed: periodIsFixed)

        // "How much do I spend per day": a rate, which is an average (a per-month trend over a range stays a trend).
        let isMonthTrend = raw.intent == .breakdown && raw.groupBy == [.month]
        if asksForARate(question), [.total, .breakdown].contains(raw.intent), raw.metric != .count, !isMonthTrend {
            raw.metric = .average
        }

        // Two named months compared: first mentioned is the period.
        let named = monthsMentioned(question)
        if raw.intent == .compare, named.count == 2, !periodIsFixed, !hasWord(question, partOfMonthWords) {
            raw.period = RawQuery.Period(.namedMonth, month: named[0])
            raw.comparePeriod = RawQuery.Period(.namedMonth, month: named[1])
        }

        // "That $84 charge" is a list of transactions; "how many $20 charges" stays a count.
        if raw.approximateAmount != nil, raw.intent == .lastPurchase || raw.intent == .total, raw.metric != .count,
           hasWord(question, chargeWords) {
            raw.intent = .transactions
        }

        // "What do I pay for Spotify" asks for the last charge.
        // A period of this month only comes from the model's default when the question names none.
        if raw.intent == .total, raw.merchantText != nil, raw.period == nil || raw.period?.kind == .thisMonth,
           asksWhatItCosts(question), !namesPeriod(question) {
            raw.intent = .lastPurchase
            raw.period = nil
        }
        QuestionNames.fillSlot(of: &raw, question: question)
        // Two stores or categories set against each other cannot be summed into one answer, whatever the form said.
        if !raw.otherNames.isEmpty, namesAreSetAgainstEachOther(question, intent: raw.intent) { raw.refusal = .notYetSupported }
        return raw
    }

    /// "Starbucks versus Uber", "more at Starbucks or Uber", "more at Starbucks than at Uber": a comparison of names.
    private static func namesAreSetAgainstEachOther(_ question: String, intent: RawQuery.Intent) -> Bool {
        if hasWord(question, ["versus", "vs"]) { return true }
        if hasWord(question, ["or"]), hasWord(question, ["more", "most", "less", "least"]) { return true }
        return intent != .compare && hasWord(question, ["against", "than", "compared"])
    }

    /// A budget question: only this month's overall budget exists, so any other time or a named
    /// category, store or account cannot be answered. The model's own period is ignored; the words decide.
    private static func refineBudget(_ input: RawQuery, question: String, now: Date, calendar: Calendar) -> RawQuery {
        var raw = input
        raw.period = nil
        raw.comparePeriod = nil
        if QuestionPeriod.namesOtherThanThisMonth(question, now: now, calendar: calendar) || asksForBudgetHistory(question) {
            raw.refusal = .budgetScope
        } else if raw.merchantText == nil, raw.categoryText == nil, raw.accountText == nil {
            raw.merchantText = QuestionNames.budgetSubject(in: question)
        }
        return raw
    }

    private static let countWords: Set<String> = ["count", "counts", "times", "often", "frequently", "visit", "visits", "visited"]
    private static let countPhrases = ["how many", "number of"]
    private static let smallestWords: Set<String> = ["least", "smallest", "lowest", "cheapest"]

    /// The measure the words ask for: how many, an average, the smallest; nil when they ask for none.
    static func askedMeasure(_ question: String) -> RawQuery.Metric? {
        if hasWord(question, averageWords) { return .average }
        if hasWord(question, countWords) || hasPhrase(question, countPhrases) { return .count }
        // "At least $50" is a limit, not a ranking.
        let ranking = question.replacingOccurrences(of: "at least", with: "", options: .caseInsensitive)
        return hasWord(ranking, smallestWords) ? .smallest : nil
    }

    /// The model's metric kept only when the words ask for it; the words alone set it too (a split by
    /// "most often" is a count whatever the form said). Anything else is a sum, so a measure the
    /// question never asked for cannot change the answer. "Largest" is harmless in a breakdown or
    /// comparison, which only sum.
    static func measure(_ modelMetric: RawQuery.Metric?, intent: RawQuery.Intent, question: String) -> RawQuery.Metric? {
        if let asked = askedMeasure(question) { return asked }
        switch modelMetric {
        case .count, .average, .smallest: return .sum
        case .largest: return intent == .breakdown || intent == .compare ? .sum : .largest
        case .sum, nil: return modelMetric
        }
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

    /// N from "over 6 months", "the last six months", "the past few months", "last couple of months",
    /// "the past two years" (24) and "the past year" (12); nil for "6 months ago", "in 6 months",
    /// "the first six months", "last month", "last year" on its own (that is the calendar year just
    /// gone) and for a single month. Not clamped: the resolver does that, so the note is spoken.
    static func lastNMonths(_ question: String) -> Int? {
        let tokens = words(question)
        for (index, token) in tokens.enumerated() where token == "months" || token == "years" {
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
            guard let count = value, count >= (token == "years" ? 1 : 2), numberIndex >= 1 else { continue }
            var leader = numberIndex - 1
            if ["the", "a"].contains(tokens[leader]), leader >= 1 { leader -= 1 }
            if rangeLeaders.contains(tokens[leader]) { return count * (token == "years" ? 12 : 1) }
        }
        for index in tokens.indices where tokens[index] == "year" && index >= 1 {
            let isPast = tokens[index - 1] == "past" || (tokens[index - 1] == "last" && index >= 2 && tokens[index - 2] == "the")
            if isPast { return 12 }
        }
        return nil
    }

    /// Whether `period` is a run of whole months a month-by-month answer can show: the months just
    /// gone, a calendar year, or everything since the 1st of a month.
    private static func isMonthRange(_ period: RawQuery.Period?) -> Bool {
        guard let period else { return false }
        return period.kind == .lastNMonths || period.kind == .wholeYear || (period.kind == .sinceDay && period.day == 1)
    }

    /// "Over the last 6 months", "this year", "month by month": the period becomes a month range when
    /// the words name one, and a question about how spending changed becomes a month-by-month
    /// breakdown over it. Leaves a real two-range comparison ("this month against the six before")
    /// and a category split alone. A question with no period at all gets the last six months.
    private static func applyMonthRange(to raw: inout RawQuery, question: String, periodIsFixed: Bool) {
        let shapes: [RawQuery.Intent] = [.total, .breakdown, .compare]
        let months = periodIsFixed ? nil : lastNMonths(question)
        if let months { raw.period = RawQuery.Period(.lastNMonths, nMonths: months) }

        let hasTrend = hasWord(question, trendWords) || hasPhrase(question, trendPhrases)
        let asksWhichMonth = hasPhrase(question, ["which month", "what month"])
        var isTrend = false
        if months != nil || (periodIsFixed && isMonthRange(raw.period)) {
            let against = raw.intent == .compare && hasWord(question, againstWords)
            let otherSplit = raw.groupBy.contains { $0 != .month } && hasWord(question, splitWords)
                && !hasPhrase(question, monthUnitPhrases)
            // Two named ranges ("2025 against 2024") are a comparison, not a trend.
            let compared = raw.comparePeriod != nil && months == nil
            isTrend = shapes.contains(raw.intent) && raw.metric != .count
                && (hasTrend || raw.groupBy.contains(.month) || (raw.intent == .compare && months != nil))
                && !against && !otherSplit && !compared
        } else if !periodIsFixed, hasPhrase(question, ["month by month", "by month", "which month", "what month"]),
                  (shapes + [.dayPattern]).contains(raw.intent), monthsMentioned(question).isEmpty,
                  raw.period == nil || raw.period?.kind == .thisMonth {
            raw.period = RawQuery.Period(.lastNMonths, nMonths: defaultTrendMonths)
            isTrend = true
        }
        guard isTrend else { return }
        raw.intent = .breakdown
        raw.groupBy = [.month]
        raw.comparePeriod = nil
        // "Largest" is harmless in a breakdown, and "which month ... the least" asks for the months themselves.
        if raw.metric == .largest || (asksWhichMonth && raw.metric == .smallest) { raw.metric = nil }
    }

    /// N from "last N days", "past N days", "previous N days", "the last few days" (3) and "the last couple of
    /// days" (2), and 7 N from "last N weeks" ("few weeks" is 21, "couple of weeks" 14).
    /// Not clamped: the resolver does that, so the note is spoken.
    static func lastNDays(_ question: String) -> Int? {
        let tokens = words(question)
        for index in tokens.indices where ["last", "past", "previous"].contains(tokens[index]) {
            var next = index + 1
            guard tokens.indices.contains(next) else { continue }
            let value: Int
            if tokens[next] == "couple" {
                value = 2
                next += 1
                if tokens.indices.contains(next), tokens[next] == "of" { next += 1 }
            } else if tokens[next] == "few" {
                value = 3
                next += 1
            } else if let number = Int(tokens[next]) ?? numberWords[tokens[next]], number > 0 {
                value = number
                next += 1
            } else {
                continue
            }
            guard tokens.indices.contains(next) else { continue }
            if tokens[next] == "days" { return value }
            if tokens[next] == "weeks" { return value * 7 }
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
