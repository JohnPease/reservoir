import XCTest
@testable import Reservoir

final class PeriodPhraseTests: XCTestCase {
    private typealias Support = SpendingTestSupport
    private typealias P = RawQuery.Period

    private let phrase = PeriodPhrase(calendar: Support.utc, now: Support.now)

    private func resolved(_ period: P, now: Date = Support.now) throws -> ResolvedPeriod {
        let dataset = Support.dataset(Support.sampleRows + [Support.row(1, 5, 1, "Old", year: 2025)], now: now)
        guard case .valid(let request) = QueryValidator.validate(RawQuery(intent: .total, period: period), in: dataset) else {
            throw UnexpectedShape("rejected")
        }
        return request.period
    }

    func test_inlinePhrasing() throws {
        let cases: [(P, String)] = [
            (P(.thisMonth), "so far this month"),
            (P(.sinceMonthStart), "so far this month"),
            (P(.monthsAgo, monthsAgo: 0), "so far this month"),
            (P(.monthsAgo, monthsAgo: 1), "in November"),
            (P(.namedMonth, month: 10), "in October"),
            (P(.namedMonth, month: 12), "so far this month"),
            (P(.today), "today"),
            (P(.yesterday), "yesterday"),
            (P(.weekdayAgo, weekday: 7), "last Saturday, December 12"),
            (P(.namedDay, month: 12, day: 3), "on Thursday, December 3"),
            (P(.thisWeek), "so far this week"),
            (P(.lastWeek), "last week"),
            (P(.lastNDays, nDays: 14), "in the last 14 days"),
        ]
        for (period, text) in cases {
            XCTAssertEqual(phrase.inline(try resolved(period)), text, "\(period.kind)")
        }
    }

    func test_titles() throws {
        let cases: [(P, String)] = [
            (P(.thisMonth), "This month so far"),
            (P(.monthsAgo, monthsAgo: 0), "This month so far"),
            (P(.monthsAgo, monthsAgo: 2), "October"),
            (P(.today), "Today"),
            (P(.yesterday), "Yesterday"),
            (P(.weekdayAgo, weekday: 7), "Last Saturday, December 12"),
            (P(.namedDay, month: 12, day: 3), "Thursday, December 3"),
            (P(.thisWeek), "This week so far"),
            (P(.lastWeek), "Last week"),
            (P(.lastNDays, nDays: 14), "Last 14 days"),
        ]
        for (period, text) in cases {
            XCTAssertEqual(phrase.title(try resolved(period)), text, "\(period.kind)")
        }
    }

    func test_leadingCapitalisesTheFirstWord() throws {
        XCTAssertEqual(phrase.leading(try resolved(P(.thisMonth))), "So far this month")
        XCTAssertEqual(phrase.leading(try resolved(P(.monthsAgo, monthsAgo: 1))), "In November")
    }

    func test_yearAppearsOnlyWhenItIsNotThisYear() throws {
        let november = try resolved(P(.monthsAgo, monthsAgo: 12))
        XCTAssertEqual(phrase.inline(november), "in December 2025")
        XCTAssertEqual(phrase.dayName(Support.date(2025, 3, 4)), "Tuesday, March 4, 2025")
        XCTAssertEqual(phrase.monthName(Support.date(2026, 3, 4)), "March")
    }

    func test_comparisonNames() throws {
        func compared(_ period: P) throws -> ResolvedPeriod {
            let dataset = Support.dataset()
            guard case .valid(let request) = QueryValidator.validate(RawQuery(intent: .compare, period: period), in: dataset),
                  let compare = request.comparePeriod
            else { throw UnexpectedShape("rejected") }
            return compare
        }
        XCTAssertEqual(phrase.comparisonName(try compared(P(.thisMonth))), "the same days of November")
        XCTAssertEqual(phrase.comparisonName(try compared(P(.monthsAgo, monthsAgo: 1))), "October")
        XCTAssertEqual(phrase.comparisonName(try compared(P(.thisWeek))), "the same days of the week before")
        XCTAssertEqual(phrase.comparisonName(try compared(P(.lastWeek))), "the week before")
        XCTAssertEqual(phrase.comparisonName(try compared(P(.yesterday))), "Sunday, December 13")
        XCTAssertEqual(phrase.comparisonName(try compared(P(.lastNDays, nDays: 7))), "the previous 7 days")
        XCTAssertEqual(phrase.comparisonName(try resolved(P(.thisWeek))), "this week")
    }
}
