import XCTest
@testable import Reservoir

final class SpendingQueryExecutorTests: XCTestCase {
    private typealias Support = SpendingTestSupport
    private typealias P = RawQuery.Period

    private func run(_ raw: RawQuery, in dataset: SpendingDataset = Support.dataset()) throws -> QueryResult {
        guard case .valid(let request) = QueryValidator.validate(raw, in: dataset) else {
            XCTFail("rejected: \(raw)")
            throw UnexpectedShape("rejected")
        }
        return SpendingQueryExecutor.execute(request, in: dataset)
    }

    private func total(_ raw: RawQuery, in dataset: SpendingDataset = Support.dataset(), line: UInt = #line) throws -> TotalResult {
        guard case .total(let result) = try run(raw, in: dataset) else {
            XCTFail("expected a total", line: line)
            throw UnexpectedShape("not a total")
        }
        return result
    }

    private func breakdown(_ raw: RawQuery, in dataset: SpendingDataset = Support.dataset(), line: UInt = #line) throws -> BreakdownResult {
        guard case .breakdown(let result) = try run(raw, in: dataset) else {
            XCTFail("expected a breakdown", line: line)
            throw UnexpectedShape("not a breakdown")
        }
        return result
    }

    private func comparison(_ raw: RawQuery, in dataset: SpendingDataset = Support.dataset(), line: UInt = #line) throws -> PeriodComparison {
        guard case .comparison(let result) = try run(raw, in: dataset) else {
            XCTFail("expected a comparison", line: line)
            throw UnexpectedShape("not a comparison")
        }
        return result
    }

    private func transactions(_ raw: RawQuery, in dataset: SpendingDataset = Support.dataset(), line: UInt = #line) throws -> TransactionsResult {
        guard case .transactions(let result) = try run(raw, in: dataset) else {
            XCTFail("expected transactions", line: line)
            throw UnexpectedShape("not transactions")
        }
        return result
    }

    // MARK: Totals

    func test_totalOverThisMonthSumsEverything() throws {
        let result = try total(RawQuery(intent: .total, period: P(.thisMonth)))
        XCTAssertEqual(result.amount, Decimal(string: "1757.79"))
        XCTAssertEqual(result.count, 10)
    }

    func test_totalWithAMerchantFilter() throws {
        let result = try total(RawQuery(intent: .total, period: P(.thisMonth), merchantText: "whole foods"))
        XCTAssertEqual(result.amount, Decimal(string: "157.15"))
        XCTAssertEqual(result.count, 3)
    }

    func test_totalWithACategoryFilterUsesPrimaryOrDetailedLabels() throws {
        let coffee = try total(RawQuery(intent: .total, period: P(.thisMonth), categoryText: "coffee"))
        XCTAssertEqual(coffee.amount, Decimal(string: "11.25"))
        let food = try total(RawQuery(intent: .total, period: P(.thisMonth), categoryText: "food and drink"))
        XCTAssertEqual(food.amount, Decimal(string: "181.20"))
    }

    func test_totalCountsPurchases() throws {
        let result = try total(RawQuery(intent: .total, metric: .count, period: P(.thisMonth), categoryText: "restaurant"))
        XCTAssertEqual(result.metric, .count)
        XCTAssertEqual(result.count, 1)
    }

    func test_totalForASingleDay() throws {
        let result = try total(RawQuery(intent: .total, period: P(.yesterday)))
        XCTAssertEqual(result.amount, 30)
        XCTAssertEqual(try total(RawQuery(intent: .total, period: P(.weekdayAgo, weekday: 7))).amount, Decimal(string: "12.80"))
        XCTAssertEqual(try total(RawQuery(intent: .total, period: P(.namedDay, month: 12, day: 3))).amount, 45)
    }

    func test_totalFiltersByAccountFixedVariableAndFlags() throws {
        XCTAssertEqual(try total(RawQuery(intent: .total, period: P(.thisMonth), accountText: "amex")).count, 3)
        XCTAssertEqual(try total(RawQuery(intent: .total, period: P(.thisMonth), fixedVariable: .fixed)).amount, Decimal(string: "1515.49"))
        XCTAssertEqual(try total(RawQuery(intent: .total, period: P(.thisMonth), fixedVariable: .variable)).count, 8)
        XCTAssertEqual(try total(RawQuery(intent: .total, period: P(.thisMonth), pendingOnly: true)).amount, Decimal(string: "12.80"))
        XCTAssertEqual(try total(RawQuery(intent: .total, period: P(.thisMonth), manualOnly: true)).amount, 20)
    }

