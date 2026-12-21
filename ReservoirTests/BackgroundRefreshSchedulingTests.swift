import XCTest
import BackgroundTasks
@testable import Reservoir

final class BackgroundRefreshSchedulingTests: XCTestCase {
    func testRequestUsesTheTaskIdentifierAndAnHourFromNow() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let request = BackgroundRefresh.makeRequest(now: now)
        XCTAssertEqual(request.identifier, "com.johnpease.Reservoir.refresh")
        XCTAssertEqual(request.earliestBeginDate, now.addingTimeInterval(3600))
    }

    /// project.yml must keep both keys in step with `BackgroundRefresh.taskIdentifier`, or
    /// iOS silently never runs the task. Unit tests run in the app host, so Bundle.main is the app.
    func testInfoPlistDeclaresBackgroundFetchAndTheTaskIdentifier() {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        XCTAssertTrue(modes?.contains("fetch") == true)
        let identifiers = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]
        XCTAssertTrue(identifiers?.contains(BackgroundRefresh.taskIdentifier) == true)
    }

    @MainActor
    func testDefaultSchedulerIsInertUnderTests() {
        XCTAssertTrue(NoOpBackgroundRefreshScheduler.makeDefault(environment: ["XCTestConfigurationFilePath": "x"]) is NoOpBackgroundRefreshScheduler)
        XCTAssertTrue(NoOpBackgroundRefreshScheduler.makeDefault(environment: [:]) is BGTaskSchedulerBackgroundRefreshScheduler)
    }
}
