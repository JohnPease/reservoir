import XCTest
import UIKit
@testable import Reservoir

final class BudgetWarningsFooterTests: XCTestCase {
    func testAvailableStatusMentionsBackgroundChecksAndWhatPausesThem() {
        let text = BudgetWarningsSection.footerText(for: .available, isLowPowerMode: false)
        XCTAssertTrue(text.hasPrefix("Reservoir checks a few times a day in the background"))
        XCTAssertTrue(text.contains("pause in Low Power Mode and after you swipe Reservoir away in the app switcher."))
        XCTAssertTrue(text.contains("at most one of each warning per month."))
        XCTAssertTrue(text.hasSuffix("when a bank needs you to sign in again."))
    }

    func testLowPowerModeSaysChecksArePaused() {
        let text = BudgetWarningsSection.footerText(for: .available, isLowPowerMode: true)
        XCTAssertTrue(text.hasPrefix("Low Power Mode is on, so background checks are paused"))
        XCTAssertTrue(text.hasSuffix("when a bank needs you to sign in again."))
    }

    func testDeniedAndRestrictedStatusesSaySoAndFallBackToOpenOnly() {
        for status in [UIBackgroundRefreshStatus.denied, .restricted] {
            for isLowPowerMode in [false, true] {
                let text = BudgetWarningsSection.footerText(for: status, isLowPowerMode: isLowPowerMode)
                XCTAssertTrue(text.hasPrefix("Background App Refresh is off for Reservoir"))
            }
        }
    }
}
