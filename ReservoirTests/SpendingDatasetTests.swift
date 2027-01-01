import SwiftData
import XCTest
@testable import Reservoir

private struct FixedLastSync: LastSyncStoring {
    var lastSuccessfulSync: Date?
    func setLastSuccessfulSync(_ date: Date) {}
}

@MainActor
final class SpendingDatasetTests: XCTestCase {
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

    private func stores() -> (LinkedAccountStore, LinkedItemStore) {
        let suite = "SpendingDatasetTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)!
        return (LinkedAccountStore(defaults: defaults), LinkedItemStore(defaults: defaults))
    }

    @discardableResult
    private func insert(
        _ amount: Decimal, _ month: Int, _ day: Int, merchant: String = "Store", category: String? = "FOOD_AND_DRINK",
        detailed: String? = "FOOD_AND_DRINK_GROCERIES", type: TransactionType = .variable,
        method: EntryMethod = .imported, pending: Bool = false, account: String? = "a1"
    ) -> SpendTransaction {
        let transaction = SpendTransaction(
            amount: amount, date: Support.date(2026, month, day), merchantName: merchant, type: type, entryMethod: method,
            plaidItemID: account == nil ? nil : "item-1", plaidAccountID: account
        )
        transaction.category = category
        transaction.categoryDetailed = detailed
        transaction.isPending = pending
        context.insert(transaction)
        return transaction
    }

    func test_rowsCarryEveryField() throws {
        insert(12.5, 12, 3, merchant: "Corner Cafe", category: "FOOD_AND_DRINK", detailed: "FOOD_AND_DRINK_COFFEE",
               type: .fixed, method: .manual, pending: true, account: "a1")
        try context.save()
        let (accounts, items) = stores()
        accounts.upsert([LinkedAccount(accountID: "a1", itemID: "item-1", name: "Everyday Checking", type: "depository")])

        let dataset = try XCTUnwrap(SpendingDataset.build(
            from: context, accounts: accounts, items: items, lastSync: FixedLastSync(lastSuccessfulSync: Support.date(2026, 12, 14)),
            isAccountBackfillComplete: true, now: Support.now, calendar: Support.utc
        ))

        XCTAssertEqual(dataset.rows, [SpendingDataset.Row(
            date: Support.date(2026, 12, 3), amount: 12.5, category: "FOOD_AND_DRINK", categoryDetailed: "FOOD_AND_DRINK_COFFEE",
            merchant: "Corner Cafe", isFixed: true, isPending: true, isManual: true, accountID: "a1", accountName: "Everyday Checking"
        )])
        XCTAssertEqual(dataset.now, Support.now)
        XCTAssertEqual(dataset.earliestDate, Support.date(2026, 12, 3))
        XCTAssertEqual(dataset.lastSync, Support.date(2026, 12, 14))
    }

    func test_entriesEqualTheCategoryScreensEntriesExceptTheID() throws {
        insert(10, 12, 1, merchant: "A", category: "FOOD_AND_DRINK")
        insert(20, 11, 20, merchant: "B", category: nil, detailed: nil, method: .manual, account: nil)
        insert(30, 10, 5, merchant: "C", category: "TRANSPORTATION", detailed: "TRANSPORTATION_GAS", type: .fixed)
        try context.save()
        let (accounts, items) = stores()

        let dataset = try XCTUnwrap(SpendingDataset.build(
            from: context, accounts: accounts, items: items, lastSync: FixedLastSync(),
            isAccountBackfillComplete: true, now: Support.now, calendar: Support.utc
        ))

        let screen = try context.fetch(FetchDescriptor<SpendTransaction>()).map(CategorySpendCalculator.Entry.init)
        func withoutID(_ entries: [CategorySpendCalculator.Entry]) -> [CategorySpendCalculator.Entry] {
            entries.map { var copy = $0; copy.id = nil; return copy }.sorted { $0.merchant < $1.merchant }
        }
        XCTAssertEqual(withoutID(dataset.entries), withoutID(screen))
        XCTAssertEqual(dataset.entries.count, 3)
        XCTAssertTrue(dataset.entries.allSatisfy { $0.id == nil })
    }

    func test_datasetCarriesAccountMetadata() throws {
        insert(5, 12, 3, merchant: "Cafe", account: "a1")
        try context.save()
        let (accounts, items) = stores()
        accounts.upsert([
            LinkedAccount(
                accountID: "a1", itemID: "item-1", name: "Sapphire", officialName: "Chase Sapphire Card", mask: "1234",
                type: "credit", institutionName: "Chase"
            ),
            LinkedAccount(accountID: "a2", itemID: "item-1", name: "Savings", type: "depository"),
        ])

        let dataset = try XCTUnwrap(SpendingDataset.build(
            from: context, accounts: accounts, items: items, lastSync: FixedLastSync(),
            isAccountBackfillComplete: true, now: Support.now, calendar: Support.utc
        ))

        let byID = Dictionary(uniqueKeysWithValues: dataset.accounts.map { ($0.id, $0) })
        XCTAssertEqual(byID["a1"], SpendingDataset.Account(
            id: "a1", name: "Sapphire", officialName: "Chase Sapphire Card", institutionName: "Chase", mask: "1234"
        ))
        XCTAssertEqual(byID["a2"], SpendingDataset.Account(id: "a2", name: "Savings"))
        XCTAssertEqual(dataset.knownAccounts.count, 2)
        XCTAssertEqual(dataset.rows.first?.accountName, "Sapphire")
    }

