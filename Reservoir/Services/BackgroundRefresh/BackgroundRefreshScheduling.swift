import BackgroundTasks
import Foundation

/// Constants shared by the scheduler, the scene's `.backgroundTask` and the Info.plist
/// (`BGTaskSchedulerPermittedIdentifiers` in `project.yml` must list `taskIdentifier`).
enum BackgroundRefresh {
    nonisolated static let taskIdentifier = "com.johnpease.Reservoir.refresh"

    /// How soon after a request iOS may run it. iOS decides the real timing (a few runs a
    /// day at best, none once the app is force-quit), so this is a floor, not a schedule.
    nonisolated static let minimumInterval: TimeInterval = 3600

    /// The request handed to `BGTaskScheduler`: pure, so it can be unit tested.
    nonisolated static func makeRequest(now: Date = .now) -> BGAppRefreshTaskRequest {
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = now.addingTimeInterval(minimumInterval)
        return request
    }
}

/// What `BackgroundRefreshRunner` and `RootTabView` talk to: "ask iOS for another refresh".
@MainActor
protocol BackgroundRefreshScheduling: AnyObject {
    func scheduleNext()
}

/// Submits the next app refresh request to iOS. A failed submit (Background App Refresh off,
/// the simulator, too many pending requests) goes to the sync log and nowhere else: it is
/// best effort and never a user-facing error.
@MainActor
final class BGTaskSchedulerBackgroundRefreshScheduler: BackgroundRefreshScheduling {
    private let syncLog: SyncLogStoring

    init(syncLog: SyncLogStoring = SyncLogStore()) {
        self.syncLog = syncLog
    }

    func scheduleNext() {
        do {
            try BGTaskScheduler.shared.submit(BackgroundRefresh.makeRequest())
        } catch {
            syncLog.append("background refresh not scheduled: \(error.localizedDescription)")
        }
    }
}

/// Used under unit tests and UI tests, which must never submit real requests.
@MainActor
final class NoOpBackgroundRefreshScheduler: BackgroundRefreshScheduling {
    func scheduleNext() {}

    /// The live scheduler, or the no-op one under unit tests and UI tests.
    static func makeDefault(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> BackgroundRefreshScheduling {
        TestProcessGate.isTestProcess(environment: environment)
            ? NoOpBackgroundRefreshScheduler()
            : BGTaskSchedulerBackgroundRefreshScheduler()
    }
}
