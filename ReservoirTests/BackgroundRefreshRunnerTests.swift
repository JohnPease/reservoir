import XCTest
import SwiftData
@testable import Reservoir

@MainActor
private final class FakeImporter: BackgroundRefreshImporting {
    var lastSuccessfulSync: Date?
    var isAccountBackfillComplete = true
    var isSyncActive = false
    /// What a run does to `lastSuccessfulSync`: a clean run advances it.
    var advancesLastSync = true
    var onRun: (() -> Void)?
    private(set) var triggers: [String] = []

    func runImport(trigger: String) async {
        triggers.append(trigger)
        onRun?()
        if advancesLastSync { lastSuccessfulSync = Date(timeIntervalSince1970: 1_000 + Double(triggers.count)) }
    }
}

@MainActor
private final class FakeWidgetPublisher: WidgetSnapshotPublishing {
    private(set) var refreshNowFlags: [Bool] = []
    private(set) var requestRefreshCount = 0
    func requestRefresh(modelContext: ModelContext, isAccountBackfillComplete: Bool) { requestRefreshCount += 1 }
    func refreshNow(modelContext: ModelContext, isAccountBackfillComplete: Bool, now: Date) {
        refreshNowFlags.append(isAccountBackfillComplete)
    }
}

@MainActor
private final class FakeEvaluator: BudgetWarningImmediateEvaluating {
    private(set) var flags: [Bool] = []
    func evaluateNow(modelContext: ModelContext, isAccountBackfillComplete: Bool) async {
        flags.append(isAccountBackfillComplete)
    }
}

@MainActor
private final class FakeConnectionAlerts: ConnectionAlertEvaluating {
    private(set) var deliverFlags: [Bool] = []
    func evaluate(deliver: Bool) async { deliverFlags.append(deliver) }
}

@MainActor
private final class FakeScheduler: BackgroundRefreshScheduling {
    private(set) var scheduleCount = 0
    var onSchedule: (() -> Void)?
    func scheduleNext() {
        scheduleCount += 1
        onSchedule?()
    }
}

/// Records evaluations and posts; `isEnabled` is the Budget warnings toggle.
@MainActor
private final class RecordingNotifier: BudgetWarningEvaluating {
    var isEnabled = false
    private(set) var evaluations = 0
    @discardableResult
    func evaluate(result: BudgetRecoveryCalculator.Result?, isAccountBackfillComplete: Bool) async
        -> BudgetWarningNotificationPlanner.Decision {
        evaluations += 1
        return .nothing
    }
    func resetBaseline() {}
}

