import AppIntents
import SwiftUI

/// The intents behind a visual answer card. The main intent hands Siri `AnswerSnippetIntent`; a
/// button in the card runs `ShowFollowUpIntent` or `OpenReservoirScreenIntent`, and after a follow-up
/// the system runs the snippet intent again and animates the change. None is offered in Shortcuts or
/// to Siri, and none carries more than an answer id and a follow-up kind.

/// Draws the card for a stored answer. Runs any number of times, so it changes nothing.
@available(iOS 27.0, *)
struct AnswerSnippetIntent: SnippetIntent {
    static let title: LocalizedStringResource = "Reservoir answer"
    static var isDiscoverable: Bool { false }
    static var supportedModes: IntentModes { .background }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    /// What the card shows when its answer is gone, or the calendar day has changed since it was made:
    /// what it says ("so far this month", "yesterday") and what a button would run no longer hold.
    static let expiredCard = AnswerCard(title: "This answer has expired. Ask again.")

    /// The stored answer replaced by the expired card, with no buttons but "Open".
    static let expiredAnswer = SpendingAnswer(spoken: expiredCard.title, card: expiredCard)

    @Parameter(title: "Answer")
    var answerID: String

    @Dependency var store: AnswerSnippetStore

    init() {}

    init(answerID: String) {
        self.answerID = answerID
    }

    /// The card and buttons for `answerID`: the stored answer's, or the expired card with only "Open"
    /// when it is gone or its day has passed.
    static func content(
        for answerID: String, in store: AnswerSnippetStore, calendar: Calendar = .autoupdatingCurrent
    ) -> (card: AnswerCard, actions: AnswerCardActions) {
        let now = store.now()
        let answer = store.answer(for: answerID).flatMap { $0.context?.isExpired(now: now, calendar: calendar) == true ? nil : $0 }
        return (
            answer?.card ?? expiredCard,
            AnswerCardActions(answerID: answerID, offers: answer?.context?.offers ?? [])
        )
    }

    func perform() async throws -> some IntentResult & ShowsSnippetView {
        let content = Self.content(for: answerID, in: store)
        return .result(view: AnswerCardView(card: content.card, actions: content.actions))
    }
}

/// A follow-up button: replaces the stored answer with the related one. Never asks the model.
@available(iOS 27.0, *)
struct ShowFollowUpIntent: AppIntent {
    static let title: LocalizedStringResource = "Show related answer"
    static var isDiscoverable: Bool { false }
    static var supportedModes: IntentModes { .background }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "Answer")
    var answerID: String

    @Parameter(title: "Follow-up")
    var followUp: String

    @Dependency var store: AnswerSnippetStore
    @Dependency var answerer: SpendingAnswererHolder

    init() {}

    init(answerID: String, followUp: String) {
        self.answerID = answerID
        self.followUp = followUp
    }

    /// An unknown id or follow-up does nothing: the card stays as it is. Once the day has changed the
    /// request's dates are stale, so the card is replaced by the expired one instead of answering for another day.
    func perform() async throws -> some IntentResult {
        guard let kind = AnswerFollowUp(rawValue: followUp), let context = store.answer(for: answerID)?.context else { return .result() }
        if context.isExpired(now: store.now(), calendar: .autoupdatingCurrent) {
            store.replace(AnswerSnippetIntent.expiredAnswer, for: answerID)
            return .result()
        }
        let next = await answerer.answerer.answer(kind, to: context.request)
        store.replace(next, for: answerID)
        return .result()
    }
}

/// "Open": brings Reservoir forward on the screen behind the answer.
@available(iOS 27.0, *)
struct OpenReservoirScreenIntent: AppIntent {
    static let title: LocalizedStringResource = "Open in Reservoir"
    static var isDiscoverable: Bool { false }
    static var supportedModes: IntentModes { .foreground(.immediate) }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "Answer")
    var answerID: String

    @Dependency var store: AnswerSnippetStore

    init() {}

    init(answerID: String) {
        self.answerID = answerID
    }

    /// Hands the stored route to the app's own link router (Today when the answer is gone). Not an
    /// open-URL intent: those are for universal links.
    @MainActor
    func perform() async throws -> some IntentResult {
        let route = store.answer(for: answerID)?.context?.route ?? .today
        DeepLinkRouter.shared.route(route.url)
        return .result()
    }
}
