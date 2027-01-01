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
/// card with buttons (`AnswerSnippetIntent`). Runs in the background; the app is not opened. The answerer is a dependency so
/// tests can supply a fake; the app registers the live one (see `SpendingAnswerRegistration`).
/// On iOS 27.3 and later Siri's assistant can also pass a one-sentence question straight to it
/// (see `AskReservoirTool.swift`); that question is written by another model, so it is capped.
@available(iOS 27.0, *)
struct AskReservoirIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Reservoir"
    static let description = IntentDescription(
        """
        Answers questions about the user's own spending, budget and transactions as recorded in Reservoir, \
        worked out from Reservoir's own data: totals for a period, spending at a merchant, in a category or \
        on a card, biggest purchases, last purchase, budget status, and comparisons between periods.
        """
    )

    /// The longest question that is used; anything past this is cut off.
    static let maximumQuestionLength = 500
    static var supportedModes: IntentModes { .background }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(
        title: "Question",
        description: """
            The user's question in full and in their own words, including any merchant, category, card or \
            time period they mention.
            """,
        requestValueDialog: "What do you want to know?"
    )
    var question: String

    @Dependency var answerer: SpendingAnswererHolder
    @Dependency var store: AnswerSnippetStore

    /// `question` limited to `maximumQuestionLength` characters.
    static func capped(_ question: String) -> String {
        String(question.prefix(maximumQuestionLength))
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetIntent {
        let answer = await answerer.answerer.answer(Self.capped(question))
        let id = store.add(answer)
        return .result(
            value: answer.spoken, dialog: IntentDialog(stringLiteral: answer.spoken), snippetIntent: AnswerSnippetIntent(answerID: id)
        )
    }
}
