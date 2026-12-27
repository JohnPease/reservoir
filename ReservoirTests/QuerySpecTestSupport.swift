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
