import Foundation
import UIKit
import SwiftData

#if DEBUG
/// Named, deterministic SwiftData fixtures the app seeds into an in-memory store when
/// launched under XCUITest with `UITEST_SCENARIO` set — see `ReservoirApp`. Debug-only:
/// this scaffolding never ships in a Release/sideload build.
enum UITestScenario: String {
    /// No goals at all — the Today screen's "no active goal" empty state.
    case emptyGoal
    /// One active goal with a mix of variable and fixed transactions — the Today
    /// screen's normal state.
    case normal
    /// One goal whose `targetDate` has already passed and hasn't been dismissed yet —
    /// the Today screen's completion banner.
    case completedGoalBanner
    /// Same as `completedGoalBanner`, plus an orphaned (no `savingsGoal`) transaction
    /// dated today — regression coverage for review finding 2: today's spend must still
    /// be visible even though there's no active goal, and the empty-state prompt must
    /// not render underneath the completion banner.
    case completedGoalBannerWithOrphanedSpend
    /// A goal whose `targetDate` has already passed and hasn't been dismissed yet, but
    /// whose cumulative carry-forward balance is negative through `targetDate` — the
    /// "not met" completion banner variant (reservoir-4za).
    case completedGoalBannerNotMet
    /// Two active goals — sorted by `targetDate` ascending, same as `GoalsView`'s own
    /// `@Query` sort, so a test can address "the first card" / "the second card"
    /// deterministically. Goal A (`targetAmount` 1000, sooner `targetDate`) already
    /// holds `associatedItemIDs: ["uitest-item"]` — the same itemID
    /// `seedPlaidLinkedItemIfRequested()` seeds — so a test pairing this scenario with
    /// `UITEST_SEED_PLAID_LINKED_ITEM=1` can exercise `GoalFormView`'s edit-mode
    /// "steal" semantics (reassigning the item to Goal B) and the "Currently linked to
    /// <goal>" indicator, both of which need a second real goal to reassign away
    /// from/point at. Goal B (`targetAmount` 2000, later `targetDate`) starts
    /// unassociated. Backs `GoalAccountAssociationUITests` (reservoir-loc.3).
    case goalAccountAssociation
    /// One active goal (no spend at all, so Pace reads "on pace" and Simulation reads
    /// "ahead of target") plus one completed-undismissed goal simultaneously — the
    /// Goals tab's (adq.5) "both sections render together" state.
    case goalsScreenMixed

    /// One active goal plus three transactions spanning today/yesterday, a mix of
    /// variable/fixed and attributed/unattributed — the Transactions tab's (adq.3) list
    /// rendering, day-grouping, filter, edit, and delete flows.
    case transactionsList
    /// No goals and no transactions at all — exercises the Transactions tab's own "+"
    /// entry point's zero-active-goals goal-attribution default (adq.3, 2026-07-12
    /// clarification), which is reachable here unlike Today's "Add transaction" (Today
    /// hides that button entirely with zero goals).
    case transactionsZeroGoals
    /// Two existing `MerchantRule`s ("Starbucks" -> variable, "Amazon" -> fixed) and no
    /// transactions — the Merchant Rules list's edit/delete/duplicate-name-rejection
    /// flows (adq.3).
    case merchantRulesManage
    /// No existing `MerchantRule`s, plus two "Uber" transactions dated today: one
    /// ordinary (`isManualOverride == false`) and one the user has manually overridden
    /// (`isManualOverride == true`), both currently `variable`. Creating/editing a rule
    /// for "Uber" -> fixed should retag only the non-overridden one — adq.3's
    /// retroactive-retag AC and the `isManualOverride` protection check together.
    case merchantRulesRetag

    /// One manual `SpendTransaction` ("Coffee Shop", $12.50, dated `todayForImportTests`)
    /// that exactly matches the scripted Plaid transaction
    /// `PlaidImportMergePromptURLProtocol` returns from `/transactions/sync` — backs
    /// `TransactionImportUITests` (adq.6.3's mandated merge-prompt end-to-end coverage).
    case transactionImportMergePrompt

    /// Three imported rows tagged with an item that is not linked ("gone-item") plus one
    /// manual row — backs the "Remove transactions from unlinked accounts" UI test
    /// (reservoir-xxm). Pair with `UITEST_SEED_PLAID_LINKED_ITEM=1`.
    case orphanedImportedTransactions

    /// One monthly budget on the seeded linked account ("uitest-account", see
    /// `seedLinkedAccountIfRequested()`) starting the 1st of this month, one imported
    /// $20 transaction on it dated today, and no savings goal — Today shows the budget
    /// card with no goal prompt; Plans shows the budget card (reservoir-j8t).
    case budgetSeeded

    /// Like `budgetSeeded` but selecting two accounts ("uitest-account", $20 today, and
    /// "uitest-account-2", $45 today) so the Plans breakdown shows. Pair with
    /// `UITEST_SEED_LINKED_ACCOUNT=1` and `UITEST_SEED_SECOND_LINKED_ACCOUNT=1`.
    case budgetTwoAccounts

    /// A budget on "uitest-account" that started the 1st of the month two months ago, with one
    /// $50 imported transaction on the 2nd of last month, so the Past months sheet lists
    /// two completed months (reservoir-62p).
    case budgetPastMonths

    /// A $3,000 budget on "uitest-account" starting the 1st of this month and one $3,500 imported
    /// charge today, so the month's budget is spent on any date: Today shows the recovery banner
    /// with its point-of-no-return line (reservoir-nka.1). Pair with `UITEST_SEED_LINKED_ACCOUNT=1`.
    case budgetPointOfNoReturn

    /// A $3,000 budget on "uitest-account" that started the 1st of last month, with one $4,000
    /// imported charge on the 2nd of last month, so last month's strip says its budget was spent
    /// "at month end" (reservoir-nka.4). Pair with `UITEST_SEED_LINKED_ACCOUNT=1`.
    case budgetOverLastMonth

