import XCTest
@testable import Reservoir

final class QuestionGroundingTests: XCTestCase {
    private typealias G = QuestionGrounding
    private let utc = SpendingTestSupport.utc

    private func day(_ question: String) -> String {
        G.explicitDay(in: question, calendar: utc).map { "\($0.month)/\($0.day)" + ($0.year.map { "/\($0)" } ?? "") } ?? "nil"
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

    func test_pendingAndManualWords() {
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
        XCTAssertEqual(day("on Apr 9, 2026"), "4/9/2026")
        XCTAssertEqual(day("December 3rd, 2025"), "12/3/2025")
        XCTAssertEqual(day("spent on 12/3/2025"), "12/3/2025")
        XCTAssertEqual(day("spent on 12/3/25"), "12/3/2025")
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
        G.refine(raw, question: question, periodFromDate: fromDate, now: SpendingTestSupport.now, calendar: SpendingTestSupport.utc)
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
        XCTAssertEqual(refine(model, "Compare the first two weeks of July with June").period, model.period)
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
        for question in ["What was that $84 charge?", "the 84 dollar purchase", "that 84 dollars payment", "an $84 transaction", "that 84 transaction", "an 84 payment"] {
            XCTAssertEqual(refine(model, question).intent, .transactions, question)
        }
        let count = refine(RawQuery(intent: .total, metric: .count, approximateAmount: 20), "How many $20 charges did I have?")
        XCTAssertEqual(count.intent, .total, "a count of charges stays a count")
        XCTAssertEqual(count.metric, .count)
        XCTAssertEqual(count.approximateAmount, 20)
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
        XCTAssertEqual(refine(RawQuery(intent: .total, period: P(.monthsAgo, monthsAgo: 1), merchantText: "Hulu"), "How much do I pay for Hulu?").intent, .total)
        XCTAssertEqual(refine(RawQuery(intent: .total), "How much do I pay for stuff?").intent, .total)
        XCTAssertEqual(refine(RawQuery(intent: .breakdown, merchantText: "Hulu"), "What do I pay for Hulu?").intent, .breakdown)
    }

    // MARK: - Counted lists, bill categories, N days, actions

    func test_aCountedListSetsTheLimitAndTheSort() {
        let list = RawQuery(intent: .transactions)
        for (question, count) in [
            ("What were the five biggest things I bought?", 5), ("Show me my three largest purchases", 3), ("Top 10 transactions", 10),
            ("my 7 most expensive charges", 7), ("the top twelve buys", 12), ("List the 4 biggest", 4),
        ] {
            let result = refine(list, question)
            XCTAssertEqual(result.limit, count, question)
            XCTAssertEqual(result.sort, .largestFirst, question)
        }
        XCTAssertEqual(refine(RawQuery(intent: .transactions, sort: .newestFirst), "my top 3 charges").sort, .newestFirst)
        for intent in [RawQuery.Intent.total, .breakdown] {
            let result = refine(RawQuery(intent: intent, groupBy: [.category]), "What were my five biggest purchases?")
            XCTAssertEqual(result.intent, .transactions)
            XCTAssertEqual(result.sort, .largestFirst)
            XCTAssertEqual(result.groupBy, [])
            XCTAssertEqual(result.limit, 5)
        }
        let categories = refine(RawQuery(intent: .breakdown, groupBy: [.category]), "Top categories last month")
        XCTAssertEqual(categories.intent, .breakdown)
        XCTAssertNil(categories.limit)
        XCTAssertEqual(refine(RawQuery(intent: .breakdown, groupBy: [.category]), "my top 3 categories").intent, .breakdown)
        XCTAssertEqual(refine(RawQuery(intent: .transactions), "my biggest purchases").limit, nil)
        XCTAssertEqual(refine(RawQuery(intent: .transactions), "100 biggest purchases").limit, nil)
        XCTAssertEqual(refine(RawQuery(intent: .budget), "my top 3 purchases").limit, nil)
        XCTAssertEqual(refine(RawQuery(intent: .total), "How much did the top 3 items cost").intent, .transactions)
        XCTAssertEqual(G.countedList("five dollars is the biggest"), nil, "the number must sit beside the marker")
    }

    func test_billsNamedAsACategoryBecomeTheFixedFilter() {
        for text in ["fixed bills", "bills", "recurring bills", "my subscriptions", "the fixed spending"] {
            let result = refine(RawQuery(intent: .total, categoryText: text), "How much was \(text)?")
            XCTAssertNil(result.categoryText, text)
            XCTAssertEqual(result.fixedVariable, .fixed, text)
        }
        let merchant = refine(RawQuery(intent: .total, merchantText: "recurring"), "my recurring")
        XCTAssertNil(merchant.merchantText)
        XCTAssertEqual(merchant.fixedVariable, .fixed)
        for text in ["everyday", "discretionary spending", "variable"] {
            let result = refine(RawQuery(intent: .total, categoryText: text), "How much \(text)?")
            XCTAssertNil(result.categoryText, text)
            XCTAssertEqual(result.fixedVariable, .variable, text)
        }
        let breakdown = RawQuery(intent: .breakdown, groupBy: [.category], categoryText: "fixed bills")
        let asked = refine(breakdown, "How much of my spending last month was fixed bills?")
        XCTAssertEqual(asked.intent, .total)
        XCTAssertEqual(asked.groupBy, [])
        XCTAssertEqual(refine(breakdown, "What did my fixed bills come to?").intent, .total)
        XCTAssertEqual(refine(breakdown, "Where did my fixed bills go?").intent, .breakdown)
        XCTAssertEqual(refine(breakdown, "Which of my fixed bills cost the most?").intent, .breakdown)
        XCTAssertEqual(refine(breakdown, "Break down my fixed bills").intent, .breakdown)
        XCTAssertEqual(refine(RawQuery(intent: .total, categoryText: "bills and gas"), "bills and gas").categoryText, "bills and gas")
        XCTAssertEqual(refine(RawQuery(intent: .total, categoryText: "Netflix bill"), "Netflix bill").fixedVariable, nil)
        let split = refine(RawQuery(intent: .total, categoryText: "bills"), "What were my bills vs everyday spending")
        XCTAssertEqual(split.groupBy, [.fixedVariable])
        XCTAssertNil(split.fixedVariable)
    }

    func test_billsOrEverydayWordsInATotalSetTheFilter() {
        let total = RawQuery(intent: .total, period: P(.monthsAgo, monthsAgo: 1))
        for question in ["What did my recurring bills come to last month?", "How much were my subscriptions this month?", "fixed costs last month"] {
            XCTAssertEqual(refine(total, question).fixedVariable, .fixed, question)
        }
        for question in ["How much everyday spending last month?", "my discretionary total", "variable spend this month"] {
            XCTAssertEqual(refine(total, question).fixedVariable, .variable, question)
        }
        XCTAssertEqual(refine(RawQuery(intent: .compare), "Are my bills higher than last month?").fixedVariable, .fixed)
        XCTAssertNil(refine(total, "How much last month?").fixedVariable)
        XCTAssertNil(refine(RawQuery(intent: .total, merchantText: "Netflix"), "How much is my Netflix subscription").fixedVariable)
        XCTAssertNil(refine(RawQuery(intent: .total, categoryText: "gas"), "How much for gas bills").fixedVariable)
        XCTAssertNil(refine(RawQuery(intent: .total, accountText: "Chase"), "bills on my Chase card").fixedVariable)
        let split = refine(total, "What were my bills vs everyday spending")
        XCTAssertEqual(split.groupBy, [.fixedVariable])
        XCTAssertNil(split.fixedVariable)
        XCTAssertNil(refine(RawQuery(intent: .lastPurchase), "When did I last pay my bills").fixedVariable)
        XCTAssertNil(refine(RawQuery(intent: .breakdown), "Where did my bills go").fixedVariable)
        XCTAssertEqual(refine(RawQuery(intent: .total, fixedVariable: .variable), "my bills").fixedVariable, .variable)
    }

    func test_lastNDaysIsAnExactDayCount() {
        let model = RawQuery(intent: .total, period: P(.lastWeek, nDays: 7))
        for (question, days) in [
            ("How much have I spent in the last 7 days?", 7), ("over the past 14 days", 14), ("the previous ten days", 10),
            ("spending in the last thirty days", 30), ("last 200 days", 200), ("last 120 days", 120), ("last 365 days", 365),
            ("last 3 weeks", 21), ("past two weeks", 14), ("the previous 7 weeks", 49),
        ] {
            XCTAssertEqual(refine(model, question).period, P(.lastNDays, nDays: days), question)
        }
        XCTAssertEqual(refine(model, "How much last week", fromDate: false).period, model.period)
        XCTAssertEqual(refine(model, "the last 7 days", fromDate: true).period, model.period)
        XCTAssertEqual(refine(model, "last 0 days").period, model.period)
        XCTAssertEqual(refine(model, "the last few days").period, P(.lastNDays, nDays: 3))
        XCTAssertEqual(refine(model, "the last couple of days").period, P(.lastNDays, nDays: 2))
        XCTAssertEqual(refine(model, "last 7 months").period?.kind, .lastNMonths)
    }

    func test_leavingThingsOutIsRefusedForEveryIntent() {
        for question in [
            "How much excluding rent?", "everything except groceries", "not counting rent", "without bills", "besides rent", "minus the rent", "ignoring Amazon",
            "not including Netflix", "other than rent", "apart from bills", "aside from groceries", "leaving out rent", "everything but gas", "all but rent",
            "but not groceries", "Excludes Amazon",
        ] {
            for intent in [RawQuery.Intent.total, .breakdown, .compare, .transactions, .lastPurchase, .dayPattern, .budget] {
                XCTAssertEqual(refine(RawQuery(intent: intent), question).refusal, .exclusion, "\(question) \(intent)")
            }
        }
        // It is checked before the period and the amount, and an action request still wins.
        XCTAssertEqual(refine(RawQuery(intent: .total), "How much since my birthday excluding rent over a couple hundred?").refusal, .exclusion)
        XCTAssertEqual(refine(RawQuery(intent: .total), "Send $20 to Alex excluding rent").intent, .unsupported)
        for question in ["How much did I spend at Target?", "How much did I spend, including rent?", "Is spending up compared to last month?", "all of last month", "What did I spend on everything?"] {
            XCTAssertNil(refine(RawQuery(intent: .total), question).refusal, question)
        }
    }

    func test_aShareAHabitAndTheNthBiggest() {
        for question in ["What percent of my spending is rent?", "percentage", "What share of my spending is rent?", "fraction of it", "a proportion of it", "Is rent 50% of it?"] {
            XCTAssertTrue(G.asksForAShare(question, grounded: []), question)
            XCTAssertEqual(refine(RawQuery(intent: .total), question).refusal, .notYetSupported, question)
        }
        XCTAssertFalse(G.asksForAShare("What did I spend at Percent Coffee?", grounded: ["Percent Coffee"]))
        XCTAssertFalse(G.asksForAShare("What did I spend at Percent Coffee?", grounded: []), "a name slot")
        XCTAssertEqual(G.askedMeasure("How much do I usually spend?"), .average)
        XCTAssertEqual(G.askedMeasure("How much do I normally spend?"), .average)
        XCTAssertEqual(G.askedMeasure("How much do I typically spend?"), .average)
        XCTAssertEqual(G.askedMeasure("How much do I generally spend?"), .average)
        for question in ["What's my second biggest purchase?", "my third largest charge", "the 4th most expensive purchase", "fifth highest", "2nd priciest"] {
            XCTAssertTrue(G.asksForTheNthBiggest(question), question)
        }
        for question in ["What's my biggest purchase?", "my second purchase", "the second most recent", "top 5 purchases", "the first biggest"] {
            XCTAssertFalse(G.asksForTheNthBiggest(question), question)
        }
        XCTAssertTrue(G.asksForTheSmallestPurchases("What are my cheapest purchases?", intent: .total))
        XCTAssertTrue(G.asksForTheSmallestPurchases("What are my smallest?", intent: .transactions))
        XCTAssertTrue(G.asksForTheSmallestPurchases("my least expensive charge", intent: .total))
        XCTAssertFalse(G.asksForTheSmallestPurchases("Which category did I spend the least on?", intent: .breakdown))
        XCTAssertFalse(G.asksForTheSmallestPurchases("purchases of at least $50", intent: .total))
    }

    func test_moneyThatIsNotSpending() {
        for question in [
            "How much did I earn?", "my income", "What's my balance?", "my net worth", "What do I owe?", "what I owed", "How much did I get refunded?",
            "How much did I get back?", "How much did I save?", "How much did I make?", "How much money do I make?", "my refunds",
        ] {
            XCTAssertTrue(G.asksAboutOtherMoney(question, grounded: [], isBudget: false), question)
        }
        for question in [
            "How do I get back on track?", "How many purchases did I make?", "What purchases did I make at the market", "How much did I spend at Save Mart?",
            "How much did I spend at Balance Yoga?", "When do I get back to Target", "What did I buy and make?",
        ] {
            XCTAssertFalse(G.asksAboutOtherMoney(question, grounded: [], isBudget: false), question)
        }
        XCTAssertFalse(G.asksAboutOtherMoney("Will I save anything this month?", grounded: [], isBudget: true))
        XCTAssertTrue(G.asksAboutOtherMoney("Will I save anything this month?", grounded: [], isBudget: false))
        XCTAssertFalse(G.asksAboutOtherMoney("How much did I spend at Save Mart?", grounded: ["Save Mart"], isBudget: false))
        XCTAssertEqual(refine(RawQuery(intent: .total), "How much did I earn this month?").intent, .unsupported)
        XCTAssertEqual(refine(RawQuery(intent: .budget), "What's my balance?").intent, .unsupported)
    }

    func test_aBudgetHasNoHistory() {
        for question in ["When did I last go over budget?", "How often have I gone over budget?", "How many times have I gone over budget?", "What was the last time I went over budget?"] {
            XCTAssertTrue(G.asksForBudgetHistory(question), question)
            XCTAssertEqual(refine(RawQuery(intent: .budget), question).refusal, .budgetScope, question)
        }
        for question in ["When did I go over budget this month?", "Will my budget last the month?", "How's my budget looking?"] {
            XCTAssertFalse(G.asksForBudgetHistory(question), question)
        }
    }

    func test_actionRequestsAreUnsupported() {
        for question in ["Send twenty dollars to Alex", "Transfer fifty dollars to savings", "Set a reminder to pay rent",
                         "please send money to Sam", "Hey, can you venmo Kim", "Could you move $20 to savings", "Pay Alex 20 dollars",
                         "Cancel my subscription", "Remind me to check my budget", "schedule a payment"] {
            XCTAssertEqual(refine(RawQuery(intent: .total, merchantText: "Alex"), question).intent, .unsupported, question)
            XCTAssertTrue(G.asksForAnAction(question), question)
        }
        XCTAssertEqual(refine(RawQuery(intent: .budget), "Send twenty dollars to Alex").intent, .unsupported)
        for question in ["How much did I spend at Target", "How much do I pay for Spotify", "Did I pay rent", "Pay for what?",
                         "What did I send to Alex?", "Pay my bill", "", "please"] {
            XCTAssertFalse(G.asksForAnAction(question), question)
        }
        XCTAssertEqual(refine(RawQuery(intent: .total, merchantText: "Target"), "How much did I spend at Target").intent, .total)
    }

    func test_whatDoIPayWidensToTheModelsDefaultPeriod() {
        let model = RawQuery(intent: .total, period: P(.thisMonth), merchantText: "Spotify")
        for question in ["How much do I pay for Spotify?", "What does Spotify cost me?", "What's my Spotify subscription?"] {
            let result = refine(model, question)
            XCTAssertEqual(result.intent, .lastPurchase, question)
            XCTAssertNil(result.period, question)
        }
        for question in ["What do I pay for Spotify each month", "What do I pay for Spotify this year", "What do I pay for Spotify on Friday",
                         "What do I pay for Spotify since March", "What do I pay for Spotify in June", "What do I pay for Spotify on 3/4",
                         "What do I pay for Spotify today", "What does Spotify cost me per week"] {
            XCTAssertEqual(refine(model, question).intent, .total, question)
        }
        XCTAssertFalse(G.namesPeriod("How much do I pay for Spotify"))
        XCTAssertTrue(G.namesPeriod("a month ago"))
    }

#if DEBUG
    func test_rulesLeaveEveryCatalogAndHeldOutFixtureAsExpected() {
        for fixture in AskHarnessFixtures.all + AskHarnessFixtures.heldOut {
            let e = fixture.expected
            let input = RawQuery(
                intent: e.intent ?? .total, metric: e.metric, period: e.period, comparePeriod: e.comparePeriod,
                groupBy: e.groupBy ?? [], merchantText: e.merchantText?.first, categoryText: e.categoryText?.first,
                accountText: e.accountText?.first, fixedVariable: e.fixedVariable, approximateAmount: e.approximateAmount,
                pendingOnly: e.pendingOnly, manualOnly: e.manualOnly, limit: e.limit, sort: e.sort
            )
            let output = refine(input, fixture.phrase)
            XCTAssertEqual(output.intent, input.intent, fixture.phrase)
            // "This December than last" names two years, which the form has no room for: Swift fills them in.
            if fixture.item != 48 { XCTAssertEqual(output.period, input.period, fixture.phrase) }
            XCTAssertEqual(output.groupBy, input.groupBy, fixture.phrase)
            XCTAssertEqual(output.limit, input.limit, fixture.phrase)
            XCTAssertEqual(output.sort, input.sort, fixture.phrase)
            XCTAssertEqual(output.fixedVariable, input.fixedVariable, fixture.phrase)
        }
    }
#endif
}
