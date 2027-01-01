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
    }
}