    /// Categorized history for Today's category card, "higher than usual" callout and "Coming up"
    /// card (reservoir-qj2, reservoir-nm8): Entertainment $30 in each of the three months before
    /// this one and $120 this month, and a $15 monthly "Streaming Co" charge whose next one is due
    /// in a few days. No goal or budget.
    case categorizedSpend

    /// Two charges today on the seeded card account ("uitest-account-2"), $40 and $25, for the card
    /// statements view (reservoir-17g). Pair with `UITEST_SEED_LINKED_ACCOUNT`,
    /// `UITEST_SEED_SECOND_LINKED_ACCOUNT` and `UITEST_SEED_CARD_CYCLE`.
    case cardStatements

    static var current: UITestScenario? {
        ProcessInfo.processInfo.environment["UITEST_SCENARIO"].flatMap(UITestScenario.init(rawValue:))
    }

    /// Whether `TransactionsView` should render its debug-only refresh-trigger hook (see
    /// `TransactionsView.body`), gated behind `UITEST_ENABLE_REFRESH_HOOK=1` —
    /// reservoir-tq7: XCUITest's synthetic swipe/pan gestures don't reliably reach the
    /// `List`'s underlying `UIRefreshControl` in this simulator environment (five
    /// different gesture techniques tried, all failed to register at all per
    /// accessibility-tree dumps). Rather than weakening the pull-to-refresh acceptance
    /// criteria or repointing the test at an unrelated code path (e.g. a manual import
    /// trigger on a different view entirely), this hook is a same-view, same-closure seam:
    /// `TransactionsView.triggerRefresh()` is the one function both `.refreshable` and
    /// this hook call, so a test driving the hook is genuinely exercising
    /// `.refreshable`'s code path end to end, not a proxy for it. `.refreshable` itself
    /// remains the only production-facing trigger; this hook only ever renders under
    /// `UITEST_ENABLE_REFRESH_HOOK=1`, which no real launch sets.
    static var isRefreshHookEnabled: Bool {
        ProcessInfo.processInfo.environment["UITEST_ENABLE_REFRESH_HOOK"] == "1"
    }

    /// Whether `TransactionsView` renders its debug-only "post-link import" trigger
    /// (reservoir-xle), gated behind `UITEST_ENABLE_POST_LINK_HOOK=1`. Real Plaid Link
    /// cannot be automated, so this stands in for the `onLinkSuccess` wiring: it calls
    /// the exact `TransactionImportService.runImportAfterLink(itemID:)` that hook calls,
    /// for the seeded `uitest-item`. Modeled on `isRefreshHookEnabled`.
    static var isPostLinkHookEnabled: Bool {
        ProcessInfo.processInfo.environment["UITEST_ENABLE_POST_LINK_HOOK"] == "1"
    }

    /// Short not-ready poll waits for the post-link scenarios below, so UI tests don't wait
    /// out production's 2s/4s/8s/15s/30s backoff. `nil` for every other launch (production
    /// default). 1.5s x 3: long enough for XCUITest to observe the importing state, and the
    /// never-ready scenario gives up after about 4.5s.
    static var postLinkBackoff: [Duration]? {
        switch ProcessInfo.processInfo.environment["UITEST_PLAID_IMPORT_SCENARIO"] {
        case "notReadyThenReady", "neverReady": [.milliseconds(1500), .milliseconds(1500), .milliseconds(1500)]
        default: nil
        }
    }

