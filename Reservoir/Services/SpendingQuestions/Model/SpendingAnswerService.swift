import Foundation
import FoundationModels
import os

/// Answers a spoken question. The Siri intent depends on this, not on the live service, so it can
/// be tested with a fake.
@available(iOS 27.0, *)
protocol SpendingAnswering: Sendable {
    func answer(_ question: String) async -> SpendingAnswer
}

/// The live pipeline: on-device model fills the form, Swift validates it, runs it over the data,
/// and words the result. Only `SystemLanguageModel.default` is used; nothing leaves the phone.
@available(iOS 27.0, *)
final class LiveSpendingAnswerService: SpendingAnswering {
    /// Builds the dataset on the main actor; nil when the store cannot be read.
    typealias DatasetProvider = @MainActor @Sendable () -> SpendingDataset?

    static let instructions = """
        You fill in a query form for a question about the user's spending. Fill only what the \
        question says. Never calculate anything and never write a date: name the period instead \
        (monthsAgo 1 is last month). "Where did my money go" is a breakdown by category. If the \
        question is not about spending or the budget, use intent unsupported.
        """
    static let maximumResponseTokens = 300
    static let deadline: Duration = .seconds(20)

    private let datasetProvider: DatasetProvider
    private let deadline: Duration
    private let cache = OSAllocatedUnfairLock(initialState: Cache())

    private struct Cache {
        var warmSession: LanguageModelSession?
        var schemaTokens: Int?
    }

    init(datasetProvider: @escaping DatasetProvider, deadline: Duration = LiveSpendingAnswerService.deadline) {
        self.datasetProvider = datasetProvider
        self.deadline = deadline
    }

    func answer(_ question: String) async -> SpendingAnswer {
        await run(question).answer
    }

    /// Starts loading the model so the first question does not pay for it. The session it makes
    /// is used by the next `run`.
    func prewarm() {
        _ = takeWarmSession(keeping: true)
    }

    /// Runs one question and returns every stage, for the debug harness.
    func run(_ question: String) async -> SpendingAnswerTrace {
        let clock = ContinuousClock()
        let started = clock.now
        var trace = SpendingAnswerTrace.fixed(AnswerTemplates.storeUnavailable, failure: "none")
        trace.failure = nil

        let model = SystemLanguageModel.default
        if case .unavailable(let reason) = model.availability {
            SpendingQueryLog.logger.info("model unavailable reason=\(String(describing: reason), privacy: .public)")
            return .fixed(AnswerTemplates.modelUnavailable(Self.unavailability(reason)), failure: "modelUnavailable")
        }

        let session = takeWarmSession(keeping: false)
        let buildStart = clock.now
        let dataset = await datasetProvider()
        trace.timings.datasetBuild = clock.now - buildStart
        guard let dataset else {
            SpendingQueryLog.logger.error("store unavailable")
            return .fixed(AnswerTemplates.storeUnavailable, failure: "storeUnavailable", timings: trace.timings)
        }

        let modelStart = clock.now
        let spec: QuerySpec
        do {
            let response = try await withDeadline(deadline) { [session] in
                try await session.respond(
                    to: question, generating: QuerySpec.self,
                    options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: Self.maximumResponseTokens)
                )
            }
            spec = response.content
            trace.inputTokens = response.usage.input.totalTokenCount
            trace.outputTokens = response.usage.output.totalTokenCount
        } catch {
            trace.timings.model = clock.now - modelStart
            trace.timings.total = clock.now - started
            let failure = Self.failure(for: error)
            SpendingQueryLog.logger.error("model failed case=\(Self.name(of: error), privacy: .public)")
            return .fixed(AnswerTemplates.modelFailure(failure), failure: Self.name(of: error), timings: trace.timings)
        }
        trace.timings.model = clock.now - modelStart
        trace.schemaTokens = await schemaTokens(model)

        let raw = spec.raw
        trace.raw = raw
        let validation = QueryValidator.validate(raw, in: dataset)
        trace.validation = validation

