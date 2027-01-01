#if DEBUG
import AppIntents
import XCTest
@testable import Reservoir

/// The debug-only CarPlay card test (reservoir-9li.11): made-up figures, no store, no answerer.
@available(iOS 27.0, *)
final class CarPlayCardTestIntentTests: XCTestCase {
    override func setUpWithError() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("needs the iOS 27 App Intents API") }
    }

    func test_theLongAndShortVersionsNameTheTestAndSayWhetherItIsVoiceOnly() {
        let voiceOnly = CarPlayCardTest.lines(name: "one", isVoiceOnly: true)
        XCTAssertEqual(voiceOnly.full, "Card test one. Long version. Voice only, yes.")
        XCTAssertEqual(voiceOnly.supporting, "Card test one. Short version. Voice only, yes.")

        let notVoiceOnly = CarPlayCardTest.lines(name: "four", isVoiceOnly: false)
        XCTAssertEqual(notVoiceOnly.full, "Card test four. Long version. Voice only, no.")
        XCTAssertEqual(notVoiceOnly.supporting, "Card test four. Short version. Voice only, no.")
    }

    func test_theDialogIsBuiltFromTheTwoVersions() {
        XCTAssertNotNil(CarPlayCardTest.dialog(name: "one", isVoiceOnly: true))
    }

    func test_everyIntentRunsInTheBackground() {
        XCTAssertEqual(CarPlayCardTestOneIntent.supportedModes, .background)
        XCTAssertEqual(CarPlayCardTestTwoIntent.supportedModes, .background)
        XCTAssertEqual(CarPlayCardTestThreeIntent.supportedModes, .background)
        XCTAssertEqual(CarPlayCardTestFourIntent.supportedModes, .background)
        XCTAssertEqual(CarPlayCardTestSnippetIntent.supportedModes, .background)
    }

    func test_onlyFourRunsWithoutAuthentication() {
        XCTAssertEqual(CarPlayCardTestOneIntent.authenticationPolicy, .requiresAuthentication)
        XCTAssertEqual(CarPlayCardTestTwoIntent.authenticationPolicy, .requiresAuthentication)
        XCTAssertEqual(CarPlayCardTestThreeIntent.authenticationPolicy, .requiresAuthentication)
        XCTAssertEqual(CarPlayCardTestSnippetIntent.authenticationPolicy, .requiresAuthentication)
        XCTAssertEqual(CarPlayCardTestFourIntent.authenticationPolicy, .alwaysAllowed)
    }

    func test_theSnippetIntentIsNotDiscoverable() {
        XCTAssertFalse(CarPlayCardTestSnippetIntent.isDiscoverable)
    }

    func test_theCardIsDrawnAndHasNoButtons() {
        XCTAssertNotNil(CarPlayCardTest.card.visual)
        XCTAssertNil(CarPlayCardTest.cardView.actions)
        XCTAssertEqual(CarPlayCardTest.cardView.card, CarPlayCardTest.card)
    }

    func test_theCardsBreakdownAddsUp() throws {
        guard case .breakdown(let breakdown) = CarPlayCardTest.card.visual else { return XCTFail("not a breakdown") }
        XCTAssertEqual(breakdown.groups.reduce(0) { $0 + $1.amount }, breakdown.total)
    }

    func test_theIntentsPerformWithoutAnyDependency() async throws {
        _ = try await CarPlayCardTestSnippetIntent().perform()
        _ = try await CarPlayCardTestThreeIntent().perform()
    }
}
#endif
