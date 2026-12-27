import Foundation
import os

/// Raised by `withDeadline` when the operation did not finish in time.
struct DeadlineExceeded: Error {}

/// Runs `operation`, giving up after `duration`: whichever finishes first wins. The call returns at
/// the deadline even when the operation ignores cancellation, which a task group cannot do (it
/// waits for every child before it returns). The operation is cancelled at the deadline, and
/// anything it produces later is discarded. If the caller is cancelled first, the call throws
/// `CancellationError` at once, and the operation is cancelled too.
func withDeadline<T: Sendable>(
    _ duration: Duration,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    let race = DeadlineRace<T>()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
            race.start(continuation, duration: duration, operation: operation)
        }
    } onCancel: {
        race.finish(.failure(CancellationError()))
    }
}

/// One race between an operation, a timer and the caller's cancellation. Whichever outcome arrives
/// first resumes the continuation, exactly once; the lock decides which one that is, and the rest
/// are dropped. Holds no state outside the lock.
private final class DeadlineRace<T: Sendable>: Sendable {
    private struct State {
        var continuation: CheckedContinuation<T, Error>?
        var tasks: [Task<Void, Never>] = []
        /// An outcome arrived: later ones are dropped.
        var isFinished = false
        /// The outcome that arrived before the continuation existed (the caller was cancelled first).
        var early: Result<T, Error>?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func start(
        _ continuation: CheckedContinuation<T, Error>, duration: Duration, operation: @escaping @Sendable () async throws -> T
    ) {
        let early: Result<T, Error>? = state.withLock { state in
            if state.isFinished { return state.early }
            state.continuation = continuation
            return nil
        }
        if let early {
            continuation.resume(with: early)
            return
        }
        let work = Task { [self] in
            do {
                finish(.success(try await operation()))
            } catch {
                finish(.failure(error))
            }
        }
        let timer = Task { [self] in
            guard (try? await Task.sleep(for: duration)) != nil else { return }
            finish(.failure(DeadlineExceeded()))
        }
        // Finished already (a quick operation): the tasks are not kept, so cancel them here.
        let alreadyFinished = state.withLock { state -> Bool in
            if state.isFinished { return true }
            state.tasks = [work, timer]
            return false
        }
        if alreadyFinished {
            work.cancel()
            timer.cancel()
        }
    }

    /// Takes the first outcome, cancels the operation and the timer, and resumes the caller; any later
    /// outcome is dropped, so the continuation is never resumed twice.
    func finish(_ outcome: Result<T, Error>) {
        let taken: (continuation: CheckedContinuation<T, Error>?, tasks: [Task<Void, Never>])? = state.withLock { state in
            guard !state.isFinished else { return nil }
            state.isFinished = true
            let taken = (state.continuation, state.tasks)
            if state.continuation == nil { state.early = outcome }
            state.continuation = nil
            state.tasks = []
            return taken
        }
        guard let taken else { return }
        for task in taken.tasks { task.cancel() }
        taken.continuation?.resume(with: outcome)
    }
}
