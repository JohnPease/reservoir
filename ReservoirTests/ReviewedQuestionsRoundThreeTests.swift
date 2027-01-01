import FoundationModels
import XCTest
@testable import Reservoir

/// Round three of the review: names joined without a preposition, "the month before last" and "ever", and the
/// kinds of question Reservoir declines (a share, a habit, the cheapest, the second biggest, money it does not
/// hold, a budget's history). Each row is the exact question with the forms the model plausibly gives, including an
/// empty name slot and no period, through to the exact sentence.
@available(iOS 27.0, *)
final class ReviewedQuestionsRoundThreeTests: XCTestCase {
    private typealias Spec = QuerySpec
    private typealias Period = QuerySpec.PeriodSpec

    override func setUpWithError() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("needs the iOS 27 FoundationModels API") }
    }

    private let thisMonth = Period(kind: "thisMonth")
    private let lastMonth = Period(kind: "monthsAgo", monthsAgo: 1)
    private let notYet = "I can't answer that kind of question yet."
    private let cannotLookAtThat = "I can't look at that stretch of time yet. Try a day, a month, a year, or since a date."

    private func spoken(_ spec: Spec, _ question: String, in dataset: SpendingDataset = ReviewedData.dataset()) -> String {
        SpokenQuestion.spoken(spec, question, in: dataset)
    }

    // MARK: 1. Joined names

    func test_foodAndRentAddUp() {
        let question = "How much did I spend on food and rent last month?"
        let expected = "You spent $1,231 in total on Food and drink and Rent in November."
        for form in [Spec(intent: "total", period: lastMonth, categoryText: "food"), Spec(intent: "total", period: nil, categoryText: "food"),
                     Spec(intent: "total", period: lastMonth), Spec(intent: "total", period: nil), Spec(intent: "total", period: lastMonth, categoryText: "food and rent"),
                     Spec(intent: "total", period: lastMonth, merchantText: "food")] {
            XCTAssertEqual(spoken(form, question), expected, "\(form.categoryText ?? "-") \(form.period?.kind ?? "-")")
        }
        // Food alone is food alone.
        XCTAssertEqual(spoken(Spec(intent: "total", period: lastMonth, categoryText: "food"), "How much did I spend on food last month?"), "You spent $231 in total on Food and drink in November.")
    }

    func test_aNameJoinedWithNoPreposition() {
        let both = "You spent $58 in total at Starbucks and Uber so far this month."
        for form in [Spec(intent: "total", period: thisMonth, merchantText: "Starbucks"), Spec(intent: "total", period: nil, merchantText: "Starbucks"),
                     Spec(intent: "total", period: thisMonth, merchantText: "Starbucks and Uber")] {
            XCTAssertEqual(spoken(form, "How much Starbucks and Uber did I buy this month?"), both, form.merchantText ?? "-")
            XCTAssertEqual(spoken(form, "How much did I spend at Uber and Starbucks this month?"), both, form.merchantText ?? "-")
        }
        // The form's own name comes first in the sentence.
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: thisMonth, merchantText: "Uber"), "How much Starbucks and Uber did I buy this month?"),
            "You spent $58 in total at Uber and Starbucks so far this month."
        )
        // With no name in the form, a preposition gives the names.
        XCTAssertEqual(spoken(Spec(intent: "total", period: thisMonth), "How much did I spend at Starbucks and Uber this month?"), both)
        // Three in a row, and with a comma.
        let three = "You spent $58 in total at Starbucks, Uber and 1 more so far this month."
        let shell = SpendingDataset(
            rows: ReviewedData.dataset().rows + [SpendingTestSupport.row(12, 7, 0, "Shell")], accounts: [], budget: nil,
            now: SpendingTestSupport.now, calendar: SpendingTestSupport.utc
        )
        for question in ["How much did I spend at Starbucks, Uber and Shell this month?", "How much Starbucks, Uber and Shell did I buy this month?"] {
            XCTAssertEqual(spoken(Spec(intent: "total", period: thisMonth, merchantText: "Starbucks"), question, in: shell), three, question)
        }
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: thisMonth, merchantText: "Starbucks"), "How much did I spend at Shell, Starbucks and Uber this month?", in: shell),
            "You spent $58 in total at Starbucks, Shell and 1 more so far this month."
        )
        // A name with the joiner in it stays one name.
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: thisMonth, merchantText: "Barnes and Noble"), "How much did I spend at Barnes and Noble this month?"),
            "I couldn't find a merchant called Barnes and Noble in your spending."
        )
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: thisMonth, categoryText: "food and drink"), "How much did I spend on food and drink this month?"),
            "You spent $282 in total on Food and drink so far this month."
        )
    }

    func test_namesSetAgainstEachOtherAreNotSummed() {
        let questions: [(String, Spec)] = [
            ("Starbucks versus Uber this month", Spec(intent: "compare", period: thisMonth, merchantText: "Starbucks")),
            ("Starbucks versus Uber this month", Spec(intent: "total", period: thisMonth, merchantText: "Starbucks")),
            ("Starbucks vs Uber this month", Spec(intent: "compare", period: thisMonth, merchantText: "Starbucks")),
            ("Do I spend more at Starbucks or Uber?", Spec(intent: "total", period: thisMonth, merchantText: "Starbucks")),
            ("Do I spend more at Starbucks or Uber?", Spec(intent: "compare", period: thisMonth, merchantText: "Starbucks")),
            ("Do I spend more at Starbucks or Uber?", Spec(intent: "total", period: thisMonth)),
            ("Which do I spend the least at, Starbucks or Uber?", Spec(intent: "total", period: thisMonth, merchantText: "Starbucks")),
        ]
        for (question, form) in questions { XCTAssertEqual(spoken(form, question), notYet, "\(question) [\(form.intent)]") }
        // "Anything at Starbucks or Uber" is still the sum.
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: thisMonth, merchantText: "Starbucks"), "Did I spend anything at Starbucks or Uber?"),
            "You spent $58 in total at Starbucks and Uber so far this month."
        )
    }

    func test_filtersOfTwoKindsAreAnOverlapNeverASum() {
        for question in ["How much did I spend on groceries and Uber this month?", "How much did I spend on groceries and at Uber this month?"] {
            for form in [Spec(intent: "total", period: thisMonth, categoryText: "groceries"), Spec(intent: "total", period: thisMonth),
                         Spec(intent: "total", period: nil, categoryText: "groceries")] {
                XCTAssertEqual(spoken(form, question), notYet, "\(question) \(form.categoryText ?? "-")")
            }
        }
        // A name with a preposition of its own narrows, as before.
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: thisMonth, categoryText: "groceries"), "How much did I spend on groceries at Whole Foods this month?"),
            "You spent $212 in total at Whole Foods on Groceries so far this month."
        )
    }

    func test_aNameAfterMyThatMatchesNothingIsAnAccountNotFound() {
        let amex = "I couldn't find an account called Amex."
        for question in ["How much did I spend at Starbucks with my Amex this month?", "How much did I spend with my Amex this month?", "How much did I spend on my Amex this month?"] {
            for form in [Spec(intent: "total", period: thisMonth), Spec(intent: "total", period: thisMonth, merchantText: "Starbucks"), Spec(intent: "total", period: nil)] {
                XCTAssertEqual(spoken(form, question), amex, question)
            }
        }
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: thisMonth), "How much did I spend at Starbucks with my Zzyzx this month?"), "I couldn't find an account called Zzyzx."
        )
        // Without "my" it is still a merchant that was not found.
        XCTAssertEqual(spoken(Spec(intent: "total", period: thisMonth), "How much did I spend with Zzyzx this month?"), "I couldn't find a merchant called Zzyzx in your spending.")
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: thisMonth, merchantText: "Starbucks"), "How much did I spend at Starbucks on my Chase card this month?"),
            "You spent $40 in total at Starbucks on your Chase Freedom so far this month."
        )
    }

    // MARK: 2. Time

    func test_theMonthBeforeLast() {
        let october = "You spent $1,210 in total in October."
        for form in [Period(kind: "monthsAgo", monthsAgo: 1), thisMonth, nil, Period(kind: "monthsAgo", monthsAgo: 2)] {
            XCTAssertEqual(spoken(Spec(intent: "total", period: form), "How much did I spend the month before last?"), october)
        }
        // In January it is November.
        let january = ReviewedData.dataset(now: (2027, 1, 10))
        for form in [Period(kind: "monthsAgo", monthsAgo: 1), nil] {
            XCTAssertEqual(spoken(Spec(intent: "total", period: form), "How much did I spend the month before last?", in: january), "You spent $1,231 in total in November 2026.")
        }
        for question in ["How much did I spend the week before last?", "How much did I spend the year before last?"] {
            for form in [Period(kind: "lastWeek"), thisMonth, nil] { XCTAssertEqual(spoken(Spec(intent: "total", period: form), question), cannotLookAtThat, question) }
        }
    }

    func test_everAndAllTimeGoAsFarBackAsReservoirLooks() {
        let all = "You spent $29,875 in total since January 1, 2025."
        for question in ["How much have I spent ever?", "How much have I spent all time?", "How much have I spent of all time?", "How much have I spent in my whole history?", "What's my total spending ever?"] {
            for form in [nil, thisMonth, lastMonth] { XCTAssertEqual(spoken(Spec(intent: "total", period: form), question), all, question) }
        }
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: thisMonth, merchantText: "Whole Foods"), "How much have I spent in total at Whole Foods ever?"),
            "You spent $5,006 in total at Whole Foods since January 1, 2025."
        )
        XCTAssertTrue(
            spoken(Spec(intent: "transactions", sort: "largestFirst"), "What's my biggest purchase ever?").hasPrefix("Your biggest purchases since January 1, 2025 were $1,000.00 at Rent Co")
        )
        XCTAssertTrue(spoken(Spec(intent: "breakdown", groupBy: ["category"]), "Where did my money go of all time?").contains("in total."))
        // A stated period stays; other words are other words.
        XCTAssertTrue(spoken(Spec(intent: "transactions", period: Period(kind: "namedMonth", month: 10)), "What's the most I ever spent in October?").hasPrefix("Your biggest purchases in October were"))
        XCTAssertEqual(spoken(Spec(intent: "total", period: thisMonth), "How much did I spend whatever the reason this month?"), "You spent $1,984 in total so far this month.")
        XCTAssertEqual(spoken(Spec(intent: "total", period: thisMonth), "How much did I spend every time at Starbucks this month?"), "You spent $40 in total at Starbucks so far this month.")
        // Where the data begins, it says so.
        XCTAssertTrue(
            spoken(Spec(intent: "total"), "How much have I spent ever?", in: Support.dataset()).hasSuffix("since January 1, 2025. Your data starts on Jun 3."),
            "the 24 months reach back before the data does"
        )
    }

    private typealias Support = SpendingTestSupport

    // MARK: 3. What is being asked for

    func test_aShareIsNotASum() {
        for question in [
            "What percent of my spending is rent?", "What percentage of my spending is groceries?", "What share of my spending is rent?",
            "What fraction of my spending is rent?", "What proportion of my money goes to rent?", "Is rent 50% of my spending?",
        ] {
            for form in [Spec(intent: "total", period: thisMonth, categoryText: "rent"), Spec(intent: "total", period: nil), Spec(intent: "breakdown", period: thisMonth)] {
                XCTAssertEqual(spoken(form, question), notYet, question)
            }
        }
    }

    func test_aHabitIsAnAverage() {
        for question in ["How much do I usually spend on groceries?", "How much do I normally spend on groceries?", "How much do I typically spend on groceries?", "How much do I generally spend on groceries?"] {
            for form in [Spec(intent: "total", period: thisMonth, categoryText: "groceries"), Spec(intent: "total", period: nil), Spec(intent: "total", metric: "sum", period: thisMonth)] {
                XCTAssertEqual(spoken(form, question), notYet, question)
            }
        }
    }

    func test_theCheapestAndTheNthBiggestAreNotTheBiggest() {
        for question in [
            "What are my cheapest purchases this month?", "What are my smallest charges this month?", "Show my lowest transactions this month",
            "What are my least expensive purchases?", "What's my second biggest purchase this month?", "What's my third largest purchase?",
            "What was my fourth most expensive purchase?", "What's my 2nd biggest charge?", "What's my fifth highest purchase?",
        ] {
            for form in [Spec(intent: "transactions", period: thisMonth, sort: "largestFirst"), Spec(intent: "transactions"), Spec(intent: "total", period: thisMonth)] {
                XCTAssertEqual(spoken(form, question), notYet, question)
            }
        }
        // A category ranked by the least is refused as before, not answered with the biggest.
        for question in ["Which category did I spend the least on?", "What's my smallest category?"] {
            XCTAssertEqual(spoken(Spec(intent: "breakdown", period: thisMonth, groupBy: ["category"]), question), notYet, question)
            XCTAssertEqual(spoken(Spec(intent: "breakdown", metric: "smallest", period: thisMonth), question), notYet, question)
        }
    }

    func test_moneyThatIsNotSpendingIsNotAnswered() {
        let only = "I can only answer questions about your spending and your budget."
        for question in [
            "How much did I earn this month?", "How much did I make this month?", "How much money do I make?", "How much did I get refunded this month?",
            "How much did I get back this month?", "How much did I save this month?", "How much have I saved?", "What's my income?", "What's my balance?",
            "What's my net worth?", "What do I owe on my cards?", "How much do I owe?", "What are my earnings this month?",
        ] {
            for form in [Spec(intent: "total", period: thisMonth), Spec(intent: "total"), Spec(intent: "budget"), Spec(intent: "unsupported")] {
                // Whether you will save is a fair question about a budget.
                if form.intent == "budget", ["save", "saved"].contains(where: { question.lowercased().contains($0) }) { continue }
                XCTAssertEqual(spoken(form, question), only, "\(question) [\(form.intent)]")
            }
        }
    }

    func test_theseWordsInANameAreAStore() {
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: thisMonth, merchantText: "Save Mart"), "What did I spend at Save Mart this month?"),
            "I couldn't find a merchant called Save Mart in your spending."
        )
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: thisMonth), "What did I spend at Balance Yoga this month?"), "I couldn't find a merchant called Balance Yoga in your spending."
        )
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: thisMonth), "What did I spend at Earn Yoga this month?"), "I couldn't find a merchant called Earn Yoga in your spending."
        )
    }

    func test_aBudgetHasNoHistory() {
        let scope = "I can only tell you about this month's overall budget."
        let base = ReviewedData.dataset()
        let facts = BudgetFacts(isSet: true, isActive: true, statusSentence: "Day 15 of 31.", projectionText: "On pace.", spentTowardBudget: 700)
        let data = SpendingDataset(rows: base.rows, accounts: base.accounts, budget: facts, now: base.now, calendar: base.calendar)
        for question in ["When did I last go over budget?", "How often have I gone over budget?", "How many times have I gone over budget?", "What was the last time I went over budget?"] {
            XCTAssertEqual(spoken(Spec(intent: "budget"), question, in: data), scope, question)
        }
        for question in ["Will I save anything this month?", "When did I go over budget this month?", "How do I get back on track?", "Will my budget last the month?"] {
            XCTAssertEqual(spoken(Spec(intent: "budget"), question, in: data), "Day 15 of 31. On pace.", question)
        }
    }
}
