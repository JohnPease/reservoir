import Foundation
import SwiftData

/// An immutable snapshot of everything a spending question can read: every transaction (no
/// account filter, like the Spending by category screen), the budget facts, and the clock. Built
/// once on the main actor, then passed to the validator and executor, which are pure and do not
/// touch SwiftData.
///
/// `@unchecked Sendable` because `CategorySpendCalculator.Entry.id` is an `AnyHashable?`, which is
/// not `Sendable`; the entries built here never carry an id (it is always nil), and everything
/// else is a value type.
struct SpendingDataset: @unchecked Sendable {
    /// One stored transaction as plain values.
    struct Row: Equatable, Sendable {
        var date: Date
        var amount: Decimal
        var category: String?
        var categoryDetailed: String?
        var merchant: String
        var isFixed: Bool
        var isPending: Bool
        var isManual: Bool
        var accountID: String?
        /// Joined from the linked accounts; nil for manual entries and unknown accounts.
        var accountName: String?

        init(
            date: Date, amount: Decimal, category: String? = nil, categoryDetailed: String? = nil,
            merchant: String = "", isFixed: Bool = false, isPending: Bool = false,
            isManual: Bool = false, accountID: String? = nil, accountName: String? = nil
        ) {
            self.date = date
            self.amount = amount
            self.category = category
            self.categoryDetailed = categoryDetailed
            self.merchant = merchant
            self.isFixed = isFixed
            self.isPending = isPending
            self.isManual = isManual
            self.accountID = accountID
            self.accountName = accountName
        }

        /// The five fields every spend screen reads come from `Entry.init(_:)`, the one mapping the
        /// category screens use, so a total here cannot drift from theirs.
        init(_ transaction: SpendTransaction, accountName: String?) {
            let entry = CategorySpendCalculator.Entry(transaction)
            self.init(
                date: entry.date, amount: entry.amount, category: entry.category,
                categoryDetailed: entry.categoryDetailed, merchant: entry.merchant,
                isFixed: transaction.type == .fixed,
                isPending: transaction.isPending,
                isManual: transaction.entryMethod == .manual,
                accountID: transaction.plaidAccountID,
                accountName: accountName
            )
        }

        /// The calculator input for this row (`Entry.id` is nil: rows are matched by value).
        var entry: CategorySpendCalculator.Entry {
            .init(date: date, amount: amount, category: category, categoryDetailed: categoryDetailed, merchant: merchant)
        }
    }

    /// A linked account as plain values, for naming it ("Chase", "ending 1234").
    struct Account: Equatable, Sendable {
        var id: String
        var name: String
        var officialName: String? = nil
        var institutionName: String? = nil
        var mask: String? = nil
    }

    let rows: [Row]
    /// Every linked account. Rows built without this list still name their accounts through
    /// `knownAccounts`.
    let accounts: [Account]
    /// `rows` as calculator inputs, in the same order.
    let entries: [CategorySpendCalculator.Entry]
    let budget: BudgetFacts?
    let now: Date
    let calendar: Calendar
    /// The date of the oldest transaction; nil with no data.
    let earliestDate: Date?
    /// When the last clean Plaid sync finished; nil if there has not been one.
    let lastSync: Date?

    init(
        rows: [Row], accounts: [Account] = [], budget: BudgetFacts? = nil, now: Date, calendar: Calendar, lastSync: Date? = nil
    ) {
        self.rows = rows
        self.accounts = accounts
        self.entries = rows.map(\.entry)
        self.budget = budget
        self.now = now
        self.calendar = calendar
        self.earliestDate = rows.map(\.date).min()
        self.lastSync = lastSync
    }

    /// The day the data starts when it begins after `date`, so `date` is not covered; nil when it
    /// reaches back that far or there is no data. The one rule behind "the month before is not in the
    /// data" for a comparison, a card's bar, a follow-up button and a trend's complete months: data
    /// that starts at noon on the 1st does not cover that month's start.
    func startsAfter(_ date: Date) -> Date? {
        guard let earliestDate, earliestDate > date else { return nil }
        return calendar.startOfDay(for: earliestDate)
    }

    /// `accounts`, plus an account for each id a row names that the list lacks.
    var knownAccounts: [Account] {
        var byID: [String: Account] = [:]
        var order: [String] = []
        for account in accounts where byID[account.id] == nil {
            byID[account.id] = account
            order.append(account.id)
        }
        for row in rows {
            if let id = row.accountID, byID[id] == nil, let name = row.accountName {
                byID[id] = Account(id: id, name: name)
                order.append(id)
            }
        }
        return order.compactMap { byID[$0] }
    }

    /// Reads the live store; nil when the fetch fails. `accounts`, `items` and `lastSync` default
    /// to the app's real stores.
    @MainActor
    static func build(
        from context: ModelContext,
        accounts: LinkedAccountStoring,
        items: LinkedItemStoring = LinkedItemStore(),
        lastSync: LastSyncStoring = LastSyncStore(),
        isAccountBackfillComplete: Bool,
        now: Date,
        calendar: Calendar
    ) -> SpendingDataset? {
        guard let snapshot = LiveStoreSnapshot.fetch(from: context) else { return nil }
        let linked = accounts.loadAll()
        let names = Dictionary(linked.map { ($0.accountID, $0.name) }, uniquingKeysWith: { first, _ in first })
        let rows = snapshot.transactions.map { transaction in
            Row(transaction, accountName: transaction.plaidAccountID.flatMap { names[$0] })
        }
        let insights = BudgetSummaryCalculator.cardModelAndRecoveryInsights(
            budget: snapshot.budget,
            transactions: snapshot.transactions,
            isAccountBackfillComplete: isAccountBackfillComplete,
            referenceDate: now,
            accountStore: accounts,
            itemStore: items,
            calendar: calendar
        ).insights
        return SpendingDataset(
            rows: rows,
            accounts: linked.map {
                Account(id: $0.accountID, name: $0.name, officialName: $0.officialName,
                        institutionName: $0.institutionName, mask: $0.mask)
            },
            budget: BudgetFacts(budgetExists: snapshot.budget != nil, insights: insights),
            now: now,
            calendar: calendar,
            lastSync: lastSync.lastSuccessfulSync
        )
    }

    /// The dataset for "now" in the user's calendar, from the app's real stores. What the Siri
    /// intent and the debug harness both read.
    @MainActor
    static func live(from context: ModelContext, isAccountBackfillComplete: Bool) -> SpendingDataset? {
        build(
            from: context,
            accounts: LinkedAccountStore(),
            isAccountBackfillComplete: isAccountBackfillComplete,
            now: .now,
            calendar: .autoupdatingCurrent
        )
    }
}
