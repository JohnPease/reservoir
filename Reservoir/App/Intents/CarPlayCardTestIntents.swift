#if DEBUG
import AppIntents
import SwiftUI

/// A debug-only test (reservoir-9li.11) of which way of returning a card, if any, CarPlay draws.
/// Four intents say "Card test one" to "four" and return the same made-up card in different ways.
/// They never read the store and never call the answerer. Not compiled into a Release build.
///
/// Siri speaks the long or the short dialog depending on whether it thinks a card is visible, so
/// hearing which one tells us what it believes. Nothing is logged.
@available(iOS 27.0, *)
enum CarPlayCardTest {
    /// One fixed card with a drawn breakdown. Made-up figures.
    static let card = AnswerCard(
        title: "Card test",
        visual: .breakdown(
            AnswerVisual.Breakdown(
                title: "Card test",
                scope: "Made-up figures",
                totalText: "$100",
                groups: [
                    .init(name: "Groceries", amount: 60),
                    .init(name: "Dining", amount: 30),
                    .init(name: "Fuel", amount: 10),
                ],
                everythingElse: nil,
                total: 100
            )
        )
    )

    /// Every intent draws the card with no buttons.
    static var cardView: AnswerCardView { AnswerCardView(card: card, actions: nil) }

    /// What Siri says for the test called `name` ("one" to "four"): the long version when it thinks
    /// no card is visible, the short one when it thinks a card is. Each ends with whether Siri
    /// reports a voice-only session.
    static func lines(name: String, isVoiceOnly: Bool) -> (full: String, supporting: String) {
        let ending = "Voice only, \(isVoiceOnly ? "yes" : "no")."
        return ("Card test \(name). Long version. \(ending)", "Card test \(name). Short version. \(ending)")
    }

    static func dialog(name: String, isVoiceOnly: Bool) -> IntentDialog {
        let text = lines(name: name, isVoiceOnly: isVoiceOnly)
        return IntentDialog(full: LocalizedStringResource(stringLiteral: text.full), supporting: LocalizedStringResource(stringLiteral: text.supporting))
    }
}

/// Test two's own snippet intent: draws the fixed card, no buttons, not offered in Shortcuts or to Siri.
@available(iOS 27.0, *)
struct CarPlayCardTestSnippetIntent: SnippetIntent {
    static let title: LocalizedStringResource = "Card test snippet"
    static var isDiscoverable: Bool { false }
    static var supportedModes: IntentModes { .background }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    func perform() async throws -> some IntentResult & ShowsSnippetView {
        .result(view: CarPlayCardTest.cardView)
    }
}

/// Test one: the card as a view, with a spoken dialog.
@available(iOS 27.0, *)
struct CarPlayCardTestOneIntent: AppIntent {
    static let title: LocalizedStringResource = "Card test one"
    static var supportedModes: IntentModes { .background }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    func perform() async throws -> some IntentResult & ShowsSnippetView & ProvidesDialog {
        .result(dialog: CarPlayCardTest.dialog(name: "one", isVoiceOnly: systemContext.isVoiceOnly), view: CarPlayCardTest.cardView)
    }
}

/// Test two: the card as a snippet intent, with a spoken dialog.
@available(iOS 27.0, *)
struct CarPlayCardTestTwoIntent: AppIntent {
    static let title: LocalizedStringResource = "Card test two"
    static var supportedModes: IntentModes { .background }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    func perform() async throws -> some IntentResult & ShowsSnippetIntent & ProvidesDialog {
        .result(dialog: CarPlayCardTest.dialog(name: "two", isVoiceOnly: systemContext.isVoiceOnly), snippetIntent: CarPlayCardTestSnippetIntent())
    }
}

/// Test three: the card as a view, with no dialog.
@available(iOS 27.0, *)
struct CarPlayCardTestThreeIntent: AppIntent {
    static let title: LocalizedStringResource = "Card test three"
    static var supportedModes: IntentModes { .background }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    func perform() async throws -> some IntentResult & ShowsSnippetView {
        .result(view: CarPlayCardTest.cardView)
    }
}

/// Test four: as test one, but runnable while the phone is locked (the figures are made up).
@available(iOS 27.0, *)
struct CarPlayCardTestFourIntent: AppIntent {
    static let title: LocalizedStringResource = "Card test four"
    static var supportedModes: IntentModes { .background }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    func perform() async throws -> some IntentResult & ShowsSnippetView & ProvidesDialog {
        .result(dialog: CarPlayCardTest.dialog(name: "four", isVoiceOnly: systemContext.isVoiceOnly), view: CarPlayCardTest.cardView)
    }
}
#endif
