#if DEBUG
import Foundation
import Observation

/// Drives the debug harness: one free-text question, or the whole fixture catalog, through the
/// same `LiveSpendingAnswerService.run` path Siri uses. Runs on the phone's real data.
@available(iOS 27.0, *)
@MainActor
@Observable
final class AskHarnessModel {
    private(set) var isRunning = false
    private(set) var trace: SpendingAnswerTrace?
    private(set) var outcomes: [HarnessOutcome] = []
    private(set) var progress = 0

    var score: HarnessScore { HarnessScoring.score(outcomes) }

    @ObservationIgnored private let service: LiveSpendingAnswerService
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let calendar: Calendar

    init(
        service: LiveSpendingAnswerService,
        now: @escaping () -> Date = { .now },
        calendar: Calendar = .autoupdatingCurrent
    ) {
        self.service = service
        self.now = now
        self.calendar = calendar
    }

    func ask(_ question: String) async {
        guard !isRunning, !question.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        isRunning = true
        defer { isRunning = false }
        trace = await service.run(question)
    }

    /// Runs every fixture in order; results appear as they finish.
    func runCatalog(_ fixtures: [HarnessFixture] = AskHarnessFixtures.all) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        outcomes = []
        progress = 0
        for fixture in fixtures {
            let trace = await service.run(fixture.phrase)
            outcomes.append(outcome(for: fixture, trace: trace))
            progress += 1
        }
    }

    private func outcome(for fixture: HarnessFixture, trace: SpendingAnswerTrace) -> HarnessOutcome {
        guard let raw = trace.raw else {
            return HarnessOutcome(
                fixture: fixture, produced: nil, differences: [], seconds: trace.timings.total.seconds,
                failure: trace.failure ?? "no form"
            )
        }
        return HarnessOutcome(
            fixture: fixture, produced: raw,
            differences: HarnessScoring.differences(expected: fixture.expected, produced: raw, now: now(), calendar: calendar),
            seconds: trace.timings.model.seconds, failure: nil
        )
    }
}
#endif
