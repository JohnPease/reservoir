import AppIntents
import SwiftUI

/// The one object the intent reads its answerer from. A concrete type, because App Intents looks
/// dependencies up by type and a plain protocol existential is not a type it can key on reliably.
@available(iOS 27.0, *)
final class SpendingAnswererHolder: Sendable {
    let answerer: any SpendingAnswering

    init(_ answerer: any SpendingAnswering) {
        self.answerer = answerer
    }
}

/// "Ask Reservoir": Siri asks "What do you want to know?", then speaks the answer and shows a
/// static card. Runs in the background; the app is not opened. The answerer is a dependency so
/// tests can supply a fake; the app registers the live one (see `SpendingAnswerRegistration`).
@available(iOS 27.0, *)
struct AskReservoirIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Reservoir"
    static let description = IntentDescription("Ask a question about your spending or your budget.")
    static var supportedModes: IntentModes { .background }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "Question", requestValueDialog: "What do you want to know?")
    var question: String

    @Dependency var answerer: SpendingAnswererHolder

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let answer = await answerer.answerer.answer(question)
        return .result(dialog: IntentDialog(stringLiteral: answer.spoken), view: AnswerCardView(card: answer.card))
    }
}
