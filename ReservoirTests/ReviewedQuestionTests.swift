import FoundationModels
import SwiftUI
import XCTest
@testable import Reservoir

/// One test per finding of the code review: the exact question, with the form the model plausibly
/// gives for it (the wrong forms too), through grounding, validation, execution and wording, to the
/// exact sentence spoken. The rule behind all of them: when Reservoir cannot handle a date, name,
/// amount or measure the question states, it says so, and never answers something else.
@available(iOS 27.0, *)
final class ReviewedQuestionTests: XCTestCase {
    private typealias Support = SpendingTestSupport
    private typealias Spec = QuerySpec
    private typealias Period = QuerySpec.PeriodSpec

    override func setUpWithError() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("needs the iOS 27 FoundationModels API") }
    }

    // MARK: Data

    private static func calendar(_ zone: String) -> Calendar { ReviewedData.calendar(zone) }

    private static func data(now: (Int, Int, Int) = (2026, 12, 15), calendar: Calendar = Support.utc) -> SpendingDataset {
        ReviewedData.dataset(now: now, calendar: calendar)
    }

    private let facts = BudgetFacts(
        isSet: true, isActive: true, statusSentence: "Day 15 of 31. You've spent $700, $60 under.",
        projectionText: "At this pace you'll finish about $120 under budget.", spentTowardBudget: 700
    )

    private func spoken(_ spec: Spec, _ question: String, in dataset: SpendingDataset = ReviewedQuestionTests.data()) -> String {
        SpokenQuestion.spoken(spec, question, in: dataset)
    }

    private func trace(_ spec: Spec, _ question: String, in dataset: SpendingDataset = ReviewedQuestionTests.data()) -> SpendingAnswerTrace {
        SpokenQuestion.trace(spec, question, in: dataset)
    }

    private let cannotLookAtThat = "I can't look at that stretch of time yet. Try a day, a month, a year, or since a date."
    private let notYet = "I can't answer that kind of question yet."

    // MARK: Years (reviews 1, 2, 7, 14)

    func test_aMonthWithAYear() {
        let question = "How much did I spend in October 2025?"
        // The model gives the month and leaves the year, so it would have been this year's October.
        XCTAssertEqual(spoken(Spec(intent: "total", period: Period(kind: "namedMonth", month: 10)), question), "You spent $1,287 in total in October 2025.")
        XCTAssertEqual(spoken(Spec(intent: "total", period: Period(kind: "monthsAgo", monthsAgo: 14)), question), "You spent $1,287 in total in October 2025.")
        XCTAssertEqual(spoken(Spec(intent: "total"), "How much did I spend in October of last year?"), "You spent $1,287 in total in October 2025.")
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: Period(kind: "namedMonth", month: 10)), "How much did I spend in October?"),
            "You spent $1,210 in total in October.", "with no year it is still this year's October"
        )
        XCTAssertEqual(spoken(Spec(intent: "total", period: Period(kind: "namedMonth", month: 10)), "How much did I spend last October?"), "You spent $1,210 in total in October.")
    }

    func test_aDayWithAYear() {
        let spec = Spec(intent: "total", period: Period(kind: "namedDay", month: 12, day: 3))
        XCTAssertEqual(spoken(spec, "What did I spend on December 3rd, 2025?"), "You spent $50 in total on Wednesday, December 3, 2025.")
        XCTAssertEqual(spoken(spec, "What did I spend on 12/3/25?"), "You spent $50 in total on Wednesday, December 3, 2025.")
        XCTAssertEqual(spoken(spec, "What did I spend on December 3rd last year?"), "You spent $50 in total on Wednesday, December 3, 2025.")
        XCTAssertEqual(spoken(spec, "What did I spend on December 3rd?"), "I didn't find any spending on Thursday, December 3.", "this year's, with nothing on it")
    }

    func test_aWholeYear() {
        for question in ["How much did I spend in 2025?", "How much did I spend last year?", "What was my 2025 spending?"] {
            XCTAssertEqual(spoken(Spec(intent: "total", period: Period(kind: "thisMonth")), question), "You spent $14,605 in total in 2025.", question)
        }
        for question in ["How much have I spent this year?", "How much have I spent so far this year?", "What's my year to date?"] {
            XCTAssertEqual(spoken(Spec(intent: "total", period: Period(kind: "thisMonth")), question), "You spent $15,270 in total so far in 2026.", question)
        }
    }

    func test_aYearAsATrend() {
        let thisYear = "Your spending went up from $1,201 in January to $1,231 in November, and is $1,984 so far in December. December is already the highest month. That's $15,270 in total so far in 2026."
        let questions = ["Which month this year did I spend the most?", "How has my spending changed this year?", "Show my spending month by month this year"]
        for question in questions {
            for form in [Spec(intent: "breakdown", period: Period(kind: "thisMonth"), groupBy: ["month"]), Spec(intent: "breakdown"), Spec(intent: "total", metric: "largest")] {
                XCTAssertEqual(spoken(form, question), thisYear, "\(question) \(form.intent)")
            }
        }
        let lastYear = "Your spending went up from $1,201 in January 2025 to $1,262 in December 2025. The highest month was October 2025 at $1,287. That's $14,605 in total in 2025."
        XCTAssertEqual(spoken(Spec(intent: "breakdown", groupBy: ["month"]), "Show my spending month by month in 2025"), lastYear)
        let whole = trace(Spec(intent: "breakdown", groupBy: ["month"]), "month by month in 2025")
        if case .trend(let card)? = whole.answer.card.visual {
            XCTAssertEqual(card.bars.count, 12, "not replaced by the last 6 months")
            XCTAssertEqual(card.title, "2025")
        } else {
            XCTFail("no trend card")
        }
    }

    func test_aMerchantsTrendOverAYear() {
        let spec = Spec(intent: "breakdown", period: Period(kind: "thisMonth"), groupBy: ["month"], merchantText: "Whole Foods")
        XCTAssertEqual(
            spoken(spec, "How has my Whole Foods spending changed this year?"),
            "Your spending at Whole Foods went up from $201 in January to $211 in November, and is $212 so far in December. December is already the highest month. That's $2,478 in total so far in 2026."
        )
    }

    func test_theMonthsOfAYearInProgressStopAtTheCurrentMonth() {
        let june = ReviewedQuestionTests.data(now: (2026, 6, 20))
        let answer = trace(Spec(intent: "breakdown", groupBy: ["month"]), "month by month this year", in: june)
        guard case .trend(let card)? = answer.answer.card.visual else { return XCTFail("no trend card") }
        XCTAssertEqual(card.bars.count, 6, "January to June, no bars for months to come")
        XCTAssertEqual(card.bars.last?.name, "June so far")
        XCTAssertTrue(answer.answer.spoken.hasSuffix("so far in 2026."), answer.answer.spoken)
    }

    func test_sinceADay() {
        let since = "You spent $984 in total since December 3."
        // The model takes "since December 3rd" for the day itself, or for this month.
        for form in [Period(kind: "namedDay", month: 12, day: 3), Period(kind: "thisMonth"), Period(kind: "sinceMonthStart")] {
            XCTAssertEqual(spoken(Spec(intent: "total", period: form), "How much have I spent since December 3rd?"), since)
        }
        XCTAssertEqual(spoken(Spec(intent: "total"), "How much have I spent since 12/3?"), since)
        XCTAssertEqual(spoken(Spec(intent: "total"), "How much have I spent since the 3rd of December?"), since)
        XCTAssertEqual(spoken(Spec(intent: "total"), "How much have I spent since Saturday?"), "You spent $40 in total since Saturday, December 12.")
        XCTAssertEqual(spoken(Spec(intent: "total"), "How much have I spent since last month?"), "You spent $3,215 in total since November 1.")
        XCTAssertEqual(
            spoken(Spec(intent: "total"), "How much did I spend since October 2025?"),
            "You spent $19,030 in total since October 1, 2025."
        )
        let card = trace(Spec(intent: "total"), "How much have I spent since December 3rd?").answer.card
        XCTAssertEqual(card.title, "Since December 3")
    }

    func test_theWeekOfADay() {
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: Period(kind: "namedDay", month: 12, day: 7)), "What did I spend the week of December 7th?"),
            "You spent $364 in total in the week of December 6."
        )
    }

    func test_aLongStretchOfDays() {
        let sentence = "You spent $5,634 in total in the last 120 days."
        XCTAssertEqual(spoken(Spec(intent: "total", period: Period(kind: "lastNDays", nDays: 90)), "How much did I spend in the last 120 days?"), sentence)
        XCTAssertEqual(spoken(Spec(intent: "total"), "How much did I spend in the last 120 days?"), sentence)
        XCTAssertTrue(spoken(Spec(intent: "total"), "How much did I spend in the last 365 days?").hasPrefix("You spent $"))
        XCTAssertEqual(spoken(Spec(intent: "total"), "How much did I spend in the last 3 weeks?"), "You spent $1,984 in total in the last 21 days.")
    }

    func test_whatCannotBeReadIsSaidSo() {
        let questions = [
            "How much did I spend before March?", "How much did I spend after October?", "How much did I spend until Friday?",
            "How much did I spend between October and December?", "How much did I spend from October to December?",
            "How much have I spent since my birthday?", "How much did I spend last quarter?", "How much did I spend in Q3?",
            "How much did I spend this summer?", "How much did I spend this weekend?", "How much did I spend at Christmas?",
            "How much did I spend 3 weeks ago?", "How much did I spend the day before yesterday?", "What did I spend this time last year?",
            "How much did I spend in the first two weeks of December?", "How much did I spend in the first half of December?",
            "What did I spend in March and April 2025?", "How much have I spent since last week?",
        ]
        for question in questions {
            for form in [Spec(intent: "total"), Spec(intent: "total", period: Period(kind: "thisMonth")), Spec(intent: "breakdown", groupBy: ["category"])] {
                XCTAssertEqual(spoken(form, question), cannotLookAtThat, question)
            }
        }
        XCTAssertEqual(
            spoken(Spec(intent: "compare", period: Period(kind: "thisMonth")), "Compare the first two weeks of December with November's."), cannotLookAtThat
        )
    }

    func test_aFuturePeriodIsRefusedAsFuture() {
        for question in ["How much will I spend tomorrow?", "What will I spend next month?", "How much did I spend in 2027?"] {
            XCTAssertEqual(spoken(Spec(intent: "total"), question), "I can't look ahead. Ask about today or earlier.", question)
        }
    }

    func test_aDateThatNeverExistsOrIsOutOfReach() {
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: Period(kind: "namedDay", month: 2, day: 29)), "What did I spend on February 29, 2025?"),
            "I couldn't make sense of that date. Try asking another way."
        )
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: Period(kind: "namedDay", month: 2, day: 29)), "What did I spend on February 29, 2024?"),
            "I can only look back as far as January 2025.", "it used to become January 1, 2025"
        )
        XCTAssertEqual(spoken(Spec(intent: "total"), "How much did I spend in 2023?"), "I can only look back as far as January 2025.")
        XCTAssertEqual(spoken(Spec(intent: "total"), "How much did I spend in December 2024?"), "I can only look back as far as January 2025.")
    }

    func test_aPeriodBeforeTheDataIsNotSaidToBeEmpty() {
        let late = Support.dataset()
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: Period(kind: "namedMonth", month: 10)), "How much did I spend in October 2025?", in: late),
            "I only have spending from June 3, 2026, so I can't answer for then."
        )
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: Period(kind: "monthsAgo", monthsAgo: 8)), "How much did I spend 8 months ago?", in: late),
            "I only have spending from June 3, 2026, so I can't answer for then."
        )
        XCTAssertEqual(
            spoken(Spec(intent: "transactions", period: Period(kind: "namedMonth", month: 5)), "What did I buy in May?", in: late),
            "I only have spending from June 3, 2026, so I can't answer for then."
        )
        XCTAssertEqual(spoken(Spec(intent: "total"), "How much did I spend in 2025?", in: late), "I only have spending from June 3, 2026, so I can't answer for then.")
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: Period(kind: "monthsAgo", monthsAgo: 6)), "How much did I spend in June?", in: late),
            "You spent $20 in total in June. Your data starts on Jun 3.", "partly inside the data, so cut and said"
        )
    }

    // MARK: Comparisons (reviews 3, 10)

    func test_aComparisonBeforeTheDataIsRefused() {
        let late = SpendingDataset(
            rows: [Support.row(11, 5, 30, "A"), Support.row(12, 3, 50, "A")], accounts: [], budget: nil, now: Support.now, calendar: Support.utc
        )
        XCTAssertEqual(
            spoken(Spec(intent: "compare", period: Period(kind: "thisMonth")), "How does this month compare to last month?", in: late),
            "I only have spending from November 5, 2026, so I can't make that comparison."
        )
        XCTAssertEqual(
            spoken(Spec(intent: "compare", period: Period(kind: "namedMonth", month: 11), comparePeriod: Period(kind: "namedMonth", month: 10)), "Compare November with October", in: late),
            "I only have spending from November 5, 2026, so I can't make that comparison."
        )
        XCTAssertEqual(
            spoken(Spec(intent: "compare", period: Period(kind: "thisMonth")), "Is this month more expensive than last month so far?"),
            "So far this month you spent $1,984 in total, $753 more than the same days of November, with General merchandise up $684 (mostly Big Co), Food and drink up $51 (mostly DoorDash) and Transportation up $18 (mostly Uber)."
        )
    }

    func test_aMonthAgainstTheSameMonthAYearBeforeIsNeverComparedWithNovember() {
        for question in ["Did I spend more this December than last?", "Compare December this year with last year", "Was this December higher than last December?"] {
            let answer = trace(Spec(intent: "compare", period: Period(kind: "thisMonth")), question)
            XCTAssertEqual(answer.answer.spoken, notYet, question)
            XCTAssertEqual(answer.result, .notYetSupported(.compare), question)
        }
    }

    func test_theDifferenceSaidIsTheDifferenceOfTheFiguresSaid() {
        let rows = [
            Support.row(10, 20, 1, "Seed"),
            Support.row(11, 3, Decimal(string: "40.40")!, "A"), Support.row(12, 3, Decimal(string: "40.20")!, "A"),
        ]
        let data = Support.dataset(rows)
        let answer = trace(Spec(intent: "compare", period: Period(kind: "thisMonth")), "Is this month more than last month?", in: data)
        XCTAssertEqual(answer.answer.spoken, "So far this month you spent $40 in total, about the same as the same days of November.")
        let big = Support.dataset([Support.row(10, 20, 1, "Seed"), Support.row(11, 3, Decimal(string: "1659.49")!, "A"), Support.row(12, 3, Decimal(string: "1757.79")!, "A")])
        XCTAssertEqual(
            spoken(Spec(intent: "compare", period: Period(kind: "thisMonth")), "Is this month more than last month?", in: big),
            "So far this month you spent $1,758 in total, $99 more than the same days of November, with Food and drink up $99 (mostly A)."
        )
    }

    // MARK: The measure (review 9)

    func test_aMeasureIsNeverSilentlyDropped() {
        let month = Period(kind: "thisMonth")
        let questions: [(String, Spec)] = [
            ("Which store do I go to most often?", Spec(intent: "breakdown", period: month, groupBy: ["merchant"])),
            ("Which store do I go to most often?", Spec(intent: "breakdown", metric: "count", period: month, groupBy: ["merchant"])),
            ("What's my average spend by category?", Spec(intent: "breakdown", period: month, groupBy: ["category"])),
            ("What's my average spend by category?", Spec(intent: "total", metric: "average", period: month)),
            ("Did I eat out more often than last month?", Spec(intent: "compare", period: month)),
            ("Did I eat out more often than last month?", Spec(intent: "compare", metric: "count", period: month)),
            ("What did I spend the least on?", Spec(intent: "breakdown", period: month, groupBy: ["category"])),
            ("What's my average monthly grocery spend?", Spec(intent: "total", period: month, categoryText: "groceries")),
            ("What do I spend on average per week?", Spec(intent: "total", period: month)),
        ]
        for (question, form) in questions { XCTAssertEqual(spoken(form, question), notYet, question) }
        XCTAssertEqual(
            spoken(Spec(intent: "total", metric: "count", period: month, categoryText: "groceries"), "How many times did I buy groceries this month?"),
            "You made 1 purchase on Groceries so far this month, $212 in total."
        )
        XCTAssertEqual(
            spoken(Spec(intent: "total", metric: "count", period: month), "How much did I spend this month?").hasPrefix("You made"), false,
            "a count the words never asked for is a sum"
        )
    }

    // MARK: Budget (review 8)

    func test_aBudgetIsOnlyThisMonthsOverallBudget() {
        let data = SpendingDataset(rows: ReviewedQuestionTests.data().rows, accounts: ReviewedQuestionTests.data().accounts, budget: facts, now: Support.now, calendar: Support.utc)
        let scope = "I can only tell you about this month's overall budget."
        let budgetAnswer = "Day 15 of 31. You've spent $700, $60 under. At this pace you'll finish about $120 under budget."
        for (question, period) in [
            ("Did I hit my budget last month?", Period(kind: "monthsAgo", monthsAgo: 1)),
            ("Did I stay within my budget last month?", Period(kind: "monthsAgo", monthsAgo: 1)),
            ("Did I go over budget last month?", Period(kind: "monthsAgo", monthsAgo: 1)),
            ("Did I go over budget in October?", Period(kind: "namedMonth", month: 10)),
        ] {
            XCTAssertEqual(spoken(Spec(intent: "budget", period: period), question, in: data), scope, question)
            XCTAssertEqual(spoken(Spec(intent: "budget"), question, in: data), scope, "\(question) with no period from the model")
        }
        XCTAssertEqual(spoken(Spec(intent: "budget", categoryText: "groceries"), "How's my groceries budget looking?", in: data), scope)
        XCTAssertEqual(spoken(Spec(intent: "budget"), "How much is left in my Whole Foods budget?", in: data), scope)
        for question in ["How's my budget looking?", "Am I going to go over?", "How much can I spend today?", "How much more can I spend this month?"] {
            XCTAssertEqual(spoken(Spec(intent: "budget", period: Period(kind: "monthsAgo", monthsAgo: 1)), question, in: data), budgetAnswer, question)
        }
    }

    // MARK: Amounts (reviews 4, 5, 15)

    func test_purchasesOverAnAmount() {
        let expected = "Your biggest purchases over $500 so far this month were $1,000.00 at Rent Co on Dec 1 and $600.00 at Big Co on Dec 5."
        let month = Period(kind: "thisMonth")
        XCTAssertEqual(spoken(Spec(intent: "transactions", period: month, minAmount: 500), "Show my purchases over $500 this month"), expected)
        XCTAssertEqual(spoken(Spec(intent: "transactions", period: month), "Show my purchases over $500 this month"), expected, "the model left the amount out")
        XCTAssertEqual(spoken(Spec(intent: "transactions", period: month, approximateAmount: 500), "Show my purchases over $500 this month"), expected, "the model took it for about")
        XCTAssertEqual(spoken(Spec(intent: "transactions", period: month, minAmount: 5), "Show my purchases over $500 this month"), expected, "or got the digits wrong")
        XCTAssertEqual(spoken(Spec(intent: "transactions", period: month), "Show my purchases over five hundred dollars this month"), expected)
    }

    func test_countsAndRangesOfAmounts() {
        let month = Period(kind: "thisMonth")
        XCTAssertEqual(
            spoken(Spec(intent: "total", metric: "count", period: month, maxAmount: 50), "How many purchases under fifty dollars this month?"),
            "You made 5 purchases under $50 so far this month, $97 in total."
        )
        XCTAssertEqual(
            spoken(Spec(intent: "transactions", period: Period(kind: "monthsAgo", monthsAgo: 1), minAmount: 20, maxAmount: 50), "Show charges between $20 and $50 last month"),
            "You made one purchase between $20 and $50 in November: $20.00 at Starbucks on Nov 3."
        )
        XCTAssertEqual(
            spoken(Spec(intent: "transactions", period: month, minAmount: 50, maxAmount: 20), "Show charges between $20 and $50 this month"),
            "Your biggest purchases between $20 and $50 so far this month were $30.00 at DoorDash on Dec 10, $20.00 at Starbucks on Dec 14 and $20.00 at Starbucks on Dec 12."
        )
    }

    func test_howManyTwentyDollarChargesStaysACount() {
        let month = Period(kind: "thisMonth")
        let sentence = "You made 2 purchases of about $20 so far this month, $40 in total."
        XCTAssertEqual(spoken(Spec(intent: "total", metric: "count", period: month, approximateAmount: 20), "How many $20 charges did I have this month?"), sentence)
        XCTAssertEqual(spoken(Spec(intent: "total", metric: "sum", period: month, approximateAmount: 20), "How many $20 charges did I have this month?"), sentence)
        XCTAssertEqual(spoken(Spec(intent: "total", period: month), "How many $20 charges did I have this month?"), sentence, "the words ask for the count")
    }

    func test_aDatesDigitsAreNotAnAmount() {
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: Period(kind: "namedDay", month: 12, day: 3), approximateAmount: 3, minAmount: 2025), "What did I spend on December 3rd, 2025?"),
            "You spent $50 in total on Wednesday, December 3, 2025."
        )
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: Period(kind: "thisMonth"), approximateAmount: 15), "How much did I spend this month, up to the 15th?"),
            "You spent $1,984 in total so far this month."
        )
    }

    func test_anAmountThatCannotBePlacedIsSaidSo() {
        let unclear = "I'm not sure which amount you mean. Try something like \"over 50 dollars\"."
        for question in ["Show purchases over a couple hundred", "Show purchases over a few hundred dollars", "Show purchases of $20 and $30"] {
            XCTAssertEqual(spoken(Spec(intent: "transactions", period: Period(kind: "thisMonth")), question), unclear, question)
        }
    }

    // MARK: Names (reviews 6, 13)

    func test_aSpokenNameMeetsItsWrittenOne() {
        let month = Period(kind: "thisMonth")
        XCTAssertEqual(spoken(Spec(intent: "total", period: month, merchantText: "seven eleven"), "How much did I spend at seven eleven this month?"), "You spent $9 in total at 7-Eleven so far this month.")
        XCTAssertEqual(spoken(Spec(intent: "total", period: month), "How much did I spend at seven eleven this month?"), "You spent $9 in total at 7-Eleven so far this month.", "the model dropped the name")
        XCTAssertEqual(spoken(Spec(intent: "total", period: month, merchantText: "door dash"), "How much did I spend at door dash this month?"), "You spent $30 in total at DoorDash so far this month.")
        XCTAssertEqual(spoken(Spec(intent: "total", period: month, merchantText: "Starbuks"), "How much did I spend at Starbuks this month?"), "You spent $40 in total at Starbucks so far this month.")
    }

    func test_aMerchantThatIsOnlyPartOfWhatWasAskedSaysSo() {
        let month = Period(kind: "thisMonth")
        let sentence = "You spent $18 in total at Uber so far this month. I didn't find Uber Eats, so this is for Uber."
        XCTAssertEqual(spoken(Spec(intent: "total", period: month, merchantText: "Uber"), "How much did I spend at Uber Eats this month?"), sentence)
        XCTAssertEqual(spoken(Spec(intent: "total", period: month, merchantText: "Uber Eats"), "How much did I spend at Uber Eats this month?"), sentence)
        XCTAssertEqual(spoken(Spec(intent: "total", period: month), "How much did I spend at Uber Eats this month?"), sentence)
        let withEats = ReviewedQuestionTests.data().rows + [Support.row(12, 11, 25, "Uber Eats")]
        let both = SpendingDataset(rows: withEats, accounts: [], budget: nil, now: Support.now, calendar: Support.utc)
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: month, merchantText: "Uber Eats"), "How much did I spend at Uber Eats this month?", in: both),
            "You spent $25 in total at Uber Eats so far this month."
        )
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: month, merchantText: "Whole"), "How much did I spend at Whole this month?"),
            "You spent $212 in total at Whole Foods so far this month.", "a shorter name that is inside a store's is not a broadening"
        )
    }

    func test_anUnknownStoreIsRefusedByNameNotAnsweredForEverything() {
        let month = Period(kind: "thisMonth")
        let refused = "I couldn't find a merchant called Zzyzx Hardware in your spending."
        for intent in ["total", "breakdown", "transactions", "lastPurchase", "compare"] {
            XCTAssertEqual(spoken(Spec(intent: intent, period: month), "How much did I spend at Zzyzx Hardware?"), refused, intent)
        }
        XCTAssertEqual(spoken(Spec(intent: "total", period: month, merchantText: "Zzyzx Hardware"), "How much did I spend at Zzyzx Hardware?"), refused)
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: month), "How much did I spend this month?"), spoken(Spec(intent: "total", period: month, merchantText: "Starbucks"), "How much did I spend this month?"),
            "a name the model made up for a question with no slot is dropped quietly"
        )
    }

    func test_subscriptionsSayFixedBills() {
        let month = Period(kind: "thisMonth")
        let answer = trace(Spec(intent: "total", period: month, fixedVariable: "fixed"), "How much did my subscriptions cost this month?")
        XCTAssertEqual(answer.answer.spoken, "You spent $1,000 in total on fixed bills so far this month.")
        guard case .total(let card)? = answer.answer.card.visual else { return XCTFail("no total card") }
        XCTAssertEqual(card.scope, "Fixed bills")
    }

    // MARK: January, and another time zone

    func test_theSameQuestionsInJanuary() {
        let january = ReviewedQuestionTests.data(now: (2027, 1, 10))
        XCTAssertEqual(spoken(Spec(intent: "total"), "How much did I spend last year?", in: january), "You spent $15,270 in total in 2026.")
        XCTAssertEqual(spoken(Spec(intent: "total"), "How much have I spent this year?", in: january), "I didn't find any spending so far in 2027.")
        XCTAssertEqual(spoken(Spec(intent: "total", period: Period(kind: "namedMonth", month: 12)), "How much did I spend last December?", in: january), "You spent $1,984 in total in December 2026.")
        XCTAssertEqual(spoken(Spec(intent: "total"), "How much did I spend in October 2025?", in: january), "You spent $1,287 in total in October 2025.")
        XCTAssertEqual(spoken(Spec(intent: "total"), "How much have I spent since December 3rd?", in: january), "You spent $984 in total since December 3, 2026.")
        XCTAssertEqual(spoken(Spec(intent: "total"), "How much have I spent since last month?", in: january), "You spent $1,984 in total since December 1, 2026.")
    }

    func test_theSameQuestionsInAnotherTimeZone() {
        for zone in ["America/Los_Angeles", "Asia/Tokyo", "Pacific/Auckland"] {
            let calendar = ReviewedQuestionTests.calendar(zone)
            let data = ReviewedQuestionTests.data(calendar: calendar)
            XCTAssertEqual(spoken(Spec(intent: "total"), "How much did I spend in October 2025?", in: data), "You spent $1,287 in total in October 2025.", zone)
            XCTAssertEqual(spoken(Spec(intent: "total"), "How much have I spent since December 3rd?", in: data), "You spent $984 in total since December 3.", zone)
            XCTAssertEqual(spoken(Spec(intent: "total"), "How much have I spent this year?", in: data), "You spent $15,270 in total so far in 2026.", zone)
            XCTAssertEqual(spoken(Spec(intent: "total"), "What did I spend on December 3rd, 2025?", in: data), "You spent $50 in total on Wednesday, December 3, 2025.", zone)
            XCTAssertEqual(spoken(Spec(intent: "total"), "How much did I spend in the last 120 days?", in: data), "You spent $5,634 in total in the last 120 days.", zone)
            XCTAssertEqual(spoken(Spec(intent: "total"), "What did I spend the week of December 7th?", in: data), "You spent $364 in total in the week of December 6.", zone)
        }
    }
}
