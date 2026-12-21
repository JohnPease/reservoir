import Foundation
import SwiftData

/// The slice of `TransactionImportService` a background run needs.
@MainActor
protocol BackgroundRefreshImporting: AnyObject {
    var lastSuccessfulSync: Date? { get }
    var isAccountBackfillComplete: Bool { get }
    var isSyncActive: Bool { get }
    func runImport(trigger: String, drainsQueuedPostLinkImports: Bool) async
}

extension TransactionImportService: BackgroundRefreshImporting {}

/// What a background run calls to evaluate budget warnings at once (not debounced).
@MainActor
protocol BudgetWarningImmediateEvaluating: AnyObject {
    func evaluateNow(modelContext: ModelContext, isAccountBackfillComplete: Bool) async
}

extension BudgetWarningMonitor: BudgetWarningImmediateEvaluating {}

/// One background refresh (reservoir-kqy): the incremental import, then the bank connection
/// alert, the widget and the budget warning evaluation, so a warning can fire while the app is
/// closed. Best effort:
/// iOS decides when (and whether) it runs. Never runs the post-link poll, which would outlive
/// the time budget and keep `isSyncActive` true.
///
/// The Budget warnings toggle only gates the budget evaluation (inside the monitor); the
/// import, widget refresh, bank connection alerts and rescheduling run regardless.
@MainActor
final class BackgroundRefreshRunner {
    private let importer: BackgroundRefreshImporting?
    private let widgetPublisher: WidgetSnapshotPublishing
    private let evaluator: BudgetWarningImmediateEvaluating
    private let connectionAlerts: ConnectionAlertEvaluating
    private let scheduler: BackgroundRefreshScheduling
    private let modelContext: ModelContext
    private let syncLog: SyncLogStoring
    private let isAppActive: () -> Bool

    /// `importer` is nil exactly when the store is degraded (see `ModelContainerFactory`).
    init(
        importer: BackgroundRefreshImporting?,
        widgetPublisher: WidgetSnapshotPublishing,
        evaluator: BudgetWarningImmediateEvaluating,
        connectionAlerts: ConnectionAlertEvaluating,
        scheduler: BackgroundRefreshScheduling,
        modelContext: ModelContext,
        syncLog: SyncLogStoring = SyncLogStore(),
        isAppActive: @escaping () -> Bool
    ) {
        self.importer = importer
        self.widgetPublisher = widgetPublisher
        self.evaluator = evaluator
        self.connectionAlerts = connectionAlerts
        self.scheduler = scheduler
        self.modelContext = modelContext
        self.syncLog = syncLog
        self.isAppActive = isAppActive
    }

    func run() async {
        // Reschedule first so a skipped, failed or cancelled run still leaves one pending.
        scheduler.scheduleNext()

        // An in-memory fallback store would lose the rows while the Plaid cursors (in
        // UserDefaults) advanced, so nothing is imported into it.
        guard let importer else {
            syncLog.append("background refresh skipped: store unavailable")
            return
        }
        // The foreground triggers already cover an open app.
        guard !isAppActive() else {
            syncLog.append("background refresh skipped: app is active")
            return
        }

        let syncBefore = importer.lastSuccessfulSync
        await importer.runImport(trigger: "background", drainsQueuedPostLinkImports: false)
        // `lastSuccessfulSync` only advances when every item finished a clean pass.
        let isClean = importer.lastSuccessfulSync != syncBefore

        // The alert and the widget run even if iOS expired the task during the import: both
        // are quick, and the import may already have saved new rows (cursors persist per
        // page). A bank that needs a sign-in makes the import unclean, so the alert runs
        // whether or not the import was clean, and regardless of the Budget warnings toggle.
        await connectionAlerts.evaluate(deliver: true)

        let isBackfillComplete = importer.isAccountBackfillComplete
        widgetPublisher.refreshNow(modelContext: modelContext, isAccountBackfillComplete: isBackfillComplete)

        guard !Task.isCancelled else {
            syncLog.append("background refresh cancelled after import")
            return
        }
        // A half-imported or half-backfilled month would warn wrongly.
        guard isClean, isBackfillComplete, !importer.isSyncActive else { return }
        await evaluator.evaluateNow(modelContext: modelContext, isAccountBackfillComplete: isBackfillComplete)
    }
}
