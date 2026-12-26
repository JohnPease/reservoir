import XCTest
@testable import Reservoir

final class AppRouteTests: XCTestCase {
    private let calendar = SpendingTestSupport.utc
    private let now = SpendingTestSupport.now // 15 December 2026

    private func parse(_ text: String) -> AppRoute? {
        URL(string: text).flatMap { AppRoute(url: $0, now: now, calendar: calendar) }
    }

    private func roundTrip(_ route: AppRoute, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(AppRoute(url: route.url, now: now, calendar: calendar), route, "\(route.url)", file: file, line: line)
    }

    private let december = AppRoute.MonthKey(year: 2026, month: 12)

    func test_simpleRoutesHaveTheirURLs() {
        XCTAssertEqual(AppRoute.today.url.absoluteString, "reservoir://today")
        XCTAssertEqual(AppRoute.today.url, WidgetDeepLink.todayURL)
        XCTAssertEqual(AppRoute.budgetMonth.url.absoluteString, "reservoir://budget")
        XCTAssertEqual(AppRoute.categories(month: december).url.absoluteString, "reservoir://categories?month=2026-12")
        XCTAssertEqual(AppRoute.charges(month: december, scope: .all).url.absoluteString, "reservoir://charges?month=2026-12")
    }

    func test_everyRouteRoundTrips() {
        let november = AppRoute.MonthKey(year: 2026, month: 11)
        for route in [
            AppRoute.today, .budgetMonth, .categories(month: december), .categories(month: november),
            .charges(month: december, scope: .all),
            .charges(month: november, scope: .merchant("Whole Foods")),
            .charges(month: december, scope: .category(primary: "FOOD_AND_DRINK", detailed: nil)),
            .charges(month: december, scope: .category(primary: "FOOD_AND_DRINK", detailed: "FOOD_AND_DRINK_COFFEE")),
            .charges(month: december, scope: .category(primary: nil, detailed: "SOMETHING_DETAILED")),
            .charges(month: december, scope: .category(primary: nil, detailed: nil)),
        ] {
            roundTrip(route)
        }
    }

    func test_merchantNamesSurviveExactly() {
        for name in ["Ben & Jerry's", "A+B", "100%", "50% off + more", "a=b&c=d", "Caf\u{00E9} Cr\u{00E8}me", "\u{1F355} Pizza", "  spaced  out ", "hash#tag?x", "slash/back\\", "Tom \"Q\" Smith", "日本語の店"] {
            roundTrip(.charges(month: december, scope: .merchant(name)))
            roundTrip(.charges(month: december, scope: .category(primary: name, detailed: name)))
        }
    }

    func test_uncategorizedIsNotAll() {
        let uncategorized = AppRoute.charges(month: december, scope: .category(primary: nil, detailed: nil))
        XCTAssertNotEqual(uncategorized, .charges(month: december, scope: .all))
        XCTAssertNotEqual(uncategorized.url, AppRoute.charges(month: december, scope: .all).url)
        XCTAssertEqual(uncategorized.url.absoluteString, "reservoir://charges?month=2026-12&uncategorized=1")
    }

    func test_aLinkThatIsNotOursOrNotWellFormedIsIgnored() {
        for text in [
            "https://example.com/today", "other://today", "reservoir://settings", "reservoir://nowhere", "reservoir://",
            "reservoir://categories", "reservoir://categories?month=", "reservoir://categories?month=2026-13",
            "reservoir://categories?month=2026-00", "reservoir://categories?month=26-12", "reservoir://categories?month=2026-1",
            "reservoir://categories?month=2026/12", "reservoir://categories?month=abcd-ef", "reservoir://categories?month=2026-12-01",
            "reservoir://categories?month=\u{0662}\u{0660}\u{0662}\u{0666}-12", "reservoir://charges", "reservoir://charges?month=nope",
        ] {
            XCTAssertNil(parse(text), text)
        }
    }

