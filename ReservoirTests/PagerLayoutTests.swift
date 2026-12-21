import XCTest
@testable import Reservoir

final class PagerLayoutTests: XCTestCase {

    func testHeightBlendsBetweenThePagesWithTheSwipe() {
        XCTAssertEqual(PagerLayout.height(today: 300, month: 500, progress: 0), 300)
        XCTAssertEqual(PagerLayout.height(today: 300, month: 500, progress: 1), 500)
        XCTAssertEqual(PagerLayout.height(today: 300, month: 500, progress: 0.5), 400)
        XCTAssertEqual(PagerLayout.height(today: 500, month: 300, progress: 0.25), 450)
    }

    func testHeightClampsProgressOutsideZeroToOne() {
        XCTAssertEqual(PagerLayout.height(today: 300, month: 500, progress: -0.4), 300)
        XCTAssertEqual(PagerLayout.height(today: 300, month: 500, progress: 1.7), 500)
    }

    func testProgressFollowsTheMonthPagesOffset() {
        XCTAssertEqual(PagerLayout.progress(minX: 400, pageWidth: 400), 0)
        XCTAssertEqual(PagerLayout.progress(minX: 200, pageWidth: 400), 0.5)
        XCTAssertEqual(PagerLayout.progress(minX: 0, pageWidth: 400), 1)
    }

    func testProgressClampsRubberBandingAndZeroWidth() {
        XCTAssertEqual(PagerLayout.progress(minX: 460, pageWidth: 400), 0)
        XCTAssertEqual(PagerLayout.progress(minX: -60, pageWidth: 400), 1)
        XCTAssertEqual(PagerLayout.progress(minX: 0, pageWidth: 0), 0)
    }
}
