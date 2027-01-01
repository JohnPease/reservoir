import SwiftUI
import SwiftData

@main
struct ReservoirApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    /// The store and the services built on it, shared by the scene's background task and
    /// `RootTabView`. Rebuilt once if a degraded store is recovered (see `AppDataStack`).
    @State private var stack: AppDataStack

    init() {
        let stack = AppDataStack(beforeServices: {
            #if DEBUG
            UITestScenario.resetPlaidKeychainIfRequested()
            UITestScenario.resetPlaidEnvironmentIfRequested()
            UITestScenario.resetPlaidLinkedItemsIfRequested()
            UITestScenario.resetBudgetWarningsIfRequested()
            UITestScenario.resetConnectionAlertsIfRequested()
            UITestScenario.seedPlaidLinkedItemIfRequested()
            UITestScenario.seedLinkedAccountIfRequested()
            UITestScenario.seedPlaidTokenIfRequested()
            #endif
        })
        _stack = State(initialValue: stack)
        // "Ask Reservoir" (reservoir-9li) answers from this same stack, so a store recovered later
        // is the one it reads. Must run at launch: Siri can start the app just for the intent.
        if #available(iOS 27.0, *) { SpendingAnswerRegistration.register(stack: stack) }
    }

    var body: some Scene {
        let stack = stack
        WindowGroup {
            RootTabView(services: stack.services)
                // A recovered store brings new services: start the tabs afresh on them.
                .id(ObjectIdentifier(stack.services))
                .environment(DeepLinkRouter.shared)
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active { stack.recoverStoreIfNeeded() }
                }
        }
        .modelContainer(stack.container)
        // Best-effort refresh while the app is closed (reservoir-kqy); iOS picks the time.
        .backgroundTask(.appRefresh(BackgroundRefresh.taskIdentifier)) {
            await stack.runBackgroundRefresh()
        }
    }
}
