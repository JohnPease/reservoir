import Foundation

/// Ties the names in a question to its words. The model may drop a store the question names, or
/// write one the question only half says; both would answer for the wrong spending. This reads the
/// words after "at", "from", "on", "for", "with" and "to" (the place a name sits) and the ways a
/// spoken name differs from a written one ("seven eleven", "door dash"), so a name that is stated
/// is looked up, and an unknown one is refused by name rather than answered for everything.
enum QuestionNames {
    /// The intents a name slot applies to: the ones that filter spending by a name.
    static let slotIntents: Set<RawQuery.Intent> = [.total, .breakdown, .compare, .transactions, .lastPurchase]

    private static let slotPrepositions: Set<String> = ["at", "from", "on", "for", "with", "to"]
    private static let slotDeterminers: Set<String> = ["my", "the", "a", "an"]
    /// Words after a number word that make it an amount or a count, so it is not part of a name.
    private static let numberUnits: Set<String> = [
        "dollars", "dollar", "bucks", "buck", "cents", "times", "time", "days", "day", "weeks", "week", "months", "month",
        "years", "year", "hours", "minutes", "percent", "purchases", "transactions", "charges", "payments", "cards",
        "accounts", "things", "items", "trips", "visits", "categories", "merchants", "stores", "places",
    ]

