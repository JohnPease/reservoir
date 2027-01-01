#if DEBUG
import FoundationModels
import XCTest
@testable import Reservoir

@available(iOS 27.0, *)
@MainActor
final class AskHarnessModelTests: XCTestCase {
    override func setUpWithError() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("needs the iOS 27 FoundationModels API") }
        guard case .available = SystemLanguageModel.default.availability else {
            throw XCTSkip("needs the on-device model to reach the questions")
        }
    }

    private func makeModel() -> AskHarnessModel {
        AskHarnessModel(
            service: LiveSpendingAnswerService(datasetProvider: { SpendingTestSupport.dataset() }),
            now: { SpendingTestSupport.now }, calendar: SpendingTestSupport.utc
        )
    }

    func test_runningTheCatalogRecordsAnOutcomePerFixture() async {
        let model = makeModel()
        let fixtures = Array(AskHarnessFixtures.all.prefix(2))
        await model.runCatalog(fixtures)
        XCTAssertEqual(model.outcomes.map(\.fixture), fixtures)
        XCTAssertEqual(model.progress, 2)
        XCTAssertFalse(model.isRunning)
        XCTAssertEqual(model.score.total, 2)
        for outcome in model.outcomes {
            XCTAssertTrue(outcome.produced != nil || outcome.failure != nil)
        }
    }

    func test_askingKeepsTheTraceAndIgnoresBlankQuestions() async {
        let model = makeModel()
        await model.ask("   ")
        XCTAssertNil(model.trace)
        await model.ask("How much did I spend this month?")
        XCTAssertNotNil(model.trace)
        XCTAssertFalse(model.isRunning)
    }
}

/// Scoring a finished trace needs no model: the trace is made by hand.
@available(iOS 27.0, *)
@MainActor
final class AskHarnessOutcomeTests: XCTestCase {
    private func makeModel() -> AskHarnessModel {
        AskHarnessModel(
            service: LiveSpendingAnswerService(datasetProvider: { nil }),
            now: { SpendingTestSupport.now }, calendar: SpendingTestSupport.utc
        )
    }

    private func trace(_ raw: RawQuery, in dataset: SpendingDataset = SpendingTestSupport.dataset()) -> SpendingAnswerTrace {
        var trace = SpendingAnswerTrace(answer: AnswerTemplates.storeUnavailable)
        trace.raw = raw
        trace.validation = QueryValidator.validate(raw, in: dataset)
        return trace
    }

    func test_aFixtureThatExpectsARefusalIsScoredAgainstTheValidation() {
        let model = makeModel()
        let fixture = HarnessFixture(item: 28, phrase: "Did I hit my budget last month?", expected: .init(intent: .budget), endToEndRejection: .budgetScope)
        XCTAssertTrue(model.outcome(for: fixture, trace: trace(RawQuery(intent: .budget, refusal: .budgetScope))).endToEndPassed)
        let answered = model.outcome(for: fixture, trace: trace(RawQuery(intent: .budget)))
        XCTAssertFalse(answered.endToEndPassed, "answered for this month, which is what the review found")
        XCTAssertEqual(answered.endToEndDifferences, ["notRejected"])
        XCTAssertTrue(answered.passed, "the model's own form was fine: only the end to end result differs")
    }

    func test_aNameQuestionMayBeRefusedByNameWhenTheStoreLacksIt() {
        let model = makeModel()
        let fixture = HarnessFixture(
            item: 6, phrase: "How much did I spend at seven eleven?", expected: .init(intent: .total, merchantText: ["seven eleven"]),
            acceptsNameNotFound: true
        )
        XCTAssertTrue(model.outcome(for: fixture, trace: trace(RawQuery(intent: .total, merchantText: "seven eleven"))).endToEndPassed)
        let found = SpendingTestSupport.dataset([SpendingTestSupport.row(12, 3, 4, "7-Eleven")])
        XCTAssertTrue(model.outcome(for: fixture, trace: trace(RawQuery(intent: .total, merchantText: "seven eleven"), in: found)).endToEndPassed)
    }

    func test_theReviewedSetHasItsOwnReportFile() {
        XCTAssertEqual(AskHarnessModel.reviewedReportFileName, "ask-harness-reviewed.json")
    }
}
#endif