@MainActor
final class BackgroundRefreshRunnerTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private let importer = FakeImporter()
    private let widget = FakeWidgetPublisher()
    private let evaluator = FakeEvaluator()
    private let scheduler = FakeScheduler()
    private let connectionAlerts = FakeConnectionAlerts()
    private let log = InMemorySyncLog()

    override func setUpWithError() throws {
        let schema = Schema(versionedSchema: SchemaV12.self)
        container = try ModelContainer(
            for: schema, migrationPlan: ReservoirMigrationPlan.self,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        context = ModelContext(container)
    }

    private func makeRunner(
        isAppActive: Bool = false,
        isStoreDegraded: Bool = false,
        evaluator: BudgetWarningImmediateEvaluating? = nil,
        hasImporter: Bool = true
    ) -> BackgroundRefreshRunner {
        BackgroundRefreshRunner(
            importer: hasImporter ? importer : nil,
            widgetPublisher: widget,
            evaluator: evaluator ?? self.evaluator,
            connectionAlerts: connectionAlerts,
            scheduler: scheduler,
            modelContext: context,
            syncLog: log,
            isAppActive: { isAppActive },
            isStoreDegraded: isStoreDegraded
        )
    }

    func testCleanRunImportsRefreshesWidgetAndEvaluatesOnce() async {
        importer.isAccountBackfillComplete = true
        await makeRunner().run()
        XCTAssertEqual(importer.triggers, ["background"])
        XCTAssertEqual(widget.refreshNowFlags, [true])
        XCTAssertEqual(evaluator.flags, [true])
        XCTAssertEqual(widget.requestRefreshCount, 0, "the debounced request would outlive the run")
        XCTAssertEqual(scheduler.scheduleCount, 1)
    }

    func testReschedulesBeforeImporting() async {
        var scheduledBeforeImport = false
        importer.onRun = { [scheduler] in scheduledBeforeImport = scheduler.scheduleCount == 1 }
        await makeRunner().run()
        XCTAssertTrue(scheduledBeforeImport)
    }

    func testDegradedStoreSchedulesButDoesNothingElse() async {
        await makeRunner(isStoreDegraded: true).run()
        XCTAssertEqual(scheduler.scheduleCount, 1)
        XCTAssertTrue(importer.triggers.isEmpty)
        XCTAssertTrue(widget.refreshNowFlags.isEmpty)
        XCTAssertTrue(evaluator.flags.isEmpty)
    }

    func testMissingImporterIsTreatedAsUnavailableStore() async {
        await makeRunner(hasImporter: false).run()
        XCTAssertEqual(scheduler.scheduleCount, 1)
        XCTAssertTrue(widget.refreshNowFlags.isEmpty)
        XCTAssertTrue(evaluator.flags.isEmpty)
    }

    func testActiveAppSchedulesButDoesNothingElse() async {
        await makeRunner(isAppActive: true).run()
        XCTAssertEqual(scheduler.scheduleCount, 1)
        XCTAssertTrue(importer.triggers.isEmpty)
        XCTAssertTrue(widget.refreshNowFlags.isEmpty)
        XCTAssertTrue(evaluator.flags.isEmpty)
    }

    func testUncleanImportRefreshesWidgetButDoesNotEvaluate() async {
        importer.advancesLastSync = false
        await makeRunner().run()
        XCTAssertEqual(importer.triggers, ["background"])
        XCTAssertEqual(widget.refreshNowFlags, [true])
        XCTAssertTrue(evaluator.flags.isEmpty)
    }

    func testCancelledAfterImportDoesNeitherWidgetNorEvaluation() async {
        let runner = makeRunner()
        let task = Task { @MainActor in
            await runner.run()
        }
        importer.onRun = { task.cancel() }
        await task.value
        XCTAssertEqual(importer.triggers, ["background"])
        XCTAssertTrue(widget.refreshNowFlags.isEmpty)
        XCTAssertTrue(evaluator.flags.isEmpty)
        XCTAssertEqual(scheduler.scheduleCount, 1)
    }

    func testConnectionAlertsRunAfterAnUncleanImportAndAllowDelivery() async {
        importer.advancesLastSync = false
        await makeRunner().run()
        XCTAssertEqual(connectionAlerts.deliverFlags, [true])
    }

    func testConnectionAlertsRunEvenWhenBackfillIsIncomplete() async {
        importer.isAccountBackfillComplete = false
        await makeRunner().run()
        XCTAssertEqual(connectionAlerts.deliverFlags, [true])
    }

    func testConnectionAlertsAreSkippedWhenCancelled() async {
        let runner = makeRunner()
        let task = Task { @MainActor in await runner.run() }
        importer.onRun = { task.cancel() }
        await task.value
        XCTAssertTrue(connectionAlerts.deliverFlags.isEmpty)
    }

    func testConnectionAlertsAreSkippedWhenNothingWasImported() async {
        await makeRunner(isAppActive: true).run()
        await makeRunner(isStoreDegraded: true).run()
        XCTAssertTrue(connectionAlerts.deliverFlags.isEmpty)
    }

    func testConnectionAlertsRunWithBudgetWarningsOff() async {
        let notifier = RecordingNotifier()
        notifier.isEnabled = false
        await makeRunner(evaluator: BudgetWarningMonitor(notifier: notifier)).run()
        XCTAssertEqual(notifier.evaluations, 0)
        XCTAssertEqual(connectionAlerts.deliverFlags, [true])
    }

    func testBackfillIncompleteSkipsEvaluationButNotWidget() async {
        importer.isAccountBackfillComplete = false
        await makeRunner().run()
        XCTAssertEqual(widget.refreshNowFlags, [false])
        XCTAssertTrue(evaluator.flags.isEmpty)
    }

    func testSyncStillActiveSkipsEvaluation() async {
        importer.isSyncActive = true
        await makeRunner().run()
        XCTAssertEqual(widget.refreshNowFlags, [true])
        XCTAssertTrue(evaluator.flags.isEmpty)
    }

    func testWarningsOffStillImportsAndRefreshesWidgetAndPostsNothing() async {
        let notifier = RecordingNotifier()
        notifier.isEnabled = false
        let monitor = BudgetWarningMonitor(notifier: notifier)
        await makeRunner(evaluator: monitor).run()
        XCTAssertEqual(importer.triggers, ["background"])
        XCTAssertEqual(widget.refreshNowFlags, [true])
        XCTAssertEqual(notifier.evaluations, 0)
        XCTAssertEqual(scheduler.scheduleCount, 1)
    }

    func testSkipsAreLogged() async {
        await makeRunner(isAppActive: true).run()
        await makeRunner(isStoreDegraded: true).run()
        XCTAssertEqual(log.entries().count, 2)
    }
}
