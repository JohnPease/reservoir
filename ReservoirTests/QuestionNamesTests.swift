import XCTest
@testable import Reservoir

final class QuestionNamesTests: XCTestCase {
    private typealias Support = SpendingTestSupport

    // MARK: Spoken and written

    func test_aSpokenNameMeetsItsWrittenForm() {
        XCTAssertEqual(NameMatcher.respelled("seven eleven"), "711")
        XCTAssertEqual(NameMatcher.respelled("7-Eleven"), "711")
        XCTAssertEqual(NameMatcher.respelled("7 Eleven"), "711")
        XCTAssertEqual(NameMatcher.respelled("door dash"), "doordash")
        XCTAssertEqual(NameMatcher.respelled("DoorDash"), "doordash")
        XCTAssertEqual(NameMatcher.respelled("Barnes & Noble"), "barnesnoble")
        XCTAssertEqual(NameMatcher.respelled("barnes and noble"), "barnesnoble")
    }

    func test_theRespelledTierComesAfterContains() throws {
        let candidates = [("7-Eleven", "7e"), ("DoorDash", "dd"), ("Barnes & Noble", "bn"), ("Target", "t")]
        func match(_ text: String) -> NameMatcher.Matches<String>? { NameMatcher.match(text, in: candidates) }
        for (text, name) in [("seven eleven", "7-Eleven"), ("door dash", "DoorDash"), ("barnes and noble", "Barnes & Noble")] {
            let found = try XCTUnwrap(match(text), text)
            XCTAssertEqual(found.kind, .respelled, text)
            XCTAssertEqual(found.matches.map(\.name), [name], text)
        }
        XCTAssertEqual(match("7 eleven")?.kind, .exact)
        XCTAssertEqual(match("tar")?.kind, .prefix)
        XCTAssertNil(match("seven eleventh"), "only the whole of the respelled form")
        XCTAssertNil(match("one"), "fewer than four letters never matches by respelling")
        XCTAssertTrue(NameMatcher.Kind.contains < NameMatcher.Kind.respelled)
        XCTAssertTrue(NameMatcher.Kind.respelled < NameMatcher.Kind.synonym)
    }

    func test_aNameIsInTheQuestionWhenItsRespelledFormIs() {
        XCTAssertTrue(QuestionNames.mentions("How much did I spend at seven eleven?", "7-Eleven"))
        XCTAssertTrue(QuestionNames.mentions("how much at 7 eleven", "7-Eleven"))
        XCTAssertTrue(QuestionNames.mentions("what did I spend at door dash last month", "DoorDash"))
        XCTAssertTrue(QuestionNames.mentions("spending at barnes and noble", "Barnes & Noble"))
        XCTAssertFalse(QuestionNames.mentions("how much at seven", "7-Eleven"))
        XCTAssertFalse(QuestionNames.mentions("how much at eleven", "7-Eleven"))
    }

    func test_aNameAWordOrTwoOffIsStillTheName() {
        XCTAssertTrue(QuestionNames.mentions("how much at Starbux", "Starbucks"), "8 letters, within two")
        XCTAssertTrue(QuestionNames.mentions("how much at Targit", "Target"), "6 letters, within one")
        XCTAssertTrue(QuestionNames.mentions("how much at whole food market", "Whole Foods Market"))
        XCTAssertFalse(QuestionNames.mentions("how much at Tarsus", "Target"), "two off is too many for six letters")
        XCTAssertFalse(QuestionNames.mentions("how much at Aldo", "Aldi"), "four letters must match exactly")
        XCTAssertFalse(QuestionNames.mentions("Apple pie", "Apple Store"))
        XCTAssertFalse(QuestionNames.mentions("an at home night", "at hotel"))
    }

