import AppIntents

/// The phrases that start "Ask Reservoir" by voice.
@available(iOS 27.0, *)
struct ReservoirShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AskReservoirIntent(),
            phrases: [
                "Ask \(.applicationName)",
                "Ask \(.applicationName) about my spending",
                "Ask \(.applicationName) a question",
            ],
            shortTitle: "Ask Reservoir",
            systemImageName: "drop.fill"
        )
        #if DEBUG
        // Debug-only CarPlay card test (reservoir-9li.11); see CarPlayCardTestIntents.swift.
        AppShortcut(
            intent: CarPlayCardTestOneIntent(), phrases: ["\(.applicationName) card test one"],
            shortTitle: "Card test one", systemImageName: "1.circle"
        )
        AppShortcut(
            intent: CarPlayCardTestTwoIntent(), phrases: ["\(.applicationName) card test two"],
            shortTitle: "Card test two", systemImageName: "2.circle"
        )
        AppShortcut(
            intent: CarPlayCardTestThreeIntent(), phrases: ["\(.applicationName) card test three"],
            shortTitle: "Card test three", systemImageName: "3.circle"
        )
        AppShortcut(
            intent: CarPlayCardTestFourIntent(), phrases: ["\(.applicationName) card test four"],
            shortTitle: "Card test four", systemImageName: "4.circle"
        )
        #endif
    }
}
