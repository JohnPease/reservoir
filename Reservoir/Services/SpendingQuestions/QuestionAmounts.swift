import Foundation

/// Reads the money a question states ("$84", "84 dollars", "fifty bucks", "over 50", "between $20
/// and $40") and where it sits: over is a minimum, under a maximum, between both, anything else
/// "about". The figures come from the words alone and replace whatever the model wrote, so a date's
/// digits can never become an amount. An amount that cannot be placed ("over a couple hundred", two
/// amounts and no way to tell which is which) is `unclear`, never guessed. A number that is part of a
/// store's name ("7-Eleven", "5 Guys") or a year in a comparison is never an amount.
enum QuestionAmounts {
    struct Amounts: Equatable {
        var about: Double?
        var min: Double?
        var max: Double?
    }

    enum Reading: Equatable {
        case amounts(Amounts)
        case unclear
    }

    private enum Role {
        case about, min, max, between
    }

    private struct Mention {
        var value: Double
        var role: Role
        var end = 0
    }

    /// What a read needs to know beyond the words: the kind of question, and which words are inside a grounded name.
    private struct Context {
        let tokens: [QuestionToken]
        let intent: RawQuery.Intent
        let inName: Set<Int>
    }

    private static let moneyUnits: Set<String> = ["dollars", "dollar", "bucks", "buck", "usd"]
    private static let chargeNouns: Set<String> = ["charge", "payment", "purchase", "transaction"]
    private static let articles: Set<String> = ["that", "the", "a", "an", "this"]
    /// After a bare number these make it a count, a length of time or a share, not money.
    private static let notMoneyUnits: Set<String> = [
        "month", "months", "week", "weeks", "day", "days", "year", "years", "hour", "hours", "minute", "minutes",
        "time", "times", "visit", "visits", "purchase", "purchases", "transaction", "transactions", "charge", "charges",
        "payment", "payments", "percent", "item", "items", "trip", "trips", "order", "orders", "pm", "am", "oclock",
    ]
    private static let fillers: Set<String> = ["about", "around", "roughly", "approximately", "exactly", "just", "only", "like"]
    private static let vagueCounts: Set<String> = ["couple", "few", "several", "bunch", "lot"]
    private static let bigUnits: Set<String> = ["hundred", "hundreds", "thousand", "thousands", "grand", "bucks", "dollars", "k"]

