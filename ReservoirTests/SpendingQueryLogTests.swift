import XCTest
@testable import Reservoir

final class SpendingQueryLogTests: XCTestCase {
    private typealias Support = SpendingTestSupport

    private let raw = RawQuery(
        intent: .transactions, metric: .count,
        period: .init(.namedDay, month: 12, day: 3), comparePeriod: .init(.monthsAgo, monthsAgo: 2),
        groupBy: [.category, .account],
        merchantText: "SECRET MERCHANT", categoryText: "SECRET CATEGORY", accountText: "SECRET ACCOUNT",
        approximateAmount: 1234.56, minAmount: 7777, maxAmount: 8888, pendingOnly: true, limit: 3, sort: .newestFirst
    )

    func test_rawSummaryListsEnumsNumbersAndWhichFieldsWerePresent() {
        let summary = SpendingQueryLog.summary(raw)
        XCTAssertTrue(summary.contains("intent=transactions"))
        XCTAssertTrue(summary.contains("metric=count"))
        XCTAssertTrue(summary.contains("period=namedDay(month=12,day=3)"))
        XCTAssertTrue(summary.contains("compare=monthsAgo(monthsAgo=2)"))
        XCTAssertTrue(summary.contains("groupBy=category+account"))
        XCTAssertTrue(summary.contains("fields=merchantText,categoryText,accountText,approximateAmount,minAmount,maxAmount,pendingOnly,limit,sort"))
    }

    func test_rawSummaryNeverContainsTextOrAmounts() {
        let summary = SpendingQueryLog.summary(raw)
        for secret in ["SECRET", "1234", "7777", "8888"] {
            XCTAssertFalse(summary.contains(secret), secret)
        }
    }

    func test_rawSummaryOfABareQuery() {
        XCTAssertEqual(SpendingQueryLog.summary(RawQuery(intent: .budget)), "intent=budget")
        XCTAssertEqual(SpendingQueryLog.summary(RawQuery(intent: .total, period: .init(.today))), "intent=total period=today")
    }

    func test_validationSummaryNamesMatchKindsAndClampsOnly() {
        let dataset = Support.dataset()
        let validation = QueryValidator.validate(
            RawQuery(intent: .compare, merchantText: "whole", categoryText: "groceries", accountText: "chase", limit: 99), in: dataset
        )
        let summary = SpendingQueryLog.summary(validation)
        XCTAssertTrue(summary.contains("intent=compare"))
        XCTAssertTrue(summary.contains("compare=monthsAgo(sameDays)"))
        XCTAssertTrue(summary.contains("merchantMatch=prefix:1"), summary)
        XCTAssertTrue(summary.contains("categoryMatch=exact:1"), summary)
        XCTAssertTrue(summary.contains("accountMatch=prefix:1"), summary)
        XCTAssertTrue(summary.contains("clamps=periodDefaulted,groupByDefaulted,limitChanged"), summary)
        for secret in ["Whole", "Chase", "Groceries", "99"] {
            XCTAssertFalse(summary.contains(secret), secret)
        }
    }

    func test_rejectionSummaryNeverRepeatsWhatWasAsked() {
        let cases: [(QueryRejection, String)] = [
            (.unsupportedQuestion, "rejected=unsupportedQuestion"),
            (.futurePeriod, "rejected=futurePeriod"),
            (.impossibleDate, "rejected=impossibleDate"),
            (.nameNotFound(.merchant, text: "SECRET"), "rejected=nameNotFound(merchant)"),
        ]
        for (rejection, expected) in cases {
            XCTAssertEqual(SpendingQueryLog.summary(.rejected(rejection)), expected)
        }
    }

    func test_clampLogNamesCarryNoValues() {
        XCTAssertEqual(Clamp.startedAtEarliestData(Support.now).logName, "startedAtEarliestData")
        XCTAssertEqual(Clamp.limitChanged(from: 50, to: 10).logName, "limitChanged")
        let names = [Clamp.periodDefaulted, .limitedTo24Months, .numberLimited, .amountRangeSwapped, .groupByDropped, .groupByDefaulted, .nameKindSwapped].map(\.logName)
        XCTAssertEqual(names, ["periodDefaulted", "limitedTo24Months", "numberLimited", "amountRangeSwapped", "groupByDropped", "groupByDefaulted", "nameKindSwapped"])
    }
}
