import XCTest
@testable import Reservoir

final class QuestionAmountsTests: XCTestCase {
    private typealias A = QuestionAmounts.Amounts

    private func amounts(_ question: String, file: StaticString = #filePath, line: UInt = #line) -> A? {
        guard case .amounts(let found) = QuestionAmounts.read(question) else {
            XCTFail("unclear: \(question)", file: file, line: line)
            return nil
        }
        return found
    }

    func test_moneyIsReadHoweverItIsWritten() {
        let cases: [(String, Double)] = [
            ("What was that $84 charge?", 84), ("a $1,500 payment", 1500), ("the $84.50 charge", 84.50), ("an 84 dollars purchase", 84),
            ("the fifty bucks charge", 50), ("a hundred dollars charge", 100), ("the fifteen hundred dollars purchase", 1500),
            ("a $1.5k charge", 1500), ("the $2k payment", 2000), ("a $20 charge", 20), ("two thousand dollars", 2000),
            ("a hundred and fifty dollars charge", 150), ("two thousand five hundred bucks", 2500), ("a $20 dollar charge", 20),
        ]
        for (question, value) in cases {
            XCTAssertEqual(amounts(question), A(about: value), question)
        }
    }

    func test_aLimitWordSaysMinimumOrMaximum() {
        let cases: [(String, A)] = [
            ("purchases over $500", A(min: 500)), ("charges above 50", A(min: 50)), ("more than $75", A(min: 75)),
            ("at least 20 dollars", A(min: 20)), ("bigger than $40", A(min: 40)), ("larger than 40 dollars", A(min: 40)),
            ("greater than fifty", A(min: 50)), ("over 50", A(min: 50)), ("over two thousand", A(min: 2000)),
            ("under $50", A(max: 50)), ("below 30", A(max: 30)), ("less than $10", A(max: 10)), ("at most 15 dollars", A(max: 15)),
            ("smaller than 20", A(max: 20)), ("up to $100", A(max: 100)), ("under fifty dollars", A(max: 50)),
            ("over $20 and under $100", A(min: 20, max: 100)), ("over about $50", A(min: 50)),
        ]
        for (question, expected) in cases {
            XCTAssertEqual(amounts("Show purchases \(question) this month"), expected, question)
        }
    }

    func test_betweenGivesBothInEitherOrder() {
        XCTAssertEqual(amounts("charges between $20 and $50"), A(min: 20, max: 50))
        XCTAssertEqual(amounts("charges between 20 and 50"), A(min: 20, max: 50))
        XCTAssertEqual(amounts("charges between $50 and $20"), A(min: 20, max: 50), "the lower is the minimum")
        XCTAssertEqual(amounts("charges from $20 to $50"), A(min: 20, max: 50))
        XCTAssertEqual(amounts("charges between fifty and a hundred dollars"), A(min: 50, max: 100))
    }

    func test_aNumberThatIsNotMoneyIsNotAnAmount() {
        for question in [
            "How much did I spend over 6 months?", "more than 3 times", "over 20%", "over 20 percent", "more than 3 visits", "over the last 30 days",
            "at least 2 weeks", "over 3 years", "What did I spend on December 3rd?", "on 12/3", "3 coffees", "last 7 days", "top 5 purchases",
            "in 2025", "the 3rd", "How many times did I go 5 days in a row", "over 100 purchases", "more than 10 transactions",
            "from Target", "over last month", "at least once", "between Tuesday and Thursday", "up to date", "over a month", "more than a week",
            "over a couple of months",
        ] {
            XCTAssertEqual(amounts(question), A(), question)
        }
    }

    func test_aBareNumberNeedsALimitWordBeforeIt() {
        XCTAssertEqual(amounts("that 84 charge"), A(about: 84), "a number before one charge is that charge's amount")
        XCTAssertEqual(amounts("an 84 payment"), A(about: 84))
        XCTAssertEqual(amounts("about 84"), A(about: 84), "about, around, roughly and approximately say it is about that much")
        XCTAssertEqual(amounts("fifty"), A())
        XCTAssertEqual(amounts("I paid 50 for gas"), A())
    }

    func test_dateDigitsNeverBecomeAnAmount() {
        XCTAssertEqual(amounts("What did I spend on December 3rd, 2025?"), A())
        XCTAssertEqual(amounts("since 12/3/2025"), A())
        XCTAssertEqual(amounts("the week of Dec 7"), A())
        XCTAssertEqual(amounts("over $20 on December 3rd"), A(min: 20))
    }

    func test_anAmountThatCannotBePlacedIsUnclear() {
        for question in [
            "purchases over a couple hundred", "over a few hundred dollars", "more than several thousand", "under a couple of hundred",
            "over a couple grand", "charges of $20 and $30", "over $20 and over $40", "$20 or $30 or $40", "between $20",
            "under $10 and under $20", "$20 charge and a $40 charge",
        ] {
            XCTAssertEqual(QuestionAmounts.read(question), .unclear, question)
        }
    }

