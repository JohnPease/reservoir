import XCTest
@testable import Reservoir

final class QuestionGroundingTests: XCTestCase {
    private typealias G = QuestionGrounding
    private let utc = SpendingTestSupport.utc

    private func day(_ question: String) -> String {
        G.explicitDay(in: question, calendar: utc).map { "\($0.month)/\($0.day)" } ?? "nil"
    }

    func test_fixedVariableWords() {
        for text in ["my bills", "Fixed costs", "recurring charges", "Subscriptions?", "everyday spending", "variable stuff",
                     "discretionary", "day-to-day spend", "Day to day"] {
            XCTAssertTrue(G.mentionsFixedVariable(text), text)
        }
        for text in ["How much yesterday?", "billboard", "Am I on track?", "fix it"] {
            XCTAssertFalse(G.mentionsFixedVariable(text), text)
        }
    }

    func test_numbersPendingAndManualWords() {
        XCTAssertTrue(G.mentionsNumber("over $50"))
        XCTAssertFalse(G.mentionsNumber("over fifty"))
        XCTAssertTrue(G.mentionsPending("any Pending charges"))
        XCTAssertFalse(G.mentionsPending("charges"))
        for text in ["manual entries", "added by hand", "things I added myself", "cash purchases"] {
            XCTAssertTrue(G.mentionsManual(text), text)
        }
        XCTAssertFalse(G.mentionsManual("handbag purchases"))
    }

    func test_explicitDatesGiveMonthAndDay() {
        XCTAssertEqual(day("What did I spend on December 3rd?"), "12/3")
        XCTAssertEqual(day("How much on the 3rd of December?"), "12/3")
        XCTAssertEqual(day("spending on 12/3"), "12/3")
        XCTAssertEqual(day("on Apr 9, 2026"), "4/9")
        XCTAssertEqual(day("the 9th of April please"), "4/9")
        XCTAssertEqual(day("spent on March 14"), "3/14")
    }

    func test_nothingButAMonthAndDayIsADate() {
        for text in ["last month", "How much on Tuesday?", "in December", "3 coffees", "yesterday", "December 2026",
                     "this week", "over the last 30 days", "at 5pm tomorrow"] {
            XCTAssertEqual(day(text), "nil", text)
        }
    }

    func test_dayPatternDimensionFromWords() {
        XCTAssertEqual(G.dayPatternDimension("first or second half"), .monthHalf)
        XCTAssertEqual(G.dayPatternDimension("which week of the month"), .weekOfMonth)
        XCTAssertEqual(G.dayPatternDimension("which days of the month"), .dayOfMonth)
        XCTAssertEqual(G.dayPatternDimension("day of the week"), .weekday)
        XCTAssertEqual(G.dayPatternDimension("something else"), .weekday)
    }

    func test_monthAndDayFromTextRejectsAmbiguousOrOutOfRange() {
        XCTAssertNil(G.monthAndDay(inText: "13/40"))
        XCTAssertNil(G.monthAndDay(inText: "May 3 and 4"))
        XCTAssertNil(G.monthAndDay(inText: "3rd"))
        XCTAssertEqual(G.monthAndDay(inText: "may 5th")?.month, 5)
    }

    // MARK: - Shape rules

    private typealias P = RawQuery.Period

    private func refine(_ raw: RawQuery, _ question: String, fromDate: Bool = false) -> RawQuery {
        G.refine(raw, question: question, periodFromDate: fromDate)
    }

    func test_aCountWithoutSplitWordsIsOneTotal() {
        let model = RawQuery(intent: .breakdown, metric: .count, groupBy: [.category])
        for question in ["How many lunch purchases did I make?", "How many times did I fill up?"] {
            let result = refine(model, question)
            XCTAssertEqual(result.intent, .total, question)
            XCTAssertEqual(result.groupBy, [], question)
            XCTAssertEqual(result.metric, .count)
        }
        for question in ["How many purchases by store?", "Which stores, how many each?", "How many per week, split by card"] {
            XCTAssertEqual(refine(model, question).intent, .breakdown, question)
        }
        XCTAssertEqual(refine(RawQuery(intent: .breakdown, groupBy: [.category]), "Where did it go?").intent, .breakdown)
    }

    func test_averageWordsSetTheAverageMetric() {
        for question in ["What's my average fuel stop?", "my avg lunch", "the typical trip", "How much on average?"] {
            XCTAssertEqual(refine(RawQuery(intent: .total, metric: .sum), question).metric, .average, question)
        }
        XCTAssertEqual(refine(RawQuery(intent: .total), "How much did I spend?").metric, nil)
        XCTAssertEqual(refine(RawQuery(intent: .budget), "average budget").metric, nil)
        XCTAssertEqual(refine(RawQuery(intent: .unsupported), "average weather").metric, nil)
    }

    func test_twoNamedMonthsFillTheComparison() {
        let model = RawQuery(intent: .compare, period: P(.thisMonth), comparePeriod: P(.lastNDays, nDays: 30))
        for question in ["Compare July with June", "Why was July lower than June?", "Jul vs Jun spending"] {
            let result = refine(model, question)
            XCTAssertEqual(result.period, P(.namedMonth, month: 7), question)
            XCTAssertEqual(result.comparePeriod, P(.namedMonth, month: 6), question)
        }
        XCTAssertEqual(refine(model, "Was it more in May's total than April's?").period, P(.namedMonth, month: 5))
        XCTAssertEqual(refine(model, "Is Aug above Sept?").comparePeriod, P(.namedMonth, month: 9))
        XCTAssertEqual(refine(model, "compare July with July").period, model.period)
        XCTAssertEqual(refine(model, "Compare July with last month").period, model.period)
        XCTAssertEqual(refine(model, "how may I compare June with July", fromDate: true).period, model.period)
        XCTAssertEqual(refine(RawQuery(intent: .total, period: P(.thisMonth)), "July and June").period, P(.thisMonth))
        XCTAssertEqual(G.monthsMentioned("may I compare June"), [6])
        XCTAssertEqual(G.monthsMentioned("May versus June"), [6], "capitalised first word is not a month")
        XCTAssertEqual(G.monthsMentioned("Compare May with June"), [5, 6])
        XCTAssertEqual(G.monthsMentioned("we march on"), [])
    }

