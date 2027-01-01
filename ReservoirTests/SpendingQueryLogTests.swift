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
        XCTAssertTrue(summary.contains("period=namedDay"))
        XCTAssertFalse(summary.contains("month=") || summary.contains("day=3"), "a log carries no month or day")
        XCTAssertTrue(summary.contains("compare=monthsAgo(monthsAgo=2)"))
        XCTAssertTrue(summary.contains("groupBy=category+account"))
        XCTAssertTrue(summary.contains("fields=merchantText,categoryText,accountText,approximateAmount,minAmount,maxAmount,pendingOnly,limit,sort"))
    }

    func test_aPeriodSummaryKeepsOnlyRelativeCounts() {
        func period(_ period: RawQuery.Period) -> String { SpendingQueryLog.summary(RawQuery(intent: .total, period: period)) }
        XCTAssertEqual(period(.init(.namedMonth, month: 10, year: 2025)), "intent=total period=namedMonth")
        XCTAssertEqual(period(.init(.sinceDay, month: 12, day: 3, year: 2025)), "intent=total period=sinceDay")
        XCTAssertEqual(period(.init(.weekOfDay, month: 12, day: 7)), "intent=total period=weekOfDay")
        XCTAssertEqual(period(.init(.sinceWeekday, weekday: 7)), "intent=total period=sinceWeekday")
        XCTAssertEqual(period(.init(.wholeYear, year: 2025)), "intent=total period=wholeYear")
        XCTAssertEqual(period(.init(.monthsAgo, monthsAgo: 3)), "intent=total period=monthsAgo(monthsAgo=3)")
        XCTAssertEqual(period(.init(.lastNDays, nDays: 120)), "intent=total period=lastNDays(nDays=120)")
        XCTAssertEqual(period(.init(.lastNMonths, nMonths: 6)), "intent=total period=lastNMonths(nMonths=6)")
        let refused = RawQuery(intent: .total, refusal: .beforeData(Support.now))
        XCTAssertEqual(SpendingQueryLog.summary(refused), "intent=total refusal=beforeData")
    }

    func test_otherNamesAreCountedNeverSpelled() {
        let summary = SpendingQueryLog.summary(RawQuery(intent: .total, otherNames: ["SECRET ONE", "SECRET TWO"]))
        XCTAssertEqual(summary, "intent=total otherNames=2")
        XCTAssertEqual(SpendingQueryLog.summary(RawQuery(intent: .total)), "intent=total")
        XCTAssertEqual(SpendingQueryLog.summary(.rejected(.exclusion)), "rejected=exclusion")
        XCTAssertEqual(SpendingQueryLog.summary(.rejected(.notYetSupported)), "rejected=notYetSupported")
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
            (.unsupportedPeriod, "rejected=unsupportedPeriod"),
            (.beforeData(Support.now), "rejected=beforeData"),
            (.comparisonBeforeData(Support.now), "rejected=comparisonBeforeData"),
            (.beforeWindow(Support.now), "rejected=beforeWindow"),
            (.budgetScope, "rejected=budgetScope"),
            (.unclearAmount, "rejected=unclearAmount"),
        ]
        for (rejection, expected) in cases {
            XCTAssertEqual(SpendingQueryLog.summary(.rejected(rejection)), expected)
        }
    }

    func test_clampLogNamesCarryNoValues() {
        XCTAssertEqual(Clamp.startedAtEarliestData(Support.now).logName, "startedAtEarliestData")
        XCTAssertEqual(Clamp.limitChanged(from: 50, to: 10).logName, "limitChanged")
        XCTAssertEqual(Clamp.nameBroadened(asked: "SECRET ASKED", used: "SECRET USED").logName, "nameBroadened")
        let names = [Clamp.periodDefaulted, .limitedTo24Months, .numberLimited, .amountRangeSwapped, .groupByDropped, .groupByDefaulted, .nameKindSwapped].map(\.logName)
        XCTAssertEqual(names, ["periodDefaulted", "limitedTo24Months", "numberLimited", "amountRangeSwapped", "groupByDropped", "groupByDefaulted", "nameKindSwapped"])
    }
}
