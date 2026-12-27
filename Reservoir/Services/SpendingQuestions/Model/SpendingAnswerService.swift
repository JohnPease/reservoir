import Foundation
import FoundationModels
import os

/// Answers a spoken question. The Siri intent depends on this, not on the live service, so it can
/// be tested with a fake.
@available(iOS 27.0, *)
protocol SpendingAnswering: Sendable {
    func answer(_ question: String) async -> SpendingAnswer
    /// The answer a card button asks for, from the request the card was built from. Never calls the
    /// model: Swift builds the new request and runs it.
    func answer(_ followUp: AnswerFollowUp, to request: QueryRequest) async -> SpendingAnswer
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
        string, false, or a placeholder such as "unknown". Never add a name the question does not \
        contain. Never calculate. Never write a date.

        Intent, use when the question:
        total: asks for one amount.
        breakdown: asks where money went, what took the most or the bulk of it ("the most on" is a \
        breakdown by category, "who" or "which stores" by merchant, "which card" by account), or for a split.
        compare: sets one period against another. period is the one named first.
        transactions: says show, list, what did I buy, which purchases, or asks for biggest or pending ones.
        lastPurchase: asks when something was last paid, or what a recurring bill costs.
        dayPattern: asks which half, week, day of the month or day of the week spending peaks; groupBy \
        monthHalf, weekOfMonth, dayOfMonth or weekday, always.
        budget: asks if on track, going over, how much is left or can be spent today, whether the \
        budget was hit, or how to get back on track.
        unsupported: is not about spending or the budget.

        Period (absent if the question names none):
        "this month" or "so far": thisMonth. "since the 1st": sinceMonthStart. "last month": \
        monthsAgo 1. A month name alone: namedMonth with month 1 to 12. A date such as "the 2nd of \
        June": namedDay with month and day. A weekday name: weekdayAgo with weekday sunday to \
        saturday. Also today, yesterday, thisWeek, lastWeek, lastNDays with nDays.

        Names, copy the user's words. A common noun is a category, a proper name is a merchant.
        categoryText: coffee, restaurants, dining, eating out, food, groceries, gas, shopping, \
        travel, entertainment, subscriptions. merchantText: a business or brand. accountText: a \
        bank or card.

        Metric: how many is count; average is average; the biggest or smallest single purchase is \
        largest or smallest; otherwise absent.
        Lists: biggest or largest first is sort largestFirst. Pending is pendingOnly true.
        groupBy only when asked to split: category, merchant, account, month, weekday, dayOfMonth, \
        weekOfMonth or monthHalf.

        Examples (fields not shown are absent):
        "What did I spend at Target in August?" total, namedMonth 8, merchantText Target
        "Spending on gas last month" total, monthsAgo 1, categoryText gas
        "How many Uber rides this week?" total, metric count, thisWeek, merchantText Uber
        "Where did the bulk of my cash end up in May?" breakdown, namedMonth 5, groupBy category
        "Which shops took the most this week?" breakdown, thisWeek, groupBy merchant
        "List everything I got at Costco last week" transactions, lastWeek, merchantText Costco
        "This week compared with last week" compare, thisWeek, comparePeriod lastWeek
        "Show my priciest purchases on Friday" transactions, weekdayAgo friday, sort largestFirst
        "When did I last pay Hulu?" lastPurchase, merchantText Hulu
        "What did I spend on the 9th of April?" total, namedDay month 4 day 9
        "Which weekday do I spend most on haircuts?" dayPattern, groupBy weekday, categoryText haircuts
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

    func answer(_ followUp: AnswerFollowUp, to request: QueryRequest) async -> SpendingAnswer {
        guard let dataset = await datasetProvider() else {
            SpendingQueryLog.logger.error("store unavailable")
            return AnswerTemplates.storeUnavailable
        }
        guard let next = AnswerFollowUps.request(for: followUp, from: request, dataset: dataset) else {
            return AnswerTemplates.notYetSupported
        }
        let result = SpendingQueryExecutor.execute(next, in: dataset)
        SpendingQueryLog.logger.info("follow-up \(followUp.rawValue, privacy: .public)")
        return AnswerTemplates.answer(for: result, request: next, dataset: dataset)
    }

    /// Whether a prewarmed session is waiting for the next question.
    var hasWarmSession: Bool { cache.withLock { $0.warmSession != nil } }

    /// Starts loading the model so the first question does not pay for it. The session it makes
    /// is used by the next `run`.
    func prewarm() {
        _ = takeWarmSession(keeping: true)
    }