    func test_aSynonymInTheQuestionStandsForTheName() {
        XCTAssertTrue(QuestionNames.mentions("how much did I spend dining last month", "restaurants"))
        XCTAssertTrue(QuestionNames.mentions("how much did I spend eating out", "restaurants"))
        XCTAssertTrue(QuestionNames.mentions("how much on groceries", "grocery"))
        XCTAssertTrue(QuestionNames.mentions("how much on restaurants", "dining"), "the other way round")
        XCTAssertFalse(QuestionNames.mentions("how much on coffee", "restaurants"))
    }

    // MARK: Slots

    func test_theWordsAfterAPrepositionAreTheName() {
        XCTAssertEqual(QuestionNames.slot(in: "How much did I spend at Uber Eats last month?"), "Uber Eats")
        XCTAssertEqual(QuestionNames.slot(in: "What did I spend at the Whole Foods on Main this month?"), "Whole Foods")
        XCTAssertEqual(QuestionNames.slot(in: "how much from my Chase card"), "Chase")
        XCTAssertEqual(QuestionNames.slot(in: "how much for Netflix"), "Netflix")
        XCTAssertEqual(QuestionNames.slot(in: "how much at seven eleven"), "seven eleven")
        XCTAssertEqual(QuestionNames.slot(in: "how much did I spend with Zzyzx Hardware?"), "Zzyzx Hardware")
        XCTAssertEqual(QuestionNames.slot(in: "what did I spend at Barnes & Noble"), "Barnes & Noble")
        XCTAssertEqual(QuestionNames.slots(in: "at Target and on Gas"), ["Target", "Gas"])
        XCTAssertEqual(QuestionNames.slot(in: "How much did I spend at Trader Joe's?"), "Trader Joes")
    }

    func test_ordinaryWordsAndNumbersEndTheName() {
        for question in [
            "on Tuesday", "for last month", "to date", "on December 3rd", "for the month", "for all of last month", "at the end of the month",
            "from yesterday", "with this card", "on the 15th", "to me", "on average", "for the year", "on weekdays", "at 5 pm",
            "on my card", "for everything", "to spend", "for bills", "on $50", "for fifty dollars", "on 3 coffees", "at two times",
            "to last month", "from my bank", "with my cards", "for this week", "in total", "on fixed bills",
        ] {
            XCTAssertNil(QuestionNames.slot(in: "How much did I spend \(question)"), question)
        }
    }

    func test_aNumberWordInANameIsNotAnAmount() {
        XCTAssertEqual(QuestionNames.slot(in: "how much at seven eleven last month"), "seven eleven")
        XCTAssertNil(QuestionNames.slot(in: "how much for two weeks"))
        XCTAssertNil(QuestionNames.slot(in: "how much on fifty dollars"))
        XCTAssertEqual(QuestionNames.slot(in: "how much at three guys"), "three guys")
    }

    func test_anUnknownNameIsLookedUpWhenTheModelDroppedIt() {
        var raw = RawQuery(intent: .total)
        QuestionNames.fillSlot(of: &raw, question: "How much did I spend at Zzyzx Hardware?")
        XCTAssertEqual(raw.merchantText, "Zzyzx Hardware")
        for intent in [RawQuery.Intent.breakdown, .compare, .transactions, .lastPurchase] {
            var other = RawQuery(intent: intent)
            QuestionNames.fillSlot(of: &other, question: "Show me spending at Zzyzx Hardware")
            XCTAssertEqual(other.merchantText, "Zzyzx Hardware", "\(intent)")
        }
        for intent in [RawQuery.Intent.dayPattern, .budget, .unsupported] {
            var other = RawQuery(intent: intent)
            QuestionNames.fillSlot(of: &other, question: "Show me spending at Zzyzx Hardware")
            XCTAssertNil(other.merchantText, "\(intent)")
        }
    }

    func test_aNameTheModelKeptIsNotReplaced() {
        var raw = RawQuery(intent: .total, categoryText: "groceries")
        QuestionNames.fillSlot(of: &raw, question: "How much on groceries at Zzyzx?")
        XCTAssertNil(raw.merchantText, "a name grounded means the slot is not looked up")
        var merchant = RawQuery(intent: .total, merchantText: "Target")
        QuestionNames.fillSlot(of: &merchant, question: "How much at Target?")
        XCTAssertEqual(merchant.merchantText, "Target")
    }

