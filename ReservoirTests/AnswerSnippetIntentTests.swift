import AppIntents
import XCTest
@testable import Reservoir

@available(iOS 27.0, *)
private final class RecordingAnswerer: SpendingAnswering, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    var calls: [String] { lock.withLock { log } }
    let followUpReply: SpendingAnswer

    init(followUpReply: SpendingAnswer) { self.followUpReply = followUpReply }

    func answer(_ question: String) async -> SpendingAnswer {
        lock.withLock { log.append("question") }
        return SpendingAnswer(spoken: "asked", card: AnswerCard(title: "asked"))
    }

    func answer(_ followUp: AnswerFollowUp, to request: QueryRequest) async -> SpendingAnswer {
        lock.withLock { log.append("followUp:\(followUp.rawValue)") }
        return followUpReply
    }
}

@available(iOS 27.0, *)
@MainActor
final class AnswerSnippetIntentTests: XCTestCase {
    private typealias Support = SpendingTestSupport

    override func setUpWithError() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("needs the iOS 27 App Intents API") }
    }

    private func answer(_ spoken: String, route: AppRoute = .today, offers: [AnswerContext.Offer] = []) -> SpendingAnswer {
        let dataset = Support.dataset()
        guard case .valid(let request) = QueryValidator.validate(RawQuery(intent: .total), in: dataset) else { fatalError("rejected") }
        return SpendingAnswer(
            spoken: spoken, card: AnswerCard(title: spoken),
            context: AnswerContext(request: request, offers: offers, route: route)
        )
    }

    // MARK: Store

    func test_theStoreKeepsTheNewestTenAndForgetsTheRest() {
        let store = AnswerSnippetStore()
        let ids = (0..<12).map { store.add(answer("answer \($0)")) }
        XCTAssertEqual(Set(ids).count, 12, "ids are unique")
        XCTAssertEqual(store.count, AnswerSnippetStore.capacity)
        XCTAssertNil(store.answer(for: ids[0]))
        XCTAssertNil(store.answer(for: ids[1]))
        XCTAssertEqual(store.answer(for: ids[2])?.spoken, "answer 2")
        XCTAssertEqual(store.answer(for: ids[11])?.spoken, "answer 11")
        XCTAssertEqual(store.newestID, ids[11])
    }

    func test_anUnknownIdFindsNothingAndCannotBeReplaced() {
        let store = AnswerSnippetStore()
        XCTAssertNil(store.answer(for: "nope"))
        XCTAssertFalse(store.replace(answer("x"), for: "nope"))
        XCTAssertEqual(store.count, 0)
        XCTAssertNil(store.newestID)
    }

    func test_replacingKeepsTheIdAndItsPlaceInLine() {
        let store = AnswerSnippetStore()
        let first = store.add(answer("one"))
        let second = store.add(answer("two"))
        XCTAssertTrue(store.replace(answer("one again"), for: first))
        XCTAssertEqual(store.answer(for: first)?.spoken, "one again")
        XCTAssertEqual(store.newestID, second)
        XCTAssertEqual(store.count, 2)
    }

    func test_theStoreIsSafeToUseFromManyTasks() async {
        let store = AnswerSnippetStore()
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<200 {
                group.addTask {
                    let id = store.add(SpendingAnswer(spoken: "\(index)", card: AnswerCard(title: "t")))
                    _ = store.answer(for: id)
                    store.replace(SpendingAnswer(spoken: "r\(index)", card: AnswerCard(title: "t")), for: id)
                }
            }
        }
        XCTAssertEqual(store.count, AnswerSnippetStore.capacity)
    }

    // MARK: The main intent

    func test_askingStoresTheAnswerAndKeepsTheValueAndDialog() async throws {
        let reply = answer("You spent $5.")
        let answerer = RecordingAnswerer(followUpReply: reply)
        let store = AnswerSnippetStore()
        var intent = AskReservoirIntent()
        intent.answerer = SpendingAnswererHolder(answerer)
        intent.store = store
        intent.question = "how much did I spend"
        let result = try await intent.perform()
        XCTAssertEqual(result.value, "asked")
        XCTAssertTrue(String(describing: result).contains("asked"))
        XCTAssertEqual(store.count, 1)
        XCTAssertEqual(store.newestID.flatMap { store.answer(for: $0)?.spoken }, "asked")
        XCTAssertEqual(AskReservoirIntent.supportedModes, .background)
        XCTAssertEqual(AskReservoirIntent.authenticationPolicy, .requiresAuthentication)
        XCTAssertEqual(answerer.calls, ["question"])
    }

    // MARK: The snippet

    func test_theSnippetShowsTheStoredCardAndItsButtons() {
        let store = AnswerSnippetStore()
        let offers = [AnswerCardSamples.byCategory, AnswerCardSamples.versus]
        let id = store.add(answer("hello", offers: offers))
        let content = AnswerSnippetIntent.content(for: id, in: store)
        XCTAssertEqual(content.card.title, "hello")
        XCTAssertEqual(content.actions, AnswerCardActions(answerID: id, offers: offers))
    }

    func test_anUnknownIdShowsTheExpiredCardWithOnlyOpen() async throws {
        let store = AnswerSnippetStore()
        let content = AnswerSnippetIntent.content(for: "gone", in: store)
        XCTAssertEqual(content.card.title, "This answer has expired. Ask again.")
        XCTAssertEqual(content.actions.offers, [])
        var intent = AnswerSnippetIntent(answerID: "gone")
        intent.store = store
        _ = try await intent.perform()
        XCTAssertEqual(store.count, 0, "the snippet changes nothing")
    }

    func test_runningTheSnippetTwiceChangesNothing() async throws {
        let store = AnswerSnippetStore()
        let id = store.add(answer("same"))
        var intent = AnswerSnippetIntent(answerID: id)
        intent.store = store
        _ = try await intent.perform()
        _ = try await intent.perform()
        XCTAssertEqual(store.count, 1)
        XCTAssertEqual(store.answer(for: id)?.spoken, "same")
    }

    // MARK: Follow-ups

    func test_aFollowUpReplacesTheStoredAnswerWithoutAskingTheModel() async throws {
        let answerer = RecordingAnswerer(followUpReply: answer("by category"))
        let store = AnswerSnippetStore()
        let id = store.add(answer("first"))
        var intent = ShowFollowUpIntent(answerID: id, followUp: "byCategory")
        intent.store = store
        intent.answerer = SpendingAnswererHolder(answerer)
        _ = try await intent.perform()
        XCTAssertEqual(answerer.calls, ["followUp:byCategory"])
        XCTAssertEqual(store.answer(for: id)?.spoken, "by category")
        XCTAssertEqual(store.count, 1)
    }

    func test_anUnknownIdOrFollowUpDoesNothingAndDoesNotThrow() async throws {
        let answerer = RecordingAnswerer(followUpReply: answer("never"))
        let store = AnswerSnippetStore()
        let id = store.add(answer("first"))
        var unknownID = ShowFollowUpIntent(answerID: "gone", followUp: "byCategory")
        unknownID.store = store
        unknownID.answerer = SpendingAnswererHolder(answerer)
        _ = try await unknownID.perform()
        var unknownKind = ShowFollowUpIntent(answerID: id, followUp: "teleport")
        unknownKind.store = store
        unknownKind.answerer = SpendingAnswererHolder(answerer)
        _ = try await unknownKind.perform()
        XCTAssertEqual(answerer.calls, [])
        XCTAssertEqual(store.answer(for: id)?.spoken, "first")
    }

    func test_aFixedLineHasNoRequestSoAFollowUpDoesNothing() async throws {
        let answerer = RecordingAnswerer(followUpReply: answer("never"))
        let store = AnswerSnippetStore()
        let id = store.add(AnswerTemplates.storeUnavailable)
        var intent = ShowFollowUpIntent(answerID: id, followUp: "byCategory")
        intent.store = store
        intent.answerer = SpendingAnswererHolder(answerer)
        _ = try await intent.perform()
        XCTAssertEqual(answerer.calls, [])
    }

    // MARK: Open

    func test_openHandsTheStoredRouteToTheLinkRouter() async throws {
        let router = DeepLinkRouter.shared
        _ = router.consume()
        let store = AnswerSnippetStore()
        let route = AppRoute.charges(month: .init(year: 2026, month: 12), scope: .merchant("Market & Co"))
        let id = store.add(answer("x", route: route))
        var intent = OpenReservoirScreenIntent(answerID: id)
        intent.store = store
        _ = try await intent.perform()
        XCTAssertEqual(router.consume(), route.url)
    }

    func test_openForAnUnknownAnswerOrAFixedLineGoesToToday() async throws {
        let router = DeepLinkRouter.shared
        _ = router.consume()
        let store = AnswerSnippetStore()
        var unknown = OpenReservoirScreenIntent(answerID: "gone")
        unknown.store = store
        _ = try await unknown.perform()
        XCTAssertEqual(router.consume(), AppRoute.today.url)
        let id = store.add(AnswerTemplates.storeUnavailable)
        var fixed = OpenReservoirScreenIntent(answerID: id)
        fixed.store = store
        _ = try await fixed.perform()
        XCTAssertEqual(router.consume(), AppRoute.today.url)
    }

    // MARK: The three new intents stay out of Siri's and Shortcuts' lists

    func test_theCardIntentsAreHiddenAndNeedAnUnlockedPhone() {
        XCTAssertFalse(AnswerSnippetIntent.isDiscoverable)
        XCTAssertFalse(ShowFollowUpIntent.isDiscoverable)
        XCTAssertFalse(OpenReservoirScreenIntent.isDiscoverable)
        XCTAssertEqual(AnswerSnippetIntent.supportedModes, .background)
        XCTAssertEqual(ShowFollowUpIntent.supportedModes, .background)
        XCTAssertEqual(OpenReservoirScreenIntent.supportedModes, .foreground(.immediate))
        for policy in [AnswerSnippetIntent.authenticationPolicy, ShowFollowUpIntent.authenticationPolicy, OpenReservoirScreenIntent.authenticationPolicy] {
            XCTAssertEqual(policy, .requiresAuthentication)
        }
    }
}
