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
        You fill in a query form for a question about the user's spending.
        Rules: fill only what the question states. Leave every other field absent: never an empty \
        string, never a placeholder such as "unknown". Never calculate. Never write a date.

        Intent, use when the question:
        total: asks for one amount.
        breakdown: asks where money went, or for a split by something.
        compare: sets one period against another.
        transactions: asks to list purchases, biggest or pending ones.
        lastPurchase: asks when something was last paid, or what a recurring bill costs.
        dayPattern: asks which half, week, day of the month or day of the week spending peaks.
        budget: asks if on track, going over, how much is left or can be spent today, whether the \
        budget was hit, or how to get back on track.
        unsupported: is not about spending or the budget.

        Period (leave it absent if the question names none):
        "this month" or "so far": thisMonth. "since the 1st": sinceMonthStart. "last month": monthsAgo 1; two months back: monthsAgo 2.
        A month name: namedMonth with month 1 to 12. A date: namedDay with month and day.
        A weekday name: weekdayAgo with weekday 1 Sunday, 2 Monday ... 7 Saturday.
        Also today, yesterday, thisWeek, lastWeek, lastNDays with nDays.
        Compare: period is the first, comparePeriod the other.

        Names, copy the user's words:
        A business or brand (Starbucks): merchantText. A type of spending (gas, haircuts, \
        eating out): categoryText. A bank or card: accountText.

        Metric: how many is count; average is average; the biggest or smallest single purchase is \
        largest or smallest; otherwise leave it absent.
        Lists: biggest or largest first is sort largestFirst. Pending is pendingOnly true.
        groupBy: only when asked to split by something: category, merchant, account, month, \
        weekday, dayOfMonth, weekOfMonth or monthHalf.

        Examples (fields not shown are absent):
        "What did I spend at Target in August?" total, namedMonth 8, merchantText Target
        "Spending on gas last month" total, monthsAgo 1, categoryText gas
        "How many Uber rides this week?" total, metric count, thisWeek, merchantText Uber
        "Split the last 30 days by store" breakdown, lastNDays 30, groupBy merchant
        "Was July pricier than June?" compare, namedMonth 7, comparePeriod namedMonth 6
        "Show my priciest purchases on Friday" transactions, weekdayAgo 6, sort largestFirst, limit 5
        "When did I last pay Hulu?" lastPurchase, merchantText Hulu
        "What was my spending on March 14?" total, namedDay month 3 day 14
        "Which weekday do I spend most on haircuts?" dayPattern, groupBy weekday, categoryText haircuts
        "How has Lyft spending moved month to month?" breakdown, groupBy month, merchantText Lyft
        "Am I over my limit?" budget
        "What's the weather?" unsupported
        """
    static let maximumResponseTokens = 300
    static let deadline: Duration = .seconds(20)

    private let datasetProvider: DatasetProvider
    private let deadline: Duration
    private let cache = OSAllocatedUnfairLock(initialState: Cache())

    private struct Cache {
        var warmSession: LanguageModelSession?
        var schemaTokens: Int?
        var instructionTokens: Int?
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
        var trace = SpendingAnswerTrace(answer: AnswerTemplates.storeUnavailable)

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
            let (failure, name) = Self.classify(error)
            SpendingQueryLog.logger.error("model failed case=\(name, privacy: .public)")
            return .fixed(AnswerTemplates.modelFailure(failure), failure: name, timings: trace.timings)
        }
        trace.timings.model = clock.now - modelStart
        trace.schemaTokens = await schemaTokens(model)
        trace.instructionTokens = await instructionTokens(model)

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

    /// The instructions' size in tokens, measured once and logged.
    private func instructionTokens(_ model: SystemLanguageModel) async -> Int? {
        if let known = cache.withLock({ $0.instructionTokens }) { return known }
        guard let count = try? await model.tokenCount(for: Instructions(Self.instructions)) else { return nil }
        cache.withLock { $0.instructionTokens = count }
        SpendingQueryLog.logger.info("instruction tokens=\(count, privacy: .public)")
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

    /// How a failure while the model filled the form is answered, and its case name for the log
    /// (never the error's message, which can echo the prompt).
    static func classify(_ error: Error) -> (failure: ModelFailure, name: String) {
        if error is DeadlineExceeded { return (.timeout, "deadline") }
        guard let error = error as? LanguageModelError else { return (.other, "other") }
        switch error {
        case .contextSizeExceeded: return (.contextTooLarge, "contextSizeExceeded")
        case .rateLimited: return (.rateLimited, "rateLimited")
        case .guardrailViolation: return (.guardrailOrRefusal, "guardrailViolation")
        case .refusal: return (.guardrailOrRefusal, "refusal")
        case .unsupportedCapability: return (.other, "unsupportedCapability")
        case .unsupportedTranscriptContent: return (.other, "unsupportedTranscriptContent")
        case .unsupportedGenerationGuide: return (.other, "unsupportedGenerationGuide")
        case .unsupportedLanguageOrLocale: return (.unsupportedLanguage, "unsupportedLanguageOrLocale")
        case .timeout: return (.timeout, "timeout")
        @unknown default: return (.other, "unknownLanguageModelError")
        }
    }
}
