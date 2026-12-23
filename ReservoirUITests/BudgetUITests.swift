import XCTest

/// Covers the monthly budget flows (reservoir-j8t PR2): empty-state entry points on
/// Today and Plans, the create flow through the account picker, the Today budget hero
/// above/without a savings goal, and delete. Math is covered by unit tests.
final class BudgetUITests: XCTestCase {

    private func launchedApp(scenario: String, seedAccount: Bool = false, seedSecondAccount: Bool = false) -> XCUIApplication {
        let app = XCUIApplication.reservoirApp()
        app.launchEnvironment["UITEST_SCENARIO"] = scenario
        app.launchEnvironment["UITEST_RESET_PLAID_LINKED_ITEMS"] = "1"
        if seedAccount { app.launchEnvironment["UITEST_SEED_LINKED_ACCOUNT"] = "1" }
        if seedSecondAccount { app.launchEnvironment["UITEST_SEED_SECOND_LINKED_ACCOUNT"] = "1" }
        app.launch()
        return app
    }

    private func setCurrencyField(_ field: XCUIElement, to value: String) {
        field.tap()
        if let currentValue = field.value as? String, !currentValue.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: currentValue.count))
        }
        field.typeText(value)
    }

    // MARK: - Recovery banner (reservoir-nka.1)

    func testRecoveryBannerShowsOnTodayInColumnAndPanes() {
        let app = launchedApp(scenario: "budgetPointOfNoReturn", seedAccount: true)
        let banner = app.descendants(matching: .any)["today.recoveryBanner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 5), "column layout")
        XCTAssertTrue(banner.label.contains("budget is spent"), banner.label)

        // Panes: same setup as LandscapeUITests (rotate, let the animation settle).
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(app.descendants(matching: .any)["today.tank"].waitForExistence(timeout: 5), "panes layout")
        XCTAssertTrue(banner.waitForExistence(timeout: 5), "panes layout")
        XCTAssertTrue(banner.label.contains("budget is spent"), banner.label)
    }

    // MARK: - Month droplet (reservoir-kjk)

    func testTodayOpensOnTheDailyPageAndSwipesToTheMonth() {
        let app = launchedApp(scenario: "budgetSeeded", seedAccount: true)
        let daily = app.staticTexts["today.budgetHero.amount"]
        let monthly = app.staticTexts["today.monthHero.amount"]
        XCTAssertTrue(daily.waitForExistence(timeout: 5), "opens on the daily page")
        XCTAssertFalse(monthly.exists, "the month page is hidden until swiped to")

        app.descendants(matching: .any).matching(identifier: "today.heroPager").firstMatch.swipeLeft()
        XCTAssertTrue(monthly.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["today.monthHero.stats"].exists)
        XCTAssertTrue(app.staticTexts["Spent this month"].exists)
        XCTAssertTrue(app.staticTexts["Left this month"].exists)

        app.descendants(matching: .any).matching(identifier: "today.heroPager").firstMatch.swipeRight()
        XCTAssertTrue(daily.waitForExistence(timeout: 5))
    }

    /// The stat rows crossfade with the swipe; each must be the one on screen for its page (reservoir-057).
    func testStatRowsFollowThePager() {
        let app = launchedApp(scenario: "budgetSeeded", seedAccount: true)
        let pager = app.descendants(matching: .any).matching(identifier: "today.heroPager").firstMatch
        let todayStats = app.descendants(matching: .any)["today.budgetHero.stats"]
        let monthStats = app.descendants(matching: .any)["today.monthHero.stats"]
        XCTAssertTrue(todayStats.waitForExistence(timeout: 5))
        XCTAssertFalse(monthStats.exists, "the month row is hidden on the daily page")

        pager.swipeLeft()
        XCTAssertTrue(monthStats.waitForExistence(timeout: 5))
        XCTAssertFalse(todayStats.exists, "the daily row is hidden on the month page")

        pager.swipeRight()
        XCTAssertTrue(todayStats.waitForExistence(timeout: 5))
        XCTAssertFalse(monthStats.exists)
    }

    /// The system page control pages by tapping either side of the current dot.
    private func tapPageDot(_ app: XCUIApplication, page: Int) {
        let dots = app.pageIndicators["today.heroPager.dots"]
        XCTAssertTrue(dots.waitForExistence(timeout: 5))
        dots.coordinate(withNormalizedOffset: CGVector(dx: page == 2 ? 0.9 : 0.1, dy: 0.5)).tap()
    }

    func testPageDotsSwitchPages() {
        let app = launchedApp(scenario: "budgetSeeded", seedAccount: true)
        XCTAssertTrue(app.staticTexts["today.budgetHero.amount"].waitForExistence(timeout: 5))
        tapPageDot(app, page: 2)
        XCTAssertTrue(app.staticTexts["today.monthHero.amount"].waitForExistence(timeout: 5))
        tapPageDot(app, page: 1)
        XCTAssertTrue(app.staticTexts["today.budgetHero.amount"].waitForExistence(timeout: 5))
    }

    func testRelaunchOpensOnTheDailyPage() {
        let app = launchedApp(scenario: "budgetSeeded", seedAccount: true)
        XCTAssertTrue(app.staticTexts["today.budgetHero.amount"].waitForExistence(timeout: 5))
        tapPageDot(app, page: 2)
        XCTAssertTrue(app.staticTexts["today.monthHero.amount"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["today.budgetHero.amount"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["today.monthHero.amount"].exists)
    }

    func testPlansShowsTheMonthStrip() {
        let app = launchedApp(scenario: "budgetSeeded", seedAccount: true)
        app.tabBars.buttons["Plans"].tap()
        XCTAssertTrue(app.otherElements["budget.strip"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["budget.strip.carryNow"].exists)
        XCTAssertTrue(app.buttons["budget.strip.next"].exists)
        XCTAssertFalse(app.buttons["budget.strip.next"].isEnabled, "already on the current month")
        app.buttons["budget.strip.fullScreen"].tap()
        XCTAssertTrue(app.buttons["budget.strip.done"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.otherElements["budget.strip"].exists)
        app.buttons["budget.strip.done"].tap()
        XCTAssertTrue(app.buttons["budget.strip.fullScreen"].waitForExistence(timeout: 5))
    }

    func testMonthStripCaptionsTheDayTheBudgetWasSpent() {
        let app = launchedApp(scenario: "budgetPointOfNoReturn", seedAccount: true)
        app.tabBars.buttons["Plans"].tap()
        XCTAssertTrue(app.otherElements["budget.strip"].waitForExistence(timeout: 5))
        // $3,500 today against a $3,000 month with nothing carried in.
        XCTAssertEqual(
            app.staticTexts["budget.strip.overBudget"].label,
            "Budget spent on \(Self.monthDay(.now)) · $500 over so far"
        )
    }

    func testMonthStripCaptionsAPastMonthsOverageAtMonthEnd() {
        let app = launchedApp(scenario: "budgetOverLastMonth", seedAccount: true)
        app.tabBars.buttons["Plans"].tap()
        XCTAssertTrue(app.otherElements["budget.strip"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["budget.strip.overBudget"].exists, "this month carries the debt but has not spent")
        app.buttons["budget.strip.previous"].tap()
        // $4,000 on the 2nd of last month against its $3,000.
        let calendar = Calendar.current
        let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: .now))!
        let secondOfLastMonth = calendar.date(byAdding: DateComponents(month: -1, day: 1), to: thisMonth)!
        let caption = app.staticTexts["budget.strip.overBudget"]
        XCTAssertTrue(caption.waitForExistence(timeout: 5))
        XCTAssertEqual(caption.label, "Budget spent on \(Self.monthDay(secondOfLastMonth)) · $1,000 over at month end")
    }

    /// The app's "MMM d" caption date, in en_US like `BudgetSummaryCalculator.monthDay`.
    private static func monthDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d"
        return formatter.string(from: date)
    }

    func testMonthStripHasNoOverBudgetCaptionWhenWithinBudget() {
        let app = launchedApp(scenario: "budgetSeeded", seedAccount: true)
        app.tabBars.buttons["Plans"].tap()
        XCTAssertTrue(app.otherElements["budget.strip"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["budget.strip.overBudget"].exists)
    }

    func testMonthStripWeekSwitchKeepsTheCardAndPagingStopsAtTheBudgetStart() {
        let app = launchedApp(scenario: "budgetSeeded", seedAccount: true)
        app.tabBars.buttons["Plans"].tap()
        XCTAssertTrue(app.otherElements["budget.strip"].waitForExistence(timeout: 5))
        app.buttons["Week"].tap()
        XCTAssertTrue(app.otherElements["budget.strip"].exists)
        XCTAssertTrue(app.staticTexts["budget.strip.carryNow"].label.hasSuffix("so far"))
        XCTAssertFalse(app.buttons["budget.strip.previous"].isEnabled, "the budget starts this month")
        app.buttons["Month"].tap()
        XCTAssertTrue(app.otherElements["budget.strip"].exists)
    }

    func testTabIsRenamedToPlansAndShowsSetBudgetRowWhenNoBudget() {
        let app = launchedApp(scenario: "emptyGoal")
        XCTAssertFalse(app.tabBars.buttons["Goals"].exists)
        app.tabBars.buttons["Plans"].tap()
        XCTAssertTrue(app.buttons["budget.setRow"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Monthly budget"].exists)
        XCTAssertTrue(app.staticTexts["Savings goals"].exists)
        XCTAssertTrue(app.otherElements["goals.emptyState"].exists)
    }

    func testTodayEmptyStateOffersBudgetLinkThatOpensForm() {
        let app = launchedApp(scenario: "emptyGoal")
        XCTAssertTrue(app.otherElements["today.emptyGoalState"].waitForExistence(timeout: 5))
        let link = app.buttons["today.setBudgetLink"]
        XCTAssertTrue(link.exists)
        link.tap()
        XCTAssertTrue(app.otherElements["today.createBudgetSheet"].waitForExistence(timeout: 5))
    }

    func testCreateBudgetFlowAppearsOnPlansAndToday() {
        let app = launchedApp(scenario: "emptyGoal", seedAccount: true)
        app.tabBars.buttons["Plans"].tap()
        app.buttons["budget.setRow"].tap()
        XCTAssertTrue(app.otherElements["budget.createBudgetSheet"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["budget.form.submit"].isEnabled)

        setCurrencyField(app.textFields["budget.form.monthlyAmount"], to: "3000")
        let toggle = app.switches["budget.form.account.uitest-account"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        // Same trailing-edge tap workaround `GoalAccountAssociationUITests.tapToggle` documents
        // for two-line Toggle labels in a Form row.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "1")

        XCTAssertTrue(app.buttons["budget.form.submit"].isEnabled)
        app.buttons["budget.form.submit"].tap()

        XCTAssertTrue(app.otherElements["budget.card"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Today"].tap()
        XCTAssertTrue(app.otherElements["today.budgetHero"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.otherElements["today.emptyGoalState"].exists, "a budget alone needs no goal prompt")
    }

    func testSeededBudgetShowsHeroWithoutGoalPromptAndSavingsStaysHidden() {
        let app = launchedApp(scenario: "budgetSeeded", seedAccount: true)
        XCTAssertTrue(app.otherElements["today.budgetHero"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["today.budgetHero.amount"].exists)
        XCTAssertTrue(app.otherElements["today.budgetHero.stats"].exists)
        XCTAssertFalse(app.otherElements["today.emptyGoalState"].exists)
        XCTAssertFalse(app.otherElements["today.hero"].exists)
        XCTAssertFalse(app.buttons["today.setBudgetLink"].exists)
    }

    func testEditShowsRecalculationFooterAndDeleteRemovesBudget() {
        let app = launchedApp(scenario: "budgetSeeded", seedAccount: true)
        app.tabBars.buttons["Plans"].tap()
        XCTAssertTrue(app.otherElements["budget.card"].waitForExistence(timeout: 5))

        app.buttons["budget.card.edit"].tap()
        XCTAssertTrue(app.otherElements["budget.editBudgetSheet"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["budget.form.editFooter"].exists)
        app.buttons["Cancel"].tap()

        app.buttons["budget.card.delete"].tap()
        let confirm = app.buttons["Delete"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.buttons["budget.setRow"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.otherElements["budget.card"].exists)
    }

    // MARK: - Insights (PR3)

    private func assertSentence(_ app: XCUIApplication, spent: String, file: StaticString = #filePath, line: UInt = #line) {
        let sentence = app.descendants(matching: .any)["budget.progressSentence"]
        XCTAssertTrue(sentence.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(sentence.label.hasPrefix("Day "), sentence.label, file: file, line: line)
        XCTAssertTrue(sentence.label.contains("You've spent \(spent)"), sentence.label, file: file, line: line)
    }

    func testTodayBudgetHeroShowsProgressSentenceOnly() {
        let app = launchedApp(scenario: "budgetSeeded", seedAccount: true)
        XCTAssertTrue(app.otherElements["today.budgetHero"].waitForExistence(timeout: 5))
        assertSentence(app, spent: "$20")
        XCTAssertFalse(app.staticTexts["budget.projection"].exists)
        XCTAssertFalse(app.otherElements["budget.breakdown"].exists)
    }

    func testPlansCardShowsSentenceAndHidesBreakdownForSingleAccount() {
        let app = launchedApp(scenario: "budgetSeeded", seedAccount: true)
        app.tabBars.buttons["Plans"].tap()
        XCTAssertTrue(app.otherElements["budget.card"].waitForExistence(timeout: 5))
        assertSentence(app, spent: "$20")
        XCTAssertFalse(app.otherElements["budget.breakdown"].exists)
    }

    func testPlansCardShowsSentenceAndBreakdownForTwoAccounts() {
        let app = launchedApp(scenario: "budgetTwoAccounts", seedAccount: true, seedSecondAccount: true)
        app.tabBars.buttons["Plans"].tap()
        XCTAssertTrue(app.otherElements["budget.card"].waitForExistence(timeout: 5))
        assertSentence(app, spent: "$65")
        XCTAssertTrue(app.otherElements["budget.breakdown"].exists)
        let card = app.descendants(matching: .any)["budget.breakdown.row.uitest-account-2"]
        XCTAssertTrue(card.exists)
        XCTAssertTrue(card.label.contains("Card ••1111"), card.label)
        XCTAssertTrue(app.descendants(matching: .any)["budget.breakdown.row.uitest-account"].exists)
    }

    // MARK: - Past months (reservoir-62p)

    private func monthID(monthsAgo: Int) -> String {
        let calendar = Calendar.current
        let date = calendar.date(byAdding: .month, value: -monthsAgo, to: .now)!
        let c = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", c.year!, c.month!)
    }

    private func openPastMonths(_ app: XCUIApplication) {
        let row = app.buttons["budget.pastMonths.row"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.otherElements["budget.pastMonths.sheet"].waitForExistence(timeout: 5))
    }

    func testPastMonthsRowIsTappableAcrossItsWidth() {
        let app = launchedApp(scenario: "budgetSeeded", seedAccount: true)
        app.tabBars.buttons["Plans"].tap()
        let row = app.buttons["budget.pastMonths.row"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(app.otherElements["budget.pastMonths.sheet"].waitForExistence(timeout: 5), "tapping the middle of the row must open Past months")
    }

    func testPastMonthsShowsEmptyStateForBudgetStartedThisMonth() {
        let app = launchedApp(scenario: "budgetSeeded", seedAccount: true)
        app.tabBars.buttons["Plans"].tap()
        openPastMonths(app)
        XCTAssertTrue(app.staticTexts["budget.pastMonths.empty"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["budget.pastMonths.empty"].label, "No completed months yet")
        app.buttons["budget.pastMonths.done"].tap()
        XCTAssertTrue(app.otherElements["budget.card"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.otherElements["budget.pastMonths.sheet"].exists)
    }

    func testPastMonthsListsCompletedMonthsNewestFirst() {
        let app = launchedApp(scenario: "budgetPastMonths", seedAccount: true)
        app.tabBars.buttons["Plans"].tap()
        openPastMonths(app)

        let last = app.descendants(matching: .any)["budget.pastMonths.row.\(monthID(monthsAgo: 1))"]
        let older = app.descendants(matching: .any)["budget.pastMonths.row.\(monthID(monthsAgo: 2))"]
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        XCTAssertTrue(older.exists)
        XCTAssertLessThan(last.frame.minY, older.frame.minY, "newest month first")
        XCTAssertFalse(app.descendants(matching: .any)["budget.pastMonths.row.\(monthID(monthsAgo: 0))"].exists, "current month is not reviewed")
        XCTAssertFalse(app.staticTexts["budget.pastMonths.empty"].exists)

        let lastDelta = app.staticTexts["budget.pastMonths.delta.\(monthID(monthsAgo: 1))"]
        XCTAssertTrue(lastDelta.exists)
        XCTAssertTrue(lastDelta.label.hasSuffix("under"), lastDelta.label)
        XCTAssertEqual(app.staticTexts["budget.pastMonths.daysOver.\(monthID(monthsAgo: 1))"].label, "0 days over")
        XCTAssertTrue(app.staticTexts["budget.pastMonths.carry.\(monthID(monthsAgo: 1))"].label.hasPrefix("Ended with"))
    }
}
