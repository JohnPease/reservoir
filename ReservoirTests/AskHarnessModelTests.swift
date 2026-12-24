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
#endif
