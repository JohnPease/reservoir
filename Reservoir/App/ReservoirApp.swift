import SwiftUI
import SwiftData

@main
struct ReservoirApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    let modelContainer: ModelContainer
    /// Built once and shared by the scene's background task and `RootTabView`.
    @State private var services: AppServices

    init() {
        let result = ModelContainerFactory.make()
        modelContainer = result.container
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
        // After the resets and seeds above: the import service reads the linked item store
        // when it is created.
        _services = State(initialValue: AppServices(
            modelContainer: result.container,
            isStoreDegraded: !result.isPersistent
        ))
    }

    var body: some Scene {
        let backgroundRefreshRunner = services.backgroundRefreshRunner
        WindowGroup {
            RootTabView(services: services)
                .environment(DeepLinkRouter.shared)
        }
        .modelContainer(modelContainer)
        // Best-effort refresh while the app is closed (reservoir-kqy); iOS picks the time.
        .backgroundTask(.appRefresh(BackgroundRefresh.taskIdentifier)) {
            await backgroundRefreshRunner.run()
        }
    }
}
