import XCTest
import os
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

    // MARK: An operation that ignores cancellation

    /// Waits until opened, and does not look at cancellation: like a store read on the main actor or a
    /// model call that keeps going.
    private actor Gate {
        private var continuation: CheckedContinuation<Void, Never>?
        private var isOpen = false

        func wait() async {
            if isOpen { return }
            await withCheckedContinuation { continuation = $0 }
        }

        func open() {
            isOpen = true
            continuation?.resume()
            continuation = nil
        }
    }

    func test_theCallReturnsAtTheDeadlineEvenWhenTheOperationIgnoresCancellation() async throws {
        let gate = Gate()
        let finished = OSAllocatedUnfairLock(initialState: 0)
        let clock = ContinuousClock()
        let started = clock.now
        do {
            _ = try await withDeadline(.milliseconds(100)) { () -> Int in
                await gate.wait()
                finished.withLock { $0 += 1 }
                return 7
            }
            XCTFail("expected the deadline to pass")
        } catch {
            XCTAssertTrue(error is DeadlineExceeded)
        }
        XCTAssertLessThan(clock.now - started, .seconds(2), "it came back at the deadline, not when the operation finished")
        XCTAssertEqual(finished.withLock { $0 }, 0, "the operation had not finished")

        // The operation finishes later: its result is discarded and nothing resumes twice.
        await gate.open()
        for _ in 0..<50 where finished.withLock({ $0 }) == 0 { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(finished.withLock { $0 }, 1, "the late operation ran to its end")
        try await Task.sleep(for: .milliseconds(100))
    }

    func test_theOperationIsCancelledAtTheDeadline() async throws {
        let sawCancellation = OSAllocatedUnfairLock(initialState: false)
        do {
            _ = try await withDeadline(.milliseconds(50)) { () -> Int in
                while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
                sawCancellation.withLock { $0 = true }
                return 0
            }
            XCTFail("expected the deadline to pass")
        } catch {
            XCTAssertTrue(error is DeadlineExceeded)
        }
        for _ in 0..<100 where !sawCancellation.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(sawCancellation.withLock { $0 }, "the operation was told to stop")
    }

    func test_theCallersOwnCancellationStillPropagates() async throws {
        let task = Task { () -> Int in
            try await withDeadline(.seconds(30)) {
                try await Task.sleep(for: .seconds(30))
                return 1
            }
        }
        try await Task.sleep(for: .milliseconds(50))
        let clock = ContinuousClock()
        let cancelled = clock.now
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertLessThan(clock.now - cancelled, .seconds(2))
    }

    func test_theCallersCancellationReturnsEvenWhenTheOperationIgnoresIt() async throws {
        let gate = Gate()
        let task = Task { () -> Int in
            try await withDeadline(.seconds(30)) {
                await gate.wait()
                return 1
            }
        }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        await gate.open()
    }

    func test_aCancelledCallerNeverStartsWaiting() async throws {
        let task = Task { () -> Int in
            while !Task.isCancelled { await Task.yield() }
            // Cancelled before it starts: the cancellation handler runs before the work does.
            return try await withDeadline(.seconds(30)) { await Gate().wait(); return 1 }
        }
        try? await Task.sleep(for: .milliseconds(20))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
    }

    func test_anOperationAndADeadlineThatArriveTogetherResumeOnce() async {
        // Each call either returns its value or hits the deadline, never both and never twice: a second
        // resume of the continuation would crash the whole test run.
        let outcomes = await withTaskGroup(of: String.self, returning: [String].self) { group in
            for index in 0..<200 {
                group.addTask {
                    do {
                        let value = try await withDeadline(.milliseconds(10)) { () -> Int in
                            try await Task.sleep(for: .milliseconds(10 + (index % 3)))
                            return index
                        }
                        return value == index ? "value" : "wrong"
                    } catch is DeadlineExceeded {
                        return "deadline"
                    } catch {
                        return "other: \(error)"
                    }
                }
            }
            var found: [String] = []
            for await outcome in group { found.append(outcome) }
            return found
        }
        XCTAssertEqual(outcomes.count, 200)
        XCTAssertTrue(outcomes.allSatisfy { $0 == "value" || $0 == "deadline" }, "\(Set(outcomes))")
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
