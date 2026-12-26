import XCTest
@testable import Reservoir

final class DeadlineTests: XCTestCase {
    func test_aQuickOperationReturnsItsValue() async throws {
        let value = try await withDeadline(.seconds(5)) { 42 }
        XCTAssertEqual(value, 42)
    }

    func test_aSlowOperationIsCutOff() async {
        do {
            _ = try await withDeadline(.milliseconds(50)) { () -> Int in
                try await Task.sleep(for: .seconds(30))
                return 1
            }
            XCTFail("expected the deadline to pass")
        } catch {
            XCTAssertTrue(error is DeadlineExceeded)
        }
    }

    func test_anErrorFromTheOperationIsRethrown() async {
        struct Failure: Error {}
        do {
            _ = try await withDeadline(.seconds(5)) { () -> Int in throw Failure() }
            XCTFail("expected an error")
        } catch {
            XCTAssertTrue(error is Failure)
        }
    }

    func test_durationSeconds() {
        XCTAssertEqual(Duration.milliseconds(1500).seconds, 1.5, accuracy: 0.0001)
        XCTAssertEqual(Duration.zero.seconds, 0)
    }

    func test_aFixedTraceCarriesItsFailureAndNoForm() {
        let trace = SpendingAnswerTrace.fixed(AnswerTemplates.timedOut, failure: "deadline")
        XCTAssertEqual(trace.failure, "deadline")
        XCTAssertNil(trace.raw)
        XCTAssertEqual(trace.answer, AnswerTemplates.timedOut)
    }
}
