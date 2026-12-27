import Foundation

/// Reads the money a question states ("$84", "84 dollars", "fifty bucks", "over 50", "between $20
/// and $40") and where it sits: over is a minimum, under a maximum, between both, anything else
/// "about". The figures come from the words alone and replace whatever the model wrote, so a date's
/// digits can never become an amount. An amount that cannot be placed ("over a couple hundred", two
/// amounts and no way to tell which is which) is `unclear`, never guessed.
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

    private static let moneyUnits: Set<String> = ["dollars", "dollar", "bucks", "buck", "usd"]
    /// After a bare number these make it a count, a length of time or a share, not money.
    private static let notMoneyUnits: Set<String> = [
        "month", "months", "week", "weeks", "day", "days", "year", "years", "hour", "hours", "minute", "minutes",
        "time", "times", "visit", "visits", "purchase", "purchases", "transaction", "transactions", "charge", "charges",
        "payment", "payments", "percent", "item", "items", "trip", "trips", "order", "orders",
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

    static func read(_ question: String) -> Reading {
        let tokens = QuestionTokens.split(question)
        var mentions: [Mention] = []
        var unclear = false
        var index = 0
        while index < tokens.count {
            let start = index
            let (limit, afterLimit) = limitWord(tokens, at: index)
            if let limit {
                switch bareAmount(tokens, from: afterLimit) {
                case .found(let value, let end):
                    index = end
                    if limit == .between {
                        if let second = secondOfRange(tokens, after: end) {
                            // "between $20 and $40", "from $20 to $40": the lower is the minimum, the higher the maximum.
                            mentions.append(Mention(value: Swift.min(value, second.value), role: .min))
                            mentions.append(Mention(value: Swift.max(value, second.value), role: .max))
                            index = second.end
                        } else if tokens[start].text == "between" {
                            unclear = true
                        } else {
                            mentions.append(Mention(value: value, role: .about))
                        }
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
    private static func secondOfRange(_ tokens: [QuestionToken], after end: Int) -> (value: Double, end: Int)? {
        guard tokens.indices.contains(end), ["and", "to"].contains(tokens[end].text) else { return nil }
        var start = end + 1
        while start < tokens.count, fillers.contains(tokens[start].text) { start += 1 }
        guard case .found(let value, let next) = bareAmount(tokens, from: start) else { return nil }
        return (value, next)
    }

    // MARK: - Amounts

    private enum Found {
        case found(Double, end: Int)
        case unclear
        case none
    }

    /// An amount directly after a limit word: "$50", "50 dollars", "fifty", "50", "1.5k"; never a number with a
    /// unit that makes it a count or a length of time ("6 months", "3 times", "20%").
    private static func bareAmount(_ tokens: [QuestionToken], from start: Int) -> Found {
        guard tokens.indices.contains(start) else { return .none }
        if let money = statedAmount(tokens, at: start) { return .found(money.value, end: money.end) }
        let token = tokens[start]
        if token.isNumber, let value = numberValue(token) {
            if token.beforePercent { return .none }
            if tokens.indices.contains(start + 1), notMoneyUnits.contains(tokens[start + 1].text) { return .none }
            return .found(value, end: start + 1)
        }
        if let parsed = numberWords(tokens, from: start) {
            if tokens.indices.contains(parsed.end), notMoneyUnits.contains(tokens[parsed.end].text) { return .none }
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
}
