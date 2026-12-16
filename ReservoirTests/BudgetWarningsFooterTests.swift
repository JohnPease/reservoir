import XCTest
import UIKit
@testable import Reservoir

final class BudgetWarningsFooterTests: XCTestCase {
    func testAvailableStatusMentionsBackgroundChecks() {
        let text = BudgetWarningsSection.footerText(for: .available)
        XCTAssertTrue(text.hasPrefix("Reservoir checks a few times a day in the background"))
        XCTAssertTrue(text.contains("at most one of each warning per month."))
        XCTAssertTrue(text.hasSuffix("when a bank needs you to sign in again."))
    }

    func testDeniedAndRestrictedStatusesSaySoAndFallBackToOpenOnly() {
        for status in [UIBackgroundRefreshStatus.denied, .restricted] {
            XCTAssertTrue(BudgetWarningsSection.footerText(for: status).hasPrefix("Background App Refresh is off for Reservoir"))
        }
    }
}
