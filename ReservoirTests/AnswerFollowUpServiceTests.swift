import SwiftData
import XCTest
@testable import Reservoir

private struct FixedLastSync: LastSyncStoring {
    var lastSuccessfulSync: Date?
    func setLastSuccessfulSync(_ date: Date) {}
}

/// A follow-up button runs Swift only. The simulator's language model is unavailable, so a call that
/// reached the model would come back as the fixed "model isn't available" line instead of figures.
@available(iOS 27.0, *)
final class AnswerFollowUpServiceTests: XCTestCase {
    private typealias Support = SpendingTestSupport

    override func setUpWithError() throws {
        guard #available(iOS 27.0, *) else { throw UnexpectedShape("needs the iOS 27 FoundationModels API") }
    }

    private var dataset: SpendingDataset {
        Support.dataset([
            Support.row(9, 15, 10, "Seed"), Support.row(11, 3, 1000, "Landlord", category: "RENT", detailed: nil),
            Support.row(11, 10, 500, "Market"), Support.row(12, 2, 700, "Landlord", category: "RENT", detailed: nil), Support.row(12, 9, 300, "Market"),
        ])
    }

    private func request(_ raw: RawQuery, in dataset: SpendingDataset) throws -> QueryRequest {
        guard case .valid(let request) = QueryValidator.validate(raw, in: dataset) else { throw UnexpectedShape("rejected") }
        return request
    }

    func test_aFollowUpIsAnsweredFromTheDataWithoutTheModel() async throws {
        let data = dataset
        let service = LiveSpendingAnswerService(datasetProvider: { data })
        let original = try request(RawQuery(intent: .total, period: .init(.thisMonth)), in: data)
        let answer = await service.answer(.byCategory, to: original)
        XCTAssertEqual(answer.spoken, "Your biggest spending categories so far this month were Rent at $700 and Food and drink at $300, $1,000 in total.")
        guard case .breakdown(let breakdown)? = answer.card.visual else { return XCTFail("no breakdown card") }
        XCTAssertEqual(breakdown.total, 1000)
        XCTAssertNotNil(answer.context)
        XCTAssertEqual(answer.context?.offers.map(\.followUp), [.versusMonthBefore, .biggest])
    }

    func test_theMonthBeforeAndBiggestFollowUpsAnswerToo() async throws {
        let data = dataset
        let service = LiveSpendingAnswerService(datasetProvider: { data })
        let original = try request(RawQuery(intent: .breakdown, period: .init(.thisMonth), groupBy: [.category]), in: data)
        let versus = await service.answer(.versusMonthBefore, to: original)
        guard case .comparison? = versus.card.visual else { return XCTFail("no comparison card") }
        let biggest = await service.answer(.biggest, to: original)
        guard case .purchases(let purchases)? = biggest.card.visual else { return XCTFail("no purchases card") }
        XCTAssertEqual(purchases.lines.first?.merchant, "Landlord")
    }

    func test_aMissingDatasetGivesTheFixedLine() async throws {
        let original = try request(RawQuery(intent: .total, period: .init(.thisMonth)), in: dataset)
        let service = LiveSpendingAnswerService(datasetProvider: { nil })
        let answer = await service.answer(.byCategory, to: original)
        XCTAssertEqual(answer, AnswerTemplates.storeUnavailable)
    }

    func test_aFollowUpThatNoLongerAppliesGivesTheFixedLine() async throws {
        let data = dataset
        let original = try request(RawQuery(intent: .budget), in: data)
        let service = LiveSpendingAnswerService(datasetProvider: { data })
        let answer = await service.answer(.biggest, to: original)
        XCTAssertEqual(answer, AnswerTemplates.notYetSupported)
    }
}

