import XCTest
@testable import Reservoir

/// Ordinary questions that name no store, no odd stretch of time and no odd amount, in the many ways
/// people ask them. Every refusal rule has a negative list: these must trip none of them, or a good
/// question would be refused to catch a bad one.
final class OrdinaryQuestionsTests: XCTestCase {
    private typealias Support = SpendingTestSupport

    private let questions = [
        "How much did I spend today?", "What did I spend yesterday?", "How much have I spent this week?", "What was my spending last week?",
        "How much did I spend in the last 30 days?", "What did I spend on Friday?", "How much did I spend on December 3rd?",
        "How much did I spend on the 5th?", "Show my biggest purchases from last month",
        "List everything I bought on Saturday", "What are my top 5 purchases for this month?", "How much went to bills versus everyday spending?",
        "How much do I spend on average per week?", "How much did I spend on my card this month?", "What did I put on my credit card last month?",
        "How much did I pay with my debit card?", "Which card did I use the most for purchases this month?", "How much did I spend on my cards?",
        "Break this month down by category", "Where did my money go for the month?", "How much did I spend on subscriptions?",
        "How much for the whole month?", "How much did I spend for all of last year?", "What have I spent so far this year to date?",
        "Spending for the past 2 weeks", "How much have I spent since the start of the month?", "Tell me about my spending for this month",
        "Give me my total for last month", "How much did I spend compared to last month?", "Is it more than last month to date?",
        "How does this month compare to last month?", "What did I spend up to today?", "Who did I spend the most with this month?",
        "How much for the year?", "What do I spend on a typical day?",
        "How much did I spend on days I eat out?", "Which day did I spend the most on?",
        "What was my biggest purchase this month?", "How much did I spend for everything last month?", "What did I spend on all of it?",
        "How much did I spend on it?", "How much have I spent on bills this month?", "What did I spend on fixed bills?", "Any pending charges?",
        "How much have I spent on things I added by hand?", "How much did I spend from my bank last week?", "What did I spend with that card?",
        "How much did I spend in total?", "How much money did I spend in January?",
        "How much is my spending up to now?", "How many purchases did I make this month?", "What's the total for my cards?",
        "What did I put towards bills?", "How much went out on Tuesday?",
        "How much did I spend on my statement?", "How much for each month this year?",
        "What did I spend per month last year?", "Which of my cards is the biggest?",
        "Am I spending more than I used to?", "How much have I spent so far?",
        "What did I spend in all of December?", "What did I spend over the past year?", "What did I spend during the last 6 months?",
        "How much did I spend in the last year?", "How much have I spent in the past 90 days?", "What was my spending like in February?",
        "What do I owe on my cards?", "How much did I spend compared to November's?", "What was last month's total?", "How does today's spending look?",
        "What did I spend on my last statement?", "What did I spend in this billing cycle?", "How much did I spend on stuff this month?", "What's my spending for the last few days?",
    ]

    /// Questions the first version of this list took for ordinary. Each states a part of a period, a recurring
    /// day, a time of day or two periods at once, and Reservoir cannot answer it: it says so instead of
    /// answering for the whole month (round 2 moved them here).
    private let refusedQuestions = [
        "What did I spend at the end of last month?", "What did I spend on Thursdays?", "What did I spend on weekdays?",
        "How much did I spend at the beginning of the year?", "What did I spend at the start of this month?",
        "How much did I spend in the first week of the month?", "How much did I spend in the evenings?",
        "What do I spend on average on a Friday?",
        "Did I spend more last month than this month?",
    ]

    func test_theQuestionsMovedOutOfTheOrdinaryListAreRefused() {
        for question in refusedQuestions {
            XCTAssertEqual(
                QuestionPeriod.read(question, intent: .total, now: Support.now, calendar: Support.utc), .refusal(.unsupportedPeriod), question
            )
        }
    }

    func test_noOrdinaryQuestionHasANameSlot() {
        for question in questions {
            XCTAssertEqual(QuestionNames.slots(in: question), [], question)
        }
    }

    func test_noOrdinaryQuestionIsRefusedForItsTimeOrAmount() {
        for question in questions {
            for intent in [RawQuery.Intent.total, .breakdown, .transactions] {
                let reading = QuestionPeriod.read(question, intent: intent, now: Support.now, calendar: Support.utc)
                if case .refusal(let rejection) = reading { XCTFail("\(question) (\(intent)) was refused: \(rejection)") }
            }
            XCTAssertNotEqual(QuestionAmounts.read(question), .unclear, question)
        }
    }

    func test_noOrdinaryQuestionGetsAnAmountItNeverStated() {
        for question in questions {
            guard case .amounts(let amounts) = QuestionAmounts.read(question) else { continue }
            XCTAssertEqual(amounts, QuestionAmounts.Amounts(), question)
        }
    }

    func test_aQuestionWithNoMeasureWordsHasNoMeasure() {
        for question in questions where !["How many", "average", "typical", "how many"].contains(where: question.contains) {
            XCTAssertNil(QuestionGrounding.askedMeasure(question), question)
        }
    }
}
