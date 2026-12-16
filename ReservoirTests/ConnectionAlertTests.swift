import XCTest
@testable import Reservoir

final class ConnectionAlertPlannerTests: XCTestCase {
    private func item(_ id: String, name: String = "First Bank") -> LinkedItem {
        LinkedItem(itemID: id, institutionName: name, linkedAt: Date(timeIntervalSince1970: 0), needsAttention: true)
    }

    func testNewBreakNotifiesAndIsRecorded() {
        let decision = ConnectionAlertPlanner.decide(
            brokenItems: [item("a")], notifiedIDs: [], authorization: .authorized, deliver: true
        )
        XCTAssertEqual(decision.toNotify.map(\.itemID), ["a"])
        XCTAssertEqual(decision.record, ["a"])
    }

    func testAlreadyNotifiedBreakIsNotRepeated() {
        let decision = ConnectionAlertPlanner.decide(
            brokenItems: [item("a"), item("b")], notifiedIDs: ["a"], authorization: .provisional, deliver: true
        )
        XCTAssertEqual(decision.toNotify.map(\.itemID), ["b"])
        XCTAssertEqual(decision.record, ["a", "b"])
    }

    func testRecoveredItemDropsOutSoALaterBreakNotifiesAgain() {
        let recovered = ConnectionAlertPlanner.decide(
            brokenItems: [], notifiedIDs: ["a"], authorization: .authorized, deliver: true
        )
        XCTAssertTrue(recovered.toNotify.isEmpty)
        XCTAssertEqual(recovered.record, [])
        let again = ConnectionAlertPlanner.decide(
            brokenItems: [item("a")], notifiedIDs: recovered.record, authorization: .authorized, deliver: true
        )
        XCTAssertEqual(again.toNotify.map(\.itemID), ["a"])
    }

    func testDeniedOrUndeterminedPermissionRecordsButSendsNothing() {
        for status in [NotificationAuthorization.denied, .notDetermined] {
            let decision = ConnectionAlertPlanner.decide(
                brokenItems: [item("a")], notifiedIDs: [], authorization: status, deliver: true
            )
            XCTAssertTrue(decision.toNotify.isEmpty)
            XCTAssertEqual(decision.record, ["a"])
        }
    }

    func testDeliverFalseRecordsSilently() {
        let decision = ConnectionAlertPlanner.decide(
            brokenItems: [item("a")], notifiedIDs: [], authorization: .authorized, deliver: false
        )
        XCTAssertTrue(decision.toNotify.isEmpty)
        XCTAssertEqual(decision.record, ["a"])
    }

    func testContentNamesTheBankAndOpensSettings() {
        let content = ConnectionAlertPlanner.content(for: item("a", name: "Chase"))
        XCTAssertEqual(content.title, "Bank connection needs attention")
        XCTAssertEqual(content.body, "Chase needs you to sign in again. Tap to reconnect.")
        XCTAssertEqual(content.identifier, "connection-a")
        XCTAssertEqual(content.threadIdentifier, "connection-alerts")
        XCTAssertEqual(content.deepLink, AppDeepLink.settingsURL)
    }
}

private final class InMemoryConnectionRecord: ConnectionAlertRecordStoring {
    var ids: Set<String> = []
    var onSave: (() -> Void)?
    func loadNotifiedIDs() -> Set<String> { ids }
    func saveNotifiedIDs(_ ids: Set<String>) { onSave?(); self.ids = ids }
}

@MainActor
final class ConnectionAlertNotifierTests: XCTestCase {
    private let record = InMemoryConnectionRecord()
    private let scheduler = RecordingScheduler()
    private var itemStore: LinkedItemStore!

    override func setUp() {
        let suite = "ConnectionAlertNotifierTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        itemStore = LinkedItemStore(defaults: defaults)
    }

    private func notifier(_ status: NotificationAuthorization = .authorized) -> ConnectionAlertNotifier {
        ConnectionAlertNotifier(
            store: record, itemStore: itemStore,
            authorizer: ControlledAuthorizer(status: status), scheduler: scheduler
        )
    }

    private func link(_ id: String, name: String = "First Bank", broken: Bool) {
        itemStore.save(LinkedItem(itemID: id, institutionName: name, linkedAt: .now, needsAttention: broken))
    }

    func testRecordIsWrittenBeforeDelivery() async {
        link("a", broken: true)
        var recordedAtDelivery: Set<String>?
        scheduler.onDeliver = { [record] in recordedAtDelivery = record.ids }
        await notifier().evaluate(deliver: true)
        XCTAssertEqual(recordedAtDelivery, ["a"])
        XCTAssertEqual(scheduler.delivered.map(\.identifier), ["connection-a"])
    }

    func testOnlyBrokenItemsAreNotifiedAndOnlyOncePerBreak() async {
        link("a", broken: true)
        link("b", broken: false)
        let notifier = notifier()
        await notifier.evaluate(deliver: true)
        await notifier.evaluate(deliver: true)
        XCTAssertEqual(scheduler.delivered.count, 1)
        // Relink clears the record entry; a later break notifies again.
        link("a", broken: false)
        await notifier.evaluate(deliver: true)
        link("a", broken: true)
        await notifier.evaluate(deliver: true)
        XCTAssertEqual(scheduler.delivered.count, 2)
    }

    func testForegroundEvaluationRecordsSoALaterBackgroundRunStaysQuiet() async {
        link("a", broken: true)
        let notifier = notifier()
        await notifier.evaluate(deliver: false)
        XCTAssertTrue(scheduler.delivered.isEmpty)
        XCTAssertEqual(record.ids, ["a"])
        await notifier.evaluate(deliver: true)
        XCTAssertTrue(scheduler.delivered.isEmpty)
    }

    func testDeniedPermissionStillRecords() async {
        link("a", broken: true)
        await notifier(.denied).evaluate(deliver: true)
        XCTAssertTrue(scheduler.delivered.isEmpty)
        XCTAssertEqual(record.ids, ["a"])
    }

    func testRecordStoreRoundTripsAndResets() {
        let suite = "ConnectionAlertRecordStoreTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let store = ConnectionAlertRecordStore(defaults: defaults)
        XCTAssertEqual(store.loadNotifiedIDs(), [])
        store.saveNotifiedIDs(["b", "a"])
        XCTAssertEqual(store.loadNotifiedIDs(), ["a", "b"])
        XCTAssertEqual(defaults.stringArray(forKey: "connectionAlerts.notifiedItemIDs.v1"), ["a", "b"])
        ConnectionAlertRecordStore.resetAll(defaults: defaults)
        XCTAssertEqual(store.loadNotifiedIDs(), [])
    }

    func testDefaultNotifierIsInertUnderTests() {
        XCTAssertNotNil(ConnectionAlertNotifier.makeDefault(environment: ["XCTestConfigurationFilePath": "x"]))
    }
}