    func test_aMerchantThatIsOnlyTheStartOfTheSlotBecomesTheSlot() {
        var raw = RawQuery(intent: .total, merchantText: "Uber")
        QuestionNames.fillSlot(of: &raw, question: "How much did I spend at Uber Eats last month?")
        XCTAssertEqual(raw.merchantText, "Uber Eats")
        var same = RawQuery(intent: .total, merchantText: "Whole Foods")
        QuestionNames.fillSlot(of: &same, question: "How much at Whole Foods?")
        XCTAssertEqual(same.merchantText, "Whole Foods")
        var other = RawQuery(intent: .total, merchantText: "Target")
        QuestionNames.fillSlot(of: &other, question: "How much at Uber Eats?")
        XCTAssertEqual(other.merchantText, "Target", "only a longer slot that starts with the merchant")
    }

    func test_aNameInventedForAQuestionWithNoSlotIsStillDroppedQuietly() {
        var raw = RawQuery(intent: .total)
        QuestionNames.fillSlot(of: &raw, question: "How much did I spend this month?")
        XCTAssertNil(raw.merchantText)
        if #available(iOS 27.0, *) {
            XCTAssertNil(QuerySpec.name("Starbucks", in: "How much did I spend this month?"))
        }
    }

    func test_theSubjectOfABudgetQuestion() {
        XCTAssertEqual(QuestionNames.budgetSubject(in: "How's my grocery budget looking?"), "grocery")
        XCTAssertEqual(QuestionNames.budgetSubject(in: "What's my budget for Netflix?"), "Netflix")
        XCTAssertEqual(QuestionNames.budgetSubject(in: "How much is left for groceries?"), "groceries")
        XCTAssertNil(QuestionNames.budgetSubject(in: "How much can I spend on gas today?"), "that name is the model's to ground")
        XCTAssertEqual(QuestionNames.budgetSubject(in: "How much is left on Netflix this month?"), "Netflix")
        XCTAssertNil(QuestionNames.budgetSubject(in: "Am I going to overspend this month?"))
        XCTAssertNil(QuestionNames.budgetSubject(in: "How much is left in my budget?"))
        XCTAssertNil(QuestionNames.budgetSubject(in: "Is my monthly budget okay?"))
        XCTAssertNil(QuestionNames.budgetSubject(in: "How's my budget looking?"))
        XCTAssertNil(QuestionNames.budgetSubject(in: "Am I going to go over?"))
        XCTAssertNil(QuestionNames.budgetSubject(in: "How much more can I spend this month?"))
    }
}

// MARK: - Round two: a second name, a name that starts with a digit

extension QuestionNamesTests {
    func test_aNameAfterAnAndAnOrOrACommaIsAnotherSlot() {
        XCTAssertEqual(QuestionNames.slots(in: "How much at Starbucks and Uber this month?"), ["Starbucks", "Uber"])
        XCTAssertEqual(QuestionNames.slots(in: "How much at Starbucks or Uber?"), ["Starbucks", "Uber"])
        XCTAssertEqual(QuestionNames.slots(in: "How much at Starbucks, Uber this month?"), ["Starbucks", "Uber"])
        XCTAssertEqual(QuestionNames.slots(in: "How much at Starbucks, Uber and Shell?"), ["Starbucks", "Uber", "Shell"])
        XCTAssertEqual(QuestionNames.slots(in: "How much on groceries at Whole Foods?"), ["groceries", "Whole Foods"])
        XCTAssertEqual(QuestionNames.slots(in: "How much at Starbucks with my Amex?"), ["Starbucks", "Amex"])
        XCTAssertEqual(QuestionNames.slots(in: "How much from my Chase and my Amex cards?"), ["Chase", "Amex"])
        // An ordinary word after the joiner starts no name.
        XCTAssertEqual(QuestionNames.slots(in: "How much at Target and on Tuesday?"), ["Target"])
        XCTAssertEqual(QuestionNames.slots(in: "How much at Target, last month?"), ["Target"])
        XCTAssertEqual(QuestionNames.slots(in: "How much on food and drink?"), ["food"])
        XCTAssertEqual(QuestionNames.slots(in: "How much at Target and 5 coffees"), ["Target"])
    }

