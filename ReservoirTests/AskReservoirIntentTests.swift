import AppIntents
import SwiftData
import XCTest
@testable import Reservoir

@available(iOS 27.0, *)
private final class FakeAnswerer: SpendingAnswering, @unchecked Sendable {
    private let lock = NSLock()
    private var questions: [String] = []
    var asked: [String] { lock.withLock { questions } }
    let reply: SpendingAnswer

    init(reply: SpendingAnswer) { self.reply = reply }

    func answer(_ question: String) async -> SpendingAnswer {
        lock.withLock { questions.append(question) }
        return reply
    }

    func answer(_ followUp: AnswerFollowUp, to request: QueryRequest) async -> SpendingAnswer {
        lock.withLock { followUps.append(followUp) }
        return followUpReply ?? reply
    }

    private var followUps: [AnswerFollowUp] = []
    var askedFollowUps: [AnswerFollowUp] { lock.withLock { followUps } }
    var followUpReply: SpendingAnswer?
}

@available(iOS 27.0, *)
@MainActor
final class AskReservoirIntentTests: XCTestCase {
    override func setUpWithError() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("needs the iOS 27 App Intents API") }
    }

    func test_performSpeaksTheAnswerAndShowsItsCard() async throws {
        let reply = SpendingAnswer(
            spoken: "You spent $412 in total so far this month.",
            card: AnswerCard(title: "This month so far", rows: [.init(label: "Spent", amountText: "$412")])
        )
        let fake = FakeAnswerer(reply: reply)

        var intent = AskReservoirIntent()
        intent.answerer = SpendingAnswererHolder(fake)
        intent.store = AnswerSnippetStore()
        intent.question = "how much did I spend this month"
        let result = try await intent.perform()

        XCTAssertEqual(fake.asked, ["how much did I spend this month"])
        let shown = String(describing: result)
        XCTAssertTrue(shown.contains("You spent $412 in total so far this month."), shown)
    }

    func test_aLongQuestionIsCutToTheLimitBeforeItIsUsed() async throws {
        let fake = FakeAnswerer(reply: SpendingAnswer(spoken: "ok", card: AnswerCard(title: "t")))
        var intent = AskReservoirIntent()
        intent.answerer = SpendingAnswererHolder(fake)
        intent.store = AnswerSnippetStore()
        intent.question = String(repeating: "a", count: 2_000)
        _ = try await intent.perform()
        XCTAssertEqual(fake.asked.first?.count, 500)
        XCTAssertEqual(AskReservoirIntent.maximumQuestionLength, 500)
        XCTAssertEqual(AskReservoirIntent.capped("short question"), "short question")
        XCTAssertEqual(AskReservoirIntent.capped(String(repeating: "b", count: 500)).count, 500)
        XCTAssertEqual(AskReservoirIntent.capped(String(repeating: "c", count: 501)).count, 500)
        XCTAssertEqual(AskReservoirIntent.capped(""), "")
    }

    func test_theResultAlsoCarriesTheSpokenAnswerAsAValue() async throws {
        let fake = FakeAnswerer(reply: SpendingAnswer(spoken: "You spent $5.", card: AnswerCard(title: "t")))
        var intent = AskReservoirIntent()
        intent.answerer = SpendingAnswererHolder(fake)
        intent.store = AnswerSnippetStore()
        intent.question = "q"
        let result = try await intent.perform()
        XCTAssertEqual(result.value, "You spent $5.")
    }

    func test_theIntentRunsInTheBackgroundAndNeedsAnUnlockedPhone() {
        XCTAssertEqual(AskReservoirIntent.supportedModes, .background)
        XCTAssertEqual(AskReservoirIntent.authenticationPolicy, .requiresAuthentication)
    }

    func test_aDegradedStoreAnswersWithTheFixedLine() async throws {
        let schema = Schema(versionedSchema: SchemaV12.self)
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let fallback = ModelContainerFactory.Result(container: container, isPersistent: false)
        let stack = AppDataStack(makeContainer: { _ in fallback }, canDiscardStore: { false })
        XCTAssertTrue(stack.isStoreDegraded)
        let service = SpendingAnswerRegistration.makeAnswerer(stack: stack)
        let trace = await service.run("how much did I spend")
        // Whatever the model's availability, no answer ever comes from a degraded store's empty history.
        XCTAssertNotEqual(trace.result, .empty)
        XCTAssertTrue(
            trace.answer == AnswerTemplates.storeUnavailable || trace.failure == "modelUnavailable",
            "got \(trace.answer.spoken)"
        )
    }

    func test_theShortcutsProviderOffersAskReservoir() {
        #if DEBUG
        // Ask Reservoir plus the four debug-only CarPlay card tests (reservoir-9li.11).
        XCTAssertEqual(ReservoirShortcuts.appShortcuts.count, 5)
        #else
        XCTAssertEqual(ReservoirShortcuts.appShortcuts.count, 1)
        #endif
    }
}