    func test_dayPatternPhrasesSetTheIntentAndGrouping() {
        let model = RawQuery(intent: .compare)
        XCTAssertEqual(refine(model, "Do I spend more in the first or second half of the month?").groupBy, [.monthHalf])
        let early = refine(model, "Is it heavier early or late in the month?")
        XCTAssertEqual(early.intent, .dayPattern)
        XCTAssertEqual(early.groupBy, [.monthHalf])
        XCTAssertEqual(refine(model, "start or end of the month?").groupBy, [.monthHalf])
        XCTAssertEqual(refine(RawQuery(intent: .total), "Which week of the month costs most?").groupBy, [.weekOfMonth])
        XCTAssertEqual(refine(RawQuery(intent: .breakdown), "Which days of the month hurt?").groupBy, [.dayOfMonth])
        let weekday = refine(RawQuery(intent: .total), "Which day of the week do I spend most?")
        XCTAssertEqual(weekday.intent, .dayPattern)
        XCTAssertEqual(weekday.groupBy, [.weekday])
        XCTAssertEqual(refine(RawQuery(intent: .total), "Do weekdays cost more?").intent, .dayPattern)
        XCTAssertEqual(refine(RawQuery(intent: .breakdown, groupBy: [.weekday]), "break down by day of the week, most first").intent, .breakdown)
        XCTAssertEqual(refine(RawQuery(intent: .total), "What did I spend on weekdays?").intent, .total)
        XCTAssertEqual(refine(RawQuery(intent: .lastPurchase), "what day of the month is rent due").intent, .lastPurchase)
        XCTAssertEqual(refine(RawQuery(intent: .budget), "first half of the month").intent, .budget)
        XCTAssertEqual(refine(RawQuery(intent: .dayPattern, groupBy: [.monthHalf]), "which half").groupBy, [.monthHalf])
    }

    func test_cardAndAccountWordsAddAnAccountSplit() {
        let total = refine(RawQuery(intent: .total, categoryText: "gas"), "Which card do I use most for gas?")
        XCTAssertEqual(total.intent, .breakdown)
        XCTAssertEqual(total.groupBy, [.account])
        for question in ["What card is it on?", "Spend by card", "totals per account", "which account"] {
            XCTAssertEqual(refine(RawQuery(intent: .breakdown, groupBy: [.category]), question).groupBy, [.category, .account], question)
        }
        XCTAssertEqual(refine(RawQuery(intent: .breakdown, groupBy: [.account]), "which card").groupBy, [.account])
        XCTAssertEqual(refine(RawQuery(intent: .total), "How much did I spend on my card?").intent, .total)
        XCTAssertEqual(refine(RawQuery(intent: .transactions), "which card").intent, .transactions)
    }

    func test_billsVersusEverydayIsASplit() {
        let model = RawQuery(intent: .total, fixedVariable: .fixed)
        for question in ["How much went to bills versus everyday spending?", "fixed vs variable", "subscriptions or discretionary", "bills and day-to-day"] {
            let result = refine(model, question)
            XCTAssertEqual(result.intent, .breakdown, question)
            XCTAssertEqual(result.groupBy, [.fixedVariable], question)
            XCTAssertNil(result.fixedVariable, question)
        }
        let only = refine(model, "How much did I pay in bills?")
        XCTAssertEqual(only.intent, .total)
        XCTAssertEqual(only.fixedVariable, .fixed)
        XCTAssertEqual(refine(RawQuery(intent: .budget), "bills versus everyday").intent, .budget)
    }

    func test_aChargeWithAnAmountIsATransactionList() {
        let model = RawQuery(intent: .lastPurchase, approximateAmount: 84)
        for question in ["What was that $84 charge?", "the 84 dollar purchase", "that 84 transaction", "an 84 payment"] {
            XCTAssertEqual(refine(model, question).intent, .transactions, question)
        }
        XCTAssertEqual(refine(RawQuery(intent: .total, approximateAmount: 84), "that $84 charge").intent, .transactions)
        XCTAssertEqual(refine(RawQuery(intent: .lastPurchase), "that charge").intent, .lastPurchase)
        XCTAssertEqual(refine(model, "around $84 on Tuesday").intent, .lastPurchase)
        XCTAssertEqual(refine(RawQuery(intent: .breakdown, approximateAmount: 84), "that $84 charge").intent, .breakdown)
    }

    func test_whatDoIPayForAMerchantIsALastPurchase() {
        let model = RawQuery(intent: .total, merchantText: "Hulu")
        for question in ["How much do I pay for Hulu?", "What does Hulu cost me?", "What does the Hulu thing cost me", "What's my Hulu subscription?"] {
            XCTAssertEqual(refine(model, question).intent, .lastPurchase, question)
        }
        XCTAssertEqual(refine(model, "How much did I pay for Hulu?").intent, .total)
        XCTAssertEqual(refine(RawQuery(intent: .total, period: P(.thisMonth), merchantText: "Hulu"), "How much do I pay for Hulu?").intent, .total)
        XCTAssertEqual(refine(RawQuery(intent: .total), "How much do I pay for stuff?").intent, .total)
        XCTAssertEqual(refine(RawQuery(intent: .breakdown, merchantText: "Hulu"), "What do I pay for Hulu?").intent, .breakdown)
    }
}