    func test_totalFiltersByAmount() throws {
        let band = try total(RawQuery(intent: .total, period: P(.thisMonth), minAmount: 40, maxAmount: 100))
        XCTAssertEqual(band.amount, Decimal(string: "168.25"), "82.15 + 45 + 41.10")
        let about = try total(RawQuery(intent: .total, period: P(.thisMonth), approximateAmount: 84))
        XCTAssertEqual(about.amount, Decimal(string: "82.15"))
    }

    func test_averageIsNotRunYet() throws {
        XCTAssertEqual(try run(RawQuery(intent: .total, metric: .average, period: P(.thisMonth))), .notYetSupported(.total))
    }

    func test_nothingInThePeriodIsEmpty() throws {
        XCTAssertEqual(try run(RawQuery(intent: .total, period: P(.today), merchantText: "netflix")), .empty)
        XCTAssertEqual(try run(RawQuery(intent: .breakdown, period: P(.today), groupBy: [.merchant], merchantText: "netflix")), .empty)
        XCTAssertEqual(try run(RawQuery(intent: .transactions, period: P(.today), merchantText: "netflix")), .empty)
        XCTAssertEqual(try run(RawQuery(intent: .total, period: P(.namedMonth, month: 8))), .empty)
        XCTAssertEqual(try run(RawQuery(intent: .total), in: Support.dataset([])), .empty)
    }

    // MARK: Breakdowns

    func test_breakdownByCategoryEqualsTheCategoryScreen() throws {
        for (now, month) in [(Support.now, 12), (Support.date(2026, 11, 20), 11), (Support.now, 11), (Support.now, 10)] {
            let dataset = Support.dataset(now: now)
            let result = try breakdown(RawQuery(
                intent: .breakdown, period: P(.namedMonth, month: month), groupBy: [.category]), in: dataset
            )
            let screen = CategorySpendCalculator.month(
                containing: Support.date(2026, month, 1), entries: dataset.entries, now: now, calendar: Support.utc
            )
            XCTAssertEqual(result.total, screen.total, "month \(month) as of \(now)")
            XCTAssertEqual(
                result.groups,
                screen.rows.filter { $0.count > 0 }.map { SpendingGroup(name: $0.name, amount: $0.amount, count: $0.count) }
            )
        }
    }

