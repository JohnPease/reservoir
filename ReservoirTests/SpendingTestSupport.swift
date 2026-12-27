import Foundation
@testable import Reservoir

/// Thrown when a result is not the shape a test needs (a rejection where a request was expected, a
/// total where a trend was). It fails the test: a wrong shape is never a skip, which would pass quietly.
struct UnexpectedShape: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// Synthetic data and a fixed clock shared by the spending-question tests. All amounts, names and
/// dates are invented.
enum SpendingTestSupport {
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    static func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12, calendar: Calendar = utc) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    /// Tuesday, December 15, 2026, noon UTC.
    static let now = date(2026, 12, 15)

    typealias Row = SpendingDataset.Row

    static func row(
        _ month: Int, _ day: Int, _ amount: Decimal, _ merchant: String,
        category: String? = "FOOD_AND_DRINK", detailed: String? = nil, year: Int = 2026,
        fixed: Bool = false, pending: Bool = false, manual: Bool = false,
        account: String? = "acct1", accountName: String? = "Chase Freedom"
    ) -> Row {
        Row(
            date: date(year, month, day), amount: amount, category: category, categoryDetailed: detailed,
            merchant: merchant, isFixed: fixed, isPending: pending, isManual: manual,
            accountID: account, accountName: account == nil ? nil : accountName
        )
    }

    static func dataset(
        _ rows: [Row] = sampleRows, accounts: [SpendingDataset.Account] = [], budget: BudgetFacts? = nil, now: Date = now,
        calendar: Calendar = utc, lastSync: Date? = nil
    ) -> SpendingDataset {
        SpendingDataset(rows: rows, accounts: accounts, budget: budget, now: now, calendar: calendar, lastSync: lastSync)
    }

    /// June 2026 through the 15th of December, two accounts, an in-progress December.
    static let sampleRows: [Row] = [
        row(6, 3, 20, "Whole Foods", detailed: "FOOD_AND_DRINK_GROCERIES"),
        row(10, 3, 70, "Whole Foods", detailed: "FOOD_AND_DRINK_GROCERIES"),
        row(10, 12, 55, "Target", category: "GENERAL_MERCHANDISE"),
        row(11, 1, 1500, "Rent Co", category: "RENT_AND_UTILITIES", detailed: "RENT_AND_UTILITIES_RENT", fixed: true),
        row(11, 2, 100, "Whole Foods", detailed: "FOOD_AND_DRINK_GROCERIES"),
        row(11, 5, 6, "Starbucks", detailed: "FOOD_AND_DRINK_COFFEE", account: "acct2", accountName: "Amex Gold"),
        row(11, 8, 38, "Shell", category: "TRANSPORTATION", detailed: "TRANSPORTATION_GAS"),
        row(11, 10, 15.49, "Netflix", category: "ENTERTAINMENT", detailed: "ENTERTAINMENT_TV_AND_MOVIES", fixed: true, account: "acct2", accountName: "Amex Gold"),
        row(11, 20, 25, "Chipotle", detailed: "FOOD_AND_DRINK_RESTAURANT"),
        row(11, 25, 90, "Whole Foods", detailed: "FOOD_AND_DRINK_GROCERIES"),
        row(12, 1, 1500, "Rent Co", category: "RENT_AND_UTILITIES", detailed: "RENT_AND_UTILITIES_RENT", fixed: true),
        row(12, 2, 82.15, "Whole Foods", detailed: "FOOD_AND_DRINK_GROCERIES"),
        row(12, 3, 45, "Whole Foods", detailed: "FOOD_AND_DRINK_GROCERIES"),
        row(12, 5, 6.25, "Starbucks", detailed: "FOOD_AND_DRINK_COFFEE", account: "acct2", accountName: "Amex Gold"),
        row(12, 6, 41.10, "Shell", category: "TRANSPORTATION", detailed: "TRANSPORTATION_GAS"),
        row(12, 10, 15.49, "Netflix", category: "ENTERTAINMENT", detailed: "ENTERTAINMENT_TV_AND_MOVIES", fixed: true, account: "acct2", accountName: "Amex Gold"),
        row(12, 12, 12.80, "Chipotle", detailed: "FOOD_AND_DRINK_RESTAURANT", pending: true),
        row(12, 13, 20, "Cash market", category: nil, manual: true, account: nil),
        row(12, 14, 30, "Whole Foods", detailed: "FOOD_AND_DRINK_GROCERIES"),
        row(12, 15, 5, "Starbucks", detailed: "FOOD_AND_DRINK_COFFEE", account: "acct2", accountName: "Amex Gold"),
    ]
}
