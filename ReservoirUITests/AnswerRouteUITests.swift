import XCTest

/// "Open" on a Siri answer card opens `reservoir://` links like these. Each test launches a seeded
/// scenario, opens a link with `XCUIApplication.open(_:)` and checks the screen it lands on, that Back
/// returns to Today, and that a second link replaces a screen that is already pushed.
final class AnswerRouteUITests: XCTestCase {
    private func launchedApp(scenario: String, seedAccount: Bool = false) -> XCUIApplication {
        let app = XCUIApplication.reservoirApp()
        app.launchEnvironment["UITEST_SCENARIO"] = scenario
        if seedAccount {
            app.launchEnvironment["UITEST_RESET_PLAID_LINKED_ITEMS"] = "1"
            app.launchEnvironment["UITEST_SEED_LINKED_ACCOUNT"] = "1"
        }
        app.launch()
        return app
    }

    /// "2026-12" for the month `back` months before now, in the test's own calendar.
    private func month(back: Int = 0) -> String {
        let calendar = Calendar.current
        let date = calendar.date(byAdding: .month, value: -back, to: .now)!
        let parts = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year!, parts.month!)
    }

    private func monthTitle(back: Int = 0) -> String {
        Calendar.current.date(byAdding: .month, value: -back, to: .now)!.formatted(.dateTime.month(.wide).year())
    }

    private func any(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    private func assertOnToday(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(any(app, "today.categoryCard").waitForExistence(timeout: 5), "Today is showing", file: file, line: line)
    }

    func testCategoriesLinkOpensThatMonthAndBackReturnsToToday() {
        let app = launchedApp(scenario: "categorizedSpend")
        assertOnToday(app)
        app.open(URL(string: "reservoir://categories?month=\(month(back: 1))")!)
        let title = app.staticTexts["categories.month"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, monthTitle(back: 1))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        assertOnToday(app)
    }

    func testTheCategoriesLinkNeverGoesPastTheCurrentMonth() {
        let app = launchedApp(scenario: "categorizedSpend")
        app.open(URL(string: "reservoir://categories?month=\(month())")!)
        XCTAssertTrue(app.staticTexts["categories.month"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["categories.month"].label, monthTitle())
        XCTAssertFalse(app.buttons["Next month"].isEnabled)
        XCTAssertTrue(app.buttons["Previous month"].isEnabled)
    }

    func testChargesLinkListsAllTheMonthsCharges() {
        let app = launchedApp(scenario: "categorizedSpend")
        assertOnToday(app)
        app.open(URL(string: "reservoir://charges?month=\(month(back: 1))")!)
        XCTAssertTrue(any(app, "categories.charges").waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["All charges"].exists)
        XCTAssertTrue(app.staticTexts["Cinema 1"].exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        assertOnToday(app)
    }

    func testChargesLinkCanNameAMerchant() {
        let app = launchedApp(scenario: "categorizedSpend")
        app.open(URL(string: "reservoir://charges?month=\(month())&merchant=Concert%20Hall")!)
        XCTAssertTrue(app.navigationBars["Concert Hall"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Concert Hall"].exists)
    }

    /// A link with `from` lists every charge in the range under the merchant's title, with the range and its
    /// count on the first row, and Back returns to Today. Three months back, because "Streaming Co" repeats
    /// monthly from 27 days ago and its oldest charge can fall in either of the two months before that.
    func testChargesLinkWithAFromListsEveryMonthOfTheRangeUnderTheMerchant() {
        let app = launchedApp(scenario: "categorizedSpend")
        assertOnToday(app)
        app.open(URL(string: "reservoir://charges?month=\(month())&from=\(month(back: 3))&merchant=Streaming%20Co")!)
        XCTAssertTrue(app.navigationBars["Streaming Co"].waitForExistence(timeout: 5))
        let range = any(app, "categories.range")
        XCTAssertTrue(range.waitForExistence(timeout: 5))
        XCTAssertTrue(range.label.contains("\(monthTitle(back: 3)) to \(monthTitle())"), range.label)
        XCTAssertTrue(range.label.contains("3 charges, $45.00"), range.label)
        XCTAssertEqual(app.cells.containing(.staticText, identifier: "Streaming Co").count, 3, "one charge from each of three months")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        assertOnToday(app)
    }

    func testBudgetLinkTurnsTheHeroToItsMonthPage() {
        let app = launchedApp(scenario: "budgetSeeded", seedAccount: true)
        XCTAssertTrue(app.staticTexts["today.budgetHero.amount"].waitForExistence(timeout: 5))
        app.open(URL(string: "reservoir://budget")!)
        XCTAssertTrue(app.staticTexts["today.monthHero.amount"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["today.budgetHero.amount"].exists)
    }

    func testASecondLinkWhileAScreenIsPushedReplacesIt() {
        let app = launchedApp(scenario: "categorizedSpend")
        assertOnToday(app)
        app.open(URL(string: "reservoir://categories?month=\(month(back: 1))")!)
        XCTAssertTrue(app.staticTexts["categories.month"].waitForExistence(timeout: 5))
        app.open(URL(string: "reservoir://charges?month=\(month(back: 1))")!)
        XCTAssertTrue(any(app, "categories.charges").waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["categories.month"].exists)
        // One Back lands on Today, not on the categories screen that was replaced.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        assertOnToday(app)
        XCTAssertFalse(app.staticTexts["categories.month"].exists)
    }

    /// The screens deeper than the breakdown are not in Today's path, so a link to the breakdown that is
    /// already underneath must still bring it back, on the month it names.
    func testTheSameLinkAgainReturnsFromADeeperScreenAndAnotherMonth() {
        let app = launchedApp(scenario: "categorizedSpend")
        assertOnToday(app)
        let link = URL(string: "reservoir://categories?month=\(month())")!
        app.open(link)
        let title = app.staticTexts["categories.month"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        app.staticTexts["Entertainment"].firstMatch.tap()
        XCTAssertTrue(any(app, "categories.seeCharges").waitForExistence(timeout: 5))
        app.open(link)
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the breakdown is back")
        XCTAssertFalse(any(app, "categories.seeCharges").exists)

        app.buttons["Previous month"].tap()
        XCTAssertEqual(title.label, monthTitle(back: 1))
        app.open(link)
        let reset = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", monthTitle()), object: title)
        XCTAssertEqual(XCTWaiter().wait(for: [reset], timeout: 5), .completed, "the month the link names is showing")
    }

    func testABadLinkIsIgnored() {
        let app = launchedApp(scenario: "categorizedSpend")
        assertOnToday(app)
        app.open(URL(string: "reservoir://categories?month=2999-01")!)
        app.open(URL(string: "reservoir://charges?month=oops")!)
        assertOnToday(app)
        XCTAssertFalse(app.staticTexts["categories.month"].exists)
        XCTAssertFalse(any(app, "categories.charges").exists)
    }

    func testTheSettingsLinkStillSelectsTheSettingsTab() {
        let app = launchedApp(scenario: "categorizedSpend")
        assertOnToday(app)
        app.open(URL(string: "reservoir://settings")!)
        let tab = app.tabBars.buttons["Settings"]
        XCTAssertTrue(tab.waitForExistence(timeout: 5))
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: tab)
        XCTAssertEqual(XCTWaiter().wait(for: [selected], timeout: 5), .completed)
    }

    func testTheWidgetsTodayLinkStillJustShowsToday() {
        let app = launchedApp(scenario: "categorizedSpend")
        assertOnToday(app)
        app.open(URL(string: "reservoir://today")!)
        assertOnToday(app)
    }

    /// Today's stack now has a typed path, so the screens pushed from inside it (breakdown to trend to
    /// charges) must still push, and each Back must pop one.
    func testTheCategoryCardStillPushesBreakdownTrendAndChargesAndBackPopsEachOne() {
        let app = launchedApp(scenario: "categorizedSpend")
        let card = any(app, "today.categoryCard")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        XCTAssertTrue(app.staticTexts["categories.month"].waitForExistence(timeout: 5))
        app.staticTexts["Entertainment"].firstMatch.tap()
        let seeCharges = app.descendants(matching: .any)["categories.seeCharges"]
        XCTAssertTrue(seeCharges.waitForExistence(timeout: 5))
        seeCharges.tap()
        XCTAssertTrue(any(app, "categories.charges").waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(seeCharges.waitForExistence(timeout: 5), "Back from the charges lands on the trend")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["categories.month"].waitForExistence(timeout: 5), "and then the breakdown")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        assertOnToday(app)
    }
}
