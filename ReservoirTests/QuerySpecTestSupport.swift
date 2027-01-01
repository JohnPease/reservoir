import Foundation
import FoundationModels
@testable import Reservoir

/// The fixed clock (Tuesday, December 15, 2026, UTC) for grounding a form in tests, so no test reads `Date()`.
@available(iOS 27.0, *)
extension QuerySpec {
    func raw(question: String) -> RawQuery {
        raw(question: question, now: SpendingTestSupport.now, calendar: SpendingTestSupport.utc)
    }

    func grounded(question: String, calendar: Calendar) -> (raw: RawQuery, periodFromDate: Bool) {
        grounded(question: question, now: SpendingTestSupport.now, calendar: calendar)
    }
}

/// A question the way the phone handles it once the model has filled the form: the same code
/// (`LiveSpendingAnswerService.conclude`), run on synthetic data with the fixed clock.
@available(iOS 27.0, *)
enum SpokenQuestion {
    static func trace(
        _ spec: QuerySpec, _ question: String, in dataset: SpendingDataset = SpendingTestSupport.dataset()
    ) -> SpendingAnswerTrace {
        var trace = SpendingAnswerTrace(answer: AnswerTemplates.storeUnavailable)
        LiveSpendingAnswerService.conclude(spec, question: question, dataset: dataset, into: &trace)
        return trace
    }

    static func spoken(_ spec: QuerySpec, _ question: String, in dataset: SpendingDataset = SpendingTestSupport.dataset()) -> String {
        trace(spec, question, in: dataset).answer.spoken
    }
}
