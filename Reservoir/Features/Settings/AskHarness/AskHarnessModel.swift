#if DEBUG
import Foundation
import Observation

/// Drives the debug harness: one free-text question, or the whole fixture catalog, through the
/// same `LiveSpendingAnswerService.run` path Siri uses. Runs on the phone's real data. Only here are
/// the schema and instructions measured in tokens; Siri's own path never counts them.
@available(iOS 27.0, *)
@MainActor
@Observable
final class AskHarnessModel {
    private(set) var isRunning = false
    private(set) var trace: SpendingAnswerTrace?
    private(set) var outcomes: [HarnessOutcome] = []
    private(set) var progress = 0
    /// Where the last catalog run was saved, or why it could not be.
    private(set) var reportURL: URL?
    private(set) var reportError: String?

    var score: HarnessScore { HarnessScoring.score(outcomes) }
    var endToEndScore: HarnessScore { HarnessScoring.score(outcomes, endToEnd: true) }

    @ObservationIgnored private let service: LiveSpendingAnswerService
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let reportDirectory: URL?

    static let reportFileName = HarnessSet.catalog.reportFileName
    static let heldOutReportFileName = HarnessSet.heldOut.reportFileName
    static let reviewedReportFileName = HarnessSet.reviewed.reportFileName
    /// How many phrases the current or last run has.
    private(set) var runCount = AskHarnessFixtures.all.count

    init(
        service: LiveSpendingAnswerService,
        now: @escaping () -> Date = { .now },
        calendar: Calendar = .autoupdatingCurrent,
        reportDirectory: URL? = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    ) {
        self.reportDirectory = reportDirectory
        self.service = service
        self.now = now
        self.calendar = calendar
    }

    func ask(_ question: String) async {
        guard !isRunning, !question.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        isRunning = true
        defer { isRunning = false }
        trace = await service.run(question, countsTokens: true)
    }

    /// Runs every fixture in order; results appear as they finish.
    func runCatalog(_ fixtures: [HarnessFixture] = AskHarnessFixtures.all, set: HarnessSet = .catalog) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        outcomes = []
        progress = 0
        runCount = fixtures.count
        reportURL = nil
        reportError = nil
        for fixture in fixtures {
            let trace = await service.run(fixture.phrase, countsTokens: true)
            outcomes.append(outcome(for: fixture, trace: trace))
            progress += 1
        }
        saveReport(set)
    }

    /// Runs the held-out phrases, whose report goes to its own file.
    func runHeldOut() async {
        await runCatalog(HarnessSet.heldOut.fixtures, set: .heldOut)
    }

    /// Runs the second held-out set, with its own report file.
    func runHeldOut2() async {
        await runCatalog(HarnessSet.heldOut2.fixtures, set: .heldOut2)
    }

    /// Runs the questions the code review found answered wrongly, with their own report file. Its
    /// score is not part of the go/no-go numbers: the other sets never asked these.
    func runReviewed() async {
        await runCatalog(HarnessSet.reviewed.fixtures, set: .reviewed)
    }

    /// Writes the catalog results to `Documents/ask-harness-results.json` (atomic overwrite).
    private func saveReport(_ set: HarnessSet) {
        guard let reportDirectory else {
            reportError = "no Documents directory"
            return
        }
        let url = reportDirectory.appendingPathComponent(set.reportFileName)
        do {
            let report = HarnessReport(
                outcomes: outcomes, set: set, generatedAt: now(),
                appBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
                osVersion: ProcessInfo.processInfo.operatingSystemVersionString
            )
            try report.jsonData().write(to: url, options: .atomic)
            reportURL = url
        } catch {
            reportError = error.localizedDescription
            SpendingQueryLog.logger.error("harness report write failed: \(String(describing: type(of: error)), privacy: .public)")
        }
    }

    func outcome(for fixture: HarnessFixture, trace: SpendingAnswerTrace) -> HarnessOutcome {
        guard let raw = trace.raw else {
            return HarnessOutcome(
                fixture: fixture, produced: nil, differences: [], seconds: trace.timings.total.seconds,
                failure: trace.failure ?? "no form",
                inputTokens: trace.inputTokens, outputTokens: trace.outputTokens, schemaTokens: trace.schemaTokens,
                instructionTokens: trace.instructionTokens
            )
        }
        return HarnessOutcome(
            fixture: fixture, produced: raw,
            differences: HarnessScoring.differences(expected: fixture.expected, produced: raw, now: now(), calendar: calendar),
            seconds: trace.timings.model.seconds, failure: nil,
            inputTokens: trace.inputTokens, outputTokens: trace.outputTokens, schemaTokens: trace.schemaTokens,
            instructionTokens: trace.instructionTokens,
            endToEndDifferences: trace.validation.map {
                HarnessScoring.endToEndDifferences(
                    expected: fixture.expected, validation: $0, rejection: fixture.endToEndRejection,
                    acceptsNameNotFound: fixture.acceptsNameNotFound, now: now(), calendar: calendar
                )
            },
            refusalKind: trace.validation.flatMap { if case .rejected(let why) = $0 { why.kind } else { nil } },
            adjustments: trace.validation.map { if case .valid(let request) = $0 { request.clamps.map(\.logName) } else { [] } } ?? []
        )
    }
}
#endif