    /// Words a question uses around the names in it: time, people, spending and grammar. A name is
    /// what is left, so a word in this list is never read as one. Months, weekdays and numerals are
    /// handled apart.
    private static let ordinary: Set<String> = Set("""
        i me my mine we us our ours you your yours it its they them their he she him her this that these those there here
        what which who whom whose when where why how whats thats the a an all any some every each both either neither none no
        one more most less least much many few several couple lot lots bunch other another same such
        is are was were be been being am do does did doing done have has had having can could will would should shall may might
        must get gets got go goes going went gone make makes made making take takes took taken buy buys bought pay pays paid
        spend spends spent spending cost costs costing show shows list lists tell see look looks use uses used using put come
        came give gave eat ate drink find found compare compared comparing change changed changing stay stayed leave left
        track happen happened happening know think want need try add set run call say said mean means meant
        and or but so if than then as of in on at by for with to from into onto over under about around between during since
        until till through after before above below up down out off per via vs versus
        today tomorrow yesterday tonight now currently recently lately week weeks month months year years day days weekend
        weekends weekday weekdays morning afternoon evening night hour hours minute minutes ago last past next previous current
        ongoing early late start end beginning middle half halves first second third fourth fifth quarter mid daily weekly
        monthly yearly annually ytd date far already yet still ever never often always usually normally typically
        expense expenses money total totals purchase purchases transaction transactions charge charges payment payments bill
        bills budget budgets average avg typical amount amounts figure figures sum balance activity stuff things thing items
        item overall whole entire remaining available extra everything anything something nothing else
        card cards account accounts credit debit bank banks
        big bigger biggest large larger largest small smaller smallest top high higher highest low lower lowest cheap cheapest
        expensive priciest pricey very really pretty quite just only also even too not yes okay ok please thanks maybe
        recurring fixed variable everyday discretionary subscription subscriptions pending manual manually hand
        category categories merchant merchants store stores shop shops place places spot spots vendor vendors kind type sort way
        dollars dollar bucks buck cents usd hundred thousand grand
        order orders trip trips visit visits time times statement statements cycle period balance paycheck income salary
        """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

    /// An ordinary word, unless it is capitalised: after "at" or "from", "Whole Foods" and "Uber Eats" are
    /// names even though "whole" and "eats" are ordinary words. Months and weekdays are always ordinary.
    /// Whether the word is an ordinary one (time, spending, grammar) rather than part of a name.
    static func isOrdinaryWord(_ token: QuestionToken) -> Bool { isOrdinary(token) }

    private static func isOrdinary(_ token: QuestionToken) -> Bool {
        let word = token.stem
        if ordinary.contains(word), !token.isCapitalised || word == "i" { return true }
        return QuestionPeriod.weekdays[word] != nil
            || QuestionGrounding.months.contains { $0.names.contains(word) && !QuestionGrounding.ambiguousMonths.contains($0.names[0]) }
    }

    // MARK: - Slots

    /// A name the question states, with where its words sit.
    struct Stated: Equatable {
        var text: String
        var range: Range<Int>
        /// Joined to another name ("Starbucks and Uber", "and at Uber").
        var isJoined: Bool
        /// After "with my" or "on my".
        var afterMy: Bool
    }

    private static let joiners: Set<String> = ["and", "or", "&", "versus", "vs"]

    /// The names the question puts after at / from / on / for / with / to (and "my", "the" or "a"):
    /// the words up to the next ordinary word, number or amount. After a name, "and", "or" or a comma
    /// followed directly by another name starts another ("at Starbucks and Uber"). Empty when each of
    /// those is followed by something ordinary ("on Tuesday", "for last month", "to date").
    static func slots(in question: String) -> [String] {
        stated(in: QuestionTokens.split(question)).map(\.text)
    }

    private static func stated(in tokens: [QuestionToken]) -> [Stated] {
        var found: [Stated] = []
        for (index, token) in tokens.enumerated() where slotPrepositions.contains(token.text) {
            var start = index + 1
            while tokens.indices.contains(start), slotDeterminers.contains(tokens[start].text) { start += 1 }
            let afterMy = ["with", "on"].contains(token.text) && start > index + 1 && tokens[index + 1].text == "my"
            // "and at Uber", "and on gas": a name with a preposition of its own, joined to the one before.
            var joined = index >= 1 && ["and", "or"].contains(tokens[index - 1].text)
            var words = run(tokens, from: start)
            var cursor = start + words.count
            while !words.isEmpty {
                found.append(Stated(
                    text: words.map(\.original).joined(separator: " "), range: cursor - words.count..<cursor, isJoined: joined, afterMy: afterMy
                ))
                joined = true
                var next = cursor
                let joiner = tokens.indices.contains(next) && ["and", "or", "versus", "vs"].contains(tokens[next].text)
                if joiner { next += 1 }
                guard joiner || (tokens.indices.contains(next) && tokens[next].afterComma) else { break }
                while tokens.indices.contains(next), slotDeterminers.contains(tokens[next].text) { next += 1 }
                words = run(tokens, from: next)
                cursor = next + words.count
            }
        }
        return found
    }

    /// Where `name` sits in the question's words, as spoken or written: its words in a row, or the same
    /// letters run together ("seven eleven" for "7-Eleven").
    private static func locate(_ name: String, in tokens: [QuestionToken]) -> Range<Int>? {
        let wanted = NameMatcher.normalized(name).split(separator: " ").map(String.init)
        guard !wanted.isEmpty else { return nil }
        for start in tokens.indices where start + wanted.count <= tokens.count {
            if wanted.indices.allSatisfy({ wordsAgree(tokens[start + $0].text, wanted[$0]) }) {
                return start..<start + wanted.count
            }
        }
        let target = NameMatcher.respelled(name)
        guard !target.isEmpty else { return nil }
        for start in tokens.indices {
            var joined = ""
            for end in start..<tokens.count {
                joined += NameMatcher.respelled(tokens[end].text)
                if joined == target { return start..<end + 1 }
                if joined.count >= target.count { break }
            }
        }
        return nil
    }

    /// The names joined, without a preposition, to a name the form holds: a run of name words directly before
    /// or after it, joined by and / or / & / versus / vs or a comma ("Starbucks and Uber", "Uber and Starbucks",
    /// three in a row). The words of a grounded name itself ("Barnes and Noble") stay part of it.
    private static func joinedToGrounded(_ grounded: [String], in tokens: [QuestionToken]) -> [Stated] {
        var found: [Stated] = []
        for name in grounded {
            guard let range = locate(name, in: tokens) else { continue }
            var cursor = range.upperBound
            while true {
                var next = cursor
                let joiner = tokens.indices.contains(next) && joiners.contains(tokens[next].text)
                if joiner { next += 1 }
                guard joiner || (tokens.indices.contains(next) && tokens[next].afterComma) else { break }
                while tokens.indices.contains(next), slotDeterminers.contains(tokens[next].text) || ["at", "on"].contains(tokens[next].text) { next += 1 }
                let words = run(tokens, from: next)
                guard !words.isEmpty else { break }
                found.append(Stated(
                    text: words.map(\.original).joined(separator: " "), range: next..<next + words.count, isJoined: true, afterMy: false
                ))
                cursor = next + words.count
            }
            // Before it: "Uber and Starbucks", "Uber, Starbucks", and further back the same way.
            var lower = range.lowerBound
            while true {
                var end = lower - 1
                let joinerBefore = tokens.indices.contains(end) && joiners.contains(tokens[end].text)
                guard joinerBefore || (tokens.indices.contains(lower) && tokens[lower].afterComma) else { break }
                if joinerBefore { end -= 1 }
                var words: [QuestionToken] = []
                var first = end + 1
                var index = end
                while tokens.indices.contains(index), !tokens[index].isNumber, !isOrdinary(tokens[index]), tokens[index].text != "&" {
                    words.insert(tokens[index], at: 0)
                    first = index
                    if tokens[index].afterComma { break }
                    index -= 1
                }
                guard !words.isEmpty else { break }
                found.append(Stated(
                    text: words.map(\.original).joined(separator: " "), range: first..<first + words.count, isJoined: true, afterMy: false
                ))
                lower = first
            }
        }
        return found
    }

    /// The indices of the question's words that sit inside a name slot or a grounded name: "save" in "at Save Mart" is a
    /// store, not a wish to save.
    static func nameWordIndices(in tokens: [QuestionToken], grounded: [String]) -> Set<Int> {
        var inside = Set<Int>()
        for slot in stated(in: tokens) { inside.formUnion(slot.range) }
        for name in grounded { if let range = locate(name, in: tokens) { inside.formUnion(range) } }
        return inside
    }

    /// The first name slot, or nil.
    static func slot(in question: String) -> String? { slots(in: question).first }

    /// The consecutive name words from `start`: not ordinary, not a number, and not a number word
    /// that is part of an amount or count ("fifty dollars").
    private static func run(_ tokens: [QuestionToken], from start: Int) -> [QuestionToken] {
        var words: [QuestionToken] = []
        var index = start
        // A name that starts with a digit: "5 Guys", "7-Eleven" (the word after it is capitalised, unlike "3 coffees").
        if tokens.indices.contains(index + 1), startsAName(tokens[index], followedBy: tokens[index + 1]) {
            words.append(tokens[index])
            index += 1
        }
        while tokens.indices.contains(index) {
            let token = tokens[index]
            if token.isNumber || isOrdinary(token) { break }
            // A comma between two name words separates two names ("Starbucks, Uber").
            if !words.isEmpty, token.afterComma { break }
            if QuestionGrounding.numberWords[token.text] != nil, endsAnAmount(tokens, from: index) { break }
            words.append(token)
            index += 1
        }
        return words
    }

    private static func startsAName(_ number: QuestionToken, followedBy word: QuestionToken) -> Bool {
        number.isNumber && number.text.allSatisfy(\.isNumber) && !number.afterDollar && !number.beforePercent
            && !word.isNumber && word.isCapitalised && !isOrdinary(word) && !numberUnits.contains(word.text)
    }

    /// Whether the number words from `index` are followed by a unit ("fifty dollars", "two weeks").
    private static func endsAnAmount(_ tokens: [QuestionToken], from index: Int) -> Bool {
        var next = index
        while tokens.indices.contains(next), QuestionGrounding.numberWords[tokens[next].text] != nil
            || ["hundred", "thousand", "and"].contains(tokens[next].text) { next += 1 }
        return tokens.indices.contains(next) && numberUnits.contains(tokens[next].text)
    }

    /// The name a budget question puts on the budget: "budget for groceries", "left for gas", "my grocery
    /// budget". Looked up in the data by the validator, and ignored when it matches nothing ("my monthly
    /// budget", "budget for the month").
    static func budgetSubject(in question: String) -> String? {
        let tokens = QuestionTokens.split(question)
        for (index, token) in tokens.enumerated() {
            let isBudget = ["budget", "budgets"].contains(token.text)
            let isLeft = token.text == "left"
            guard isBudget || isLeft else { continue }
            if tokens.indices.contains(index + 1), ["for", "on", "in"].contains(tokens[index + 1].text) {
                var start = index + 2
                while tokens.indices.contains(start), slotDeterminers.contains(tokens[start].text) { start += 1 }
                let words = run(tokens, from: start)
                if !words.isEmpty { return words.map(\.original).joined(separator: " ") }
            }
            if isBudget {
                var words: [QuestionToken] = []
                var before = index - 1
                while tokens.indices.contains(before), !tokens[before].isNumber, !isOrdinary(tokens[before]) {
                    words.insert(tokens[before], at: 0)
                    before -= 1
                }
                if !words.isEmpty { return words.map(\.original).joined(separator: " ") }
            }
        }
        return nil
    }

    /// Ties the names the question states to the form. A merchant that is only the start of a slot ("Uber"
    /// in "at Uber Eats") becomes the whole slot. A name no grounded name covers is one the model left out:
    /// with no name grounded the first becomes the merchant (the validator tries the other kinds, so an
    /// unknown one is refused by name instead of answered as all spending), and every other goes in
    /// `otherNames` for the validator to look up and add. Names are found after a preposition ("groceries at
    /// Whole Foods", "Starbucks with my Chase") and by being joined to a name the form holds ("Starbucks and
    /// Uber", "food and rent"), which is how a name is said with no preposition of its own.
    static func fillSlot(of raw: inout RawQuery, question: String) {
        guard slotIntents.contains(raw.intent) else { return }
        let tokens = QuestionTokens.split(question)
        var found = stated(in: tokens)
        if let merchant = raw.merchantText {
            let start = NameMatcher.normalized(merchant)
            if let longer = found.first(where: { NameMatcher.normalized($0.text).hasPrefix(start + " ") }) { raw.merchantText = longer.text }
        }
        var grounded = [raw.merchantText, raw.categoryText, raw.accountText].compactMap { $0 }
        found += joinedToGrounded(grounded, in: tokens)
        found.sort { $0.range.lowerBound < $1.range.lowerBound }
        var unaccounted: [Stated] = []
        for name in found where !grounded.contains(where: { mentions(name.text, $0) || mentions($0, name.text) }) {
            if !unaccounted.contains(where: { NameMatcher.normalized($0.text) == NameMatcher.normalized(name.text) }) { unaccounted.append(name) }
        }
        if grounded.isEmpty, let first = unaccounted.first, !first.afterMy {
            raw.merchantText = first.text
            unaccounted.removeFirst()
            grounded = [first.text]
            // Joined to that first name: "Starbucks and Uber" with nothing grounded.
            for joinedName in joinedToGrounded(grounded, in: tokens) where !unaccounted.contains(where: {
                NameMatcher.normalized($0.text) == NameMatcher.normalized(joinedName.text)
            }) { unaccounted.append(joinedName) }
            unaccounted.sort { $0.range.lowerBound < $1.range.lowerBound }
        }
        raw.otherNames = unaccounted.map { RawQuery.OtherName($0.text, isJoined: $0.isJoined, afterMy: $0.afterMy) }
    }

    // MARK: - Is the name in the question?

    /// Whether every word of `name` is in `question`, ignoring case, apostrophes and punctuation.
    /// Words also match when one starts the other ("restaurant" and "restaurants", "eat" and
    /// "eating") or share five letters ("groceries" and "grocery").
    static func wordsMatch(_ question: String, _ name: String) -> Bool {
        let words = NameMatcher.normalized(question).split(separator: " ").map(String.init)
        let wanted = NameMatcher.normalized(name).split(separator: " ").map(String.init)
        guard !wanted.isEmpty else { return false }
        return wanted.allSatisfy { target in words.contains { wordsAgree($0, target) } }
    }

    private static func wordsAgree(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let shortest = min(a.count, b.count)
        guard shortest >= 3 else { return false }
        let shared = zip(a, b).prefix { $0 == $1 }.count
        return shared >= min(shortest, 5)
    }

    /// Whether `name` is said in `question`: by its own words, spelled out ("seven eleven" for
    /// "7-Eleven"), run together ("door dash"), a word or two off by a letter or two ("Starbux"), or by
    /// a synonym ("dining" for "restaurants").
    static func mentions(_ question: String, _ name: String) -> Bool {
        wordsMatch(question, name) || respelledAppears(name, in: question) || isNearRun(name, in: question)
            || synonymAppears(name, in: question)
    }

    /// The respelled form of `name` ("7-Eleven" as "711") is the respelled form of some run of the question's words.
    private static func respelledAppears(_ name: String, in question: String) -> Bool {
        let target = NameMatcher.respelled(name)
        guard !target.isEmpty, NameMatcher.letterCount(name) >= NameMatcher.minimumRespelledLength else { return false }
        let words = NameMatcher.normalized(question).split(separator: " ").map(String.init)
        for start in words.indices {
            var joined = ""
            for end in start..<words.count {
                joined += NameMatcher.respelled(words[end])
                if joined == target { return true }
                if joined.count >= target.count { break }
            }
        }
        return false
    }

    /// Some run of as many words as the name is within a letter or two of it: one for 5 to 7 letters, two for 8 or more.
    private static func isNearRun(_ name: String, in question: String) -> Bool {
        let wanted = NameMatcher.normalized(name)
        let letters = NameMatcher.letterCount(name)
        let allowed = letters >= 8 ? 2 : (letters >= 5 ? 1 : 0)
        let size = wanted.split(separator: " ").count
        guard allowed > 0, size > 0 else { return false }
        let words = NameMatcher.normalized(question).split(separator: " ").map(String.init)
        guard words.count >= size else { return false }
        for start in 0...(words.count - size) {
            let run = words[start..<start + size].joined(separator: " ")
            if NameMatcher.editDistance(run, wanted) <= allowed { return true }
        }
        return false
    }

    /// A synonym of the name, either way, is in the question ("dining" for "restaurants").
    private static func synonymAppears(_ name: String, in question: String) -> Bool {
        for (key, aliases) in NameMatcher.synonyms {
            if wordsMatch(question, key), aliases.contains(where: { wordsMatch(name, $0) }) { return true }
            if wordsMatch(name, key), aliases.contains(where: { wordsMatch(question, $0) }) { return true }
        }
        return false
    }
}