    private static let unitWords: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
        "eighteen": 18, "nineteen": 19,
    ]
    private static let tensWords: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]

    /// The amounts the question states. `intent` (a bare year in a comparison is a year) and `names` (the form's
    /// grounded names: a number inside one is not an amount) come from the form.
    static func read(_ question: String, intent: RawQuery.Intent = .total, names: [String] = []) -> Reading {
        let tokens = QuestionTokens.split(question)
        let context = Context(tokens: tokens, intent: intent, inName: tokensInside(names, tokens))
        var mentions: [Mention] = []
        var unclear = false
        var index = 0
        while index < tokens.count {
            let start = index
            let (limit, afterLimit) = limitWord(tokens, at: index)
            if let limit {
                switch bareAmount(context, from: afterLimit, afterFrom: tokens[start].text == "from") {
                case .found(let value, let end):
                    index = end
                    if limit == .between {
                        if let second = secondOfRange(context, after: end) {
                            // "between $20 and $40", "from $20 to $40": the lower is the minimum, the higher the maximum.
                            mentions.append(Mention(value: Swift.min(value, second.value), role: .min))
                            mentions.append(Mention(value: Swift.max(value, second.value), role: .max))
                            index = second.end
                        } else if tokens[start].text == "between" {
                            unclear = true
                        }
                        // "from" with no second amount adds none: "charges from 7-Eleven" is a store.
                    } else {
                        mentions.append(Mention(value: value, role: limit))
                    }
                    continue
                case .unclear:
                    unclear = true
                case .none:
                    break
                }
            }
            if let money = statedAmount(tokens, at: index) {
                mentions.append(Mention(value: money.value, role: .about, end: money.end))
                index = money.end
                continue
            }
            if let article = articleAmount(context, at: index) {
                mentions.append(Mention(value: article.value, role: .about, end: article.end))
                index = article.end
                continue
            }
            index += 1
        }
        guard !unclear else { return .unclear }
        return place(mentions)
    }

    // MARK: - Placing

    private static func place(_ mentions: [Mention]) -> Reading {
        var amounts = Amounts()
        for mention in mentions {
            switch mention.role {
            case .about:
                guard amounts.about == nil else { return .unclear }
                amounts.about = mention.value
            case .min:
                guard amounts.min == nil else { return .unclear }
                amounts.min = mention.value
            case .max:
                guard amounts.max == nil else { return .unclear }
                amounts.max = mention.value
            case .between:
                return .unclear
            }
        }
        return .amounts(amounts)
    }

    // MARK: - Limit words

    /// The role a limit word at `index` gives the amount after it, and where that amount starts.
    private static func limitWord(_ tokens: [QuestionToken], at index: Int) -> (Role?, Int) {
        func text(_ offset: Int) -> String? { tokens.indices.contains(index + offset) ? tokens[index + offset].text : nil }
        let word = tokens[index].text
        let roles: [(words: [String], role: Role)] = [
            (["over"], .min), (["above"], .min), (["more", "than"], .min), (["at", "least"], .min),
            (["bigger", "than"], .min), (["larger", "than"], .min), (["greater", "than"], .min),
            (["under"], .max), (["below"], .max), (["less", "than"], .max), (["at", "most"], .max),
            (["smaller", "than"], .max), (["up", "to"], .max), (["between"], .between), (["from"], .between),
            (["around"], .about), (["about"], .about), (["roughly"], .about), (["approximately"], .about),
        ]
        guard !tokens[index].isNumber else { return (nil, index) }
        for entry in roles where entry.words.first == word {
            guard entry.words.indices.allSatisfy({ text($0) == entry.words[$0] }) else { continue }
            var next = index + entry.words.count
            while next < tokens.count, fillers.contains(tokens[next].text) { next += 1 }
            return (entry.role, next)
        }
        return (nil, index)
    }

    /// The second amount of "between A and B" or "from A to B".
    private static func secondOfRange(_ context: Context, after end: Int) -> (value: Double, end: Int)? {
        let tokens = context.tokens
        guard tokens.indices.contains(end), ["and", "to"].contains(tokens[end].text) else { return nil }
        var start = end + 1
        while start < tokens.count, fillers.contains(tokens[start].text) { start += 1 }
        guard case .found(let value, let next) = bareAmount(context, from: start, afterFrom: true) else { return nil }
        return (value, next)
    }

    /// "that 84 charge", "the 20 purchase": a number before a single charge is about that much.
    private static func articleAmount(_ context: Context, at index: Int) -> (value: Double, end: Int)? {
        let tokens = context.tokens
        guard articles.contains(tokens[index].text), tokens.indices.contains(index + 1), !context.inName.contains(index + 1) else { return nil }
        let start = index + 1
        let value: Double
        let end: Int
        if tokens[start].isNumber, !tokens[start].afterDollar, let number = numberValue(tokens[start]), !tokens[start].beforePercent {
            (value, end) = (number, start + 1)
        } else if !tokens[start].isNumber, let parsed = numberWords(tokens, from: start) {
            (value, end) = (parsed.value, parsed.end)
        } else {
            return nil
        }
        guard tokens.indices.contains(end), chargeNouns.contains(tokens[end].text) else { return nil }
        return (value, end)
    }

    /// The tokens that sit inside one of the names, compared as spoken and written alike ("seven eleven" is "7-Eleven").
    private static func tokensInside(_ names: [String], _ tokens: [QuestionToken]) -> Set<Int> {
        var inside = Set<Int>()
        for name in names {
            let target = NameMatcher.respelled(name)
            guard !target.isEmpty else { continue }
            for start in tokens.indices {
                var joined = ""
                for end in start..<tokens.count {
                    joined += NameMatcher.respelled(tokens[end].text)
                    if joined == target {
                        inside.formUnion(start...end)
                        break
                    }
                    if joined.count >= target.count { break }
                }
            }
        }
        return inside
    }

    // MARK: - Amounts

    private enum Found {
        case found(Double, end: Int)
        case unclear
        case none
    }

    /// An amount directly after a limit word: "$50", "50 dollars", "fifty", "50", "1.5k"; never a number with a
    /// unit that makes it a count or a length of time ("6 months", "3 times", "20%").
    private static func bareAmount(_ context: Context, from start: Int, afterFrom: Bool = false) -> Found {
        let tokens = context.tokens
        guard tokens.indices.contains(start) else { return .none }
        if let money = statedAmount(tokens, at: start) { return .found(money.value, end: money.end) }
        if context.inName.contains(start) { return .none }
        let token = tokens[start]
        /// A number straight before a word that is not an ordinary word or a unit is part of a name: not an
        /// amount after "from", and not understood after a limit word.
        func nameFollows(_ end: Int) -> Found? {
            guard tokens.indices.contains(end), !tokens[end].isNumber, !QuestionNames.isOrdinaryWord(tokens[end]),
                  !moneyUnits.contains(tokens[end].text), !notMoneyUnits.contains(tokens[end].text) else { return nil }
            return afterFrom ? Found.none : .unclear
        }
        if token.isNumber, let value = numberValue(token) {
            if token.beforePercent { return .none }
            if context.intent == .compare, token.yearNumber != nil, !token.afterDollar { return .none }
            if tokens.indices.contains(start + 1), notMoneyUnits.contains(tokens[start + 1].text) { return .none }
            if let name = nameFollows(start + 1) { return name }
            return .found(value, end: start + 1)
        }
        if let parsed = numberWords(tokens, from: start) {
            if tokens.indices.contains(parsed.end), notMoneyUnits.contains(tokens[parsed.end].text) { return .none }
            if let name = nameFollows(parsed.end) { return name }
            return .found(parsed.value, end: parsed.end)
        }
        // "a couple hundred", "a few grand": money that cannot be placed.
        var next = start
        if ["a", "an"].contains(token.text) { next += 1 }
        if tokens.indices.contains(next), vagueCounts.contains(tokens[next].text) {
            var after = next + 1
            if tokens.indices.contains(after), tokens[after].text == "of" { after += 1 }
            if tokens.indices.contains(after), bigUnits.contains(tokens[after].text) { return .unclear }
        }
        return .none
    }

    /// An amount that says it is money: "$84", "84 dollars", "fifty bucks", "a hundred dollars".
    private static func statedAmount(_ tokens: [QuestionToken], at index: Int) -> (value: Double, end: Int)? {
        let token = tokens[index]
        if token.isNumber, let value = numberValue(token) {
            if token.afterDollar { return (value, index + 1) }
            if tokens.indices.contains(index + 1), moneyUnits.contains(tokens[index + 1].text) { return (value, index + 2) }
            return nil
        }
        guard !token.isNumber, let parsed = numberWords(tokens, from: index),
              tokens.indices.contains(parsed.end), moneyUnits.contains(tokens[parsed.end].text) else { return nil }
        return (parsed.value, parsed.end + 1)
    }

    /// "1,500" as 1500 and "1.5k" as 1500; nil for a date, an ordinal or a time.
    private static func numberValue(_ token: QuestionToken) -> Double? {
        guard !token.text.contains("/") else { return nil }
        let digits = token.text.prefix { $0.isNumber || $0 == "," || $0 == "." }
        let suffix = token.text.dropFirst(digits.count)
        guard let value = Double(digits.replacingOccurrences(of: ",", with: "")) else { return nil }
        switch suffix {
        case "": return value
        case "k": return value * 1000
        default: return nil
        }
    }

    /// A run of number words from `start`: "fifty", "a hundred", "fifteen hundred", "two thousand five hundred".
    private static func numberWords(_ tokens: [QuestionToken], from start: Int) -> (value: Double, end: Int)? {
        var total = 0
        var current = 0
        var index = start
        var sawNumber = false
        var lastWasScale = false
        while index < tokens.count, !tokens[index].isNumber {
            let word = tokens[index].text
            if word == "a" || word == "an" {
                guard index == start, tokens.indices.contains(index + 1),
                      ["hundred", "thousand", "grand"].contains(tokens[index + 1].text) else { break }
                current = 1
            } else if let value = unitWords[word] ?? tensWords[word] {
                current += value
                sawNumber = true
                lastWasScale = false
            } else if word == "hundred" {
                current = Swift.max(current, 1) * 100
                sawNumber = true
                lastWasScale = true
            } else if word == "thousand" || word == "grand" {
                total += Swift.max(current, 1) * 1000
                current = 0
                sawNumber = true
                lastWasScale = true
            } else if word == "and", lastWasScale, tokens.indices.contains(index + 1),
                      unitWords[tokens[index + 1].text] != nil || tensWords[tokens[index + 1].text] != nil {
                lastWasScale = false
            } else {
                break
            }
            index += 1
        }
        guard sawNumber else { return nil }
        return (Double(total + current), index)
    }

    // MARK: - A number nothing used

    /// Words before a number that make it a limit, a count or a range, which the readers have already placed.
    private static let numberLeaders: Set<String> = [
        "over", "above", "under", "below", "than", "least", "most", "between", "to", "from", "around", "about", "roughly",
        "approximately", "top", "first", "last", "past", "previous", "next", "biggest", "largest", "and",
    ]
    /// After a number these make it a date or a length of time. Charge words are not here: "20 charges" is an amount unsaid.
    private static let periodUnits: Set<String> = [
        "month", "months", "week", "weeks", "day", "days", "year", "years", "hour", "hours", "minute", "minutes", "time", "times",
        "visit", "visits", "percent", "pm", "am",
    ]

    /// Whether the question has a number that no date, year, count, period, name, percent or limit used: one that,
    /// if the form carried an amount and the words gave none, was probably the amount.
    static func hasUnusedNumber(_ question: String, names: [String] = []) -> Bool {
        let tokens = QuestionTokens.split(question)
        let inside = tokensInside(names, tokens)
        let months = Set(QuestionPeriod.monthTokens(tokens).map(\.index))
        for (index, token) in tokens.enumerated() {
            let isNumberWord = !token.isNumber && token.text != "one" && (unitWords[token.text] != nil || tensWords[token.text] != nil)
            guard token.isNumber || isNumberWord, !inside.contains(index) else { continue }
            if token.isNumber, token.slashDate != nil || token.isOrdinal || token.beforePercent || numberValue(token) == nil { continue }
            if token.yearNumber != nil { continue }
            if months.contains(index - 1) || months.contains(index + 1) { continue }
            if index >= 1, numberLeaders.contains(tokens[index - 1].text) { continue }
            if index + 1 < tokens.count, periodUnits.contains(tokens[index + 1].text) { continue }
            return true
        }
        return false
    }
}