    /// What the work under the deadline hands back: the data, and what the model said about the question.
    private struct Prepared: Sendable {
        var dataset: SpendingDataset?
        var response: LanguageModelSession.Response<QuerySpec>?
        var buildTime: Duration
    }

    /// Runs one question and returns every stage, for the debug harness. Reading the store and asking
    /// the model both run under the deadline, so a slow store cannot hold Siri past it. `countsTokens`
    /// measures the form and the instructions in tokens, which only the harness wants: counting on
    /// Siri's path would only add time.
    func run(_ question: String, countsTokens: Bool = false) async -> SpendingAnswerTrace {
        let clock = ContinuousClock()
        let started = clock.now
        var trace = SpendingAnswerTrace(answer: AnswerTemplates.storeUnavailable)

        let model = SystemLanguageModel.default
        if case .unavailable(let reason) = model.availability {
            SpendingQueryLog.logger.info("model unavailable reason=\(String(describing: reason), privacy: .public)")
            return .fixed(AnswerTemplates.modelUnavailable(Self.unavailability(reason)), failure: "modelUnavailable")
        }

        let session = takeWarmSession(keeping: false)
        let prepared: Prepared
        do {
            prepared = try await withDeadline(deadline) { [session, datasetProvider] in
                let buildStart = ContinuousClock.now
                let dataset = await datasetProvider()
                let buildTime = ContinuousClock.now - buildStart
                guard dataset != nil else { return Prepared(dataset: nil, response: nil, buildTime: buildTime) }
                let response = try await session.respond(
                    to: question, generating: QuerySpec.self,
                    options: GenerationOptions(samplingMode: .greedy, maximumResponseTokens: Self.maximumResponseTokens)
                )
                return Prepared(dataset: dataset, response: response, buildTime: buildTime)
            }
        } catch {
            trace.timings.model = clock.now - started
            trace.timings.total = clock.now - started
            let (failure, name) = Self.classify(error)
            SpendingQueryLog.logger.error("model failed case=\(name, privacy: .public)")
            return .fixed(AnswerTemplates.modelFailure(failure), failure: name, timings: trace.timings)
        }
        trace.timings.datasetBuild = prepared.buildTime
        guard let dataset = prepared.dataset, let response = prepared.response else {
            SpendingQueryLog.logger.error("store unavailable")
            trace.timings.total = clock.now - started
            return .fixed(AnswerTemplates.storeUnavailable, failure: "storeUnavailable", timings: trace.timings)
        }
        trace.timings.model = clock.now - started - prepared.buildTime
        let spec = response.content
        trace.inputTokens = response.usage.input.totalTokenCount
        trace.outputTokens = response.usage.output.totalTokenCount
        if countsTokens {
            trace.schemaTokens = await schemaTokens(model)
            trace.instructionTokens = await instructionTokens(model)
        }

        let (raw, validation) = Self.conclude(spec, question: question, dataset: dataset, into: &trace)
        trace.timings.total = clock.now - started
        log(trace, rawSummary: SpendingQueryLog.summary(raw), validation: validation)
        return trace
    }

    /// Everything after the model: the form checked against the question's words, validated against
    /// the data, run, and worded. Pure, so tests run exactly what the phone runs.
    @discardableResult
    static func conclude(
        _ spec: QuerySpec, question: String, dataset: SpendingDataset, into trace: inout SpendingAnswerTrace
    ) -> (raw: RawQuery, validation: QueryValidation) {
        let (raw, periodFromDate) = spec.grounded(question: question, now: dataset.now, calendar: dataset.calendar)
        trace.periodFromDate = periodFromDate
        trace.raw = raw
        let validation = QueryValidator.validate(raw, in: dataset)
        trace.validation = validation

        let executeStart = ContinuousClock.now
        switch validation {
        case .rejected(let rejection):
            trace.answer = AnswerTemplates.rejection(rejection, calendar: dataset.calendar)
        case .valid(let request):
            let result = SpendingQueryExecutor.execute(request, in: dataset)
            trace.result = result
            trace.answer = AnswerTemplates.answer(for: result, request: request, dataset: dataset)
        }
        trace.timings.execute = ContinuousClock.now - executeStart
        return (raw, validation)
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
            tokens in=\(trace.inputTokens ?? -1, privacy: .public) out=\(trace.outputTokens ?? -1, privacy: .public) \
            periodFromDate=\(trace.periodFromDate, privacy: .public)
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
