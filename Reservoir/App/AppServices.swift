import SwiftData
import UIKit

/// The services that live for the whole app, built once by `ReservoirApp` so the scene's
/// background task and `RootTabView` share them. In particular there is exactly one
/// `TransactionImportService` (one `mergeQueue`/`isImporting`): a second instance, such as a
/// background run's own, would race the first on the Plaid cursors and the SwiftData store.
@MainActor
final class AppServices {
    /// The app's one shared `TransactionImportService` (adq.6.4), injected down to every tab
    /// that needs it via `.environment(_:)`. Nil only when the store is degraded (the
    /// in-memory fallback): importing into it would advance the Plaid cursors while the rows
    /// vanish with the process, so no import path exists at all. Every view already handles
    /// a nil service.
    let importService: TransactionImportService?

    /// Keeps the home screen widget's App Group snapshot current (reservoir-apd); a no-op
    /// under tests.
    let widgetPublisher: WidgetSnapshotPublishing

    /// Budget warning notifications (reservoir-nka.3): the monitor that evaluates after
    /// changes, and the settings model the Settings tab binds to.
    let budgetWarnings: BudgetWarningServices

    /// Bank connection alerts (reservoir-kqy): always on, notified from the background run and
    /// recorded silently from the foreground.
    let connectionAlerts: ConnectionAlertEvaluating

    let backgroundRefreshScheduler: BackgroundRefreshScheduling
    let backgroundRefreshRunner: BackgroundRefreshRunner

    init(
        modelContainer: ModelContainer,
        isStoreDegraded: Bool,
        widgetPublisher: WidgetSnapshotPublishing = WidgetSnapshotPublisher.makeDefault(),
        budgetWarnings: BudgetWarningServices = .makeDefault(),
        connectionAlerts: ConnectionAlertEvaluating = ConnectionAlertNotifier.makeDefault(),
        backgroundRefreshScheduler: BackgroundRefreshScheduling = NoOpBackgroundRefreshScheduler.makeDefault(),
        isAppActive: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState == .active }
    ) {
        let modelContext = modelContainer.mainContext
        let importService = isStoreDegraded ? nil : TransactionImportService(
            modelContext: modelContext,
            urlSession: UITestScenario.plaidURLSession,
            postLinkBackoff: UITestScenario.postLinkBackoff ?? TransactionImportService.defaultPostLinkBackoff
        )
        self.importService = importService
        self.widgetPublisher = widgetPublisher
        self.budgetWarnings = budgetWarnings
        self.connectionAlerts = connectionAlerts
        self.backgroundRefreshScheduler = backgroundRefreshScheduler
        self.backgroundRefreshRunner = BackgroundRefreshRunner(
            importer: importService,
            widgetPublisher: widgetPublisher,
            evaluator: budgetWarnings.monitor,
            connectionAlerts: connectionAlerts,
            scheduler: backgroundRefreshScheduler,
            modelContext: modelContext,
            isAppActive: isAppActive
        )
        // A break found or fixed while the app is open shows on the Settings badge, so it is
        // recorded without a notification. Not while inactive: a background run (also in a
        // suspended, not terminated, app) changes the breaks too, and recording them here first
        // would swallow that run's notification.
        importService?.onNeedsAttentionChange = { [weak self] in
            if isAppActive() { self?.recordConnectionAlertsSilently() }
        }
    }

    /// Records the currently broken bank connections as already handled, without a
    /// notification. `RootTabView` calls it as the app becomes active.
    func recordConnectionAlertsSilently() {
        let connectionAlerts = connectionAlerts
        Task { await connectionAlerts.evaluate(deliver: false) }
    }
}
