import AppIntents
import FoundationModels
import SwiftData
import XCTest
@testable import Reservoir

@available(iOS 27.0, *)
final class AskReservoirModelTests: XCTestCase {
    private typealias Service = LiveSpendingAnswerService

    /// `@available` does not stop XCTest running these on an older simulator, where iOS 27 symbols
    /// such as `LanguageModelError` do not exist.
    override func setUpWithError() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("needs the iOS 27 FoundationModels API") }
    }

    func test_formConvertsToTheSameRawQueryTheValidatorReads() {
        let spec = QuerySpec(
            intent: "transactions", metric: "sum",
            period: .init(kind: "monthsAgo", monthsAgo: 1),
            comparePeriod: .init(kind: "namedMonth", month: 10),
            groupBy: ["category", "account"],
            merchantText: "Starbucks", categoryText: "coffee", accountText: "Chase", fixedVariable: "fixed",
            approximateAmount: 84, minAmount: 1, maxAmount: 90, pendingOnly: true, manualOnly: false, limit: 3, sort: "newestFirst"
        )
        XCTAssertEqual(spec.raw(question: "List Starbucks coffee pending bills over $1 on my Chase card"), RawQuery(
            intent: .transactions, metric: .sum,
            period: .init(.monthsAgo, monthsAgo: 1), comparePeriod: .init(.namedMonth, month: 10),
            groupBy: [.category, .account],
            merchantText: "Starbucks", categoryText: "coffee", accountText: "Chase", fixedVariable: .fixed,
            approximateAmount: nil, minAmount: 1, maxAmount: nil, pendingOnly: true, manualOnly: nil, limit: 3, sort: .newestFirst
        ), "the amounts are the ones the words state (over $1), not the model's 84 and 90")
    }

    func test_wordsOutsideTheAllowedListFallBackToTheSafestMeaning() {
        let spec = QuerySpec(
            intent: "tellMeAJoke", metric: "median", period: .init(kind: "lastDecade"),
            groupBy: ["category", "planet"], fixedVariable: "sometimes", sort: "random"
        )
        let raw = spec.raw(question: "")
        XCTAssertEqual(raw.intent, .unsupported)
        XCTAssertNil(raw.metric)
        XCTAssertNil(raw.period)
        XCTAssertEqual(raw.groupBy, [.category])
        XCTAssertNil(raw.fixedVariable)
        XCTAssertNil(raw.sort)
    }

    func test_aMissingGroupByIsEmpty() {
        XCTAssertEqual(QuerySpec(intent: "total").raw(question: "").groupBy, [])
    }

    func test_instructionsNeverQuoteACatalogPhrase() {
        let instructions = Service.instructions.lowercased()
        for fixture in AskHarnessFixtures.all + AskHarnessFixtures.heldOut + AskHarnessFixtures.heldOut2 {
            XCTAssertFalse(instructions.contains(fixture.phrase.lowercased()), "instructions quote: \(fixture.phrase)")
        }
    }

    func test_instructionsNameEveryIntentAndPeriodKind() {
        for word in RawQuery.Intent.rawValues {
            XCTAssertTrue(Service.instructions.contains(word), "missing intent \(word)")
        }
        for word in RawQuery.PeriodKind.modelValues {
            XCTAssertTrue(Service.instructions.contains(word), "missing period kind \(word)")
        }
    }

    func test_emptyWhitespaceAndPlaceholderNamesBecomeNil() {
        for junk in ["", "   ", "\n", "unknown", "None", "N/A", "Spending", " merchant ", "CATEGORY", "account"] {
            let raw = QuerySpec(intent: "total", merchantText: junk, categoryText: junk, accountText: junk).raw(question: "unknown none spending merchant category account")
            XCTAssertNil(raw.merchantText, "merchant \(junk.debugDescription)")
            XCTAssertNil(raw.categoryText, "category \(junk.debugDescription)")
            XCTAssertNil(raw.accountText, "account \(junk.debugDescription)")
        }
    }

    func test_realNamesSurviveCleanupTrimmed() {
        let raw = QuerySpec(intent: "total", merchantText: " Netflix ", categoryText: "spending money", accountText: "Chase").raw(question: "Netflix, spending money and my chase card")
        XCTAssertEqual(raw.merchantText, "Netflix")
        XCTAssertEqual(raw.categoryText, "spending money")
        XCTAssertEqual(raw.accountText, "Chase")
    }

    func test_groupByIsConstrainedInTheSchemaToTheDimensions() throws {
        let schema = try JSONEncoder().encode(QuerySpec.generationSchema)
        let text = try XCTUnwrap(String(data: schema, encoding: .utf8))
        for dimension in RawQuery.Dimension.rawValues {
            XCTAssertTrue(text.contains("\"\(dimension)\""), "schema lacks \(dimension)")
        }
    }

    func test_weekdayNamesMapToTheNumbersTheResolverReads() {
        let names = QuerySpec.PeriodSpec.weekdayNames
        XCTAssertEqual(names.count, 7)
        for (index, name) in names.enumerated() {
            XCTAssertEqual(QuerySpec.PeriodSpec(kind: "weekdayAgo", weekday: name).raw?.weekday, index + 1)
        }
        XCTAssertEqual(QuerySpec.PeriodSpec(kind: "weekdayAgo", weekday: "Saturday").raw?.weekday, 7)
        XCTAssertEqual(QuerySpec.PeriodSpec(kind: "weekdayAgo", weekday: "Tuesday").raw?.weekday, 3)
        XCTAssertNil(QuerySpec.PeriodSpec(kind: "weekdayAgo", weekday: "someday").raw?.weekday)
        XCTAssertNil(QuerySpec.PeriodSpec(kind: "weekdayAgo").raw?.weekday)
    }

    func test_falseFlagsAreDropped() {
        let raw = QuerySpec(intent: "total", pendingOnly: false, manualOnly: false).raw(question: "x")
        XCTAssertNil(raw.pendingOnly)
        XCTAssertNil(raw.manualOnly)
        let set = QuerySpec(intent: "total", pendingOnly: true, manualOnly: true).raw(question: "pending ones I added by hand")
        XCTAssertEqual(set.pendingOnly, true)
        XCTAssertEqual(set.manualOnly, true)
    }

    func test_sortAndLimitSurviveOnlyForTransactions() {
        for intent in ["total", "breakdown", "compare", "lastPurchase", "dayPattern", "budget"] {
            let raw = QuerySpec(intent: intent, limit: 3, sort: "largestFirst").raw(question: "x")
            XCTAssertNil(raw.limit, intent)
            XCTAssertNil(raw.sort, intent)
        }
        let list = QuerySpec(intent: "transactions", limit: 3, sort: "largestFirst").raw(question: "x")
        XCTAssertEqual(list.limit, 3)
        XCTAssertEqual(list.sort, .largestFirst)
    }

    func test_aNameNotInTheQuestionIsDropped() {
        let spec = QuerySpec(intent: "total", merchantText: "Starbucks", categoryText: "groceries", accountText: "Chase")
        let raw = spec.raw(question: "How much did I spend this month?")
        XCTAssertNil(raw.merchantText)
        XCTAssertNil(raw.categoryText)
        XCTAssertNil(raw.accountText)
    }

    func test_aNameInTheQuestionSurvivesDespiteCaseApostrophesAndPlurals() {
        let spec = QuerySpec(intent: "total", merchantText: "Trader Joes", categoryText: "restaurants", accountText: "chase")
        let raw = spec.raw(question: "At Trader Joe's and my Chase card, how many restaurant visits?")
        XCTAssertEqual(raw.merchantText, "Trader Joes")
        XCTAssertEqual(raw.categoryText, "restaurants")
        XCTAssertEqual(raw.accountText, "chase")
        XCTAssertTrue(QuerySpec.mentions("a grocery run", "groceries"))
        XCTAssertTrue(QuerySpec.mentions("when I eat out", "eating out"))
        XCTAssertFalse(QuerySpec.mentions("Apple pie", "Apple Store"))
        XCTAssertFalse(QuerySpec.mentions("anything", "  "))
        XCTAssertFalse(QuerySpec.mentions("an at home night", "at hotel"))
    }

    func test_instructionsGiveTheCategoryWordsAndTheNewRules() {
        for word in ["coffee", "restaurants", "dining", "eating out", "food", "groceries", "gas", "shopping", "travel", "entertainment", "subscriptions"] {
            XCTAssertTrue(Service.instructions.contains(word), word)
        }
        XCTAssertTrue(Service.instructions.contains("Never add a name the question does not"))
        XCTAssertTrue(Service.instructions.contains("period is the one named first"))
        XCTAssertTrue(Service.instructions.contains("namedDay with month and day"))
    }

    func test_filtersWithoutTheirWordsInTheQuestionAreDropped() {
        let spec = QuerySpec(
            intent: "total", fixedVariable: "fixed", approximateAmount: 84, minAmount: 10, maxAmount: 90,
            pendingOnly: true, manualOnly: true
        )
        let bare = spec.raw(question: "How much did I spend yesterday?")
        XCTAssertNil(bare.fixedVariable)
        XCTAssertNil(bare.approximateAmount)
        XCTAssertNil(bare.minAmount)
        XCTAssertNil(bare.maxAmount)
        XCTAssertNil(bare.pendingOnly)
        XCTAssertNil(bare.manualOnly)
        let asked = spec.raw(question: "Pending bills over $10 I added by hand, about $84 under $90")
        XCTAssertEqual(asked.fixedVariable, .fixed)
        XCTAssertEqual(asked.approximateAmount, 84)
        XCTAssertEqual(asked.minAmount, 10)
        XCTAssertEqual(asked.maxAmount, 90)
        XCTAssertEqual(asked.pendingOnly, true)
        XCTAssertEqual(asked.manualOnly, true)
    }

    func test_anExplicitDateOverridesTheModelsPeriod() {
        let utc = SpendingTestSupport.utc
        let wrong = QuerySpec(intent: "total", period: .init(kind: "monthsAgo", monthsAgo: 1))
        let result = wrong.grounded(question: "What did I spend on December 3rd?", calendar: utc)
        XCTAssertEqual(result.raw.period, RawQuery.Period(.namedDay, month: 12, day: 3))
        XCTAssertTrue(result.periodFromDate)
        let right = QuerySpec(intent: "total", period: .init(kind: "namedDay", month: 12, day: 3))
        XCTAssertFalse(right.grounded(question: "the 3rd of December", calendar: utc).periodFromDate)
        let plain = wrong.grounded(question: "How much last month?", calendar: utc)
        XCTAssertEqual(plain.raw.period, RawQuery.Period(.monthsAgo, monthsAgo: 1))
        XCTAssertFalse(plain.periodFromDate)
        XCTAssertEqual(QuerySpec(intent: "total").grounded(question: "spending on 4/9", calendar: utc).raw.period,
                       RawQuery.Period(.namedDay, month: 4, day: 9))
    }

    func test_aDayPatternWithoutATimeGroupingGetsOneFromTheQuestion() {
        func groups(_ question: String, _ given: [String]? = nil) -> [RawQuery.Dimension] {
            QuerySpec(intent: "dayPattern", groupBy: given).raw(question: question).groupBy
        }
        XCTAssertEqual(groups("first or second half of the month?"), [.monthHalf])
        XCTAssertEqual(groups("Which week of the month is priciest?"), [.weekOfMonth])
        XCTAssertEqual(groups("Which days of the month?"), [.dayOfMonth])
        XCTAssertEqual(groups("Which day of the week?"), [.weekday])
        XCTAssertEqual(groups("Do I spend more on Fridays?"), [.weekday])
        XCTAssertEqual(groups("When do I spend?", ["category"]), [.weekday])
        XCTAssertEqual(groups("anything", ["monthHalf"]), [.monthHalf])
        XCTAssertEqual(QuerySpec(intent: "breakdown").raw(question: "which half").groupBy, [])
    }

    func test_theFormListsEveryAllowedIntentAndPeriod() {
        XCTAssertEqual(RawQuery.Intent.rawValues.count, 8)
        XCTAssertEqual(RawQuery.PeriodKind.rawValues.count, 16)
        XCTAssertEqual(RawQuery.PeriodKind.modelValues.count, 11)
        for kind in ["lastNMonths", "wholeYear", "sinceDay", "sinceWeekday", "weekOfDay"] {
            XCTAssertFalse(RawQuery.PeriodKind.modelValues.contains(kind), kind)
        }
        XCTAssertEqual(
            Set(RawQuery.PeriodKind.modelValues),
            Set(RawQuery.PeriodKind.rawValues).subtracting(["lastNMonths", "wholeYear", "sinceDay", "sinceWeekday", "weekOfDay"])
        )
        XCTAssertEqual(RawQuery.Dimension.rawValues.count, 11)
        XCTAssertTrue(RawQuery.Sort.rawValues.contains("largestFirst"))
    }

    func test_unavailabilityReasonsMapToTheirFixedLines() {
        XCTAssertEqual(Service.unavailability(.deviceNotEligible), .deviceNotEligible)
        XCTAssertEqual(Service.unavailability(.appleIntelligenceNotEnabled), .appleIntelligenceNotEnabled)
        XCTAssertEqual(Service.unavailability(.modelNotReady), .modelNotReady)
    }

    func test_modelErrorsMapToFailuresAndLogNamesWithoutMessages() {
        let cases: [(LanguageModelError, ModelFailure, String)] = [
            (.contextSizeExceeded(.init(contextSize: 10, tokenCount: 20, debugDescription: "SECRET")), .contextTooLarge, "contextSizeExceeded"),
            (.rateLimited(.init(resetDate: nil, debugDescription: "SECRET")), .rateLimited, "rateLimited"),
            (.guardrailViolation(.init(debugDescription: "SECRET")), .guardrailOrRefusal, "guardrailViolation"),
            (.refusal(.init(explanation: "SECRET", debugDescription: "SECRET")), .guardrailOrRefusal, "refusal"),
            (.unsupportedGenerationGuide(.init(schemaName: nil, debugDescription: "SECRET")), .other, "unsupportedGenerationGuide"),
            (.unsupportedLanguageOrLocale(.init(languageCode: .french, debugDescription: "SECRET")), .unsupportedLanguage, "unsupportedLanguageOrLocale"),
            (.timeout(.init(debugDescription: "SECRET")), .timeout, "timeout"),
        ]
        for (error, failure, name) in cases {
            let result = Service.classify(error)
            XCTAssertEqual(result.failure, failure, name)
            XCTAssertEqual(result.name, name)
        }
    }

    func test_otherErrorsAreNamedWithoutTheirMessage() {
        struct Odd: Error, CustomStringConvertible { var description: String { "SECRET" } }
        XCTAssertTrue(Service.classify(Odd()) == (.other, "other"))
        XCTAssertTrue(Service.classify(DeadlineExceeded()) == (.timeout, "deadline"))
    }

    func test_whenTheModelIsUnavailableTheAnswerIsTheFixedLine() async throws {
        guard case .unavailable(let reason) = SystemLanguageModel.default.availability else {
            throw XCTSkip("the on-device model is available here; its answers are checked on the phone")
        }
        let service = Service(datasetProvider: { XCTFail("no data should be read without a model"); return nil })
        let trace = await service.run("how much did I spend")
        XCTAssertEqual(trace.answer, AnswerTemplates.modelUnavailable(Service.unavailability(reason)))
        XCTAssertEqual(trace.failure, "modelUnavailable")
        XCTAssertNil(trace.raw)
        let answer = await service.answer("how much did I spend")
        XCTAssertEqual(answer, trace.answer)
    }

    func test_whenTheStoreCannotBeReadTheAnswerIsTheFixedLine() async throws {
        guard case .available = SystemLanguageModel.default.availability else {
            throw XCTSkip("needs the on-device model to get as far as reading the store")
        }
        let service = Service(datasetProvider: { nil })
        let trace = await service.run("how much did I spend")
        XCTAssertEqual(trace.answer, AnswerTemplates.storeUnavailable)
        XCTAssertEqual(trace.failure, "storeUnavailable")
    }

    /// Whatever the model does here (answer, refuse, or fail because this simulator has no model
    /// assets), a question ends in an answer and, when it has no form, a named failure.
    func test_aQuestionAlwaysEndsInAnAnswer() async throws {
        guard case .available = SystemLanguageModel.default.availability else {
            throw XCTSkip("needs the on-device model to reach the question")
        }
        let service = Service(datasetProvider: { SpendingTestSupport.dataset() })
        let trace = await service.run("Where did my money go this month?")
        XCTAssertFalse(trace.answer.spoken.isEmpty)
        if trace.raw == nil {
            XCTAssertNotNil(trace.failure)
        } else {
            XCTAssertNotNil(trace.validation)
            XCTAssertGreaterThan(trace.timings.model, .zero)
        }
    }

    func test_aQuestionThatOutlastsTheDeadlineGetsTheTimeoutLine() async throws {
        guard case .available = SystemLanguageModel.default.availability else {
            throw XCTSkip("needs the on-device model to reach the question")
        }
        let service = Service(datasetProvider: { SpendingTestSupport.dataset() }, deadline: .nanoseconds(1))
        let trace = await service.run("Where did my money go this month?")
        XCTAssertNil(trace.raw)
        XCTAssertEqual(trace.failure, "deadline")
        XCTAssertEqual(trace.answer, AnswerTemplates.timedOut)
    }

    func test_prewarmingKeepsASessionForTheNextQuestion() {
        let service = Service(datasetProvider: { nil })
        XCTAssertFalse(service.hasWarmSession)
        service.prewarm()
        XCTAssertTrue(service.hasWarmSession)
        service.prewarm()
        XCTAssertTrue(service.hasWarmSession, "a second prewarm keeps the one session")
    }

    func test_registrationHandsTheIntentAnAnswerer() async throws {
        let schema = Schema(versionedSchema: SchemaV12.self)
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let fallback = ModelContainerFactory.Result(container: container, isPersistent: false)
        let stack = await MainActor.run { AppDataStack(makeContainer: { _ in fallback }, canDiscardStore: { false }) }
        await MainActor.run { SpendingAnswerRegistration.register(stack: stack, in: AppDependencyManager()) }
        // The answerer registered reads this stack's store; a degraded (in-memory) one answers with the
        // fixed line instead of an empty history, and never reaches the model for a follow-up.
        let answerer = await MainActor.run { SpendingAnswerRegistration.makeAnswerer(stack: stack) }
        let dataset = SpendingTestSupport.dataset()
        guard case .valid(let request) = QueryValidator.validate(RawQuery(intent: .total), in: dataset) else { return XCTFail("rejected") }
        let answer = await answerer.answer(.byCategory, to: request)
        XCTAssertEqual(answer, AnswerTemplates.storeUnavailable)
    }
}