    func test_futureAndAbsurdlyOldMonthsAreRejected() {
        XCTAssertNotNil(parse("reservoir://categories?month=2026-12"))
        XCTAssertNil(parse("reservoir://categories?month=2027-01"))
        XCTAssertNil(parse("reservoir://categories?month=2099-01"))
        XCTAssertNotNil(parse("reservoir://categories?month=2016-12"))
        XCTAssertNil(parse("reservoir://categories?month=2016-11"))
        XCTAssertNil(parse("reservoir://categories?month=1900-01"))
        XCTAssertNil(parse("reservoir://charges?month=2030-05&merchant=X"))
    }

    func test_chargesScopeParametersMustAgree() {
        XCTAssertNil(parse("reservoir://charges?month=2026-12&merchant=A&category=B"))
        XCTAssertNil(parse("reservoir://charges?month=2026-12&merchant=A&uncategorized=1"))
        XCTAssertNil(parse("reservoir://charges?month=2026-12&uncategorized=1&category=B"))
        XCTAssertNil(parse("reservoir://charges?month=2026-12&merchant="))
        XCTAssertNil(parse("reservoir://charges?month=2026-12&category="))
        XCTAssertNil(parse("reservoir://charges?month=2026-12&month=2026-11"))
        XCTAssertEqual(parse("reservoir://charges?month=2026-12&uncategorized=0"), .charges(month: december, scope: .all))
        XCTAssertEqual(parse("reservoir://charges?month=2026-12&detailed=X"), .charges(month: december, scope: .category(primary: nil, detailed: "X")))
    }

    func test_overlongTextIsRejected() {
        let ok = String(repeating: "a", count: AppRoute.maximumTextLength)
        let long = String(repeating: "a", count: AppRoute.maximumTextLength + 1)
        XCTAssertNotNil(parse("reservoir://charges?month=2026-12&merchant=\(ok)"))
        XCTAssertNil(parse("reservoir://charges?month=2026-12&merchant=\(long)"))
        XCTAssertNil(parse("reservoir://charges?month=2026-12&category=\(long)"))
        XCTAssertNil(parse("reservoir://charges?month=2026-12&detailed=\(long)"))
    }

    func test_theSchemeAndHostAreCaseInsensitive() {
        XCTAssertEqual(parse("RESERVOIR://Categories?month=2026-12"), .categories(month: december))
        XCTAssertEqual(parse("reservoir://TODAY"), .today)
    }

    func test_theMonthKeyReadsAndWritesItsText() {
        XCTAssertEqual(AppRoute.MonthKey(text: "2026-01"), .init(year: 2026, month: 1))
        XCTAssertEqual(AppRoute.MonthKey(year: 2026, month: 3).text, "2026-03")
        XCTAssertEqual(AppRoute.MonthKey(containing: SpendingTestSupport.date(2027, 1, 31), calendar: calendar), .init(year: 2027, month: 1))
        XCTAssertEqual(AppRoute.MonthKey(year: 2026, month: 12).start(calendar: calendar), SpendingTestSupport.date(2026, 12, 1, hour: 0))
        XCTAssertLessThan(AppRoute.MonthKey(year: 2026, month: 11), .init(year: 2026, month: 12))
        XCTAssertLessThan(AppRoute.MonthKey(year: 2025, month: 12), .init(year: 2026, month: 1))
    }

    func test_theWidgetAndSettingsLinksAreAsBefore() {
        XCTAssertTrue(WidgetDeepLink.isToday(WidgetDeepLink.todayURL))
        XCTAssertTrue(WidgetDeepLink.isToday(AppRoute.today.url))
        XCTAssertTrue(AppDeepLink.isSettings(AppDeepLink.settingsURL))
        XCTAssertFalse(WidgetDeepLink.isToday(AppRoute.budgetMonth.url))
        XCTAssertFalse(AppDeepLink.isSettings(AppRoute.categories(month: december).url))
        XCTAssertNil(AppRoute(url: AppDeepLink.settingsURL, now: now, calendar: calendar))
    }
}