    func test_aNameThatStartsWithADigit() {
        XCTAssertEqual(QuestionNames.slots(in: "Show charges from 7-Eleven this month"), ["7 Eleven"])
        XCTAssertEqual(QuestionNames.slots(in: "Show purchases from 5 Guys"), ["5 Guys"])
        XCTAssertEqual(QuestionNames.slots(in: "How much at 7 Eleven?"), ["7 Eleven"])
        for question in ["How much on 3 coffees?", "How much on 5 dollars?", "How much on the 3rd", "How much on 20 purchases?", "How much for 2 weeks?"] {
            XCTAssertEqual(QuestionNames.slots(in: question), [], question)
        }
    }

    private func filled(_ form: RawQuery, _ question: String) -> RawQuery {
        var raw = form
        QuestionNames.fillSlot(of: &raw, question: question)
        return raw
    }

    func test_aSlotAGroundedNameDoesNotCoverGoesInOtherNames() {
        let both = filled(RawQuery(intent: .total, categoryText: "groceries"), "How much did I spend on groceries at Whole Foods?")
        XCTAssertNil(both.merchantText)
        XCTAssertEqual(both.otherNames, ["Whole Foods"])
        let two = filled(RawQuery(intent: .total, merchantText: "Starbucks"), "How much at Starbucks and Uber?")
        XCTAssertEqual(two.merchantText, "Starbucks")
        XCTAssertEqual(two.otherNames, [RawQuery.OtherName("Uber", isJoined: true)])
        let empty = filled(RawQuery(intent: .total), "How much at Starbucks and Uber?")
        XCTAssertEqual(empty.merchantText, "Starbucks", "an empty form keeps the first name as before")
        XCTAssertEqual(empty.otherNames, [RawQuery.OtherName("Uber", isJoined: true)])
        let covered = filled(RawQuery(intent: .total, merchantText: "Starbucks and Uber"), "How much at Starbucks and Uber?")
        XCTAssertEqual(covered.otherNames, [], "the form's one text covers both")
        let account = filled(RawQuery(intent: .total, merchantText: "Starbucks", accountText: "Chase"), "How much at Starbucks with my Chase card?")
        XCTAssertEqual(account.otherNames, [])
        let synonym = filled(RawQuery(intent: .total, categoryText: "restaurants"), "How much on dining?")
        XCTAssertEqual(synonym.otherNames, [], "a synonym covers its slot")
        let widened = filled(RawQuery(intent: .total, merchantText: "Uber"), "How much at Uber Eats?")
        XCTAssertEqual(widened.merchantText, "Uber Eats")
        XCTAssertEqual(widened.otherNames, [])
        for intent in [RawQuery.Intent.dayPattern, .budget] {
            XCTAssertEqual(filled(RawQuery(intent: intent), "How much at Starbucks and Uber?").otherNames, [], "\(intent)")
        }
    }

    func test_aTokenKnowsAComma() {
        let tokens = QuestionTokens.split("at Starbucks, Uber and 1,500 dollars")
        XCTAssertEqual(tokens.map(\.afterComma), [false, false, true, false, false, false])
        XCTAssertEqual(tokens[4].text, "1,500")
    }
}

// MARK: - Round three: names joined to a name the form holds

extension QuestionNamesTests {
    private func names(_ form: RawQuery, _ question: String) -> [RawQuery.OtherName] {
        var raw = form
        QuestionNames.fillSlot(of: &raw, question: question)
        return raw.otherNames
    }