    func test_knownAccountsAddRowOnlyAccountsOnce() {
        let dataset = Support.dataset(
            [Support.row(12, 1, 5, "A", account: "x", accountName: "X Card"), Support.row(12, 2, 5, "B", account: "x", accountName: "X Card"),
             Support.row(12, 3, 5, "C", account: "y", accountName: "Y Card")],
            accounts: [SpendingDataset.Account(id: "y", name: "Y Real", institutionName: "Bank")]
        )
        XCTAssertEqual(dataset.knownAccounts.map(\.id), ["y", "x"])
        XCTAssertEqual(dataset.knownAccounts.first?.name, "Y Real")
    }

    func test_unknownAccountAndManualEntryHaveNoName() throws {
        insert(5, 12, 3, merchant: "Imported", account: "gone")
        insert(6, 12, 4, merchant: "Manual", method: .manual, account: nil)
        try context.save()
        let (accounts, items) = stores()
        accounts.upsert([LinkedAccount(accountID: "a1", itemID: "item-1", name: "Everyday Checking", type: "depository")])

        let dataset = try XCTUnwrap(SpendingDataset.build(
            from: context, accounts: accounts, items: items, lastSync: FixedLastSync(),
            isAccountBackfillComplete: true, now: Support.now, calendar: Support.utc
        ))

        let byMerchant = Dictionary(uniqueKeysWithValues: dataset.rows.map { ($0.merchant, $0) })
        XCTAssertEqual(byMerchant["Imported"]?.accountID, "gone")
        XCTAssertNil(byMerchant["Imported"]?.accountName)
        XCTAssertNil(byMerchant["Manual"]?.accountID)
        XCTAssertNil(byMerchant["Manual"]?.accountName)
        XCTAssertEqual(byMerchant["Manual"]?.isManual, true)
    }

    func test_budgetFactsEqualTheCalculatorsOwnAnswer() throws {
        context.insert(Budget(monthlyAmount: 3100, startDate: Support.date(2026, 12, 1), selectedAccountIDs: ["a1"]))
        insert(200, 12, 2)
        insert(50, 12, 10)
        try context.save()
        let (accounts, items) = stores()

        let dataset = try XCTUnwrap(SpendingDataset.build(
            from: context, accounts: accounts, items: items, lastSync: FixedLastSync(),
            isAccountBackfillComplete: true, now: Support.now, calendar: Support.utc
        ))

        let snapshot = try XCTUnwrap(LiveStoreSnapshot.fetch(from: context))
        let direct = BudgetSummaryCalculator.cardModelAndRecoveryInsights(
            budget: snapshot.budget, transactions: snapshot.transactions, isAccountBackfillComplete: true,
            referenceDate: Support.now, accountStore: accounts, itemStore: items, calendar: Support.utc
        ).insights
        let insights = try XCTUnwrap(direct)
        let facts = try XCTUnwrap(dataset.budget)
        XCTAssertEqual(facts, BudgetFacts(budgetExists: true, insights: insights))
        XCTAssertTrue(facts.isSet)
        XCTAssertTrue(facts.isActive)
        XCTAssertEqual(facts.statusSentence, insights.sentence.text)
        XCTAssertEqual(facts.projectionText, insights.projection?.text)
        XCTAssertEqual(facts.spentTowardBudget, insights.spent)
    }

    func test_noBudgetMeansNotSet() throws {
        insert(5, 12, 3)
        try context.save()
        let (accounts, items) = stores()
        let dataset = try XCTUnwrap(SpendingDataset.build(
            from: context, accounts: accounts, items: items, lastSync: FixedLastSync(),
            isAccountBackfillComplete: true, now: Support.now, calendar: Support.utc
        ))
        XCTAssertEqual(dataset.budget, .notSet)
    }

    func test_budgetThatIsNotActiveYetIsSetButNotActive() throws {
        // Backfill still running: the card is not active, so there are no sentences to read.
        context.insert(Budget(monthlyAmount: 3100, startDate: Support.date(2026, 12, 1), selectedAccountIDs: ["a1"]))
        try context.save()
        let (accounts, items) = stores()
        let dataset = try XCTUnwrap(SpendingDataset.build(
            from: context, accounts: accounts, items: items, lastSync: FixedLastSync(),
            isAccountBackfillComplete: false, now: Support.now, calendar: Support.utc
        ))
        let facts = try XCTUnwrap(dataset.budget)
        XCTAssertTrue(facts.isSet)
        XCTAssertFalse(facts.isActive)
        XCTAssertNil(facts.statusSentence)
    }

    func test_emptyStoreHasNoEarliestDate() throws {
        let (accounts, items) = stores()
        let dataset = try XCTUnwrap(SpendingDataset.build(
            from: context, accounts: accounts, items: items, lastSync: FixedLastSync(),
            isAccountBackfillComplete: true, now: Support.now, calendar: Support.utc
        ))
        XCTAssertTrue(dataset.rows.isEmpty)
        XCTAssertNil(dataset.earliestDate)
        XCTAssertNil(dataset.lastSync)
    }
}
