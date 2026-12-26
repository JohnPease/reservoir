import XCTest
@testable import Reservoir

final class NameMatcherTests: XCTestCase {
    private let merchants: [(name: String, value: String)] = [
        ("Whole Foods", "whole foods"), ("Whole Foods Market", "whole foods market"), ("Starbucks", "starbucks"),
        ("Amazon", "amazon"), ("Amazon Prime", "amazon prime"), ("Trader Joe's", "trader joe's"), ("Netflix", "netflix"),
    ]

    private func names(_ result: NameMatcher.Matches<String>?) -> [String] { result?.matches.map(\.name) ?? [] }

    func test_exactMatchIgnoresCase() {
        let result = NameMatcher.match("STARBUCKS", in: merchants)
        XCTAssertEqual(names(result), ["Starbucks"])
        XCTAssertEqual(result?.kind, .exact)
    }

    func test_exactBeatsLongerNamesThatContainIt() {
        let result = NameMatcher.match("amazon", in: merchants)
        XCTAssertEqual(names(result), ["Amazon"])
        XCTAssertEqual(result?.kind, .exact)
    }

    func test_prefixFindsEveryNameThatStartsWithIt() {
        let result = NameMatcher.match("whole", in: merchants)
        XCTAssertEqual(Set(names(result)), ["Whole Foods", "Whole Foods Market"])
        XCTAssertEqual(result?.kind, .prefix)
    }

    func test_containmentFindsANameInsideTheCandidateOrTheOtherWayRound() {
        let inside = NameMatcher.match("foods market", in: merchants)
        XCTAssertEqual(names(inside), ["Whole Foods Market"])
        XCTAssertEqual(inside?.kind, .contains)
        let outside = NameMatcher.match("my netflix subscription", in: merchants)
        XCTAssertEqual(names(outside), ["Netflix"])
        XCTAssertEqual(outside?.kind, .contains)
    }

    func test_punctuationDoesNotMatter() {
        XCTAssertEqual(names(NameMatcher.match("trader joes", in: merchants)), ["Trader Joe's"])
        XCTAssertEqual(NameMatcher.match("trader joes", in: merchants)?.kind, .exact)
    }

    func test_aSmallTypoIsMatchedFuzzily() {
        let result = NameMatcher.match("Starbuks", in: merchants)
        XCTAssertEqual(names(result), ["Starbucks"])
        XCTAssertEqual(result?.kind, .fuzzy)
        XCTAssertEqual(names(NameMatcher.match("netflx", in: merchants)), ["Netflix"])
    }

    func test_fuzzyKeepsOnlyTheClosestCandidates() {
        let candidates: [(name: String, value: String)] = [("Shells", "a"), ("Shelby", "b"), ("Shalom", "c")]
        // "shelly" is one edit from "shells" and "shelby"; "shalom" is further away.
        let result = NameMatcher.match("shelly", in: candidates)
        XCTAssertEqual(result?.kind, .fuzzy)
        XCTAssertEqual(Set(names(result)), ["Shells", "Shelby"])
        // "shellz" is one edit from "shells" only.
        XCTAssertEqual(names(NameMatcher.match("shellz", in: candidates)), ["Shells"])
    }

    func test_shortTextsAreNeverFuzzyMatched() {
        XCTAssertNil(NameMatcher.match("gax", in: [(name: "Gas", value: 1)]))
        XCTAssertNil(NameMatcher.match("gass", in: [(name: "Gasp", value: 1)]), "four letters is still too short to guess")
    }

    func test_tooDistantNamesDoNotMatch() {
        XCTAssertNil(NameMatcher.match("Zzyzx", in: merchants))
        XCTAssertNil(NameMatcher.match("", in: merchants))
        XCTAssertNil(NameMatcher.match("   ", in: merchants))
    }

    func test_synonymsAreUsedOnlyWhenAskedAndOnlyAfterTheWordsThemselvesFail() {
        let categories: [(name: String, value: String)] = [("Restaurant", "r"), ("Groceries", "g"), ("Gas", "gas"), ("Gas and electricity", "ge")]
        let dining = NameMatcher.match("dining out", in: categories, useSynonyms: true)
        XCTAssertEqual(names(dining), ["Restaurant"])
        XCTAssertEqual(dining?.kind, .synonym)
        XCTAssertNil(NameMatcher.match("dining out", in: categories, useSynonyms: false))
        XCTAssertEqual(names(NameMatcher.match("grocery", in: categories, useSynonyms: true)), ["Groceries"])
        let gas = NameMatcher.match("gas", in: categories, useSynonyms: true)
        XCTAssertEqual(names(gas), ["Gas"], "the exact name wins over its longer cousin")
        XCTAssertEqual(gas?.kind, .exact)
        XCTAssertEqual(names(NameMatcher.match("fuel", in: categories, useSynonyms: true)), ["Gas"])
    }

    func test_duplicateNamesAreReportedOnce() {
        let result = NameMatcher.match("amazon", in: [("Amazon", "a"), ("Amazon", "a")])
        XCTAssertEqual(result?.matches.count, 1)
    }

    func test_kindsAreOrderedStrongestFirst() {
        XCTAssertLessThan(NameMatcher.Kind.exact, .prefix)
        XCTAssertLessThan(NameMatcher.Kind.contains, .fuzzy)
    }

    func test_editDistance() {
        XCTAssertEqual(NameMatcher.editDistance("kitten", "sitting"), 3)
        XCTAssertEqual(NameMatcher.editDistance("", "abc"), 3)
        XCTAssertEqual(NameMatcher.editDistance("abc", ""), 3)
        XCTAssertEqual(NameMatcher.editDistance("same", "same"), 0)
    }

    func test_normalizedLowercasesAndStripsPunctuation() {
        XCTAssertEqual(NameMatcher.normalized("  Trader  Joe's! "), "trader joes")
    }
}
