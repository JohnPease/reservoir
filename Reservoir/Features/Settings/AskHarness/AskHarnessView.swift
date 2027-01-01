#if DEBUG
import SwiftData
import SwiftUI

/// Debug-only screen (Settings, debug builds): ask one question and see every stage, or run the
/// fixture catalog and see how well the on-device model fills the form. Not shipped in Release.
@available(iOS 27.0, *)
struct AskHarnessView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(TransactionImportService.self) private var importService: TransactionImportService?
    @State private var model: AskHarnessModel?
    @State private var question = ""

    var body: some View {
        List {
            if let model {
                askSection(model)
                if let trace = model.trace { traceSections(trace) }
                catalogSection(model)
            }
        }
        .navigationTitle("Ask Reservoir harness")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if model == nil { model = makeModel() } }
    }

    private func makeModel() -> AskHarnessModel {
        let context = modelContext
        let backfill = importService?.isAccountBackfillComplete ?? true
        let service = LiveSpendingAnswerService(datasetProvider: {
            SpendingDataset.live(from: context, isAccountBackfillComplete: backfill)
        })
        service.prewarm()
        return AskHarnessModel(service: service)
    }

    // MARK: - Free text

    private func askSection(_ model: AskHarnessModel) -> some View {
        Section("Ask") {
            TextField("Type a question", text: $question, axis: .vertical)
                .accessibilityIdentifier("askHarness.question")
            Button(model.isRunning ? "Working..." : "Ask") {
                Task { await model.ask(question) }
            }
            .disabled(model.isRunning)
            .accessibilityIdentifier("askHarness.ask")
        }
    }

    @ViewBuilder
    private func traceSections(_ trace: SpendingAnswerTrace) -> some View {
        Section("Form the model filled") {
            monospaced(trace.raw.map(SpendingQueryLog.summary) ?? "none (\(trace.failure ?? "no form"))")
            if let raw = trace.raw { monospaced(raw.fieldText) }
        }
        Section("After validation") {
            monospaced(trace.validation.map(SpendingQueryLog.summary) ?? "not reached")
        }
        Section("Spoken") {
            Text(trace.answer.spoken)
        }
        Section("Card") {
            AnswerCardView(card: trace.answer.card)
        }
        Section("Timings and tokens") {
            let timings = trace.timings
            monospaced("""
                dataset \(format(timings.datasetBuild))  model \(format(timings.model))  \
                execute \(format(timings.execute))  total \(format(timings.total))
                tokens in \(trace.inputTokens.map(String.init) ?? "-")  out \(trace.outputTokens.map(String.init) ?? "-")  \
                schema \(trace.schemaTokens.map(String.init) ?? "-")  \
                instructions \(trace.instructionTokens.map(String.init) ?? "-")
                """)
        }
    }

    // MARK: - Catalog

    private func catalogSection(_ model: AskHarnessModel) -> some View {
        Section("Catalog (\(AskHarnessFixtures.all.count) phrasings)") {
            Button(model.isRunning ? "Running \(model.progress)/\(model.runCount)" : "Run catalog") {
                Task { await model.runCatalog() }
            }
            .disabled(model.isRunning)
            .accessibilityIdentifier("askHarness.runCatalog")
            Button("Run held-out (\(AskHarnessFixtures.heldOut.count) phrasings)") {
                Task { await model.runHeldOut() }
            }
            .disabled(model.isRunning)
            .accessibilityIdentifier("askHarness.runHeldOut")
            Button("Run held-out 2 (\(AskHarnessFixtures.heldOut2.count) phrasings)") {
                Task { await model.runHeldOut2() }
            }
            .disabled(model.isRunning)
            .accessibilityIdentifier("askHarness.runHeldOut2")
            Button("Run reviewed (\(AskHarnessFixtures.reviewed.count) phrasings, not in the go/no-go score)") {
                Task { await model.runReviewed() }
            }
            .disabled(model.isRunning)
            .accessibilityIdentifier("askHarness.runReviewed")
            if let url = model.reportURL {
                Text("Saved to Documents/\(model.reportURL?.lastPathComponent ?? AskHarnessModel.reportFileName)").font(.footnote)
                    .accessibilityIdentifier("askHarness.reportCaption")
                ShareLink(item: url) { Text("Share results") }
                    .accessibilityIdentifier("askHarness.shareResults")
            } else if let error = model.reportError {
                Text("Could not save results: \(error)").font(.footnote)
                    .accessibilityIdentifier("askHarness.reportCaption")
            }
            if !model.outcomes.isEmpty {
                summary(model.score, title: "As the model wrote it", id: "askHarness.summary")
                summary(model.endToEndScore, title: "End to end, after validation", id: "askHarness.summaryEndToEnd")
                ForEach(model.outcomes) { outcomeRow($0) }
            }
        }
    }

    private func summary(_ score: HarnessScore, title: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.footnote.bold())
            metric("Spec accuracy", score.specAccuracy, "\(score.passed)/\(score.total)")
            metric("Budget, this month, last month, yesterday", score.criticalAccuracy, "\(score.criticalPassed)/\(score.criticalTotal)")
            metric("Name matching", score.nameAccuracy, "\(score.namePassed)/\(score.nameTotal)")
            Text("Model time: median \(seconds(score.medianSeconds)), max \(seconds(score.maxSeconds))")
                .font(.footnote)
        }
        .accessibilityIdentifier(id)
    }

    private func outcomeRow(_ outcome: HarnessOutcome) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: outcome.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(outcome.passed ? Color.green : Color.red)
                Text("#\(outcome.fixture.item) \(outcome.fixture.phrase)").font(.subheadline)
            }
            if let failure = outcome.failure {
                monospaced("failed: \(failure)")
            }
            ForEach(outcome.differences, id: \.field) { difference in
                monospaced("\(difference.field): wanted \(difference.expected), got \(difference.actual)")
            }
            if let missed = outcome.endToEndDifferences, !missed.isEmpty {
                monospaced("end to end missed: \(missed.joined(separator: ", "))")
            }
        }
    }

    // MARK: - Helpers

    private func metric(_ title: String, _ value: Double?, _ counts: String) -> some View {
        HStack {
            Text(title).font(.footnote)
            Spacer()
            Text("\(value.map { String(format: "%.0f%%", $0 * 100) } ?? "-")  (\(counts))")
                .font(.footnote.monospacedDigit())
        }
    }

    private func monospaced(_ text: String) -> some View {
        Text(text).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
    }

    private func format(_ duration: Duration) -> String { String(format: "%.2fs", duration.seconds) }
    private func seconds(_ value: Double?) -> String { value.map { String(format: "%.2fs", $0) } ?? "-" }
}

extension RawQuery {
    /// Every field the model set, including text, for the harness screen only (never logged).
    var fieldText: String {
        var lines: [String] = []
        if let merchantText { lines.append("merchantText: \(merchantText)") }
        if let categoryText { lines.append("categoryText: \(categoryText)") }
        if let accountText { lines.append("accountText: \(accountText)") }
        if let approximateAmount { lines.append("approximateAmount: \(approximateAmount)") }
        if let minAmount { lines.append("minAmount: \(minAmount)") }
        if let maxAmount { lines.append("maxAmount: \(maxAmount)") }
        return lines.joined(separator: "\n")
    }
}
#endif