    func test_breakdownByCategoryNamesUncategorizedSpend() throws {
        let result = try breakdown(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.category]))
        XCTAssertEqual(result.groups.map(\.name), ["Rent and utilities", "Food and drink", "Transportation", "Uncategorized", "Entertainment"])
        XCTAssertEqual(result.groups[3].amount, 20)
    }

    func test_breakdownByCategoryHonoursFilters() throws {
        let result = try breakdown(RawQuery(
            intent: .breakdown, period: P(.thisMonth), groupBy: [.category], accountText: "amex"
        ))
        XCTAssertEqual(result.groups.map(\.name), ["Entertainment", "Food and drink"])
        XCTAssertEqual(result.total, Decimal(string: "26.74"))
    }

    func test_breakdownByMerchantAndFixedVariable() throws {
        let merchants = try breakdown(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.merchant]))
        XCTAssertEqual(merchants.dimension, .merchant)
        XCTAssertEqual(merchants.groups.prefix(3).map(\.name), ["Rent Co", "Whole Foods", "Shell"])
        XCTAssertEqual(merchants.groups[1].amount, Decimal(string: "157.15"))
        XCTAssertEqual(merchants.groups[1].count, 3)

        let kinds = try breakdown(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.fixedVariable]))
        XCTAssertEqual(kinds.groups.map(\.name), ["Fixed", "Variable"])
        XCTAssertEqual(kinds.groups.first?.amount, Decimal(string: "1515.49"))
    }

    func test_breakdownByMerchantIgnoresCaseAndShowsTheLatestSpelling() throws {
        let rows = [
            Support.row(12, 2, 10, "STARBUCKS #12"), Support.row(12, 3, 5, "Starbucks #12"),
            Support.row(12, 4, 3, ""),
        ]
        let result = try breakdown(
            RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.merchant]), in: Support.dataset(rows)
        )
        XCTAssertEqual(result.groups.map(\.name), ["Starbucks #12", "No merchant name"])
        XCTAssertEqual(result.groups.first?.amount, 15)
    }

    func test_breakdownBeyondTheCapKeepsTheRestAsEverythingElse() throws {
        let rows = (1...12).map { Support.row(12, $0, Decimal(100 - $0), "Shop \($0)") }
        let result = try breakdown(
            RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.merchant]), in: Support.dataset(rows)
        )
        XCTAssertEqual(result.groups.count, SpendingQueryExecutor.maximumGroups)
        XCTAssertEqual(result.groups.first?.name, "Shop 1")
        let rest = try XCTUnwrap(result.everythingElse)
        XCTAssertEqual(rest.name, "Everything else")
        XCTAssertEqual(rest.count, 4)
        XCTAssertEqual(rest.amount, 91 + 90 + 89 + 88)
        XCTAssertEqual(result.total, rows.reduce(0) { $0 + $1.amount })
    }

    func test_breakdownsTheSpikeDoesNotRunAreNotYetSupported() throws {
        XCTAssertEqual(try run(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.weekday])), .notYetSupported(.breakdown))
        XCTAssertEqual(try run(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.category, .account])), .notYetSupported(.breakdown))
        XCTAssertEqual(try run(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.month])), .notYetSupported(.breakdown))
    }

    // MARK: Comparisons

    func test_comparisonOfAMonthInProgressEqualsTheCategoryScreen() throws {
        let dataset = Support.dataset()
        let result = try comparison(RawQuery(intent: .compare, period: P(.thisMonth)), in: dataset)
        let screen = CategorySpendCalculator.month(
            containing: Support.now, entries: dataset.entries, now: Support.now, calendar: Support.utc
        )
        XCTAssertEqual(result.total, screen.total)
        XCTAssertEqual(result.previousTotal, screen.previousTotal)
        XCTAssertEqual(result.comparesPartialMonth, screen.comparesPartialMonth)
        XCTAssertTrue(result.comparesPartialMonth)
        XCTAssertEqual(result.total, Decimal(string: "1757.79"))
        XCTAssertEqual(result.previousTotal, Decimal(string: "1659.49"), "November 1 through 15")
        for mover in result.movers {
            let row = try XCTUnwrap(screen.rows.first { $0.name == mover.name })
            XCTAssertEqual(mover.amount, row.amount)
            XCTAssertEqual(mover.previousAmount, row.previousAmount)
        }
    }

    func test_comparisonListsTheBiggestChangesWithTheirTopMerchant() throws {
        let result = try comparison(RawQuery(intent: .compare, period: P(.thisMonth)))
        XCTAssertEqual(result.movers.map(\.name), ["Food and drink", "Uncategorized", "Transportation"])
        XCTAssertEqual(result.movers.map(\.change), [Decimal(string: "75.20")!, 20, Decimal(string: "3.10")!])
        XCTAssertEqual(result.movers.map(\.topMerchant), ["Whole Foods", "Cash market", "Shell"])
    }

    func test_comparisonOfCompleteMonthsUsesTheWholeMonthBefore() throws {
        let dataset = Support.dataset()
        let result = try comparison(RawQuery(intent: .compare, period: P(.monthsAgo, monthsAgo: 1)), in: dataset)
        let screen = CategorySpendCalculator.month(
            containing: Support.date(2026, 11, 1), entries: dataset.entries, now: Support.now, calendar: Support.utc
        )
        XCTAssertEqual(result.total, screen.total)
        XCTAssertEqual(result.previousTotal, 125)
        XCTAssertFalse(result.comparesPartialMonth)
        XCTAssertEqual(result.movers.first?.name, "Rent and utilities")
    }

    func test_comparisonWithAnExplicitPreviousMonthIsTheSameAsTheDefault() throws {
        let explicit = RawQuery(intent: .compare, period: P(.namedMonth, month: 11), comparePeriod: P(.namedMonth, month: 10))
        XCTAssertEqual(try comparison(explicit), try comparison(RawQuery(intent: .compare, period: P(.namedMonth, month: 11))))
    }

    func test_comparisonLimitsHowManyMoversAreKept() throws {
        let result = try comparison(RawQuery(intent: .compare, period: P(.thisMonth), limit: 2))
        XCTAssertEqual(result.movers.count, 2)
    }

    func test_comparisonWithNothingInEitherMonthIsEmpty() throws {
        XCTAssertEqual(try run(RawQuery(intent: .compare, period: P(.namedMonth, month: 8))), .empty)
    }

    func test_comparisonsTheSpikeDoesNotRunAreNotYetSupported() throws {
        XCTAssertEqual(try run(RawQuery(intent: .compare, period: P(.thisWeek))), .notYetSupported(.compare))
        let skipped = RawQuery(intent: .compare, period: P(.namedMonth, month: 12), comparePeriod: P(.namedMonth, month: 10))
        XCTAssertEqual(try run(skipped), .notYetSupported(.compare))
        XCTAssertEqual(try run(RawQuery(intent: .compare, period: P(.thisMonth), groupBy: [.merchant])), .notYetSupported(.compare))
    }

    // MARK: Transactions

    func test_transactionsLargestFirstAreCappedAtTheLimit() throws {
        let result = try transactions(RawQuery(intent: .transactions, period: P(.thisMonth), limit: 3))
        XCTAssertEqual(result.lines.map(\.merchant), ["Rent Co", "Whole Foods", "Whole Foods"])
        XCTAssertEqual(result.lines.map(\.amount), [1500, Decimal(string: "82.15")!, 45])
        XCTAssertEqual(result.matchedCount, 10)
        XCTAssertEqual(result.matchedTotal, Decimal(string: "1757.79"))
        XCTAssertEqual(result.lines.first?.categoryName, "Rent and utilities")
    }

    func test_transactionsAreNeverMoreThanTen() throws {
        let rows = (1...14).map { Support.row(12, $0, Decimal($0), "Shop \($0)") }
        let result = try transactions(RawQuery(intent: .transactions, period: P(.thisMonth)), in: Support.dataset(rows))
        XCTAssertEqual(result.lines.count, SpendingQueryExecutor.maximumTransactions)
        XCTAssertEqual(result.matchedCount, 14)
    }

    func test_transactionsNewestAndOldestFirst() throws {
        let newest = try transactions(RawQuery(intent: .transactions, period: P(.thisMonth), limit: 2, sort: .newestFirst))
        XCTAssertEqual(newest.lines.map(\.merchant), ["Starbucks", "Whole Foods"])
        let oldest = try transactions(RawQuery(intent: .transactions, period: P(.thisMonth), limit: 2, sort: .oldestFirst))
        XCTAssertEqual(oldest.lines.map(\.merchant), ["Rent Co", "Whole Foods"])
    }

    func test_transactionsSameDayTiesGoByAmount() throws {
        let rows = [Support.row(12, 5, 3, "Small"), Support.row(12, 5, 9, "Big")]
        let newest = try transactions(RawQuery(intent: .transactions, period: P(.thisMonth), sort: .newestFirst), in: Support.dataset(rows))
        XCTAssertEqual(newest.lines.map(\.merchant), ["Big", "Small"])
        let oldest = try transactions(RawQuery(intent: .transactions, period: P(.thisMonth), sort: .oldestFirst), in: Support.dataset(rows))
        XCTAssertEqual(oldest.lines.map(\.merchant), ["Big", "Small"])
        let tied = Support.dataset([Support.row(12, 5, 9, "First"), Support.row(12, 6, 9, "Second")])
        XCTAssertEqual(try transactions(RawQuery(intent: .transactions, period: P(.thisMonth)), in: tied).lines.map(\.merchant), ["Second", "First"])
    }

    func test_transactionsCarryThePendingFlag() throws {
        let result = try transactions(RawQuery(intent: .transactions, pendingOnly: true))
        XCTAssertEqual(result.lines.map(\.merchant), ["Chipotle"])
        XCTAssertEqual(result.lines.first?.isPending, true)
    }

    func test_transactionsNearAnAmountFindOnlyThoseCloseToIt() throws {
        let close = try transactions(RawQuery(intent: .transactions, period: P(.thisMonth), approximateAmount: 84))
        XCTAssertEqual(close.lines.map(\.amount), [Decimal(string: "82.15")!])
        XCTAssertEqual(try run(RawQuery(intent: .transactions, period: P(.weekdayAgo, weekday: 3), approximateAmount: 84)), .empty)
    }

    // MARK: Budget and the rest

    func test_budgetAnswersFromTheFacts() throws {
        let facts = BudgetFacts(isSet: true, isActive: true, statusSentence: "On pace.", projectionText: "Fine.", spentTowardBudget: 10)
        XCTAssertEqual(try run(RawQuery(intent: .budget), in: Support.dataset(budget: facts)), .budget(facts))
        XCTAssertEqual(try run(RawQuery(intent: .budget)), .budget(.notSet))
    }

    func test_intentsTheSpikeDoesNotRunAreNotYetSupported() throws {
        XCTAssertEqual(try run(RawQuery(intent: .lastPurchase, merchantText: "netflix")), .notYetSupported(.lastPurchase))
        XCTAssertEqual(try run(RawQuery(intent: .dayPattern)), .notYetSupported(.dayPattern))
    }

    func test_executingAnUnsupportedRequestIsNotYetSupported() throws {
        let dataset = Support.dataset()
        guard case .valid(var request) = QueryValidator.validate(RawQuery(intent: .total), in: dataset) else { return XCTFail() }
        request.intent = .unsupported
        XCTAssertEqual(SpendingQueryExecutor.execute(request, in: dataset), .notYetSupported(.unsupported))
    }
}
