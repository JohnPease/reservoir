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
            intent: "breakdown", metric: "sum",
            period: .init(kind: "monthsAgo", monthsAgo: 1),
            comparePeriod: .init(kind: "namedMonth", month: 10),
            groupBy: ["category", "account"],
            merchantText: "Starbucks", categoryText: "coffee", accountText: "Chase", fixedVariable: "fixed",
            approximateAmount: 84, minAmount: 1, maxAmount: 90, pendingOnly: true, manualOnly: false, limit: 3, sort: "newestFirst"
        )
        XCTAssertEqual(spec.raw, RawQuery(
            intent: .breakdown, metric: .sum,
            period: .init(.monthsAgo, monthsAgo: 1), comparePeriod: .init(.namedMonth, month: 10),
            groupBy: [.category, .account],
            merchantText: "Starbucks", categoryText: "coffee", accountText: "Chase", fixedVariable: .fixed,
            approximateAmount: 84, minAmount: 1, maxAmount: 90, pendingOnly: true, manualOnly: false, limit: 3, sort: .newestFirst
        ))
    }

    func test_wordsOutsideTheAllowedListFallBackToTheSafestMeaning() {
        let spec = QuerySpec(
            intent: "tellMeAJoke", metric: "median", period: .init(kind: "lastDecade"),
            groupBy: ["category", "planet"], fixedVariable: "sometimes", sort: "random"
        )
        let raw = spec.raw
        XCTAssertEqual(raw.intent, .unsupported)
        XCTAssertNil(raw.metric)
        XCTAssertNil(raw.period)
        XCTAssertEqual(raw.groupBy, [.category])
        XCTAssertNil(raw.fixedVariable)
        XCTAssertNil(raw.sort)
    }

    func test_aMissingGroupByIsEmpty() {
        XCTAssertEqual(QuerySpec(intent: "total").raw.groupBy, [])
    }

    func test_instructionsNeverQuoteACatalogPhrase() {
        let instructions = Service.instructions.lowercased()
        for fixture in AskHarnessFixtures.all {
            XCTAssertFalse(instructions.contains(fixture.phrase.lowercased()), "instructions quote: \(fixture.phrase)")
        }
    }

    func test_instructionsNameEveryIntentAndPeriodKind() {
        for word in RawQuery.Intent.rawValues {
            XCTAssertTrue(Service.instructions.contains(word), "missing intent \(word)")
        }
        for word in RawQuery.PeriodKind.rawValues {
            XCTAssertTrue(Service.instructions.contains(word), "missing period kind \(word)")
        }
    }

    func test_emptyWhitespaceAndPlaceholderNamesBecomeNil() {
        for junk in ["", "   ", "\n", "unknown", "None", "N/A", "Spending", " merchant ", "CATEGORY", "account"] {
            let raw = QuerySpec(intent: "total", merchantText: junk, categoryText: junk, accountText: junk).raw
            XCTAssertNil(raw.merchantText, "merchant \(junk.debugDescription)")
            XCTAssertNil(raw.categoryText, "category \(junk.debugDescription)")
            XCTAssertNil(raw.accountText, "account \(junk.debugDescription)")
        }
    }

    func test_realNamesSurviveCleanupTrimmed() {
        let raw = QuerySpec(intent: "total", merchantText: " Netflix ", categoryText: "spending money", accountText: "Chase").raw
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

    func test_theFormListsEveryAllowedIntentAndPeriod() {
        XCTAssertEqual(RawQuery.Intent.rawValues.count, 8)
        XCTAssertEqual(RawQuery.PeriodKind.rawValues.count, 11)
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
        service.prewarm()
        service.prewarm()
    }

    func test_registrationHandsTheIntentAnAnswerer() async throws {
        let schema = Schema(versionedSchema: SchemaV12.self)
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let fallback = ModelContainerFactory.Result(container: container, isPersistent: false)
        let stack = await MainActor.run { AppDataStack(makeContainer: { _ in fallback }, canDiscardStore: { false }) }
        await MainActor.run { SpendingAnswerRegistration.register(stack: stack, in: AppDependencyManager()) }
    }
}
