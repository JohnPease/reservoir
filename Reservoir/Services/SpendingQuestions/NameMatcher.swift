import Foundation

/// Matches the text the model pulled out of a question ("whole foods", "eating out", "my chase
/// card") to the real merchant, category and account names in the data. `MerchantMatcher` is
/// exact-only by design (it picks a rule type), so questions get their own matcher: a spoken name
/// is rarely spelled like the bank's.
enum NameMatcher {
    /// How the best match was found, strongest first. Only the strongest tier with any match counts.
    enum Kind: String, CaseIterable, Comparable, Sendable {
        case exact, prefix, contains, respelled, synonym, fuzzy

        private var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
        static func < (lhs: Kind, rhs: Kind) -> Bool { lhs.rank < rhs.rank }
    }

    struct Match<Value: Hashable & Sendable>: Hashable, Sendable {
        var value: Value
        var name: String
    }

    struct Matches<Value: Hashable & Sendable>: Sendable {
        var matches: [Match<Value>]
        var kind: Kind
    }

    /// Spoken words for categories mapped to the label Plaid would use. Tried only when the
    /// words themselves match nothing.
    static let synonyms: [String: [String]] = [
        "grocery": ["groceries"], "groceries": ["grocery"], "food": ["food and drink"],
        "restaurants": ["restaurant"], "eating out": ["restaurant"], "dining": ["restaurant"],
        "dining out": ["restaurant"], "dinner out": ["restaurant"], "take out": ["restaurant", "fast food"],
        "gas": ["gas", "fuel"], "gasoline": ["gas"], "fuel": ["gas"], "petrol": ["gas"],
        "rent": ["rent"], "mortgage": ["rent"], "coffee": ["coffee"], "cafes": ["coffee"], "bills": ["rent and utilities"],
    ]

    /// Fuzzy matching ignores names shorter than this: two edits would match almost anything.
    static let minimumFuzzyLength = 5
    /// Containment ignores texts shorter than this ("a", "of").
    static let minimumContainsLength = 3
    static let maximumEditDistance = 2
    /// The respelled tier ignores names shorter than this many letters.
    static let minimumRespelledLength = 4

    /// The strongest matches for `text` among `candidates` (name, value), or nil when none match.
    /// Every candidate at the winning tier is returned, so "amazon" finds both "Amazon" and
    /// "Amazon Prime" unless one is spelled exactly like the text.
    static func match<Value: Hashable & Sendable>(
        _ text: String, in candidates: [(name: String, value: Value)], useSynonyms: Bool = false
    ) -> Matches<Value>? {
        let query = normalized(text)
        guard !query.isEmpty else { return nil }
        let prepared = candidates.map { (normalized: normalized($0.name), match: Match(value: $0.value, name: $0.name)) }
            .filter { !$0.normalized.isEmpty }

        for kind in [Kind.exact, .prefix, .contains] {
            let found = prepared.filter { matches(kind, query: query, candidate: $0.normalized) }.map(\.match)
            if !found.isEmpty { return Matches(matches: unique(found), kind: kind) }
        }
        if letterCount(text) >= minimumRespelledLength {
            let spelled = respelled(query)
            let found = prepared.filter { respelled($0.normalized) == spelled }.map(\.match)
            if !found.isEmpty { return Matches(matches: unique(found), kind: .respelled) }
        }
        if useSynonyms {
            for alias in synonyms[query] ?? [] where alias != query {
                for kind in [Kind.exact, .prefix, .contains] {
                    let found = prepared.filter { matches(kind, query: alias, candidate: $0.normalized) }.map(\.match)
                    if !found.isEmpty { return Matches(matches: unique(found), kind: .synonym) }
                }
            }
        }
        guard query.count >= minimumFuzzyLength else { return nil }
        let near = prepared.filter {
            $0.normalized.count >= minimumFuzzyLength && editDistance(query, $0.normalized) <= maximumEditDistance
        }
        guard !near.isEmpty else { return nil }
        let best = near.map { editDistance(query, $0.normalized) }.min() ?? 0
        return Matches(
            matches: unique(near.filter { editDistance(query, $0.normalized) == best }.map(\.match)),
            kind: .fuzzy
        )
    }

    /// Lower case with apostrophes dropped and other punctuation turned into spaces (so "Trader
    /// Joe's" and "trader joes" agree), spaces collapsed.
    static func normalized(_ text: String) -> String {
        let cleaned = text.lowercased().unicodeScalars
            .filter { $0 != "'" && $0 != "\u{2019}" }
            .map { scalar -> Character in CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " " }
        return String(cleaned)
            .split(whereSeparator: { $0 == " " })
            .joined(separator: " ")
    }

    /// Whether `asked` says more than `name`: it contains the whole name and something besides ("uber
    /// eats" against "Uber").
    static func isBroader(_ asked: String, than name: String) -> Bool {
        let query = normalized(asked), candidate = normalized(name)
        return query != candidate && !candidate.isEmpty && query.contains(candidate)
    }

    /// The letters and digits of `text`, not counting spaces.
    static func letterCount(_ text: String) -> Int {
        normalized(text).filter { $0 != " " }.count
    }

    /// How a name is said and how it is written meet: number words become digits, "and" and "&" go,
    /// and the spaces go, so "seven eleven" and "7-Eleven" are both "711" and "door dash" is "doordash".
    static func respelled(_ text: String) -> String {
        normalized(text).split(separator: " ").compactMap { word -> String? in
            let word = String(word)
            if word == "and" { return nil }
            return QuestionGrounding.numberWords[word].map(String.init) ?? word
        }.joined()
    }

    /// Levenshtein distance between two strings.
    static func editDistance(_ a: String, _ b: String) -> Int {
        let lhs = Array(a), rhs = Array(b)
        if lhs.isEmpty { return rhs.count }
        if rhs.isEmpty { return lhs.count }
        var previous = Array(0...rhs.count)
        for (i, left) in lhs.enumerated() {
            var current = [i + 1]
            for (j, right) in rhs.enumerated() {
                current.append(min(previous[j + 1] + 1, current[j] + 1, previous[j] + (left == right ? 0 : 1)))
            }
            previous = current
        }
        return previous[rhs.count]
    }

    private static func matches(_ kind: Kind, query: String, candidate: String) -> Bool {
        switch kind {
        case .exact: candidate == query
        case .prefix: candidate.hasPrefix(query) && candidate != query
        case .contains:
            query.count >= minimumContainsLength
                && (candidate.contains(query) || (candidate.count >= minimumContainsLength + 1 && query.contains(candidate)))
        case .respelled, .synonym, .fuzzy: false
        }
    }

    private static func unique<Value>(_ matches: [Match<Value>]) -> [Match<Value>] {
        var seen = Set<Match<Value>>()
        return matches.filter { seen.insert($0).inserted }
    }
}