    func test_aQuestionWithNoMoneyHasNoAmounts() {
        XCTAssertEqual(amounts("How much did I spend this month?"), A())
        XCTAssertEqual(amounts(""), A())
        XCTAssertEqual(amounts("Show my biggest purchases"), A())
    }
}

private extension QuestionAmounts.Amounts {
    init(about: Double? = nil, min: Double? = nil, max: Double? = nil) {
        self.init()
        self.about = about
        self.min = min
        self.max = max
    }
}

// MARK: - Round two: a store's number is not an amount, a year in a comparison is a year

extension QuestionAmountsTests {
    private func read(_ question: String, intent: RawQuery.Intent = .total, names: [String] = []) -> QuestionAmounts.Reading {
        QuestionAmounts.read(question, intent: intent, names: names)
    }

    private func found(_ question: String, intent: RawQuery.Intent = .total, names: [String] = []) -> A? {
        guard case .amounts(let found) = read(question, intent: intent, names: names) else { return nil }
        return found
    }

    func test_fromAloneAddsNoAmount() {
        for question in ["charges from 7-Eleven", "charges from seven eleven", "purchases from 5 Guys", "charges from 50", "spending from 20"] {
            XCTAssertEqual(found(question), A(), question)
        }
        XCTAssertEqual(found("charges from $20 to $40"), A(min: 20, max: 40))
        XCTAssertEqual(found("charges from 20 to 40"), A(min: 20, max: 40))
    }

    func test_aNumberInAGroundedNameIsNotAnAmount() {
        XCTAssertEqual(found("charges from 7-Eleven", names: ["7-Eleven"]), A())
        XCTAssertEqual(found("more than 7-Eleven", names: ["7-Eleven"]), A())
        XCTAssertEqual(found("over seven eleven", names: ["7-Eleven"]), A())
        XCTAssertEqual(found("under 5 Guys", names: ["5 Guys"]), A())
        XCTAssertEqual(found("around 5 Guys", names: ["5 Guys"]), A())
        XCTAssertEqual(found("5 Guys over $20", names: ["5 Guys"]), A(min: 20))
    }

    func test_aNumberBeforeANameWordIsNotAnAmountAfterFromAndIsUnclearAfterALimit() {
        XCTAssertEqual(found("purchases from 5 Guys"), A())
        XCTAssertEqual(read("more than 7 Eleven"), .unclear)
        XCTAssertEqual(read("over 5 Guys"), .unclear)
        XCTAssertEqual(read("around 5 Guys"), .unclear)
        // An ordinary word or a unit after the number leaves it an amount or a count, as before.
        XCTAssertEqual(found("over 50 at Target"), A(min: 50))
        XCTAssertEqual(found("over 50 last month"), A(min: 50))
        XCTAssertEqual(found("under 30 for coffee"), A(max: 30))
        XCTAssertEqual(found("over 6 months"), A())
        XCTAssertEqual(found("around 5 pm"), A())
    }

    func test_aBareYearInAComparisonIsAYear() {
        for question in ["between 2025 and 2026", "from 2025 to 2026", "less than 2025", "more than 2024", "over 2025"] {
            XCTAssertEqual(found(question, intent: .compare), A(), question)
        }
        XCTAssertEqual(found("over 2000", intent: .total), A(min: 2000))
        XCTAssertEqual(found("over 2000", intent: .transactions), A(min: 2000))
        XCTAssertEqual(found("over $2025", intent: .compare), A(min: 2025))
        XCTAssertEqual(found("more than 2025 dollars", intent: .compare), A(min: 2025))
        XCTAssertEqual(found("over $2,025", intent: .compare), A(min: 2025))
    }

    func test_aroundAboutAndAChargeNoun() {
        for (question, value) in [
            ("any charges around 75", 75.0), ("about 20", 20), ("roughly 40 dollars", 40), ("approximately 12", 12), ("what was that 84 charge", 84),
            ("the 20 payment", 20), ("a 15 purchase", 15), ("an 84 transaction", 84), ("that fifty charge", 50),
        ] {
            XCTAssertEqual(found(question), A(about: value), question)
        }
        for question in ["about 3 weeks", "around 2 times", "about 10 percent", "about 20%", "that 84 charges", "the 5 purchases", "about a month"] {
            XCTAssertEqual(found(question), A(), question)
        }
    }

    func test_aNumberNothingUsed() {
        XCTAssertTrue(QuestionAmounts.hasUnusedNumber("how many 20 charges did I have"))
        XCTAssertTrue(QuestionAmounts.hasUnusedNumber("what was that 84 thing"))
        for question in [
            "December 3rd", "on 12/3", "in 2025", "top 5 purchases", "over 100 purchases", "the last 7 days", "3 months ago", "20% off", "December 5", "at 5 pm",
            "the 15th", "between 20 and 30", "How much did I spend this month?",
        ] {
            XCTAssertFalse(QuestionAmounts.hasUnusedNumber(question), question)
        }
        XCTAssertFalse(QuestionAmounts.hasUnusedNumber("charges from 7-Eleven", names: ["7-Eleven"]))
        XCTAssertFalse(QuestionAmounts.hasUnusedNumber("purchases from 5 Guys", names: ["5 Guys"]))
    }
}