        let executeStart = clock.now
        switch validation {
        case .rejected(let rejection):
            trace.answer = AnswerTemplates.rejection(rejection)
        case .valid(let request):
            let result = SpendingQueryExecutor.execute(request, in: dataset)
            trace.result = result
            trace.answer = AnswerTemplates.answer(for: result, request: request, dataset: dataset)
        }
        trace.timings.execute = clock.now - executeStart
        trace.timings.total = clock.now - started
        log(trace, rawSummary: SpendingQueryLog.summary(raw), validation: validation)
        return trace
    }

    // MARK: - Pieces

    /// The prewarmed session if there is one, otherwise a new one (prewarmed too, unless `keeping`
    /// is false and the caller is about to use it right away).
    private func takeWarmSession(keeping: Bool) -> LanguageModelSession {
        cache.withLock { cache in
            if let session = cache.warmSession {
                if !keeping { cache.warmSession = nil }
                return session
            }
            let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: Self.instructions)
            session.prewarm()
            if keeping { cache.warmSession = session }
            return session
        }
    }

    /// The form's size in tokens, measured once and logged.
    private func schemaTokens(_ model: SystemLanguageModel) async -> Int? {
        if let known = cache.withLock({ $0.schemaTokens }) { return known }
        guard let count = try? await model.tokenCount(for: QuerySpec.generationSchema) else { return nil }
        cache.withLock { $0.schemaTokens = count }
        SpendingQueryLog.logger.info("schema tokens=\(count, privacy: .public) context=\(model.contextSize, privacy: .public)")
        return count
    }

    private func log(_ trace: SpendingAnswerTrace, rawSummary: String, validation: QueryValidation) {
        let timings = trace.timings
        SpendingQueryLog.logger.info("""
            form \(rawSummary, privacy: .public) | \(SpendingQueryLog.summary(validation), privacy: .public) \
            | build=\(timings.datasetBuild.seconds, format: .fixed(precision: 2), privacy: .public)s \
            model=\(timings.model.seconds, format: .fixed(precision: 2), privacy: .public)s \
            execute=\(timings.execute.seconds, format: .fixed(precision: 3), privacy: .public)s \
            tokens in=\(trace.inputTokens ?? -1, privacy: .public) out=\(trace.outputTokens ?? -1, privacy: .public)
            """)
    }

    static func unavailability(_ reason: SystemLanguageModel.Availability.UnavailableReason) -> ModelUnavailability {
        switch reason {
        case .deviceNotEligible: .deviceNotEligible
        case .appleIntelligenceNotEnabled: .appleIntelligenceNotEnabled
        case .modelNotReady: .modelNotReady
        @unknown default: .other
        }
    }

    static func failure(for error: Error) -> ModelFailure {
        if error is DeadlineExceeded { return .timeout }
        guard let error = error as? LanguageModelError else { return .other }
        switch error {
        case .contextSizeExceeded: return .contextTooLarge
        case .guardrailViolation, .refusal: return .guardrailOrRefusal
        case .rateLimited: return .rateLimited
        case .unsupportedLanguageOrLocale: return .unsupportedLanguage
        case .timeout: return .timeout
        case .unsupportedCapability, .unsupportedTranscriptContent, .unsupportedGenerationGuide: return .other
        @unknown default: return .other
        }
    }

    /// The error's case, never its message (which can echo the prompt).
    static func name(of error: Error) -> String {
        if error is DeadlineExceeded { return "deadline" }
        guard let error = error as? LanguageModelError else { return "other" }
        switch error {
        case .contextSizeExceeded: return "contextSizeExceeded"
        case .rateLimited: return "rateLimited"
        case .guardrailViolation: return "guardrailViolation"
        case .refusal: return "refusal"
        case .unsupportedCapability: return "unsupportedCapability"
        case .unsupportedTranscriptContent: return "unsupportedTranscriptContent"
        case .unsupportedGenerationGuide: return "unsupportedGenerationGuide"
        case .unsupportedLanguageOrLocale: return "unsupportedLanguageOrLocale"
        case .timeout: return "timeout"
        @unknown default: return "unknownLanguageModelError"
        }
    }
}
