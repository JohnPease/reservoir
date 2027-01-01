import Foundation

/// Everything one question went through, kept so the debug harness can show where it went wrong.
/// Holds the question's content (raw form, answer), so it is never logged.
struct SpendingAnswerTrace: Sendable {
    struct Timings: Equatable, Sendable {
        var datasetBuild: Duration = .zero
        var model: Duration = .zero
        var execute: Duration = .zero
        var total: Duration = .zero
    }

    /// What the model filled in; nil when the model was not reached or failed.
    var raw: RawQuery?
    var validation: QueryValidation?
    var result: QueryResult?
    var answer: SpendingAnswer
    var timings = Timings()
    /// Why no answer came from the pipeline, as an enum case name (never question text).
    var failure: String?
    /// Tokens the model read and wrote, and the sizes of the query form's schema and the instructions.
    var inputTokens: Int?
    var outputTokens: Int?
    var schemaTokens: Int?
    var instructionTokens: Int?
    /// The question held an explicit date that replaced the model's period.
    var periodFromDate = false

    /// A trace that ends at a fixed line.
    static func fixed(_ answer: SpendingAnswer, failure: String, timings: Timings = Timings()) -> SpendingAnswerTrace {
        SpendingAnswerTrace(answer: answer, timings: timings, failure: failure)
    }
}

extension Duration {
    /// Seconds as a Double, for display and logs.
    var seconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
