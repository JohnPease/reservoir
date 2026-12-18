import XCTest
import SwiftData
@testable import Reservoir

@MainActor
private final class RecordingConnectionAlerts: ConnectionAlertEvaluating {
    private(set) var deliverFlags: [Bool] = []
    var onEvaluate: (() -> Void)?
    func evaluate(deliver: Bool) async {
        deliverFlags.append(deliver)
        onEvaluate?()
    }
}

@MainActor
final class AppDataStackTests: XCTestCase {
    private func inMemoryContainer() throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV12.self)
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
    }

    /// Opens in memory either way; `persistent` says what the factory reports.
    private func result(persistent: Bool) throws -> ModelContainerFactory.Result {
        ModelContainerFactory.Result(container: try inMemoryContainer(), isPersistent: persistent)
    }

    func testLaunchNeverDiscardsTheStore() throws {
        var discardAnswers: [Bool] = []
        let fallback = try result(persistent: false)
        _ = AppDataStack(makeContainer: { canDiscard in
            discardAnswers.append(canDiscard())
            return fallback
        }, canDiscardStore: { true })
        XCTAssertEqual(discardAnswers, [false])
    }

    func testDegradedStoreIsRecoveredWhenActiveAndServicesAreRebuilt() throws {
        var discardAnswers: [Bool] = []
        var results = [try result(persistent: false), try result(persistent: true)]
        let stack = AppDataStack(makeContainer: { canDiscard in
            discardAnswers.append(canDiscard())
            return results.removeFirst()
        }, canDiscardStore: { true })
        XCTAssertTrue(stack.isStoreDegraded)
        XCTAssertNil(stack.services.importService)
        let degradedServices = stack.services

        stack.recoverStoreIfNeeded()

        XCTAssertEqual(discardAnswers, [false, true])
        XCTAssertFalse(stack.isStoreDegraded)
        XCTAssertNotNil(stack.services.importService)
        XCTAssertFalse(stack.services === degradedServices)
    }

    func testStillUnreadableStoreKeepsTheFallback() throws {
        var results = [try result(persistent: false), try result(persistent: false)]
        let stack = AppDataStack(makeContainer: { _ in results.removeFirst() }, canDiscardStore: { false })
        let degradedServices = stack.services
        stack.recoverStoreIfNeeded()
        XCTAssertTrue(stack.isStoreDegraded)
        XCTAssertTrue(stack.services === degradedServices)
    }

    func testHealthyStoreIsNotReopened() throws {
        var opens = 0
        let healthy = try result(persistent: true)
        let stack = AppDataStack(makeContainer: { _ in opens += 1; return healthy })
        stack.recoverStoreIfNeeded()
        XCTAssertEqual(opens, 1)
    }

    func testBeforeServicesRunsBetweenOpeningTheStoreAndBuildingServices() throws {
        var order: [String] = []
        let healthy = try result(persistent: true)
        _ = AppDataStack(
            makeContainer: { _ in order.append("store"); return healthy },
            makeServices: { container, degraded in
                order.append("services")
                return AppServices(modelContainer: container, isStoreDegraded: degraded)
            },
            beforeServices: { order.append("before") }
        )
        XCTAssertEqual(order, ["store", "before", "services"])
    }
}

@MainActor
final class AppServicesConnectionAlertTests: XCTestCase {
    private func services(isActive: Bool, alerts: RecordingConnectionAlerts) throws -> AppServices {
        let schema = Schema(versionedSchema: SchemaV12.self)
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        return AppServices(modelContainer: container, isStoreDegraded: false, connectionAlerts: alerts, isAppActive: { isActive })
    }

    func testABreakChangeWhileActiveIsRecordedSilently() async throws {
        let alerts = RecordingConnectionAlerts()
        let evaluated = expectation(description: "recorded")
        alerts.onEvaluate = { evaluated.fulfill() }
        let services = try services(isActive: true, alerts: alerts)
        services.importService?.onNeedsAttentionChange?()
        await fulfillment(of: [evaluated], timeout: 2)
        XCTAssertEqual(alerts.deliverFlags, [false])
    }

    func testABreakChangeWhileInactiveIsLeftToTheBackgroundRun() async throws {
        let alerts = RecordingConnectionAlerts()
        let services = try services(isActive: false, alerts: alerts)
        services.importService?.onNeedsAttentionChange?()
        await Task.yield()
        await Task.yield()
        XCTAssertTrue(alerts.deliverFlags.isEmpty)
    }
}
