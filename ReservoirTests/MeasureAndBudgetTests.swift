import FoundationModels
import XCTest
@testable import Reservoir

/// The measure a question asks for (a count, an average, the smallest) and what a budget question may ask.
@available(iOS 27.0, *)
final class MeasureAndBudgetTests: XCTestCase {
    private typealias Support = SpendingTestSupport
    private typealias P = RawQuery.Period
    private typealias G = QuestionGrounding

    override func setUpWithError() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("needs the iOS 27 FoundationModels API") }
    }

    private func refine(_ raw: RawQuery, _ question: String) -> RawQuery {
        G.refine(raw, question: question, periodFromDate: false, now: Support.now, calendar: Support.utc)
    }

    // MARK: The measure

    func test_aMeasureIsAskedForByItsWords() {
        for question in [
            "How many purchases did I make?", "How often do I eat out?", "What's the number of charges?", "count my purchases",
            "How many times did I go?", "Which store do I go to most often?", "most frequently", "how many visits", "Which store did I visit?",
        ] {
            XCTAssertEqual(G.askedMeasure(question), .count, question)
        }
        for question in ["What's my average spend?", "my avg lunch", "the typical trip", "on average per week"] {
            XCTAssertEqual(G.askedMeasure(question), .average, question)
        }
        for question in ["What did I spend the least on?", "my smallest purchase", "the lowest category", "the cheapest day"] {
            XCTAssertEqual(G.askedMeasure(question), .smallest, question)
        }
        for question in ["How much did I spend?", "What was my biggest purchase?", "purchases of at least $50", "Where did my money go?", "most on groceries"] {
            XCTAssertNil(G.askedMeasure(question), question)
        }
    }

    func test_theModelsMetricIsKeptOnlyWhenTheWordsAskForIt() {
        for metric in [RawQuery.Metric.count, .average, .smallest] {
            XCTAssertEqual(refine(RawQuery(intent: .total, metric: metric), "How much did I spend on food?").metric, .sum, "\(metric)")
        }
        XCTAssertEqual(refine(RawQuery(intent: .total, metric: .count), "How many purchases did I make?").metric, .count)
        XCTAssertEqual(refine(RawQuery(intent: .total, metric: .sum), "How many purchases did I make?").metric, .count, "the words decide")
        XCTAssertEqual(refine(RawQuery(intent: .total), "How many purchases did I make?").metric, .count, "even when the model left it out")
        XCTAssertNil(refine(RawQuery(intent: .total), "How much did I spend?").metric)
        XCTAssertEqual(refine(RawQuery(intent: .total, metric: .sum), "How much did I spend?").metric, .sum)
        XCTAssertEqual(refine(RawQuery(intent: .total, metric: .largest), "What was my biggest purchase?").metric, .largest)
        for intent in [RawQuery.Intent.breakdown, .compare] {
            XCTAssertEqual(refine(RawQuery(intent: intent, metric: .largest), "Where did the most go?").metric, .sum, "\(intent)")
        }
    }

    func test_aCountWithNoSplitWordIsStillOneTotal() {
        let result = refine(RawQuery(intent: .breakdown, groupBy: [.category]), "How many restaurant purchases did I make?")
        XCTAssertEqual(result.intent, .total)
        XCTAssertEqual(result.metric, .count)
        XCTAssertEqual(result.groupBy, [])
    }

    private func spoken(_ intent: String, _ question: String, metric: String? = nil, groupBy: [String]? = nil, period: QuerySpec.PeriodSpec? = nil,
                        merchantText: String? = nil) -> String {
        SpokenQuestion.spoken(QuerySpec(intent: intent, metric: metric, period: period, groupBy: groupBy, merchantText: merchantText), question)
    }

    func test_aBreakdownOrComparisonWithACountAverageOrSmallestIsRefusedWhateverTheModelSaid() {
        let notYet = AnswerTemplates.notYetSupported.spoken
        let thisMonth = QuerySpec.PeriodSpec(kind: "thisMonth")
        let cases: [(intent: String, question: String, groupBy: [String]?)] = [
            ("breakdown", "Which store do I go to most often?", ["merchant"]),
            ("breakdown", "Which store do I go to most often?", nil),
            ("breakdown", "What's my average spend by category this month?", ["category"]),
            ("breakdown", "Average spend by category", nil),
            ("compare", "Did I eat out more often than last month?", nil),
            ("breakdown", "What did I spend the least on this month?", ["category"]),
            ("breakdown", "Which store has my smallest spend?", ["merchant"]),
            ("breakdown", "How many purchases by store this month?", ["merchant"]),
            ("compare", "Is my average spend higher than last month?", nil),
        ]
        for (intent, question, groupBy) in cases {
            XCTAssertEqual(spoken(intent, question, groupBy: groupBy, period: thisMonth), notYet, question)
            XCTAssertEqual(spoken(intent, question, metric: "sum", groupBy: groupBy, period: thisMonth), notYet, "\(question) with a sum from the model")
        }
    }

    func test_anAveragePerMonthOrWeekIsNotAnAveragePurchase() {
        let notYet = AnswerTemplates.notYetSupported.spoken
        for question in ["average monthly groceries", "What do I spend on average per week?", "my average daily spending", "on average each month"] {
            XCTAssertEqual(spoken("total", question), notYet, question)
            XCTAssertEqual(spoken("breakdown", question, groupBy: ["category"]), notYet, question)
        }
    }

    func test_aPlainSumAndAPlainCountStillRun() {
        let month = QuerySpec.PeriodSpec(kind: "thisMonth")
        XCTAssertEqual(spoken("total", "How much did I spend this month?", period: month), "You spent $1,758 in total so far this month.")
        XCTAssertEqual(
            spoken("total", "How many times did I go to Starbucks this month?", metric: "count", period: month, merchantText: "Starbucks"),
            "You made 2 purchases at Starbucks so far this month, $11 in total."
        )
        XCTAssertTrue(spoken("breakdown", "Where did my money go this month?", groupBy: ["category"], period: month).hasPrefix("Your biggest spending categories"))
    }

    func test_theExecutorNeverIgnoresAMetric() throws {
        let dataset = Support.dataset()
        func run(_ intent: RawQuery.Intent, _ metric: RawQuery.Metric, groupBy: [RawQuery.Dimension] = [.category]) throws -> QueryResult {
            guard case .valid(let request) = QueryValidator.validate(
                RawQuery(intent: intent, metric: metric, period: P(.thisMonth), groupBy: groupBy), in: dataset
            ) else { throw UnexpectedShape("rejected") }
            return SpendingQueryExecutor.execute(request, in: dataset)
        }
        for metric in [RawQuery.Metric.count, .average, .smallest, .largest] {
            XCTAssertEqual(try run(.breakdown, metric), .notYetSupported(.breakdown), "\(metric)")
            XCTAssertEqual(try run(.compare, metric), .notYetSupported(.compare), "\(metric)")
            XCTAssertEqual(try run(.breakdown, metric, groupBy: [.month]), .notYetSupported(.breakdown), "\(metric)")
        }
        for metric in [RawQuery.Metric.average, .smallest, .largest] {
            XCTAssertEqual(try run(.total, metric, groupBy: []), .notYetSupported(.total), "\(metric)")
        }
        guard case .breakdown = try run(.breakdown, .sum) else { return XCTFail() }
        guard case .comparison = try run(.compare, .sum) else { return XCTFail() }
    }

    // MARK: Budget

    func test_aBudgetTakesItsPeriodFromTheWordsNotTheModel() {
        let ignored = refine(RawQuery(intent: .budget, period: P(.monthsAgo, monthsAgo: 1), comparePeriod: P(.thisMonth)), "How's my budget looking?")
        XCTAssertNil(ignored.period)
        XCTAssertNil(ignored.comparePeriod)
        XCTAssertNil(ignored.refusal)
        let last = refine(RawQuery(intent: .budget, period: P(.monthsAgo, monthsAgo: 1)), "Did I hit my budget last month?")
        XCTAssertEqual(last.refusal, .budgetScope)
        let bad = refine(RawQuery(intent: .budget, period: P(.namedDay, month: 2, day: 31)), "Am I on track this month?")
        XCTAssertNil(bad.refusal, "a date the model made up cannot refuse")
        XCTAssertEqual(QueryValidator.validate(bad, in: Support.dataset()), .valid(QueryRequest(
            intent: .budget, metric: .sum, period: try! PeriodResolver.resolve(P(.thisMonth), now: Support.now, calendar: Support.utc).get().period,
            comparePeriod: nil, groupBy: [], filters: ResolvedFilters(), limit: QueryValidator.defaultLimit, sort: .largestFirst, clamps: []
        )))
    }

    private func budget(_ question: String, category: String? = nil, merchant: String? = nil, account: String? = nil,
                        period: QuerySpec.PeriodSpec? = nil, facts: BudgetFacts? = nil) -> SpendingAnswerTrace {
        let spec = QuerySpec(intent: "budget", period: period, merchantText: merchant, categoryText: category, accountText: account)
        return SpokenQuestion.trace(spec, question, in: Support.dataset(budget: facts))
    }

    private let facts = BudgetFacts(
        isSet: true, isActive: true, statusSentence: "Day 15 of 31. You've spent $700, $60 under.",
        projectionText: "At this pace you'll finish about $120 under budget.", spentTowardBudget: 700
    )

    func test_theOrdinaryBudgetQuestionsStillWork() {
        for question in ["How's my budget looking?", "Am I going to go over?", "How much can I spend today?", "How much more can I spend this month?",
                         "Am I on track this month?", "How's my monthly budget?", "What's my budget for the month?", "How much budget do I have left?"] {
            let trace = budget(question, facts: facts)
            XCTAssertEqual(trace.answer.spoken, "Day 15 of 31. You've spent $700, $60 under. At this pace you'll finish about $120 under budget.", question)
            XCTAssertNil(trace.raw?.refusal, question)
        }
    }

    func test_aBudgetForAnotherTimeIsRefused() {
        let refused = AnswerTemplates.rejection(.budgetScope).spoken
        XCTAssertEqual(refused, "I can only tell you about this month's overall budget.")
        for (question, period) in [
            ("Did I hit my budget last month?", QuerySpec.PeriodSpec(kind: "monthsAgo", monthsAgo: 1)),
            ("Did I stay within my budget last month?", .init(kind: "monthsAgo", monthsAgo: 1)),
            ("Did I go over budget in November?", .init(kind: "namedMonth", month: 11)),
            ("How's my budget this week?", .init(kind: "thisWeek")),
            ("How was my budget yesterday?", .init(kind: "yesterday")),
        ] {
            XCTAssertEqual(budget(question, period: period, facts: facts).answer.spoken, refused, question)
        }
        for question in ["How was my budget in 2025?", "How's my budget this year?", "Am I on track since October?", "Will I go over next month?"] {
            XCTAssertEqual(budget(question, facts: facts).answer.spoken, refused, question)
        }
    }

    func test_aBudgetForACategoryStoreOrAccountIsRefusedAndAMadeUpNameIsIgnored() {
        let refused = AnswerTemplates.rejection(.budgetScope).spoken
        XCTAssertEqual(budget("How's my grocery budget looking?", category: "groceries", facts: facts).answer.spoken, refused)
        XCTAssertEqual(budget("How much is left in my Netflix budget?", merchant: "Netflix", facts: facts).answer.spoken, refused)
        XCTAssertEqual(budget("How's my budget for my Chase card?", account: "Chase", facts: facts).answer.spoken, refused)
        XCTAssertEqual(budget("How much can I spend on gas today?", category: "gas", facts: facts).answer.spoken, refused)
        // The model dropped the name: the words still say it.
        XCTAssertEqual(budget("What's my budget for Netflix?", facts: facts).answer.spoken, refused)
        XCTAssertEqual(budget("How much is left for groceries?", facts: facts).answer.spoken, refused)
        for question in ["How's my monthly budget?", "What's my budget for the month?", "How's my overall budget?", "What's left in my total budget?"] {
            XCTAssertNotEqual(budget(question, facts: facts).answer.spoken, refused, question)
        }
        XCTAssertNotEqual(budget("How's my budget for Zzyzx?", merchant: "Zzyzx", facts: facts).answer.spoken, refused, "it matches nothing")
    }

    func test_theBudgetCardIsNeverBuiltForARefusedQuestion() {
        let trace = budget("Did I hit my budget last month?", period: .init(kind: "monthsAgo", monthsAgo: 1), facts: facts)
        XCTAssertNil(trace.answer.card.visual)
        XCTAssertEqual(trace.answer.card.title, AnswerTemplates.cardTitle)
        XCTAssertNil(trace.result)
    }
}
