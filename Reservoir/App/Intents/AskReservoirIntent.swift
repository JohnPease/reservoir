import AppIntents
import SwiftUI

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

    @Dependency var answerer: any SpendingAnswering

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let answer = await answerer.answer(question)
        return .result(dialog: IntentDialog(stringLiteral: answer.spoken), view: AnswerCardView(card: answer.card))
    }
}