    func test_aNameJoinedWithNoPreposition() {
        let uber = [RawQuery.OtherName("Uber", isJoined: true)]
        XCTAssertEqual(names(RawQuery(intent: .total, merchantText: "Starbucks"), "How much Starbucks and Uber did I buy this month?"), uber)
        XCTAssertEqual(names(RawQuery(intent: .total, merchantText: "Starbucks"), "How much Uber and Starbucks did I buy this month?"), uber)
        XCTAssertEqual(names(RawQuery(intent: .total, merchantText: "Starbucks"), "How much Starbucks or Uber did I buy this month?"), uber)
        XCTAssertEqual(names(RawQuery(intent: .total, merchantText: "Starbucks"), "How much Starbucks & Uber did I buy?"), uber)
        XCTAssertEqual(names(RawQuery(intent: .total, merchantText: "Starbucks"), "Starbucks versus Uber this month"), uber)
        XCTAssertEqual(names(RawQuery(intent: .total, merchantText: "Starbucks"), "How much Starbucks, Uber and Shell?").map(\.text), ["Uber", "Shell"])
        XCTAssertEqual(names(RawQuery(intent: .total, merchantText: "Shell"), "How much Starbucks, Uber and Shell?").map(\.text).sorted(), ["Starbucks", "Uber"])
        XCTAssertEqual(names(RawQuery(intent: .total, categoryText: "food"), "How much on food and rent last month?"), [RawQuery.OtherName("rent", isJoined: true)])
        XCTAssertEqual(names(RawQuery(intent: .total, categoryText: "groceries"), "How much on groceries and at Uber?"), [RawQuery.OtherName("Uber", isJoined: true)])
        XCTAssertEqual(names(RawQuery(intent: .total, categoryText: "groceries"), "How much on groceries and on gas?"), [RawQuery.OtherName("gas", isJoined: true)])
    }

    func test_aNameWithTheJoinerInItStaysOne() {
        XCTAssertEqual(names(RawQuery(intent: .total, merchantText: "Barnes and Noble"), "How much at Barnes and Noble?"), [])
        XCTAssertEqual(names(RawQuery(intent: .total, merchantText: "Barnes & Noble"), "How much at Barnes and Noble?"), [])
        XCTAssertEqual(names(RawQuery(intent: .total, categoryText: "food and drink"), "How much on food and drink?"), [])
        XCTAssertEqual(names(RawQuery(intent: .total, merchantText: "Whole Foods"), "What did I buy at Whole Foods and when?"), [])
        XCTAssertEqual(names(RawQuery(intent: .total, merchantText: "Target"), "How much at Target and on Tuesday?"), [])
        XCTAssertEqual(names(RawQuery(intent: .total, merchantText: "Target"), "How much at Target, last month?"), [])
    }

    func test_aNameAfterMyIsMarked() {
        XCTAssertEqual(names(RawQuery(intent: .total, merchantText: "Starbucks"), "How much at Starbucks with my Amex?"), [RawQuery.OtherName("Amex", afterMy: true)])
        XCTAssertEqual(names(RawQuery(intent: .total), "How much at Starbucks on my Amex?").map(\.afterMy), [true])
        XCTAssertEqual(names(RawQuery(intent: .total, merchantText: "Starbucks"), "How much at Starbucks with Amex?").map(\.afterMy), [false])
        var alone = RawQuery(intent: .total)
        QuestionNames.fillSlot(of: &alone, question: "How much with my Amex?")
        XCTAssertNil(alone.merchantText, "a name after \"my\" is not taken for a merchant")
        XCTAssertEqual(alone.otherNames, [RawQuery.OtherName("Amex", afterMy: true)])
    }

    func test_wordsInANameAreNotWords() {
        let tokens = QuestionTokens.split("What did I earn at Save Mart?")
        let inside = QuestionNames.nameWordIndices(in: tokens, grounded: [])
        XCTAssertTrue(inside.contains(5) && inside.contains(6))
        XCTAssertFalse(inside.contains(3))
        XCTAssertTrue(QuestionNames.nameWordIndices(in: QuestionTokens.split("How much Save Mart did I spend"), grounded: ["Save Mart"]).contains(2))
    }
}
