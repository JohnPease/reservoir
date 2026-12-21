import Foundation

/// Persistence for connection alerts (reservoir-kqy): the item IDs already handled. Only
/// `ConnectionAlertNotifier` writes it.
protocol ConnectionAlertRecordStoring: AnyObject {
    func loadNotifiedIDs() -> Set<String>
    func saveNotifiedIDs(_ ids: Set<String>)
}

/// `UserDefaults`-backed record. A missing record loads as empty.
final class ConnectionAlertRecordStore: ConnectionAlertRecordStoring {
    static let recordKey = "connectionAlerts.notifiedItemIDs.v1"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func loadNotifiedIDs() -> Set<String> {
        Set(defaults.stringArray(forKey: Self.recordKey) ?? [])
    }

    func saveNotifiedIDs(_ ids: Set<String>) {
        defaults.set(ids.sorted(), forKey: Self.recordKey)
    }

    /// Removes the record (UI-test reset).
    static func resetAll(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: recordKey)
    }
}

/// What the background run and `RootTabView` talk to.
@MainActor
protocol ConnectionAlertEvaluating: AnyObject {
    /// Records the currently broken connections and, when `deliver` is true and permission
    /// allows, notifies each one not already recorded. The foreground passes false.
    func evaluate(deliver: Bool) async
}

/// Notifies once per break when a bank needs the user to sign in again (reservoir-kqy). Always
/// on: no toggle, and it never asks for permission itself (the prompt belongs to the Budget
/// warnings toggle); without permission it only records.
///
/// Like `BudgetWarningNotifier`, `evaluate` suspends only to read the permission status, and
/// only when delivering. Everything after it (read the items, decide, write the record,
/// deliver) runs synchronously on the main actor, and the record is written before delivery.
@MainActor
final class ConnectionAlertNotifier: ConnectionAlertEvaluating {
    private let store: ConnectionAlertRecordStoring
    private let itemStore: LinkedItemStoring
    private let authorizer: NotificationAuthorizing
    private let scheduler: NotificationScheduling

    init(
        store: ConnectionAlertRecordStoring = ConnectionAlertRecordStore(),
        itemStore: LinkedItemStoring = LinkedItemStore(),
        authorizer: NotificationAuthorizing,
        scheduler: NotificationScheduling
    ) {
        self.store = store
        self.itemStore = itemStore
        self.authorizer = authorizer
        self.scheduler = scheduler
    }

    /// The live notification center, or inert doubles under unit tests and UI tests.
    static func makeDefault(environment: [String: String] = ProcessInfo.processInfo.environment) -> ConnectionAlertNotifier {
        let (authorizer, scheduler) = NotificationCenterServices.makeDefault(environment: environment)
        return ConnectionAlertNotifier(authorizer: authorizer, scheduler: scheduler)
    }

    func evaluate(deliver: Bool) async {
        // Recording silently needs no permission, so it never suspends: overlapping
        // foreground calls then finish in the order they were made.
        let canDeliver = deliver ? await authorizer.authorizationStatus().allowsDelivery : false
        // No suspension point below this line.
        let decision = ConnectionAlertPlanner.decide(
            brokenItems: itemStore.loadAll().filter(\.needsAttention),
            notifiedIDs: store.loadNotifiedIDs(),
            canDeliver: canDeliver
        )
        store.saveNotifiedIDs(decision.record)
        for item in decision.toNotify {
            scheduler.deliver(ConnectionAlertPlanner.content(for: item))
        }
    }
}