/// An answer card's "Open" for a month's charges lists exactly the transactions the Total answer
/// adds up, so the card and the screen cannot disagree.
@MainActor
final class AllChargesAgreeWithTotalTests: XCTestCase {
    private typealias Support = SpendingTestSupport
    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUpWithError() throws {
        let schema = Schema(versionedSchema: SchemaV12.self)
        container = try ModelContainer(
            for: schema, migrationPlan: ReservoirMigrationPlan.self,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        context = ModelContext(container)
    }

    @discardableResult
    private func insert(
        _ amount: Decimal, _ month: Int, _ day: Int, year: Int = 2026, merchant: String, category: String? = "FOOD_AND_DRINK",
        detailed: String? = nil, method: EntryMethod = .imported, pending: Bool = false
    ) -> SpendTransaction {
        let transaction = SpendTransaction(
            amount: amount, date: Support.date(year, month, day), merchantName: merchant, type: .variable, entryMethod: method,
            plaidItemID: nil, plaidAccountID: nil
        )
        transaction.category = category
        transaction.categoryDetailed = detailed
        transaction.isPending = pending
        context.insert(transaction)
        return transaction
    }

    private func interval(_ month: Int) -> DateInterval {
        Support.utc.dateInterval(of: .month, for: Support.date(2026, month, 15))!
    }

    func test_allChargesForAMonthSumToTheTotalAnswer() throws {
        insert(100, 11, 3, merchant: "A")
        insert(250.5, 11, 9, merchant: "B", category: "RENT", detailed: "RENT_RENT")
        insert(40, 11, 12, merchant: "C", category: nil)
        insert(15, 11, 20, merchant: "D", method: .manual, pending: true)
        insert(-30, 11, 22, merchant: "Refund")
        insert(999, 12, 2, merchant: "Next month")
        try context.save()
        let all = try context.fetch(FetchDescriptor<SpendTransaction>())

        let charges = TransactionsScreenCalculator.charges(all, category: nil, allCategories: true, in: interval(11))
        XCTAssertEqual(charges.count, 5)
        let schemaTotal = charges.reduce(Decimal(0)) { $0 + $1.amount }

        let suite = "AllChargesAgree.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)!
        let dataset = try XCTUnwrap(SpendingDataset.build(
            from: context, accounts: LinkedAccountStore(defaults: defaults), items: LinkedItemStore(defaults: defaults),
            lastSync: FixedLastSync(), isAccountBackfillComplete: true, now: Support.now, calendar: Support.utc
        ))
        guard case .valid(let request) = QueryValidator.validate(
            RawQuery(intent: .total, period: .init(.monthsAgo, monthsAgo: 1)), in: dataset
        ), case .total(let total) = SpendingQueryExecutor.execute(request, in: dataset) else { return XCTFail("no total") }
        XCTAssertEqual(total.amount, schemaTotal)
        XCTAssertEqual(total.count, charges.count)
    }

    func test_allChargesCombineWithAMerchantAndDoNotLookAtTheCategory() throws {
        insert(10, 11, 3, merchant: "Corner Cafe")
        insert(20, 11, 4, merchant: "corner cafe", category: "RENT")
        insert(30, 11, 5, merchant: "Corner Cafe", category: nil)
        insert(40, 11, 6, merchant: "Other")
        try context.save()
        let all = try context.fetch(FetchDescriptor<SpendTransaction>())
        let merchant = TransactionsScreenCalculator.charges(all, category: nil, merchant: "Corner Cafe", allCategories: true, in: interval(11))
        XCTAssertEqual(merchant.reduce(Decimal(0)) { $0 + $1.amount }, 60)
        // Without the flag, category nil still means uncategorized only.
        XCTAssertEqual(TransactionsScreenCalculator.charges(all, category: nil, in: interval(11)).map(\.amount), [30])
    }

    func test_aDetailedLabelAloneNarrowsTheChargesWhateverThePrimaryCategory() throws {
        insert(10, 11, 3, merchant: "A", category: "FOOD_AND_DRINK", detailed: "FOOD_AND_DRINK_COFFEE")
        insert(20, 11, 4, merchant: "B", category: nil, detailed: "FOOD_AND_DRINK_COFFEE")
        insert(30, 11, 5, merchant: "C", category: "FOOD_AND_DRINK", detailed: "FOOD_AND_DRINK_GROCERIES")
        try context.save()
        let all = try context.fetch(FetchDescriptor<SpendTransaction>())
        let coffee = TransactionsScreenCalculator.charges(
            all, category: nil, detailed: .some("FOOD_AND_DRINK_COFFEE"), allCategories: true, in: interval(11)
        )
        XCTAssertEqual(Set(coffee.map(\.amount)), [10, 20])
    }

    // MARK: What the route lists covers what the answer counted (reservoir-yfd)

    /// The charges a route's screen lists: its range of months, narrowed to its scope, as the screen does.
    private func charges(of route: AppRoute, in all: [SpendTransaction]) throws -> [SpendTransaction] {
        guard case .charges(let month, let from, let scope) = route else { throw UnexpectedShape("not a charges route: \(route)") }
        let interval = TransactionsScreenCalculator.interval(
            from: from.flatMap { $0.start(calendar: Support.utc) }, through: try XCTUnwrap(month.start(calendar: Support.utc)), calendar: Support.utc
        )
        return TransactionsScreenCalculator.charges(all, scope: scope, in: interval)
    }

    private func dataset(now: Date) throws -> SpendingDataset {
        let suite = "RouteCoversAnswer.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)!
        return try XCTUnwrap(SpendingDataset.build(
            from: context, accounts: LinkedAccountStore(defaults: defaults), items: LinkedItemStore(defaults: defaults),
            lastSync: FixedLastSync(), isAccountBackfillComplete: true, now: now, calendar: Support.utc
        ))
    }

    private func rowKeys(_ rows: [SpendingDataset.Row]) -> [String] { rows.map { "\($0.date.timeIntervalSince1970)|\($0.amount)" }.sorted() }
    private func keys(_ charges: [SpendTransaction]) -> [String] { charges.map { "\($0.date.timeIntervalSince1970)|\($0.amount)" }.sorted() }

    /// One merchant and one category, each with charges in most of the six months, the clock on New Year's Day.
    func test_theChargesARouteListsIncludeEveryRowTheAnswerCountedAndSumToItForWholeMonths() throws {
        insert(5, 8, 2, merchant: "Seed")
        for (month, day, amount) in [(8, 2, 20), (9, 30, 15), (10, 4, 50), (12, 9, 35)] as [(Int, Int, Decimal)] {
            insert(amount, month, day, merchant: "Amazon", category: "GENERAL_MERCHANDISE")
        }
        insert(12, 1, 1, year: 2027, merchant: "Amazon", category: "GENERAL_MERCHANDISE")
        for (month, day) in [(8, 1), (9, 1), (10, 1), (11, 1), (12, 1)] { insert(700, month, day, merchant: "Landlord", category: "RENT") }
        insert(700, 1, 1, year: 2027, merchant: "Landlord", category: "RENT")
        insert(99, 11, 20, merchant: "Elsewhere")
        try context.save()
        let all = try context.fetch(FetchDescriptor<SpendTransaction>())
        let data = try dataset(now: Support.date(2027, 1, 1))
        let sixMonths = RawQuery.Period(.lastNMonths, nMonths: 6)

        for narrowing in [RawQuery(intent: .total, merchantText: "Amazon"), RawQuery(intent: .total, categoryText: "rent")] {
            for intent in [RawQuery.Intent.total, .breakdown, .transactions] {
                var raw = narrowing
                raw.intent = intent
                raw.period = sixMonths
                if intent == .breakdown { raw.groupBy = [.month] }
                guard case .valid(let request) = QueryValidator.validate(raw, in: data) else { return XCTFail("rejected \(raw)") }
                let result = SpendingQueryExecutor.execute(request, in: data)
                let route = AnswerFollowUps.route(for: result, request: request, dataset: data)
                let listed = try charges(of: route, in: all)

                let counted = SpendingQueryExecutor.rows(matching: request.filters, data)
                    .filter { $0.date >= request.period.start && $0.date < request.period.end }
                XCTAssertFalse(counted.isEmpty, "\(raw)")
                XCTAssertEqual(Set(keys(listed)).isSuperset(of: rowKeys(counted)), true, "\(intent) \(raw.merchantText ?? raw.categoryText ?? "")")
                // Whole months: the list is exactly what was counted, so its figures can be checked against the card.
                XCTAssertEqual(keys(listed), rowKeys(counted), "\(intent) \(raw.merchantText ?? raw.categoryText ?? "")")
                switch result {
                case .total(let total):
                    XCTAssertEqual(listed.reduce(Decimal(0)) { $0 + $1.amount }, total.amount)
                    XCTAssertEqual(listed.count, total.count)
                case .monthlyTrend(let trend):
                    XCTAssertEqual(listed.reduce(Decimal(0)) { $0 + $1.amount }, trend.months.reduce(Decimal(0)) { $0 + $1.amount })
                    XCTAssertEqual(listed.count, trend.months.reduce(0) { $0 + $1.count })
                default: break
                }
            }
        }
    }

    func test_aPeriodThatStartsMidMonthStillHasEveryCountedRowInTheRoutesList() throws {
        insert(5, 11, 2, merchant: "Seed")
        insert(10, 12, 5, merchant: "Amazon"); insert(20, 12, 20, merchant: "Amazon"); insert(30, 1, 1, year: 2027, merchant: "Amazon")
        try context.save()
        let all = try context.fetch(FetchDescriptor<SpendTransaction>())
        let data = try dataset(now: Support.date(2027, 1, 1))
        guard case .valid(let request) = QueryValidator.validate(
            RawQuery(intent: .total, period: .init(.lastNDays, nDays: 20), merchantText: "Amazon"), in: data
        ), case .total(let total) = SpendingQueryExecutor.execute(request, in: data) else { return XCTFail("no total") }
        let route = AnswerFollowUps.route(for: .total(total), request: request, dataset: data)
        let listed = try charges(of: route, in: all)
        XCTAssertEqual(total.count, 2, "the December 5 charge is outside the 20 days")
        XCTAssertTrue(Set(keys(listed)).isSuperset(of: Set(keys(all.filter { $0.merchantName == "Amazon" && $0.amount > 10 }))))
        XCTAssertEqual(listed.count, 3, "the whole of December and January, as the card's months")
    }
}
