import Foundation
import SwiftData
import WidgetKit

/// What `RootTabView` and the background refresh talk to: "something the widget shows may
/// have changed".
@MainActor
protocol WidgetSnapshotPublishing: AnyObject {
    /// Debounced; for the foreground, where a burst of saves should become one build.
    func requestRefresh(modelContext: ModelContext, isAccountBackfillComplete: Bool)
    /// Builds and publishes immediately. A background run awaits this inline: it would end
    /// before a debounce fired.
    func refreshNow(modelContext: ModelContext, isAccountBackfillComplete: Bool, now: Date)
}

extension WidgetSnapshotPublishing {
    func refreshNow(modelContext: ModelContext, isAccountBackfillComplete: Bool) {
        refreshNow(modelContext: modelContext, isAccountBackfillComplete: isAccountBackfillComplete, now: .now)
    }
}

/// Used under XCUITest scenarios and unit tests, where writing to the real App Group and
/// reloading the real widget timelines would be a side effect on the host device.
@MainActor
final class NoOpWidgetSnapshotPublisher: WidgetSnapshotPublishing {
    func requestRefresh(modelContext: ModelContext, isAccountBackfillComplete: Bool) {}
    func refreshNow(modelContext: ModelContext, isAccountBackfillComplete: Bool, now: Date) {}
}

/// Rebuilds the widget snapshot from the live store and hands it to the widget: debounced
/// (a burst of saves from an import becomes one build), skipped when nothing the widget
/// shows changed, and followed by a timeline reload.
@MainActor
final class WidgetSnapshotPublisher: WidgetSnapshotPublishing {
    private let store: WidgetSnapshotStoring
    private let reloadTimelines: () -> Void
    private let calendar: Calendar
    private let debounce: Duration
    private let minimumRewriteInterval: TimeInterval
    private var pending: Task<Void, Never>?

    init(
        store: WidgetSnapshotStoring = FileWidgetSnapshotStore.appGroup(),
        reloadTimelines: @escaping () -> Void = { WidgetCenter.shared.reloadAllTimelines() },
        calendar: Calendar = .autoupdatingCurrent,
        debounce: Duration = .milliseconds(500),
        minimumRewriteInterval: TimeInterval = 3600
    ) {
        self.store = store
        self.reloadTimelines = reloadTimelines
        self.calendar = calendar
        self.debounce = debounce
        self.minimumRewriteInterval = minimumRewriteInterval
    }

    /// Environment variable every UI-test launch sets (via `XCUIApplication.reservoirApp()`).
    nonisolated static let uiTestDisableKey = "UITEST_DISABLE_WIDGET_PUBLISH"

    /// The real publisher, or the no-op one under unit tests and UI tests.
    static func makeDefault(environment: [String: String] = ProcessInfo.processInfo.environment) -> WidgetSnapshotPublishing {
        TestProcessGate.isTestProcess(environment: environment) ? NoOpWidgetSnapshotPublisher() : WidgetSnapshotPublisher()
    }

    func requestRefresh(modelContext: ModelContext, isAccountBackfillComplete: Bool) {
        pending?.cancel()
        pending = Task { [debounce] in
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled else { return }
            refreshNow(modelContext: modelContext, isAccountBackfillComplete: isAccountBackfillComplete)
        }
    }

    func refreshNow(modelContext: ModelContext, isAccountBackfillComplete: Bool, now: Date) {
        guard let live = LiveStoreSnapshot.fetch(from: modelContext) else { return }
        let snapshot = WidgetSnapshotBuilder.make(
            goals: live.goals,
            budget: live.budget,
            transactions: live.transactions,
            isAccountBackfillComplete: isAccountBackfillComplete,
            now: now,
            calendar: calendar
        )
        publish(snapshot)
    }

    /// Writes and reloads unless the figures are unchanged and the stored snapshot is
    /// recent. An unchanged-but-old snapshot is rewritten anyway so `generatedAt` (which
    /// drives "Updated <time>" and the staleness rules) reflects the latest launch.
    @discardableResult
    func publish(_ snapshot: WidgetSnapshot) -> Bool {
        guard Self.shouldWrite(existing: store.load(), new: snapshot, minimumRewriteInterval: minimumRewriteInterval)
        else { return false }
        do {
            try store.save(snapshot)
        } catch {
            return false
        }
        reloadTimelines()
        return true
    }

    nonisolated static func shouldWrite(
        existing: WidgetSnapshot?,
        new: WidgetSnapshot,
        minimumRewriteInterval: TimeInterval
    ) -> Bool {
        guard let existing, existing.hasSameFigures(as: new) else { return true }
        return new.generatedAt.timeIntervalSince(existing.generatedAt) >= minimumRewriteInterval
    }
}