    /// Shared boilerplate for every stubbed `URLProtocol` below (code review finding:
    /// `canInit`/`canonicalRequest`/`stopLoading`, plus the didReceive/didLoad/
    /// didFinishLoading response-finishing sequence, were duplicated verbatim across three
    /// near-identical stub classes). Subclasses implement only `startLoading()`'s actual
    /// response-shaping logic, calling `respond(statusCode:body:headers:)` to finish it.
    private class StubURLProtocol: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        func respond(statusCode: Int, body: Data, headers: [String: String]? = ["Content-Type": "application/json"]) {
            let response = HTTPURLResponse(
                url: request.url ?? URL(string: "https://sandbox.plaid.com")!,
                statusCode: statusCode,
                httpVersion: nil,
                headerFields: headers
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    /// Fails every request with a non-2xx HTTP response, regardless of what's actually
    /// configured in `Config/Plaid.xcconfig`. Backs `UITestScenario.plaidURLSession` so
    /// `PlaidDebugLinkUITests`' error-classification test is deterministic —
    /// it must not depend on whether the developer's local xcconfig happens
    /// to hold valid or invalid Sandbox credentials (see reservoir-z0o: the
    /// old custom-scheme redirect_uri used to make that test pass "by
    /// accident" by getting rejected outright; the https universal-link
    /// redirect_uri Plaid now requires no longer does that when credentials
    /// are valid).
    private final class PlaidForcedFailureURLProtocol: StubURLProtocol {
        override func startLoading() {
            // Any non-2xx status makes PlaidServiceLive.post(_:body:) throw
            // URLError(.badServerResponse), which PlaidErrorClassifier maps
            // to .plaidSide — the same real, non-network failure path a
            // genuine Plaid-side rejection takes, just without depending on
            // Plaid's actual Sandbox API or real credentials.
            respond(statusCode: 400, body: Data(), headers: nil)
        }
    }

    /// Fixture constants shared between `.transactionImportMergePrompt`'s seeded manual
    /// `SpendTransaction` (see `seed(into:)` below) and
    /// `PlaidImportMergePromptURLProtocol`'s scripted `/transactions/sync` response —
    /// both need to agree exactly (amount, merchant, calendar day) for
    /// `TransactionDedupMatcher.findMatch` to actually fire during
    /// `TransactionImportUITests`.
    static let transactionImportMergePromptMerchantName = "Coffee Shop"
    static let transactionImportMergePromptAmount: Decimal = 12.50
    static let transactionImportMergePromptPlaidTransactionID = "uitest-plaid-merge-1"

    /// `yyyy-MM-dd` (UTC), matching `PlaidTransactionMapper`'s expected wire format —
    /// used both to build the scripted `/transactions/sync` response's `date` field and
    /// to parse the exact same `Date` back for the seeded manual transaction, so the two
    /// land on the same calendar day regardless of the device's local time zone.
    private static var todayDateString: String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .iso8601)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: .now)
    }

    /// `todayDateString`, parsed back to a `Date` via `PlaidTransactionMapper`'s own
    /// `localDate(from:calendar:)` — the same local-calendar-midnight parse the
    /// production import path uses for the scripted transaction's date — rather than a
    /// second, independent `DateFormatter` parse. Re-implementing the parse here
    /// previously drifted from the mapper (this parsed UTC-pinned midnight, the mapper
    /// parses device-local midnight), which on a UTC-behind device put the seeded
    /// manual transaction and the incoming scripted transaction on different calendar
    /// days, so `TransactionDedupMatcher.findMatch` never matched them and the merge
    /// prompt never appeared. Calling the mapper's own helper makes that drift
    /// structurally impossible.
    static var todayForImportTests: Date {
        PlaidTransactionMapper.localDate(from: todayDateString, calendar: .current)!
    }

    /// A stubbed `URLProtocol` answering `/transactions/sync` with one scripted `added`
    /// transaction that exactly matches `.transactionImportMergePrompt`'s seeded manual
    /// entry — backs `TransactionImportUITests`, letting it drive the real import
    /// pipeline (`TransactionImportService.runImport()`, `TransactionDedupMatcher`, the
    /// merge prompt) end to end without depending on Plaid's actual Sandbox API or local
    /// credentials, same reasoning as `PlaidForcedFailureURLProtocol` above.
    private final class PlaidImportMergePromptURLProtocol: StubURLProtocol {
        override func startLoading() {
            let isSync = request.url?.path.contains("transactions/sync") ?? false
            let body: Data
            if isSync {
                let json = """
                {"added": [{"transaction_id": "\(UITestScenario.transactionImportMergePromptPlaidTransactionID)", \
                "amount": \(UITestScenario.transactionImportMergePromptAmount), \
                "date": "\(UITestScenario.todayDateString)", \
                "merchant_name": "\(UITestScenario.transactionImportMergePromptMerchantName)", \
                "name": "\(UITestScenario.transactionImportMergePromptMerchantName)"}], \
                "modified": [], "removed": [], "next_cursor": "uitest-cursor-1", "has_more": false}
                """
                body = Data(json.utf8)
            } else {
                body = Data(#"{}"#.utf8)
            }
            respond(statusCode: 200, body: body)
        }
    }

    /// Scripted Plaid "initial pull not finished yet" behavior (reservoir-xle). For
    /// `UITEST_PLAID_IMPORT_SCENARIO=notReadyThenReady`, the first two
    /// `/transactions/sync` calls return empty arrays with `NOT_READY` (exactly what Plaid
    /// does, no HTTP error), then one `added` "Coffee Shop" row with
    /// `INITIAL_UPDATE_COMPLETE`. For `neverReady`, every call returns `NOT_READY`.
    private final class PlaidNotReadyURLProtocol: StubURLProtocol {
        nonisolated(unsafe) static var syncCallCount = 0
        private static let notReadyResponsesBeforeReady = 2

        override func startLoading() {
            guard request.url?.path.contains("transactions/sync") ?? false else {
                respond(statusCode: 200, body: Data(#"{}"#.utf8))
                return
            }
            Self.syncCallCount += 1
            let neverReady = ProcessInfo.processInfo.environment["UITEST_PLAID_IMPORT_SCENARIO"] == "neverReady"
            let json: String
            if neverReady || Self.syncCallCount <= Self.notReadyResponsesBeforeReady {
                json = #"{"added": [], "modified": [], "removed": [], "next_cursor": "", "has_more": false, "transactions_update_status": "NOT_READY"}"#
            } else {
                json = """
                {"added": [{"transaction_id": "uitest-plaid-postlink-1", "amount": 12.50, \
                "date": "\(UITestScenario.todayDateString)", "merchant_name": "Coffee Shop", "name": "Coffee Shop"}], \
                "modified": [], "removed": [], "next_cursor": "uitest-cursor-postlink", "has_more": false, \
                "transactions_update_status": "INITIAL_UPDATE_COMPLETE"}
                """
            }
            respond(statusCode: 200, body: Data(json.utf8))
        }
    }

    /// A stubbed `URLProtocol` answering `/transactions/sync` with a non-2xx response
    /// carrying an `ITEM_LOGIN_REQUIRED` error body — backs `PlaidRelinkUITests`
    /// (reservoir-adq.6.5), letting it drive the real classification/`needsAttention`
    /// pipeline (`TransactionImportService.post(_:body:baseURL:)`'s body-decoding fix,
    /// `PlaidErrorClassifier`) end to end without depending on Plaid's actual Sandbox API
    /// or a real `ITEM_LOGIN_REQUIRED` test item, same reasoning as
    /// `PlaidForcedFailureURLProtocol`/`PlaidImportMergePromptURLProtocol` above.
    private final class PlaidItemLoginRequiredURLProtocol: StubURLProtocol {
        override func startLoading() {
            let isSync = request.url?.path.contains("transactions/sync") ?? false
            let statusCode = isSync ? 400 : 200
            let body: Data = isSync
                ? Data(#"{"error_type": "ITEM_ERROR", "error_code": "ITEM_LOGIN_REQUIRED", "error_message": "the login details of this item have changed"}"#.utf8)
                : Data(#"{}"#.utf8)
            respond(statusCode: statusCode, body: body)
        }
    }

    /// The `URLSession` `SettingsView` should hand to `PlaidServiceLive` and
    /// `TransactionImportService`. Under normal (non-UI-test) launches this is just
    /// `.shared`. Launched under XCUITest with `UITEST_FORCE_PLAID_ERROR=1` set, every
    /// Plaid REST call is intercepted and deterministically failed — see
    /// `PlaidForcedFailureURLProtocol`. Launched with
    /// `UITEST_PLAID_IMPORT_SCENARIO=mergePrompt` set, `/transactions/sync` calls are
    /// intercepted and answered with the scripted merge-prompt fixture above — see
    /// `PlaidImportMergePromptURLProtocol`. Launched with
    /// `UITEST_PLAID_IMPORT_SCENARIO=itemLoginRequired` set, `/transactions/sync` calls
    /// are answered with a scripted `ITEM_LOGIN_REQUIRED` error — see
    /// `PlaidItemLoginRequiredURLProtocol`. `notReadyThenReady` / `neverReady`: see
    /// `PlaidNotReadyURLProtocol`.
    static var plaidURLSession: URLSession {
        if ProcessInfo.processInfo.environment["UITEST_FORCE_PLAID_ERROR"] == "1" {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [PlaidForcedFailureURLProtocol.self]
            return URLSession(configuration: configuration)
        }
        if ProcessInfo.processInfo.environment["UITEST_PLAID_IMPORT_SCENARIO"] == "mergePrompt" {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [PlaidImportMergePromptURLProtocol.self]
            return URLSession(configuration: configuration)
        }
        if ["notReadyThenReady", "neverReady"].contains(ProcessInfo.processInfo.environment["UITEST_PLAID_IMPORT_SCENARIO"]) {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [PlaidNotReadyURLProtocol.self]
            return URLSession(configuration: configuration)
        }
        if ProcessInfo.processInfo.environment["UITEST_PLAID_IMPORT_SCENARIO"] == "itemLoginRequired" {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [PlaidItemLoginRequiredURLProtocol.self]
            return URLSession(configuration: configuration)
        }
        return .shared
    }

    /// Seeds a fake linked-item + Keychain access token before the app finishes
    /// launching, when `UITEST_SEED_PLAID_LINKED_ITEM=1` / `UITEST_SEED_PLAID_TOKEN=1`
    /// are set — `TransactionImportUITests` needs both so a linked item is present
    /// (`service.linkedItem != nil`) and `TransactionImportService.runImport()` gets past
    /// its "no stored token, no-op"
    /// guard, without ever driving a real Plaid Link session. Mirrors
    /// `resetPlaidKeychainIfRequested()`'s persistence shapes exactly (see
    /// `PlaidServiceLive.persist(_:)`/`PlaidKeychainKey`) — duplicated here rather than
    /// called through `PlaidServiceLive` since those methods are `private` to that file
    /// and this only needs to write the same two, already-documented storage locations.
    static func seedPlaidLinkedItemIfRequested() {
        guard ProcessInfo.processInfo.environment["UITEST_SEED_PLAID_LINKED_ITEM"] == "1" else { return }
        // `UITEST_SEED_PLAID_NEEDS_ATTENTION=1` (reservoir-adq.6.5) seeds the same
        // linked-item with `needsAttention: true` — backs `PlaidRelinkUITests`'
        // Today-screen badge test with a deterministic starting state, without needing to
        // drive a real import to get there first (this app's existing scene-phase/
        // foreground-trigger tests already flagged that kind of timing as flaky — see
        // reservoir-bdy/tq7).
        //
        // Goes through `LinkedItemStore` (code review finding) rather than hand-building
        // the persisted dict directly — that store is the single owner of this schema as
        // of this same story; writing around it here would let this seeding path silently
        // desync from production persistence the next time `LinkedItem` gains a field.
        let needsAttention = ProcessInfo.processInfo.environment["UITEST_SEED_PLAID_NEEDS_ATTENTION"] == "1"
        LinkedItemStore().save(LinkedItem(
            itemID: "uitest-item",
            institutionName: "UITest Bank",
            linkedAt: Date(),
            needsAttention: needsAttention
        ))
        // A seeded bank is a settled one: without the flag the launch-time backfill retry
        // (reservoir-0fq) would run an import that consumes scripted sync responses.
        PlaidAccountBackfillStore().setComplete(for: PlaidEnvironmentStore().current, itemID: "uitest-item")

        // `UITEST_SEED_PLAID_SECOND_ITEM=1` (reservoir-loc.3) additionally seeds a
        // second, distinct item — "uitest-item-2" / "UITest Bank 2" — so a test can
        // exercise `SettingsView`'s per-row multi-item UI and `RootTabView`'s
        // needs-attention badge OR-logic across more than one item, which a single
        // seeded item can never do. `UITEST_SEED_PLAID_SECOND_NEEDS_ATTENTION=1`
        // controls this second item's flag independently of the first item's own
        // `UITEST_SEED_PLAID_NEEDS_ATTENTION` above.
        guard ProcessInfo.processInfo.environment["UITEST_SEED_PLAID_SECOND_ITEM"] == "1" else { return }
        let secondNeedsAttention = ProcessInfo.processInfo.environment["UITEST_SEED_PLAID_SECOND_NEEDS_ATTENTION"] == "1"
        LinkedItemStore().save(LinkedItem(
            itemID: "uitest-item-2",
            institutionName: "UITest Bank 2",
            linkedAt: Date(),
            needsAttention: secondNeedsAttention
        ))
        PlaidAccountBackfillStore().setComplete(for: PlaidEnvironmentStore().current, itemID: "uitest-item-2")
    }

    /// See `seedPlaidLinkedItemIfRequested()` above. Blocks synchronously, same
    /// `DispatchSemaphore` bridging pattern as `resetPlaidKeychainIfRequested()`, so the
    /// token is guaranteed present before `ReservoirApp`'s first view appears.
    static func seedPlaidTokenIfRequested() {
        guard ProcessInfo.processInfo.environment["UITEST_SEED_PLAID_TOKEN"] == "1" else { return }
        let seedSecondItem = ProcessInfo.processInfo.environment["UITEST_SEED_PLAID_SECOND_ITEM"] == "1"
        let semaphore = DispatchSemaphore(value: 0)
        Task {
            // Keyed to the same "uitest-item" itemID `seedPlaidLinkedItemIfRequested()`
            // seeds (reservoir-loc.1) — Keychain access tokens are now scoped per item ID.
            try? await KeychainService().save("uitest-fake-access-token", for: PlaidKeychainKey.accessToken(itemID: "uitest-item"))
            // Mirrors the above for the second seeded item (reservoir-loc.3), when
            // requested — needed for any test that unlinks/relinks "uitest-item-2"
            // specifically, since `PlaidServiceLive.startRelink(for:)` requires a
            // stored access token to proceed at all.
            if seedSecondItem {
                try? await KeychainService().save("uitest-fake-access-token-2", for: PlaidKeychainKey.accessToken(itemID: "uitest-item-2"))
            }
            semaphore.signal()
        }
        semaphore.wait()
    }

    /// Deletes the app's stored Plaid access token before the app finishes
    /// launching, when `UITEST_RESET_PLAID_KEYCHAIN=1` is set — keeps
    /// `PlaidDebugLinkUITests.testVerifyTokenStoredReportsNoTokenWhenNothingLinked`
    /// deterministic regardless of what a prior real Sandbox Link session (or
    /// leftover simulator state — Keychain entries with
    /// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` survive app
    /// reinstall) may have left behind on this simulator, matching
    /// `KeychainServiceTests`' per-test namespacing strategy for the one
    /// call site (the debug view) that deliberately uses the real,
    /// unnamespaced production Keychain service.
    ///
    /// Blocks synchronously (a `DispatchSemaphore` bridging
    /// `KeychainService`'s `async` API) so the reset is guaranteed to
    /// complete before `ReservoirApp`'s first view appears — called from
    /// `ReservoirApp.init()`, a synchronous context, and this only ever runs
    /// under `DEBUG` + an XCUITest launch, so the brief blocking wait for a
    /// single fast Keychain delete is an acceptable, deliberate tradeoff for
    /// launch-time determinism.
    static func resetPlaidKeychainIfRequested() {
        guard ProcessInfo.processInfo.environment["UITEST_RESET_PLAID_KEYCHAIN"] == "1" else { return }
        let semaphore = DispatchSemaphore(value: 0)
        Task {
            // Same "uitest-item" itemID as `seedPlaidTokenIfRequested()` above — this is
            // the one seeded during XCUITests, so it's the one that needs resetting.
            try? await KeychainService().delete(for: PlaidKeychainKey.accessToken(itemID: "uitest-item"))
            semaphore.signal()
        }
        semaphore.wait()
    }

    /// Resets the persisted Plaid Sandbox/Production toggle to its default
    /// (Sandbox) before the app finishes launching, when
    /// `UITEST_RESET_PLAID_ENVIRONMENT=1` is set — mirrors
    /// `resetPlaidKeychainIfRequested()` above for the equivalent problem on
    /// the `plaid.environment` `UserDefaults` key (see `PlaidEnvironmentStore`).
    /// Without this, `testConfirmingProductionSwitchesEnvironment` writes
    /// real `UserDefaults.standard` state with no reset mechanism: a mid-test
    /// failure (or any run that doesn't reach its own "switch back to
    /// Sandbox" step) leaves "Production" stuck, breaking
    /// `testEnvironmentPickerDefaultsToSandbox` on a later run (PR #12 review
    /// finding). No async Keychain work is needed here, so — unlike the
    /// Keychain reset above — this can just remove the UserDefaults key
    /// directly, synchronously.
    static func resetPlaidEnvironmentIfRequested() {
        guard ProcessInfo.processInfo.environment["UITEST_RESET_PLAID_ENVIRONMENT"] == "1" else { return }
        UserDefaults.standard.removeObject(forKey: "plaid.environment")
    }

    /// Clears every persisted `LinkedItem` (the whole `plaid.linkedItems` array, not a
    /// single entry) before the app finishes launching, when
    /// `UITEST_RESET_PLAID_LINKED_ITEMS=1` is set — same rationale as
    /// `resetPlaidEnvironmentIfRequested()` above, for the same class of problem:
    /// `LinkedItemStore` is backed by real `UserDefaults.standard`, which survives across
    /// launches within a single XCUITest run (unlike this app's SwiftData store, which is
    /// always a fresh in-memory container per launch under `UITEST_SCENARIO` — see
    /// `ReservoirApp.makeModelContainer()`). Without this, a test that seeds
    /// "uitest-item"/"uitest-item-2" and doesn't itself unlink everything before ending
    /// (e.g. a test that asserts on `SettingsView`'s content mid-flow) leaves that state
    /// for the next test to unknowingly inherit — reservoir-loc.3's multi-item tests are
    /// the first ones with enough seeded items/permutations for that cross-test leakage to
    /// actually bite. Every `PlaidRelinkUITests`/`GoalAccountAssociationUITests` test now
    /// sets this alongside whatever it explicitly re-seeds, rather than relying on
    /// leftover state (its own or a prior test's) to be absent.
    static func resetPlaidLinkedItemsIfRequested() {
        guard ProcessInfo.processInfo.environment["UITEST_RESET_PLAID_LINKED_ITEMS"] == "1" else { return }
        UserDefaults.standard.removeObject(forKey: "plaid.linkedItems")
    }

    /// Forces the Settings notifications footer's Background App Refresh wording when
    /// `UITEST_BACKGROUND_REFRESH_STATUS` is `available` or `denied` (reservoir-kqy).
    static var backgroundRefreshStatusOverride: UIBackgroundRefreshStatus? {
        switch ProcessInfo.processInfo.environment["UITEST_BACKGROUND_REFRESH_STATUS"] {
        case "available": .available
        case "denied": .denied
        default: nil
        }
    }

    /// Forces the footer's Low Power Mode wording when `UITEST_LOW_POWER_MODE` is `1` or `0`.
    static var lowPowerModeOverride: Bool? {
        switch ProcessInfo.processInfo.environment["UITEST_LOW_POWER_MODE"] {
        case "1": true
        case "0": false
        default: nil
        }
    }

    /// Removes the budget warning toggle and its once-per-month record before launch, when
    /// `UITEST_RESET_BUDGET_WARNINGS=1` is set. Both live in `UserDefaults.standard`, which
    /// survives across launches within a test run (same rationale as the resets above).
    static func resetBudgetWarningsIfRequested() {
        guard ProcessInfo.processInfo.environment["UITEST_RESET_BUDGET_WARNINGS"] == "1" else { return }
        BudgetWarningNotificationStore.resetAll()
    }

    /// Removes the connection alert record before launch, when `UITEST_RESET_CONNECTION_ALERTS=1`
    /// is set (same rationale as `resetBudgetWarningsIfRequested`).
    static func resetConnectionAlertsIfRequested() {
        guard ProcessInfo.processInfo.environment["UITEST_RESET_CONNECTION_ALERTS"] == "1" else { return }
        ConnectionAlertRecordStore.resetAll()
    }

    /// Seeds one `LinkedAccount` ("uitest-account", "Checking ••0000" at "UITest Bank")
    /// into the real `UserDefaults`-backed `LinkedAccountStore` when
    /// `UITEST_SEED_LINKED_ACCOUNT=1`, clearing any previous value first (the store, unlike
    /// the in-memory SwiftData container, survives across launches). Backs the budget
    /// account picker (reservoir-j8t).
    static func seedLinkedAccountIfRequested() {
        let environment = ProcessInfo.processInfo.environment
        if environment["UITEST_SEED_LINKED_ACCOUNT"] == "1" || environment["UITEST_RESET_PLAID_LINKED_ITEMS"] == "1" {
            UserDefaults.standard.removeObject(forKey: "plaid.linkedAccounts")
        }
        if environment["UITEST_SEED_LINKED_ACCOUNT"] == "1" || environment["UITEST_RESET_PLAID_LINKED_ITEMS"] == "1" {
            CardCycleStore().clear()
        }
        guard environment["UITEST_SEED_LINKED_ACCOUNT"] == "1" else { return }
        // "closingDay,dueDay" for the second (card) account, so the statements view opens filled in.
        if let cycle = environment["UITEST_SEED_CARD_CYCLE"]?.split(separator: ",").compactMap({ Int($0) }), cycle.count == 2 {
            CardCycleStore().save(CardCycleSettings(closingDay: cycle[0], dueDay: cycle[1]), accountID: "uitest-account-2")
        }
        if environment["UITEST_SEED_SECOND_LINKED_ACCOUNT"] == "1" {
            LinkedAccountStore().upsert([
                LinkedAccount(
                    accountID: "uitest-account-2",
                    itemID: "uitest-item",
                    name: "Card",
                    mask: "1111",
                    type: "credit",
                    institutionName: "UITest Bank"
                )
            ])
        }
        LinkedAccountStore().upsert([
            LinkedAccount(
                accountID: "uitest-account",
                itemID: "uitest-item",
                name: "Checking",
                mask: "0000",
                type: "depository",
                subtype: "checking",
                institutionName: "UITest Bank"
            )
        ])
    }

    /// Seeds `context` with this scenario's fixtures and saves.
    func seed(into context: ModelContext) {
        switch self {
        case .emptyGoal:
            break

        case .budgetSeeded:
            let firstOfMonth = BudgetValidator.defaultStartDate(referenceDate: .now)
            context.insert(Budget(
                monthlyAmount: 3000,
                startDate: firstOfMonth,
                selectedAccountIDs: ["uitest-account"]
            ))
            context.insert(SpendTransaction(
                amount: 20,
                date: .now,
                merchantName: "Budget Coffee",
                type: .variable,
                entryMethod: .imported,
                plaidTransactionID: "uitest-budget-txn",
                plaidItemID: "uitest-item",
                plaidAccountID: "uitest-account"
            ))

        case .budgetPointOfNoReturn:
            context.insert(Budget(
                monthlyAmount: 3000,
                startDate: BudgetValidator.defaultStartDate(referenceDate: .now),
                selectedAccountIDs: ["uitest-account"]
            ))
            context.insert(SpendTransaction(
                amount: 3500,
                date: .now,
                merchantName: "Big Purchase",
                type: .variable,
                entryMethod: .imported,
                plaidTransactionID: "uitest-budget-big-txn",
                plaidItemID: "uitest-item",
                plaidAccountID: "uitest-account"
            ))

        case .budgetOverLastMonth:
            let lastMonth = Calendar.current.date(
                byAdding: .month, value: -1, to: BudgetValidator.defaultStartDate(referenceDate: .now)
            )!
            context.insert(Budget(
                monthlyAmount: 3000,
                startDate: lastMonth,
                selectedAccountIDs: ["uitest-account"]
            ))
            context.insert(SpendTransaction(
                amount: 4000,
                date: Calendar.current.date(byAdding: .day, value: 1, to: lastMonth)!,
                merchantName: "Big Purchase",
                type: .variable,
                entryMethod: .imported,
                plaidTransactionID: "uitest-budget-last-month-txn",
                plaidItemID: "uitest-item",
                plaidAccountID: "uitest-account"
            ))

        case .budgetPastMonths:
            let calendar = Calendar.current
            let thisMonth = BudgetValidator.defaultStartDate(referenceDate: .now)
            let lastMonth = calendar.date(byAdding: .month, value: -1, to: thisMonth)!
            let twoMonthsAgo = calendar.date(byAdding: .month, value: -2, to: thisMonth)!
            context.insert(Budget(
                monthlyAmount: 3000,
                startDate: twoMonthsAgo,
                selectedAccountIDs: ["uitest-account"]
            ))
            context.insert(SpendTransaction(
                amount: 50,
                date: calendar.date(byAdding: .day, value: 1, to: lastMonth)!,
                merchantName: "Past Coffee",
                type: .variable,
                entryMethod: .imported,
                plaidTransactionID: "uitest-budget-past-txn",
                plaidItemID: "uitest-item",
                plaidAccountID: "uitest-account"
            ))

        case .budgetTwoAccounts:
            let firstOfMonth = BudgetValidator.defaultStartDate(referenceDate: .now)
            context.insert(Budget(
                monthlyAmount: 3000,
                startDate: firstOfMonth,
                selectedAccountIDs: ["uitest-account", "uitest-account-2"]
            ))
            for (index, entry) in [("uitest-account", Decimal(20)), ("uitest-account-2", Decimal(45))].enumerated() {
                context.insert(SpendTransaction(
                    amount: entry.1,
                    date: .now,
                    merchantName: "Budget Merchant \(index)",
                    type: .variable,
                    entryMethod: .imported,
                    plaidTransactionID: "uitest-budget-txn-\(index)",
                    plaidItemID: "uitest-item",
                    plaidAccountID: entry.0
                ))
            }

        case .cardStatements:
            for (index, amount) in [Decimal(40), Decimal(25)].enumerated() {
                context.insert(SpendTransaction(
                    amount: amount,
                    date: .now,
                    merchantName: "Card Merchant \(index)",
                    type: .variable,
                    entryMethod: .imported,
                    plaidTransactionID: "uitest-card-txn-\(index)",
                    plaidItemID: "uitest-item",
                    plaidAccountID: "uitest-account-2"
                ))
            }

        case .categorizedSpend:
            let calendar = Calendar.current
            for back in 1...3 {
                context.insert(SpendTransaction(
                    amount: 30,
                    date: calendar.date(byAdding: .month, value: -back, to: .now)!,
                    merchantName: "Cinema \(back)",
                    type: .variable,
                    entryMethod: .imported,
                    plaidTransactionID: "uitest-cat-past-\(back)",
                    category: "ENTERTAINMENT",
                    categoryDetailed: "ENTERTAINMENT_MOVIES_AND_MUSIC"
                ))
            }
            context.insert(SpendTransaction(
                amount: 120,
                date: .now,
                merchantName: "Concert Hall",
                type: .variable,
                entryMethod: .imported,
                plaidTransactionID: "uitest-cat-now",
                category: "ENTERTAINMENT",
                categoryDetailed: "ENTERTAINMENT_MUSIC_AND_AUDIO"
            ))
            // Same day of the month three months running; the latest was 27 days ago, so the next
            // is expected a few days from now.
            let latest = calendar.date(byAdding: .day, value: -27, to: .now)!
            for back in 0...2 {
                context.insert(SpendTransaction(
                    amount: 15,
                    date: calendar.date(byAdding: .month, value: -back, to: latest)!,
                    merchantName: "Streaming Co",
                    type: .variable,
                    entryMethod: .imported,
                    plaidTransactionID: "uitest-cat-stream-\(back)",
                    category: "GENERAL_SERVICES",
                    categoryDetailed: "GENERAL_SERVICES_OTHER_GENERAL_SERVICES"
                ))
            }

        case .normal:
            let startDate = Calendar.current.date(byAdding: .day, value: -5, to: .now)!
            let goal = SavingsGoal(
                targetAmount: 1000,
                targetDate: Calendar.current.date(byAdding: .day, value: 10, to: .now)!,
                startDate: startDate,
                startingBalance: 100,
                dailyBase: 30,
                // createdAt == startDate (not the default `.now`) so the createdAt floor
                // (adq.5) doesn't collapse this scenario's carry-forward history — these
                // fixtures simulate a goal that has genuinely existed since startDate, not
                // one created moments ago. See TodayScreenCalculator.carryForwardInput.
                createdAt: startDate
            )
            context.insert(goal)
            context.insert(SpendTransaction(
                amount: 12.50,
                date: .now,
                merchantName: "Coffee Shop",
                type: .variable,
                entryMethod: .manual,
                savingsGoal: goal
            ))
            context.insert(SpendTransaction(
                amount: 45,
                date: .now,
                merchantName: "Rent",
                type: .fixed,
                entryMethod: .manual,
                savingsGoal: goal
            ))

        case .completedGoalBanner:
            // No spend entries recorded at all, so cumulative carry-forward through
            // targetDate is a full 30 days' worth of dailyBase — comfortably >= 0, i.e.
            // the "met" banner variant (reservoir-4za).
            let startDate = Calendar.current.date(byAdding: .day, value: -30, to: .now)!
            let goal = SavingsGoal(
                targetAmount: 500,
                targetDate: Calendar.current.date(byAdding: .day, value: -1, to: .now)!,
                startDate: startDate,
                startingBalance: 0,
                dailyBase: 20,
                // See .normal above — createdAt == startDate preserves this scenario's
                // full 30-day carry-forward history under the adq.5 createdAt floor.
                createdAt: startDate
            )
            context.insert(goal)

        case .completedGoalBannerNotMet:
            // A single, large overspend entry that dwarfs the rest of the goal's
            // lifetime underspend, leaving cumulative carry-forward negative through
            // targetDate — the "not met" banner variant (reservoir-4za).
            let startDate = Calendar.current.date(byAdding: .day, value: -30, to: .now)!
            let goal = SavingsGoal(
                targetAmount: 500,
                targetDate: Calendar.current.date(byAdding: .day, value: -1, to: .now)!,
                startDate: startDate,
                startingBalance: 0,
                dailyBase: 20,
                createdAt: startDate
            )
            context.insert(goal)
            context.insert(SpendTransaction(
                amount: 5000,
                date: Calendar.current.date(byAdding: .day, value: -29, to: .now)!,
                merchantName: "Big Overspend",
                type: .variable,
                entryMethod: .manual,
                savingsGoal: goal
            ))

        case .goalAccountAssociation:
            // See this case's doc comment above — Goal A (sooner targetDate, sorts
            // first) starts associated with "uitest-item"; Goal B (later targetDate,
            // sorts second) starts unassociated.
            let goalAStartDate = Calendar.current.date(byAdding: .day, value: -5, to: .now)!
            let goalA = SavingsGoal(
                targetAmount: 1000,
                targetDate: Calendar.current.date(byAdding: .day, value: 10, to: .now)!,
                startDate: goalAStartDate,
                startingBalance: 0,
                dailyBase: 20,
                createdAt: goalAStartDate,
                associatedItemIDs: ["uitest-item"]
            )
            context.insert(goalA)

            let goalBStartDate = Calendar.current.date(byAdding: .day, value: -5, to: .now)!
            let goalB = SavingsGoal(
                targetAmount: 2000,
                targetDate: Calendar.current.date(byAdding: .day, value: 20, to: .now)!,
                startDate: goalBStartDate,
                startingBalance: 0,
                dailyBase: 20,
                createdAt: goalBStartDate
            )
            context.insert(goalB)

        case .goalsScreenMixed:
            let activeStartDate = Calendar.current.date(byAdding: .day, value: -10, to: .now)!
            let activeGoal = SavingsGoal(
                targetAmount: 1000,
                targetDate: Calendar.current.date(byAdding: .day, value: 20, to: .now)!,
                startDate: activeStartDate,
                startingBalance: 0,
                dailyBase: 20,
                createdAt: activeStartDate
            )
            context.insert(activeGoal)

            let completedStartDate = Calendar.current.date(byAdding: .day, value: -30, to: .now)!
            let completedGoal = SavingsGoal(
                targetAmount: 500,
                targetDate: Calendar.current.date(byAdding: .day, value: -1, to: .now)!,
                startDate: completedStartDate,
                startingBalance: 0,
                dailyBase: 20,
                createdAt: completedStartDate
            )
            context.insert(completedGoal)

        case .completedGoalBannerWithOrphanedSpend:
            let startDate = Calendar.current.date(byAdding: .day, value: -30, to: .now)!
            let goal = SavingsGoal(
                targetAmount: 500,
                targetDate: Calendar.current.date(byAdding: .day, value: -1, to: .now)!,
                startDate: startDate,
                startingBalance: 0,
                dailyBase: 20,
                createdAt: startDate
            )
            context.insert(goal)
            context.insert(SpendTransaction(
                amount: 20,
                date: .now,
                merchantName: "Orphaned Purchase",
                type: .variable,
                entryMethod: .manual,
                savingsGoal: nil
            ))

        case .transactionsList:
            let startDate = Calendar.current.date(byAdding: .day, value: -10, to: .now)!
            let goal = SavingsGoal(
                targetAmount: 1000,
                targetDate: Calendar.current.date(byAdding: .day, value: 20, to: .now)!,
                startDate: startDate,
                startingBalance: 0,
                dailyBase: 20,
                createdAt: startDate
            )
            context.insert(goal)
            context.insert(SpendTransaction(
                amount: 12.50,
                date: .now,
                merchantName: "Coffee Shop",
                type: .variable,
                entryMethod: .manual,
                savingsGoal: goal
            ))
            context.insert(SpendTransaction(
                amount: 900,
                date: .now,
                merchantName: "Rent",
                type: .fixed,
                entryMethod: .manual,
                savingsGoal: nil
            ))
            context.insert(SpendTransaction(
                amount: 30,
                date: Calendar.current.date(byAdding: .day, value: -1, to: .now)!,
                merchantName: "Grocery Store",
                type: .variable,
                entryMethod: .manual,
                savingsGoal: goal
            ))

        case .transactionsZeroGoals:
            break

        case .orphanedImportedTransactions:
            for index in 1...3 {
                context.insert(SpendTransaction(
                    amount: Decimal(index),
                    date: .now,
                    merchantName: "Orphan \(index)",
                    type: .variable,
                    entryMethod: .imported,
                    plaidTransactionID: "gone-\(index)",
                    plaidItemID: "gone-item"
                ))
            }
            context.insert(SpendTransaction(
                amount: 9,
                date: .now,
                merchantName: "Manual Keep",
                type: .variable,
                entryMethod: .manual
            ))

        case .merchantRulesManage:
            context.insert(MerchantRule(merchantName: "Starbucks", type: .variable))
            context.insert(MerchantRule(merchantName: "Amazon", type: .fixed))

        case .merchantRulesRetag:
            context.insert(SpendTransaction(
                amount: 25,
                date: .now,
                merchantName: "Uber",
                type: .variable,
                entryMethod: .manual,
                isManualOverride: false
            ))
            context.insert(SpendTransaction(
                amount: 40,
                date: .now,
                merchantName: "Uber",
                type: .variable,
                entryMethod: .manual,
                isManualOverride: true
            ))

        case .transactionImportMergePrompt:
            context.insert(SpendTransaction(
                amount: Self.transactionImportMergePromptAmount,
                date: Self.todayForImportTests,
                merchantName: Self.transactionImportMergePromptMerchantName,
                type: .variable,
                entryMethod: .manual
            ))
        }

        try? context.save()
    }
}
#else
/// Release stand-in for the DEBUG-only UI-test scenarios above: every value is the
/// production default, so call sites need no `#if DEBUG` and no test-only behaviour exists
/// in a Release build.
enum UITestScenario {
    static var current: UITestScenario? { nil }
    static var isRefreshHookEnabled: Bool { false }
    static var isPostLinkHookEnabled: Bool { false }
    static var postLinkBackoff: [Duration]? { nil }
    static var plaidURLSession: URLSession { .shared }
    static var backgroundRefreshStatusOverride: UIBackgroundRefreshStatus? { nil }
    static var lowPowerModeOverride: Bool? { nil }
}
#endif
