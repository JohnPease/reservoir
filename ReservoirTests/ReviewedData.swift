import Foundation
@testable import Reservoir

/// The invented spending the reviewed-question tests and their cards read. Never real data.
enum ReviewedData {
    static func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    /// Two years of invented spending: rent on the 1st, groceries on the 10th, a few December extras, and
    /// one October 2025 purchase so that this year's October and last year's differ.
    /// Dates are noon in `calendar`, so the same story is told in any time zone.
    static func dataset(now: (Int, Int, Int) = (2026, 12, 15), calendar: Calendar = SpendingTestSupport.utc) -> SpendingDataset {
        func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
        }
        func row(
            _ year: Int, _ month: Int, _ dayOfMonth: Int, _ amount: Decimal, _ merchant: String,
            category: String = "FOOD_AND_DRINK", detailed: String? = nil, fixed: Bool = false, account: String = "acct1"
        ) -> SpendingDataset.Row {
            SpendingDataset.Row(
                date: day(year, month, dayOfMonth), amount: amount, category: category, categoryDetailed: detailed, merchant: merchant,
                isFixed: fixed, accountID: account, accountName: "Chase Freedom"
            )
        }
        var rows = [row(2024, 12, 20, 5, "Seed Co")]
        for year in [2025, 2026] {
            for month in 1...12 {
                rows.append(row(year, month, 1, 1000, "Rent Co", category: "RENT_AND_UTILITIES", detailed: "RENT_AND_UTILITIES_RENT", fixed: true))
                rows.append(row(year, month, 10, Decimal(200 + month), "Whole Foods", detailed: "FOOD_AND_DRINK_GROCERIES"))
            }
        }
        rows.append(row(2025, 12, 3, 50, "Whole Foods", detailed: "FOOD_AND_DRINK_GROCERIES"))
        rows.append(row(2025, 10, 20, 77, "Old Oct Co"))
        rows.append(contentsOf: [
            row(2026, 11, 3, 20, "Starbucks", detailed: "FOOD_AND_DRINK_COFFEE"),
            row(2026, 12, 5, 600, "Big Co", category: "GENERAL_MERCHANDISE"),
            row(2026, 12, 6, 75, "Mid Co", category: "GENERAL_MERCHANDISE"),
            row(2026, 12, 8, 18, "Uber", category: "TRANSPORTATION"),
            row(2026, 12, 9, 9, "7-Eleven", category: "GENERAL_MERCHANDISE"),
            row(2026, 12, 10, 30, "DoorDash"),
            row(2026, 12, 12, 20, "Starbucks", detailed: "FOOD_AND_DRINK_COFFEE"),
            row(2026, 12, 14, 20, "Starbucks", detailed: "FOOD_AND_DRINK_COFFEE"),
        ])
        let nowDate = day(now.0, now.1, now.2)
        // Nothing is dated after "now".
        return SpendingDataset(
            rows: rows.filter { $0.date <= nowDate }, accounts: [SpendingDataset.Account(id: "acct1", name: "Freedom", institutionName: "Chase")],
            budget: nil, now: nowDate, calendar: calendar
        )
    }
}
