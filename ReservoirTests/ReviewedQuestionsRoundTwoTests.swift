import FoundationModels
import XCTest
@testable import Reservoir

/// Round two of the review: the phrasings that were still answered for something else. Each row is the
/// exact question with the forms the model plausibly gives (the period it would have used, and none) through
/// grounding, validation, execution and wording, to the exact sentence. The rule is the same as round one:
/// what the question states is answered or refused, never dropped.
@available(iOS 27.0, *)
final class ReviewedQuestionsRoundTwoTests: XCTestCase {
    private typealias Spec = QuerySpec
    private typealias Period = QuerySpec.PeriodSpec

    override func setUpWithError() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("needs the iOS 27 FoundationModels API") }
    }

    private let thisMonth = Period(kind: "thisMonth")
    private let lastMonth = Period(kind: "monthsAgo", monthsAgo: 1)
    private let sinceMonthStart = Period(kind: "sinceMonthStart")

    /// The period the model would have used, and none: what a question about a stretch of time must survive.
    private var wrongForms: [Period?] { [nil, thisMonth, lastMonth, sinceMonthStart, Period(kind: "lastWeek")] }

    private let cannotLookAtThat = "I can't look at that stretch of time yet. Try a day, a month, a year, or since a date."
    private let notYet = "I can't answer that kind of question yet."

    private func spoken(_ spec: Spec, _ question: String, in dataset: SpendingDataset = ReviewedData.dataset()) -> String {
        SpokenQuestion.spoken(spec, question, in: dataset)
    }

    private func check(
        _ question: String, intent: String = "total", _ expected: String, forms: [Period?]? = nil,
        in dataset: SpendingDataset = ReviewedData.dataset(), file: StaticString = #filePath, line: UInt = #line
    ) {
        for form in forms ?? wrongForms {
            XCTAssertEqual(spoken(Spec(intent: intent, period: form), question, in: dataset), expected, "\(question) [\(form?.kind ?? "no period")]", file: file, line: line)
        }
    }

    // MARK: A. Time

    func test_sinceTheStartOfTheYear() {
        let year = "You spent $15,270 in total so far in 2026."
        for question in [
            "How much have I spent since the beginning of the year?", "How much have I spent since the start of the year?",
            "How much have I spent since the first of the year?", "How much have I spent since the 1st of this year?",
            "How much have I spent since the start of this year?",
        ] { check(question, year) }
    }

    func test_sinceTheStartOfAMonthOrAWeek() {
        for question in ["since the start of last month", "since the beginning of last month", "since the first of last month", "since the 1st of last month"] {
            check("How much have I spent \(question)?", "You spent $3,215 in total since November 1.")
        }
        check("How much have I spent since the start of last year?", "You spent $29,875 in total since January 1, 2025.")
        for question in ["since the start of the week", "since the start of this week", "since the beginning of the week"] {
            check("How much have I spent \(question)?", "You spent $20 in total so far this week.")
        }
        for question in ["since the start of October", "since the beginning of October", "since the 1st of October", "since the first of October"] {
            check("How much have I spent \(question)?", "You spent $4,425 in total since October 1.")
        }
    }

    func test_sinceTheStartOfTheMonthIsTheMonthSoFarWhateverTheModelWrote() {
        for question in ["since the start of the month", "since the 1st", "since the first", "since this month", "since the beginning of the month"] {
            check("How much have I spent \(question)?", "You spent $1,984 in total so far this month.", forms: wrongForms + [Period(kind: "namedDay", month: 12, day: 1)])
        }
    }

    func test_theSinceRowsInJanuary() {
        let january = ReviewedData.dataset(now: (2027, 1, 10))
        check("How much have I spent since the beginning of the year?", "I didn't find any spending so far in 2027.", in: january)
        check("How much have I spent since the start of last year?", "You spent $15,270 in total since January 1, 2026.", in: january)
        check("How much have I spent since the start of last month?", "You spent $1,984 in total since December 1, 2026.", in: january)
        check("How much have I spent since the start of October?", "You spent $4,425 in total since October 1, 2026.", in: january)
        check("How much have I spent since the start of the month?", "I didn't find any spending so far this month.", in: january)
        check("How much have I spent since the start of the week?", "I didn't find any spending so far this week.", in: january)
    }

    func test_aPartOfAMonthOrYearIsRefused() {
        let questions = [
            "How much did I spend in the first week of last month?", "How much did I spend in the first two weeks of this month?",
            "How much did I spend in the first half of last month?", "How much did I spend in the first half of this month?",
            "How much did I spend in the last week of the month?", "How much did I spend in the last 10 days of last month?",
            "What did I spend at the start of last month?", "What did I spend at the beginning of this month?",
            "What did I spend in the middle of last month?", "What did I spend at the end of the month?", "What did I spend at the end of the year?",
            "What did I spend at the end of last year?", "What did I spend at the start of the week?", "How much did I spend early this month?",
            "How much did I spend late last month?", "How much did I spend mid last month?", "How much did I spend early this year?",
            "How much did I spend in the first six months of the year?", "How much did I spend in the first half of the year?",
            "How much did I spend in the second half of last year?", "How much did I spend in the first half of the month?",
        ]
        for question in questions { check(question, cannotLookAtThat) }
    }

    func test_recurringDaysAndTimesOfDayAreRefused() {
        let questions = [
            "What did I spend on Thursdays?", "What did I spend on weekdays?", "What did I spend on a Friday?", "What did I spend every Friday?",
            "What did I spend each Friday?", "How much did I spend in the morning?", "How much did I spend in the mornings?",
            "How much did I spend in the afternoon?", "How much did I spend in the evenings?", "How much did I spend at night?",
            "How much did I spend this morning?", "How much did I spend tonight?",
        ]
        for question in questions { check(question, cannotLookAtThat) }
    }

    func test_aChoiceBetweenPartsStaysADayPattern() {
        // These are still understood as day patterns (which the app cannot run yet), not refused as a period.
        for question in [
            "Which half of the month do I spend more in?", "Do I spend more in the first or second half of the month?",
            "Is it heavier at the start or end of the month?", "Which day of the week do I spend the most on?",
            "Do I spend more on weekdays or weekends?",
        ] {
            let trace = SpokenQuestion.trace(Spec(intent: "dayPattern", groupBy: ["weekday"]), question, in: ReviewedData.dataset())
            XCTAssertNil(trace.raw?.refusal, question)
            XCTAssertEqual(trace.answer.spoken, notYet, question)
        }
    }

    func test_aFewOrACoupleOfDaysOrWeeks() {
        check("What's my spending for the last few days?", "You spent $20 in total in the last 3 days.")
        check("What's my spending for the past few days?", "You spent $20 in total in the last 3 days.")
        check("How much did I spend in the last couple of days?", "You spent $20 in total in the last 2 days.")
        check("How much did I spend in the last couple of weeks?", "You spent $984 in total in the last 14 days.")
        check("How much did I spend in the past couple of weeks?", "You spent $984 in total in the last 14 days.")
        check("How much did I spend in the last few weeks?", "You spent $1,984 in total in the last 21 days.")
    }

    func test_forTheYearAndTheYearSoFar() {
        let year = "You spent $15,270 in total so far in 2026."
        for question in ["How much for the year?", "How much for the year so far?", "How much did I spend so far in the year?", "How much did I spend the year so far?"] {
            check(question, year)
        }
        for question in ["How much did I spend in the last year?", "How much did I spend over the last year?", "How much did I spend for the last year?", "How much did I spend over the past year?"] {
            check(question, "You spent $15,270 in total since January 1.")
        }
    }

    func test_twoRelativePeriodsAtOnce() {
        for question in [
            "How much did I spend last month and this month?", "How much did I spend today and yesterday?", "How much did I spend this week and last week?",
        ] { check(question, cannotLookAtThat) }
        // A comparison is a comparison, whatever the form said.
        let compare = "So far this month you spent $1,984 in total, $753 more than the same days of November, with General merchandise up $684 (mostly Big Co), Food and drink up $51 (mostly DoorDash) and Transportation up $18 (mostly Uber)."
        check("How does this month compare to last month?", compare)
        check("How does this month compare to last month?", intent: "compare", compare, forms: [thisMonth])
    }

    func test_aRateIsAnAverageAndIsRefusedLikeOne() {
        for question in [
            "How much do I spend per day?", "How much do I spend a day?", "How much do I spend per week?", "How much do I spend a week?",
            "How much do I spend per month?", "How much do I spend a month?", "How much do I spend each week?",
        ] { check(question, notYet) }
        // A month-by-month trend over a range stays one.
        XCTAssertTrue(spoken(Spec(intent: "total"), "What did I spend per month last year?").hasPrefix("Your spending went up from $1,201 in January 2025"))
    }

    func test_aBudgetMayLookUpToTheEndOfTheMonth() {
        let base = ReviewedData.dataset()
        let facts = BudgetFacts(isSet: true, isActive: true, statusSentence: "Day 15 of 31.", projectionText: "On pace.", spentTowardBudget: 700)
        let data = SpendingDataset(rows: base.rows, accounts: base.accounts, budget: facts, now: base.now, calendar: base.calendar)
        for question in [
            "How much can I spend until the end of the month?", "How much budget is left before the end of the month?",
            "Will my budget last the month?", "How much is left through the end of this month?", "How much can I spend by the end of the month?",
        ] {
            XCTAssertEqual(spoken(Spec(intent: "budget"), question, in: data), "Day 15 of 31. On pace.", question)
        }
        for question in ["Did I hit my budget last month?", "How much budget is left before December 20?", "Did I go over budget last Tuesday?", "How's my budget in October?"] {
            XCTAssertEqual(spoken(Spec(intent: "budget"), question, in: data), "I can only tell you about this month's overall budget.", question)
        }
    }

    // MARK: B. Leaving things out

    func test_leavingThingsOutIsRefused() {
        let refused = "I can't leave things out of a total yet."
        let questions: [(String, Spec)] = [
            ("How much did I spend excluding rent this month?", Spec(intent: "total", period: thisMonth, categoryText: "rent")),
            ("How much did I spend this month not counting rent?", Spec(intent: "total", period: thisMonth, categoryText: "rent")),
            ("How much did I spend this month without bills?", Spec(intent: "total", period: thisMonth, fixedVariable: "fixed")),
            ("How much did I spend on everything except groceries this month?", Spec(intent: "total", period: thisMonth, categoryText: "groceries")),
            ("How much did I spend besides rent this month?", Spec(intent: "total", period: thisMonth, categoryText: "rent")),
            ("How much did I spend this month, minus rent?", Spec(intent: "total", period: thisMonth)),
            ("How much did I spend this month other than rent?", Spec(intent: "total")),
            ("How much did I spend this month apart from bills?", Spec(intent: "total")),
            ("Show everything but groceries this month", Spec(intent: "transactions", period: thisMonth)),
            ("Break down this month but not rent", Spec(intent: "breakdown", period: thisMonth)),
            ("How much did I spend this month not including Netflix?", Spec(intent: "total", period: thisMonth, merchantText: "Netflix")),
            ("How much did I spend this month leaving out rent?", Spec(intent: "total")),
            ("How's my budget excluding rent?", Spec(intent: "budget")),
        ]
        for (question, form) in questions { XCTAssertEqual(spoken(form, question), refused, question) }
    }

    // MARK: C. Amounts

    func test_aStoreNameIsNotAnAmount() {
        let sevenEleven = "You made one purchase at 7-Eleven so far this month: $9.00 at 7-Eleven on Dec 9."
        for question in ["Show my charges from 7-Eleven this month", "Show my charges from seven eleven this month", "Show my charges from 7 Eleven this month"] {
            XCTAssertEqual(spoken(Spec(intent: "transactions", period: thisMonth, merchantText: "7-Eleven"), question), sevenEleven, question)
            XCTAssertEqual(spoken(Spec(intent: "transactions", period: thisMonth), question), sevenEleven, "\(question): the model dropped the name")
        }
        XCTAssertEqual(
            spoken(Spec(intent: "transactions", period: thisMonth, merchantText: "5 Guys"), "Show purchases from 5 Guys this month"),
            "I couldn't find a merchant called 5 Guys in your spending."
        )
        XCTAssertEqual(
            spoken(Spec(intent: "transactions", period: thisMonth), "Show purchases from 5 Guys this month"),
            "I couldn't find a merchant called 5 Guys in your spending."
        )
        let compared = SpokenQuestion.trace(Spec(intent: "total", period: thisMonth, merchantText: "7-Eleven"), "Did I spend more than 7-Eleven at Starbucks?")
        XCTAssertNil(compared.raw?.minAmount, "no amount from a name")
        XCTAssertEqual(
            spoken(Spec(intent: "compare", period: thisMonth, merchantText: "7-Eleven"), "Did I spend more than 7-Eleven at Starbucks?"), notYet,
            "two stores to compare cannot be summed"
        )
    }

    func test_aYearInAComparisonIsAYearNotAnAmount() {
        for (question, form) in [
            ("Compare my spending between 2024 and 2025", Spec(intent: "compare", period: thisMonth)),
            ("How did my spending change from 2024 to 2025?", Spec(intent: "compare", period: thisMonth)),
            ("Did I spend less than 2025 this year?", Spec(intent: "compare", period: thisMonth)),
        ] {
            let raw = SpokenQuestion.trace(form, question).raw
            XCTAssertNil(raw?.minAmount, question)
            XCTAssertNil(raw?.maxAmount, question)
            XCTAssertNil(raw?.approximateAmount, question)
        }
        let raw = SpokenQuestion.trace(Spec(intent: "total", period: thisMonth, minAmount: 2000), "Show purchases over 2000 this month").raw
        XCTAssertEqual(raw?.minAmount, 2000)
        XCTAssertEqual(
            spoken(Spec(intent: "transactions", period: thisMonth), "Show purchases over 2000 this month"), "I didn't find any spending over $2,000 so far this month."
        )
        XCTAssertEqual(SpokenQuestion.trace(Spec(intent: "compare", period: thisMonth), "Compare with 2025 dollars").raw?.approximateAmount, 2025)
    }

    func test_aNumberBeforeACharge() {
        let none = "I didn't find any spending of about $84 so far this month."
        for form in [Spec(intent: "transactions", period: thisMonth), Spec(intent: "transactions", period: thisMonth, approximateAmount: 84),
                     Spec(intent: "lastPurchase", period: thisMonth, approximateAmount: 84), Spec(intent: "total", period: thisMonth)] {
            XCTAssertEqual(spoken(form, "What was that 84 charge?"), none, form.intent)
        }
        let seventyFive = "You made one purchase of about $75 so far this month: $75.00 at Mid Co on Dec 6."
        XCTAssertEqual(spoken(Spec(intent: "transactions", period: thisMonth), "Any charges around 75 this month?"), seventyFive)
        XCTAssertEqual(spoken(Spec(intent: "transactions", period: thisMonth, approximateAmount: 75), "Any charges around 75 this month?"), seventyFive)
        XCTAssertEqual(spoken(Spec(intent: "transactions", period: thisMonth), "Any charges roughly 75 dollars this month?"), seventyFive)
    }

    func test_anUnreadNumberWithAnAmountInTheFormIsRefused() {
        let unclear = "I'm not sure which amount you mean. Try something like \"over 50 dollars\"."
        for form in [Spec(intent: "total", metric: "count", period: thisMonth, approximateAmount: 20), Spec(intent: "total", period: thisMonth, approximateAmount: 20),
                     Spec(intent: "total", metric: "count", period: thisMonth, minAmount: 20)] {
            XCTAssertEqual(spoken(form, "How many 20 charges did I have this month?"), unclear, "\(form.approximateAmount.debugDescription)")
        }
        // The same words with no amount in the form are a plain count, and "20" the count of something else.
        XCTAssertEqual(spoken(Spec(intent: "total", metric: "count", period: thisMonth), "How many 20 charges did I have this month?"), "You made 9 purchases so far this month, $1,984 in total.")
    }

    func test_aLimitOnTheTotalIsNotALimitOnEachPurchase() {
        let total = "You spent $1,984 in total so far this month."
        for form in [Spec(intent: "total", period: thisMonth, minAmount: 3000), Spec(intent: "total", period: thisMonth)] {
            XCTAssertEqual(spoken(form, "Have I spent over $3,000 this month?"), total)
            XCTAssertEqual(spoken(form, "Hey, have I spent more than $3000 this month?"), total)
        }
        XCTAssertEqual(spoken(Spec(intent: "total", period: thisMonth, categoryText: "groceries"), "Did I spend more than $500 on groceries this month?"), "You spent $212 in total on Groceries so far this month.")
        XCTAssertEqual(spoken(Spec(intent: "total", period: thisMonth, merchantText: "Starbucks"), "Did I spend less than $50 at Starbucks this month?"), "You spent $40 in total at Starbucks so far this month.")
        // A limit on purchases keeps the filter.
        XCTAssertEqual(spoken(Spec(intent: "total", period: thisMonth), "How much did I spend on purchases over $100 this month?"), "You spent $1,812 in total over $100 so far this month.")
        XCTAssertEqual(spoken(Spec(intent: "total", metric: "count", period: thisMonth), "How many times did I spend over $50 this month?"), "You made 4 purchases over $50 so far this month, $1,887 in total.")
        XCTAssertEqual(spoken(Spec(intent: "total", period: thisMonth), "How much did I spend over $100 this month?"), "You spent $1,812 in total over $100 so far this month.")
    }

    // MARK: D. Names

    func test_aSecondNameIsNotDropped() {
        let month = thisMonth
        XCTAssertEqual(spoken(Spec(intent: "total", period: month, categoryText: "groceries"), "How much did I spend on groceries at Whole Foods this month?"),
                       "You spent $212 in total at Whole Foods on Groceries so far this month.")
        XCTAssertEqual(spoken(Spec(intent: "total", period: month, merchantText: "Whole Foods"), "How much did I spend on groceries at Whole Foods this month?"),
                       "You spent $212 in total at Whole Foods on Groceries so far this month.")
        XCTAssertEqual(spoken(Spec(intent: "total", period: month, categoryText: "groceries"), "How much did I spend on groceries at Costco this month?"),
                       "I couldn't find a merchant called Costco in your spending.")
        for form in [Spec(intent: "total", period: month), Spec(intent: "total", period: month, merchantText: "Starbucks")] {
            XCTAssertEqual(spoken(form, "How much did I spend at Starbucks with my Amex this month?"), "I couldn't find a merchant called Amex in your spending.")
            XCTAssertEqual(spoken(form, "How much did I spend at Starbucks with my Chase this month?"), "You spent $40 in total at Starbucks on your Chase Freedom so far this month.")
        }
        for form in [Spec(intent: "total", period: month, merchantText: "Starbucks"), Spec(intent: "total", period: month), Spec(intent: "total", period: month, merchantText: "Starbucks and Uber")] {
            XCTAssertEqual(spoken(form, "How much did I spend at Starbucks and Uber this month?"), "You spent $58 in total at Starbucks and Uber so far this month.")
            XCTAssertEqual(spoken(form, "How much did I spend at Starbucks, Uber this month?"), "You spent $58 in total at Starbucks and Uber so far this month.")
            XCTAssertEqual(spoken(form, "How much did I spend at Starbucks or Uber this month?"), "You spent $58 in total at Starbucks and Uber so far this month.")
        }
        XCTAssertEqual(spoken(Spec(intent: "total", period: month, merchantText: "Starbucks"), "How much did I spend at Starbucks and Zzyzx this month?"), "I couldn't find a merchant called Zzyzx in your spending.")
    }

    func test_twoNamesOfOneKindAreNotComparedBySumming() {
        let compare = Spec(intent: "compare", period: thisMonth, merchantText: "Starbucks")
        XCTAssertEqual(spoken(compare, "Did I spend more at Starbucks than at Uber this month?"), notYet)
        XCTAssertEqual(spoken(Spec(intent: "total", period: thisMonth, merchantText: "Starbucks"), "Did I spend more at Starbucks than at Uber this month?"), notYet)
        // Names of different kinds are fine.
        XCTAssertTrue(spoken(Spec(intent: "compare", period: thisMonth, categoryText: "groceries"), "Compare groceries at Whole Foods this month with last month").hasPrefix("So far this month you spent"))
    }

    func test_aWidenedNameIsOnlySaidWhenSomethingWasLeftOut() {
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: thisMonth, merchantText: "Starbucks and Uber"), "How much did I spend at Starbucks and Uber this month?"),
            "You spent $58 in total at Starbucks and Uber so far this month."
        )
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: thisMonth, merchantText: "Uber Eats"), "How much did I spend at Uber Eats this month?"),
            "You spent $18 in total at Uber so far this month. I didn't find Uber Eats, so this is for Uber."
        )
    }
}
