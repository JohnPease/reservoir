import Foundation
import os

/// Keeps the answers whose cards are on screen, so a button can find "its" answer again by an
/// opaque id. In memory only, never written anywhere: the figures and names stay out of intent
/// parameters, which carry just the id. The newest `capacity` answers are kept.
@available(iOS 27.0, *)
final class AnswerSnippetStore: Sendable {
    static let capacity = 10

    private struct State {
        var order: [String] = []
        var answers: [String: SpendingAnswer] = [:]
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    /// The clock the card buttons judge an answer's age by: a test sets its own.
    let now: @Sendable () -> Date

    init(now: @escaping @Sendable () -> Date = { .now }) {
        self.now = now
    }

    /// Stores `answer` under a new random id and returns it.
    func add(_ answer: SpendingAnswer) -> String {
        let id = UUID().uuidString
        state.withLock { state in
            state.order.append(id)
            state.answers[id] = answer
            while state.order.count > Self.capacity {
                state.answers[state.order.removeFirst()] = nil
            }
        }
        return id
    }

    /// How many answers are held.
    var count: Int { state.withLock { $0.order.count } }

    /// The id of the answer added last.
    var newestID: String? { state.withLock { $0.order.last } }

    func answer(for id: String) -> SpendingAnswer? {
        state.withLock { $0.answers[id] }
    }

    /// Swaps in a new answer under the same id; false when the id is unknown (expired).
    @discardableResult
    func replace(_ answer: SpendingAnswer, for id: String) -> Bool {
        state.withLock { state in
            guard state.answers[id] != nil else { return false }
            state.answers[id] = answer
            return true
        }
    }
}
