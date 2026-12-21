import Foundation
import Observation
import SwiftData
import SwiftUI
import OSLog

// MARK: - /transactions/sync wire types

/// Mirrors Plaid's documented `/transactions/sync` transaction object shape, keeping
/// only the fields this app maps (`PlaidTransactionMapper`). Property names match
/// Plaid's JSON keys directly (snake_case), same convention as `PlaidServiceLive`'s
/// per-call-site request/response structs — no `keyDecodingStrategy` needed.
struct PlaidTransaction: Decodable {
    let transaction_id: String
    let amount: Decimal
    let date: String
    let merchant_name: String?
    let name: String
    /// Plaid account the transaction belongs to (reservoir-j8t). Always present on real
    /// responses; decoded optionally so older fixtures keep decoding.
    var account_id: String? = nil
    /// Plaid's pending flag (reservoir-bz5). Decoded only so the sync log can count pending
    /// charges; nothing else reads it yet.
    var pending: Bool? = nil
    /// For a posted transaction that replaces a pending one: the pending transaction's ID
    /// (reservoir-z4p). The importer updates that row in place instead of deleting and re-adding.
    var pending_transaction_id: String? = nil
    /// Plaid's `personal_finance_category` (reservoir-27a); absent on older fixtures and for
    /// transactions Plaid hasn't categorized.
    var personal_finance_category: PlaidPersonalFinanceCategory? = nil
}

/// Plaid's `personal_finance_category` object. Only the primary and detailed labels are kept.
struct PlaidPersonalFinanceCategory: Decodable, Equatable {
    var primary: String? = nil
    var detailed: String? = nil
}

/// One entry of `/transactions/sync`'s top-level `accounts` array (reservoir-j8t). Each
/// page lists only the accounts its own transactions reference, and a no-change sync
/// returns `[]`, so callers must merge across pages (`LinkedAccount.upserting`) and never
/// treat absence as deletion. Fields beyond `account_id`/`name` are lenient so an odd
/// payload doesn't fail the whole page.
struct PlaidAccount: Decodable, Equatable {
    let account_id: String
    let name: String
    var official_name: String? = nil
    var mask: String? = nil
    var type: String? = nil
    var subtype: String? = nil
}

/// Plaid's `/transactions/sync` `removed` list entries — just the ID of a transaction
/// that no longer exists on Plaid's side.
struct PlaidRemovedTransaction: Decodable {
    let transaction_id: String
    /// Documented on removed entries; unused so far, decoded for completeness.
    var account_id: String? = nil
}

struct PlaidSyncRequestBody: Encodable {
    let client_id: String
    let secret: String
    let access_token: String
    let cursor: String?
    let count: Int
}

struct PlaidSyncResponseBody: Decodable {
    let added: [PlaidTransaction]
    let modified: [PlaidTransaction]
    let removed: [PlaidRemovedTransaction]
    /// Optional (reservoir-xle): a not-ready item may return an empty or absent cursor,
    /// and a missing key must not fail the whole decode. See
    /// `PlaidSyncReadiness.cursorToPersist(from:)` — a nil/empty cursor is never persisted.
    let next_cursor: String?
    let has_more: Bool
    /// Plaid's `transactions_update_status` (reservoir-xle): `NOT_READY`,
    /// `INITIAL_UPDATE_COMPLETE`, `HISTORICAL_UPDATE_COMPLETE`, or
    /// `TRANSACTIONS_UPDATE_STATUS_UNKNOWN`. A plain optional `String` rather than an enum
    /// so an absent key or a value Plaid adds later decodes instead of throwing.
    let transactions_update_status: String?
    /// Accounts referenced by this page (reservoir-j8t) — see `PlaidAccount`. Optional so
    /// responses without the key still decode.
    var accounts: [PlaidAccount]? = nil
}

/// Pure interpretation of a `/transactions/sync` response's readiness (reservoir-xle).
/// Plaid does NOT error while an item's first pull is still running: it returns empty
/// `added`/`modified`/`removed` arrays with `transactions_update_status == NOT_READY`.
enum PlaidSyncReadiness {
    static let notReadyStatus = "NOT_READY"

    /// True when the response carries no transaction changes at all.
    static func isEmpty(_ response: PlaidSyncResponseBody) -> Bool {
        response.added.isEmpty && response.modified.isEmpty && response.removed.isEmpty
    }

    /// True when Plaid said the item isn't ready AND there is nothing to process — the
    /// only condition worth re-polling for. Any other status (including unknown values or
    /// an absent key) or any data at all means "stop and treat this response as usable";
    /// `INITIAL_UPDATE_COMPLETE`/`HISTORICAL_UPDATE_COMPLETE` data is imported right away
    /// and the rest backfills on the next normal sync.
    static func shouldRetry(_ response: PlaidSyncResponseBody) -> Bool {
        response.transactions_update_status == notReadyStatus && isEmpty(response) && !response.has_more
    }

    /// The cursor to persist after this response, or `nil` to leave the stored cursor
    /// untouched. Never a nil/empty cursor (would reset or corrupt the sync position), and
    /// never one from a not-ready empty page (nothing was delivered, so there is nothing to
    /// acknowledge; re-requesting from the same position is always safe).
    static func cursorToPersist(from response: PlaidSyncResponseBody) -> String? {
        guard let cursor = response.next_cursor, !cursor.isEmpty else { return nil }
        guard !shouldRetry(response) else { return nil }
        return cursor
    }
}

/// Plaid's documented shape for a REST call's JSON error body (`/transactions/sync`
/// included) — `error_type`/`error_code` are the two fields `PlaidErrorClassifier`'s
/// `.itemError` case matches against (e.g. `"ITEM_ERROR"`/`"ITEM_LOGIN_REQUIRED"`).
/// Decoded by `post(_:body:baseURL:)` on a non-2xx response (reservoir-adq.6.5) — see
/// that method's doc comment for why decoding the body on failure wasn't happening before.
struct PlaidAPIErrorBody: Decodable {
    let error_type: String?
    let error_code: String?
}

/// Thrown by `post(_:body:baseURL:)` when a non-2xx response's body decodes as a
/// recognizable Plaid error (`error_type`/`error_code` present) — carries those two
/// fields through to `runImport()`'s `catch`, which routes it to
/// `PlaidErrorClassifier.classify(.itemError(errorType:errorCode:))` instead of the
/// generic `.exchangeError(_:)` path every other failure still takes.
struct PlaidAPIError: Error {
    let errorType: String?
    let errorCode: String?
}

/// A lightweight, non-blocking summary of what one `runImport()` call did — this story's
/// UX section calls for a brief confirmation ("3 new transactions") rather than a
/// dedicated summary screen; this is the data backing that copy.
struct ImportSummary: Equatable {
    var added = 0
    var modified = 0
    var removed = 0
    var queuedForMerge = 0

    var isEmpty: Bool { added == 0 && modified == 0 && removed == 0 && queuedForMerge == 0 }
}

/// Orchestrates a Plaid `/transactions/sync`-based import (adq.6.3): fetches new/changed/
/// removed transactions since the last successful sync, maps them, runs dedup detection
/// against existing manual entries, applies `MerchantMatcher` auto-tagging, and either
/// saves directly or queues a merge-prompt decision. `@Observable @MainActor`, same idiom
/// as `PlaidServiceLive` (`presentedError`/`retry()` there maps to
/// `pendingMergeDecision`/`resolveMergeDecision(_:)` here).
///
/// Takes `ModelContext` directly and performs its own internal `FetchDescriptor` fetches
/// rather than requiring a caller to pass in already-`@Query`'d arrays — this story's
/// debug trigger is view-driven, but adq.6.4 will call `runImport()` from app-lifecycle
/// events where no view may be presenting `@Query` results.
@Observable
@MainActor
final class TransactionImportService {
    /// True while an ordinary `runImport()` (foreground, pull-to-refresh, retry) is in
    /// flight. Deliberately NOT set by the post-link poll: that poll is tracked separately
    /// by `initialImportItemID` so it can never starve or no-op an ordinary sync (code
    /// review finding on reservoir-xle). Backs the Refresh/Retry buttons' disabled state.
    private(set) var isImporting = false

    /// Read-only diagnostic state (reservoir-kuc): see `runDiagnosticRescan()`.
    private(set) var isRescanning = false
    private(set) var rescanResult: String?
    /// True for the whole duration of a post-link import (`runImportAfterLink(itemID:)`),
    /// including its not-ready retry waits (reservoir-xle). Drives the Transactions tab's
    /// "Importing your transactions…" state; an ordinary foreground/pull-to-refresh import
    /// leaves it `false` so an empty app doesn't flash that state on every foreground.
    var isInitialImport: Bool { initialImportItemID != nil }
    /// The item a post-link import is currently polling (`nil` otherwise) — lets
    /// Settings show its spinner on just that account's row. Also the exclusion key:
    /// an ordinary `runImport()` skips this item while the poll owns its cursor.
    private(set) var initialImportItemID: String?
    /// Items with a `/transactions/sync` page loop running right now (either kind of
    /// run). Guarantees no two syncs touch the same item's cursor at once; main-actor
    /// confined, so the check-then-insert has no suspension point between them.
    private var inFlightItemIDs: Set<String> = []
    /// Detached drain of `pendingPostLinkItemIDs` started when an ordinary run finishes —
    /// kept off the ordinary run's own `await` so a pull-to-refresh never waits on a poll.
    private var queuedPostLinkDrainTask: Task<Void, Never>?
    /// True when the most recent completed, error-free run ended with some item's Plaid
    /// response still `NOT_READY` and empty (reservoir-xle) — i.e. Plaid hasn't finished
    /// the item's first pull yet. Not an error; backs the "Still fetching…" empty state.
    private(set) var isInitialDataPending = false
    var presentedError: PlaidErrorCategory?
    /// `true` whenever ANY linked item's `needsAttention` flag (reservoir-adq.6.5) is set
    /// — the most recent import attempt against that item classified as
    /// `.itemLoginRequired`. This is an OR across every `linkedItemStore.loadAll()` item
    /// (reservoir-loc.2), not a single-item pointer read: with multiple linked items, one
    /// item's login-required state must not be masked by another item that's still
    /// healthy. Synced from `linkedItemStore` at `init` and at the start of every
    /// `runImport()` (alongside `hydrateMergeQueue()`), so a fresh instance picks up
    /// whatever the last session (or a completed relink) left behind. Also refreshable on
    /// demand via `refreshNeedsAttention()` — `SettingsView` calls that right after a
    /// successful relink or unlink so the Today-screen badge (bound to this property)
    /// clears immediately rather than waiting for the next import.
    var needsAttention: Bool { !needsAttentionItemIDs.isEmpty }
    /// The linked items flagged `needsAttention`, mirrored from `linkedItemStore`. A set
    /// rather than a flag so a second bank breaking while one is already broken is still a
    /// change (reservoir-kqy).
    private(set) var needsAttentionItemIDs: Set<String> {
        didSet {
            if needsAttentionItemIDs != oldValue { onNeedsAttentionChange?() }
        }
    }
    /// Called on the main actor whenever `needsAttentionItemIDs` changes: a break found, or
    /// fixed by a relink or unlink. `AppServices` uses it for bank connection alerts.
    var onNeedsAttentionChange: (@MainActor () -> Void)?
    /// The raw underlying error behind `presentedError`, kept alongside the coarse
    /// category (rather than discarded at classification time) so the UI can offer an
    /// optional "technical details" reveal for a technically-inclined user, without
    /// changing the friendly, coarse-category text shown by default. `nil` whenever
    /// `presentedError` is `nil`.
    private(set) var presentedErrorDetail: String?
    private(set) var lastImportSummary: ImportSummary?

    /// When a run last finished with a clean pass and no error (reservoir-3oe); drives the
    /// "Synced …" caption. Persisted so it survives relaunch.
    private(set) var lastSuccessfulSync: Date?
    /// In-memory mirror of the `PendingTransactionMerge` rows in `modelContext` —
    /// durable persistence (see `SchemaV5`'s doc comment) is what actually survives app
    /// relaunch; this array is re-hydrated from that store at `init` and at the start of
    /// every `runImport()` call via `hydrateMergeQueue()`, and kept in sync with it by
    /// every mutation below (`processPage`'s queueing, `resolveMergeDecision`'s
    /// deletion). Never mutated independent of the persisted store.
    private(set) var mergeQueue: [PendingMergeDecision] = []
    var pendingMergeDecision: PendingMergeDecision? { mergeQueue.first }

    /// Tracks whether a genuine `.background` phase has been observed since the last
    /// import-triggering `.active` transition — see `handleScenePhaseTransition`'s doc
    /// comment for why this can't just compare an `(oldPhase, newPhase)` pair directly.
    private var hasBackgroundedSinceActive = false

    struct PendingMergeDecision: Identifiable, Equatable {
        let id: String
        let manualTransaction: SpendTransaction
        let incoming: MappedPlaidTransaction

        static func == (lhs: PendingMergeDecision, rhs: PendingMergeDecision) -> Bool {
            lhs.id == rhs.id
        }
    }

    enum MergeChoice {
        case merge
        case keepBoth
    }

    private let modelContext: ModelContext
    private let keychain: KeychainServicing
    private let urlSession: URLSession
    private let environmentStore: PlaidEnvironmentStoring
    private let cursorStore: PlaidSyncCursorStoring
    private let linkedItemStore: LinkedItemStoring
    private let linkedAccountStore: LinkedAccountStoring
    private let backfillStore: PlaidAccountBackfillStoring
    private let logger: Logger
    private let syncLog: SyncLogStoring
    private let lastSyncStore: LastSyncStoring
    private let now: () -> Date
    private let sleep: @MainActor (Duration) async throws -> Void
    private let postLinkBackoff: [Duration]
    /// Items whose post-link import was requested while another post-link poll was
    /// running (or an ordinary run was mid-sync on that very item); drained one poll at a
    /// time once that finishes so the new item is never silently skipped.
    private var pendingPostLinkItemIDs: [String] = []

    /// Waits between not-ready re-polls of the post-link import: 2+4+8+15+30+30 = 89s,
    /// then give up (the next foreground/pull-to-refresh sync picks the data up).
    static let defaultPostLinkBackoff: [Duration] = [.seconds(2), .seconds(4), .seconds(8), .seconds(15), .seconds(30), .seconds(30)]

    init(
        modelContext: ModelContext,
        keychain: KeychainServicing = KeychainService(),
        urlSession: URLSession = .shared,
        environmentStore: PlaidEnvironmentStoring = PlaidEnvironmentStore(),
        cursorStore: PlaidSyncCursorStoring = PlaidSyncCursorStore(),
        linkedItemStore: LinkedItemStoring = LinkedItemStore(),
        linkedAccountStore: LinkedAccountStoring = LinkedAccountStore(),
        backfillStore: PlaidAccountBackfillStoring = PlaidAccountBackfillStore(),
        logger: Logger = Logger(subsystem: "com.reservoir.app", category: "TransactionImportService"),
        syncLog: SyncLogStoring = SyncLogStore(),
        lastSyncStore: LastSyncStoring = LastSyncStore(),
        now: @escaping () -> Date = { Date() },
        postLinkBackoff: [Duration] = TransactionImportService.defaultPostLinkBackoff,
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.postLinkBackoff = postLinkBackoff
        self.sleep = sleep
        self.modelContext = modelContext
        self.keychain = keychain
        self.urlSession = urlSession
        self.environmentStore = environmentStore
        self.cursorStore = cursorStore
        self.linkedItemStore = linkedItemStore
        self.linkedAccountStore = linkedAccountStore
        self.backfillStore = backfillStore
        self.logger = logger
        self.syncLog = syncLog
        self.lastSyncStore = lastSyncStore
        self.now = now
        self.lastSuccessfulSync = lastSyncStore.lastSuccessfulSync
        // OR across every linked item (reservoir-loc.2) — see the property's doc comment
        // for why a single-item `.first?.needsAttention` read would silently mask a
        // non-first item's login-required state once more than one item is linked.
        self.needsAttentionItemIDs = Self.needsAttentionItemIDs(in: linkedItemStore)
        hydrateMergeQueue()
        refreshAccountBackfillStatus()
    }

    /// True when every HEALTHY linked item has finished its one-time account backfill (the
    /// stamp-only replay that writes `plaidAccountID` onto pre-existing rows;
    /// reservoir-j8t) in the current environment — vacuously true with no linked items, or
    /// when every item needs relink. Items flagged `needsAttention` are excluded: they
    /// cannot sync until relinked, so waiting on them would block the budget forever; the
    /// breakdown's "Needs relink" row already tells the user about them. Once relinked
    /// their (still unset) flag makes the backfill run to completion and the gate counts
    /// them again. Budget UI uses `!isAccountBackfillComplete` to show "Syncing account
    /// data...".
    ///
    /// A cached copy of `UserDefaults`-backed state (views can't observe `UserDefaults`),
    /// so it is only as fresh as the last refresh: init, the start and end of every import
    /// run, and `refreshLinkedItemState()` (which Settings calls after a link, relink,
    /// unlink or environment change).
    private(set) var isAccountBackfillComplete = true

    /// True when a healthy item's account backfill failed this session, so the budget is
    /// computed without that item's account data (see `refreshAccountBackfillStatus`).
    private(set) var hasUnsyncedAccounts = false

    /// Items whose most recent backfill attempt ended in an error (in-memory only).
    private var failedBackfillItemIDs: Set<String> = []

    /// Re-reads everything cached from the linked-item/backfill stores
    /// (`needsAttention`, `isAccountBackfillComplete`). Call after any change made outside
    /// an import run: link, relink, unlink, environment switch.
    func refreshLinkedItemState() {
        refreshNeedsAttention()
        refreshAccountBackfillStatus()
    }

    /// True when some healthy linked item has not finished its one-time account backfill:
    /// an existing item that still owes the stamp-only replay (stored cursor, no flag), or a
    /// fresh link whose first pass never completed (app killed mid-link, or Plaid still
    /// NOT_READY after the post-link poll gave up). Both are retried at launch.
    var hasPendingAccountBackfill: Bool {
        let environment = environmentStore.current
        return linkedItemStore.loadAll().contains {
            !$0.needsAttention && !backfillStore.isComplete(for: environment, itemID: $0.itemID)
        }
    }

    /// Runs one ordinary import when the account backfill is owed. Imports otherwise only
    /// start on a background-to-active transition or a pull-to-refresh, so without this a
    /// cold launch right after an upgrade (or an interrupted link) would leave the budget's
    /// account picker empty until the user happened to background the app.
    func runAccountBackfillIfNeeded() async {
        guard !isImporting, hasPendingAccountBackfill else { return }
        await runImport(trigger: "backfill")
    }

    /// Recomputes `isAccountBackfillComplete` from the stores.
    func refreshAccountBackfillStatus() {
        let environment = environmentStore.current
        let pending = linkedItemStore.loadAll().filter {
            !$0.needsAttention && !backfillStore.isComplete(for: environment, itemID: $0.itemID)
        }
        // An item whose backfill attempt failed this session (outage, network) stops gating:
        // the budget shows what it has and `hasUnsyncedAccounts` explains the gap, instead of
        // "Syncing account data..." forever. Cleared on success and on every fresh launch.
        isAccountBackfillComplete = pending.allSatisfy { failedBackfillItemIDs.contains($0.itemID) }
        hasUnsyncedAccounts = pending.contains { failedBackfillItemIDs.contains($0.itemID) }
    }

    /// How many times one item's pagination may restart after Plaid's
    /// `TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION` before the error is surfaced.
    static let maxPaginationMutationRestarts = 3

    /// Re-reads `needsAttention` from `linkedItemStore` on demand — see the property's
    /// doc comment for why this exists alongside the automatic sync at the start of every
    /// `runImport()`.
    func refreshNeedsAttention() {
        needsAttentionItemIDs = Self.needsAttentionItemIDs(in: linkedItemStore)
    }

    private static func needsAttentionItemIDs(in store: LinkedItemStoring) -> Set<String> {
        Set(store.loadAll().filter(\.needsAttention).map(\.itemID))
    }

    // MARK: - Import

    /// Runs a full sync: pages through `/transactions/sync` while `has_more`, processing
    /// each page's `added`/`modified`/`removed` lists before persisting the cursor past
    /// that page. A page's cursor only advances once every item in it either saved
    /// successfully or was queued for a merge decision — a **queued** item counts as
    /// handled (Plaid won't redeliver an already-acknowledged `added` item once the
    /// cursor moves past it), but a genuine `saveOrRollback`/`deleteWithRollback` failure
    /// blocks the advance so that item is retried on the next sync rather than silently
    /// skipped forever. A page with unhandled failures stops pagination for this run
    /// (later pages would only be re-fetched next run anyway, since the persisted cursor
    /// hasn't moved past the failed page).
    /// Testable seam for adq.6.4's app-foreground trigger. SwiftUI fires a separate
    /// `.onChange(of: scenePhase)` callback for each discrete phase change, not one
    /// coalesced call spanning a multi-step transition — a real return from background
    /// arrives as two calls, `(.background, .inactive)` then `(.inactive, .active)`, so
    /// comparing a single call's `(oldPhase, newPhase)` pair against `(.background,
    /// .active)` can never match (that was this method's original, broken shape).
    /// Instead this tracks `hasBackgroundedSinceActive` across calls: cold launch's
    /// `.inactive → .active` sequence never passes through `.background` first, so the
    /// flag stays unset and correctly excludes it, while a genuine backgrounding sets it
    /// so the next `.active` transition (regardless of how many intermediate `.inactive`
    /// calls preceded it) triggers exactly one import. Unit tests drive this by calling
    /// the method once per phase in the same sequence a real device would produce, rather
    /// than needing an XCUITest to actually background/foreground the device.
    ///
    /// The flag is only consumed once `runImport()` is actually about to run, not merely
    /// attempted: if a foreground-return lands while another import (pull-to-refresh, the
    /// debug button, or an earlier scene-phase transition) is already in flight,
    /// `runImport()`'s own `guard !isImporting` would otherwise silently no-op while this
    /// method had already reset the flag — losing that foreground-triggered sync until an
    /// entire extra background/foreground round-trip. Checking `isImporting` here first
    /// leaves the flag armed so the very next `.active` transition retries instead (code
    /// review finding: a prior version reset the flag unconditionally before calling
    /// `runImport()`).
    func handleScenePhaseTransition(to newPhase: ScenePhase) async {
        switch newPhase {
        case .background:
            hasBackgroundedSinceActive = true
        case .active:
            guard hasBackgroundedSinceActive, !isImporting else { return }
            hasBackgroundedSinceActive = false
            await runImport(trigger: "foreground")
        default:
            break
        }
    }

    /// Loops over every linked item (reservoir-loc.2), syncing each one's own
    /// `/transactions/sync` cursor/access-token independently — the single-pointer
    /// "current item" shape reservoir-loc.1 left in place (see this method's prior doc
    /// comment) is what this story replaces. `presentedError`/`presentedErrorDetail`/
    /// `lastImportSummary` stay scalar, "most recent/aggregate wins" across the whole
    /// run (JP-resolved scope call, not per-item) — only `needsAttention` is
    /// meaningfully per-item, and that's already handled by `refreshNeedsAttention()`
    /// computing straight from `linkedItemStore.loadAll()` rather than a second parallel
    /// dict.
    ///
    /// `manualTransactions` (the shared shrinking dedup-candidate pool),
    /// `importedByPlaidID`, `rules`, and `attributableGoals` are all fetched once, before
    /// the per-item loop starts, and threaded through every item's page processing by
    /// reference/value — the same one-fetch-per-run shape `runImport()` already used for
    /// a single item, just now shared across all of them. Sharing the candidate pool
    /// across items (rather than re-fetching or re-scoping it per item) is what closes
    /// the cross-account false-merge gap: two items' incoming transactions racing for the
    /// same untagged manual transaction resolve first-match-wins, with the match removed
    /// from the pool immediately — consistent with the existing single-item behavior, no
    /// change needed to `TransactionDedupMatcher.findMatch` itself.
    ///
    /// Concurrency with the post-link poll (`runImportAfterLink`): this run never waits on
    /// the poll and is never skipped because of it. It syncs every linked item EXCEPT the
    /// one the poll currently owns (`initialImportItemID`, checked per item at the moment
    /// that item's turn comes, so a poll that starts mid-run is respected). It never polls
    /// on NOT_READY and never runs the queued post-link items inline — if any are waiting
    /// it hands them to a detached task when it finishes, so a refresh returns promptly.
    /// A background refresh passes `drainsQueuedPostLinkImports: false`: the poll would
    /// outlive its time budget, so the queued items wait for the next foreground run.
    func runImport(trigger: String = "refresh", drainsQueuedPostLinkImports: Bool = true) async {
        guard !isImporting else {
            syncLog.append("run skipped trigger=\(trigger): another sync is already running")
            return
        }
        isImporting = true
        defer { isImporting = false }
        await performImport(onlyItemID: nil, pollsUntilReady: false, trigger: trigger)
        if drainsQueuedPostLinkImports { startQueuedPostLinkDrainIfNeeded() }
    }

    /// Read-only diagnostic (reservoir-kuc): pulls every linked item's full `/transactions/sync`
    /// history from a nil cursor and reports what Plaid holds versus what the app has, to tell
    /// "the stored cursor skips data" apart from "Plaid has nothing newer". Writes nothing:
    /// no transactions, accounts, cursor or backfill flag. The result is counts and dates only.
    func runDiagnosticRescan() async {
        guard !isImporting, !isRescanning else { return }
        isRescanning = true
        rescanResult = nil
        defer { isRescanning = false }
        syncLog.append("rescan start")
        let environment = environmentStore.current
        let localIDs = Set(fetchImportedIndex().keys)
        var lines: [String] = []
        for item in linkedItemStore.loadAll() {
            let tag = Self.tag(item.itemID)
            guard let accessToken = try? await keychain.read(for: PlaidKeychainKey.accessToken(itemID: item.itemID)) else {
                lines.append("\(item.institutionName): token unreadable")
                continue
            }
            var cursor: String?
            var pages = 0, total = 0, pending = 0, missing = 0
            var newest = "-", newestMissing = "-"
            var failure: String?
            while pages < Self.maxRescanPages {
                do {
                    let response = try await syncPage(accessToken: accessToken, cursor: cursor, environment: environment)
                    pages += 1
                    for transaction in response.added {
                        total += 1
                        if transaction.pending == true { pending += 1 }
                        newest = max(newest, transaction.date)
                        if !localIDs.contains(transaction.transaction_id) {
                            missing += 1
                            newestMissing = max(newestMissing, transaction.date)
                        }
                    }
                    guard response.has_more, let next = response.next_cursor, !next.isEmpty else { break }
                    cursor = next
                } catch {
                    failure = Self.describe(error)
                    break
                }
            }
            let summary = failure.map { "failed after \(pages) pages (\($0))" }
                ?? "Plaid has \(total) transactions (newest \(newest), \(pending) pending). \(missing) are not in the app (newest \(newestMissing)); some may be ones you deleted."
            syncLog.append("rescan item \(tag) pages=\(pages) total=\(total) pending=\(pending) newest=\(newest) missingLocally=\(missing) newestMissing=\(newestMissing) failure=\(failure ?? "none")")
            lines.append("\(item.institutionName): \(summary)")
        }
        rescanResult = lines.isEmpty ? "No linked accounts." : lines.joined(separator: "\n")
        syncLog.append("rescan end")
    }

    static let maxRescanPages = 100

    /// Post-link entry point (reservoir-xle): imports `itemID` right after a successful
    /// Link, re-polling `/transactions/sync` with backoff while Plaid reports the item
    /// `NOT_READY` (empty response), up to `postLinkBackoff`'s bound. Shares
    /// `performImport` with `runImport()`.
    ///
    /// Only the single polled item is held (`initialImportItemID`); `isImporting` is NOT
    /// set, so pull-to-refresh and foreground syncs keep working for every other item
    /// during the up-to-~89s wait. At most one poll runs at a time and no item is ever
    /// synced by two runs at once: if a poll is already running, or an ordinary run is
    /// mid-sync on this very item, `itemID` is queued and polled afterwards (by this
    /// poll's drain loop, or by the detached drain an ordinary run starts on completion).
    /// If the item is unlinked while waiting, the poll exits without writing anything.
    /// Cancelling the calling task ends the wait early without surfacing an error.
    func runImportAfterLink(itemID: String) async {
        guard initialImportItemID == nil, !inFlightItemIDs.contains(itemID) else {
            if !pendingPostLinkItemIDs.contains(itemID) { pendingPostLinkItemIDs.append(itemID) }
            return
        }
        await pollPostLink(itemID: itemID)
        await drainPendingPostLinkImports()
    }

    private func pollPostLink(itemID: String) async {
        initialImportItemID = itemID
        defer { initialImportItemID = nil }
        await performImport(onlyItemID: itemID, pollsUntilReady: true, trigger: "after-link")
    }

    /// Polls queued post-link items one at a time. An item currently mid-sync in an
    /// ordinary run is left queued (that run starts another drain when it finishes).
    private func drainPendingPostLinkImports() async {
        while initialImportItemID == nil, !Task.isCancelled,
              let index = pendingPostLinkItemIDs.firstIndex(where: { !inFlightItemIDs.contains($0) }) {
            let next = pendingPostLinkItemIDs.remove(at: index)
            await pollPostLink(itemID: next)
        }
    }

    private func startQueuedPostLinkDrainIfNeeded() {
        guard !pendingPostLinkItemIDs.isEmpty, initialImportItemID == nil, queuedPostLinkDrainTask == nil else { return }
        queuedPostLinkDrainTask = Task { [weak self] in
            await self?.drainPendingPostLinkImports()
            self?.queuedPostLinkDrainTask = nil
        }
    }

    /// Awaits the detached queued-post-link drain, if one is running. Test seam (and
    /// harmless otherwise): an ordinary `runImport()` deliberately does not wait for it.
    func waitForQueuedPostLinkImports() async {
        await queuedPostLinkDrainTask?.value
    }

    /// The one import core behind `runImport()` and `runImportAfterLink(itemID:)`. The
    /// caller owns the run-level flag (`isImporting` / `initialImportItemID`).
    /// `onlyItemID` scopes the run to one linked item; `pollsUntilReady` enables the
    /// bounded not-ready re-poll loop.
    private func performImport(onlyItemID: String?, pollsUntilReady: Bool, trigger: String) async {
        syncLog.append("run start trigger=\(trigger)")
        // Refreshed up front too, so a just-linked item (no flag yet) flips the budget to
        // "Syncing account data..." as soon as its first sync starts, not only when it ends.
        refreshAccountBackfillStatus()
        defer { refreshAccountBackfillStatus() }
        presentedError = nil
        presentedErrorDetail = nil

        let items = linkedItemStore.loadAll().filter { onlyItemID == nil || $0.itemID == onlyItemID }
        guard !items.isEmpty else {
            syncLog.append("run end: no linked items")
            // No linked item yet — nothing to import, not an error surfaced to the user
            // (background operation). Still resync needsAttention before returning (code
            // review finding, reservoir-adq.6.5): an environment switch clears both the
            // Keychain token and the persisted linked items via
            // `PlaidEnvironmentStore.onChange`, but without this the in-memory flag from
            // a stale linked item would stay stuck `true` forever, since every earlier
            // return path in this method skipped the sync below.
            refreshNeedsAttention()
            if pollsUntilReady || initialImportItemID == nil { isInitialDataPending = false }
            return
        }

        let environment = environmentStore.current

        // Re-hydrate from the persisted store before fetching candidates: another
        // `TransactionImportService` instance (a prior app session, most likely) may
        // have queued decisions still unresolved. Excluding their manual transactions
        // from this run's candidate pool is what stops a second, independent sync from
        // matching the same manual row into a duplicate pending decision (review
        // finding 5).
        hydrateMergeQueue()
        refreshNeedsAttention()
        var manualTransactions = fetchManualTransactions()
        let alreadyQueuedManualIDs = Set(mergeQueue.map(\.manualTransaction.persistentModelID))
        manualTransactions.removeAll { alreadyQueuedManualIDs.contains($0.persistentModelID) }

        var importedByPlaidID = fetchImportedIndex()
        let rules = fetchRules()
        let attributableGoals = fetchAttributableGoals()

        var summary = ImportSummary()
        var sawAnyAccessToken = false
        var anyItemStillNotReady = false
        var sawError = false
        var cleanItemIDs: Set<String> = []

        for item in items {
            let itemID = item.itemID
            // Skip an item another run owns right now: the post-link poll's item (for an
            // ordinary run; checked at this item's turn so a poll starting mid-run is
            // respected) or any item already mid-sync. Keeps cursor writes per item serial.
            if !pollsUntilReady, initialImportItemID == itemID {
                syncLog.append("item \(Self.tag(itemID)) skipped: initial import in progress")
                continue
            }
            guard inFlightItemIDs.insert(itemID).inserted else {
                syncLog.append("item \(Self.tag(itemID)) skipped: already syncing")
                continue
            }
            defer { inFlightItemIDs.remove(itemID) }
            guard let accessToken = try? await keychain.read(for: PlaidKeychainKey.accessToken(itemID: itemID)) else {
                syncLog.append("item \(Self.tag(itemID)) skipped: access token unreadable from Keychain")
                // A keychain read failure for this one item shouldn't abort every other
                // linked item's sync — skip it and move on, same "log and continue"
                // isolation `processPage`'s per-transaction failures already use.
                continue
            }
            sawAnyAccessToken = true

            // One-time account backfill (reservoir-j8t): an item that already has a stored
            // cursor but no "backfill done" flag gets TWO passes. First the ordinary
            // incremental sync from the stored cursor (so `modified`/`removed`/new `added`
            // since that cursor are applied normally and the cursor advances as usual), then
            // a stamp-only replay from a nil cursor that writes nothing except a nil
            // `plaidAccountID` on rows we already hold. The replay never inserts, updates or
            // deletes a row (so it cannot resurrect a transaction the user deleted locally or
            // overwrite a newer amount) and its cursor is thrown away, never persisted. The
            // flag is set only when the replay pass completes. A fresh link (no stored
            // cursor) needs no replay: it paginates normally and sets the flag when its pass
            // completes.
            let storedCursor = cursorStore.cursor(for: environment, itemID: itemID)
            let needsBackfillReplay = storedCursor != nil && !backfillStore.isComplete(for: environment, itemID: itemID)
            let passes: [SyncPass] = needsBackfillReplay ? [.incremental, .stampOnlyReplay] : [.incremental]

            for pass in passes {
                let isReplay = pass == .stampOnlyReplay
                syncLog.append("item \(Self.tag(itemID)) pass=\(Self.passName(isReplay)) start cursor=\(isReplay || storedCursor == nil ? "none" : "stored")")
                var requestCursor = isReplay ? nil : storedCursor
                var paginationStartCursor = requestCursor
                var pagesFetched = 0
                var droppedStoredCursor: String?
                var mutationRestarts = 0
                var passCompletedCleanly = false
                var hasMore = true
                var pollAttempt = 0
                var lastResponseNotReady = false
                while hasMore {
                    // Unlinked while we waited or paged (reservoir-xle review): stop quietly
                    // before touching the network, the store, or the cursor.
                    guard isStillLinked(itemID) else { lastResponseNotReady = false; break }
                    let response: PlaidSyncResponseBody
                    do {
                        response = try await syncPage(accessToken: accessToken, cursor: requestCursor, environment: environment)
                    } catch {
                        // Cancellation (task cancelled, or URLSession reporting `.cancelled`) is
                        // not a failure: stop this item quietly, no banner, no pending change.
                        if Self.isCancellation(error) {
                            syncLog.append("item \(Self.tag(itemID)) cancelled")
                            lastResponseNotReady = false
                            break
                        }
                        // Plaid reports the item's data changed mid-pagination: the documented
                        // recovery is to restart the pagination loop from the cursor it began
                        // with, not to surface an error. Replayed pages are safe (`added` for an
                        // existing row only stamps a nil account; `modified`/`removed` are
                        // idempotent). Bounded so a perpetually-mutating item still surfaces.
                        if let apiError = error as? PlaidAPIError,
                           PlaidErrorClassifier.isSyncMutationDuringPagination(errorCode: apiError.errorCode),
                           mutationRestarts < Self.maxPaginationMutationRestarts {
                            mutationRestarts += 1
                            syncLog.append("item \(Self.tag(itemID)) data changed mid-pagination, restarting (\(mutationRestarts))")
                            requestCursor = paginationStartCursor
                            passCompletedCleanly = false
                            continue
                        }
                        // The stored cursor itself is stuck: Plaid rejects it before returning a
                        // single page, so restarting from it can never succeed (seen on a real
                        // item whose cursor was persisted mid-pagination and then went stale).
                        // Drop it and re-sync that item from the beginning; `added` for rows we
                        // already hold only stamps a nil account, so this is idempotent
                        // (reservoir-0fq). Once per pass; a later failure surfaces normally.
                        if let apiError = error as? PlaidAPIError,
                           PlaidErrorClassifier.isSyncMutationDuringPagination(errorCode: apiError.errorCode),
                           !isReplay, pagesFetched == 0, paginationStartCursor != nil {
                            syncLog.append("item \(Self.tag(itemID)) stored cursor rejected, retrying from the start")
                            logger.error("stored sync cursor rejected with mutation-during-pagination; resetting item cursor")
                            cursorStore.clearCursor(for: environment, itemID: itemID)
                            droppedStoredCursor = paginationStartCursor
                            paginationStartCursor = nil
                            requestCursor = nil
                            mutationRestarts = 0
                            passCompletedCleanly = false
                            continue
                        }
                        // A decoded Plaid item-level error body (reservoir-adq.6.5) is
                        // classified distinctly from every other failure here — a genuine
                        // ITEM_LOGIN_REQUIRED sets the persistent needsAttention flag; a
                        // plain network/transport error or an unrecognized error shape
                        // (still `.exchangeError`, same as before this story) must NOT, so a
                        // flaky connection during a foreground refresh doesn't falsely trip
                        // the "needs attention" UI (see this story's UX section / Out of
                        // scope). This item's failure stops *this item's* pagination only —
                        // other linked items still get their own sync attempt.
                        if let apiError = error as? PlaidAPIError {
                            let category = PlaidErrorClassifier.classify(.itemError(errorType: apiError.errorType, errorCode: apiError.errorCode))
                            presentedError = category
                            if category == .itemLoginRequired {
                                linkedItemStore.setNeedsAttention(true, itemID: itemID)
                                refreshNeedsAttention()
                                // The flipped item no longer gates the budget.
                                refreshAccountBackfillStatus()
                            }
                        } else {
                            presentedError = PlaidErrorClassifier.classify(.exchangeError(error))
                        }
                        // A fresh start failed as well, so the cursor wasn't the culprit: put it back.
                        if let dropped = droppedStoredCursor, pagesFetched == 0 {
                            cursorStore.setCursor(dropped, for: environment, itemID: itemID)
                        }
                        presentedErrorDetail = String(describing: error)
                        syncLog.append("item \(Self.tag(itemID)) request failed: \(Self.describe(error))")
                        logger.error("sync page failed pass=\(isReplay ? "replay" : "incremental", privacy: .public): \(String(describing: error), privacy: .public)")
                        sawError = true
                        failedBackfillItemIDs.insert(itemID)
                        // "Still fetching" must not sit beside an error banner.
                        isInitialDataPending = false
                        lastResponseNotReady = false
                        break
                    }

                    // The item may have been unlinked during the network call; its response
                    // must not be written either.
                    guard isStillLinked(itemID) else { lastResponseNotReady = false; break }

                    pagesFetched += 1
                    // Merge this page's account metadata (never deleting on absence).
                    upsertAccounts(response.accounts, item: item)

                    let pageResult = processPage(
                        response,
                        manualTransactions: &manualTransactions,
                        importedByPlaidID: &importedByPlaidID,
                        rules: rules,
                        attributableGoals: attributableGoals,
                        sourceItemID: itemID,
                        stampOnly: isReplay
                    )
                    summary.added += pageResult.summary.added
                    summary.modified += pageResult.summary.modified
                    summary.removed += pageResult.summary.removed
                    summary.queuedForMerge += pageResult.summary.queuedForMerge
                    syncLog.append("item \(Self.tag(itemID)) page \(pagesFetched) pass=\(Self.passName(isReplay)) \(Self.describe(response)) handled=\(pageResult.allHandled)")
                    logger.info("sync page item=\(itemID, privacy: .private) pass=\(isReplay ? "replay" : "incremental", privacy: .public) added=\(response.added.count) modified=\(response.modified.count) removed=\(response.removed.count) accounts=\(response.accounts?.count ?? -1) hasMore=\(response.has_more) allHandled=\(pageResult.allHandled)")

                    if pageResult.allHandled {
                        // Never a nil/empty cursor, never one from a not-ready empty page
                        // (reservoir-xle) — see `PlaidSyncReadiness.cursorToPersist(from:)`.
                        // The replay's cursors are never persisted.
                        if let cursor = PlaidSyncReadiness.cursorToPersist(from: response) {
                            if !isReplay { cursorStore.setCursor(cursor, for: environment, itemID: itemID) }
                            requestCursor = cursor
                        }
                        hasMore = response.has_more
                    } else {
                        hasMore = false
                    }

                    lastResponseNotReady = pageResult.allHandled && PlaidSyncReadiness.shouldRetry(response)
                    passCompletedCleanly = pageResult.allHandled && !response.has_more && !lastResponseNotReady
                    if lastResponseNotReady, pollsUntilReady, !isReplay, pollAttempt < postLinkBackoff.count,
                       !Task.isCancelled, isStillLinked(itemID) {
                        do {
                            try await sleep(postLinkBackoff[pollAttempt])
                            pollAttempt += 1
                            hasMore = true
                        } catch {
                            // Cancelled while waiting — stop quietly, no error surfaced.
                            hasMore = false
                        }
                    }
                }
                if lastResponseNotReady { anyItemStillNotReady = true }
                if passCompletedCleanly, isStillLinked(itemID) { cleanItemIDs.insert(itemID) }

                syncLog.append("item \(Self.tag(itemID)) pass=\(Self.passName(isReplay)) end clean=\(passCompletedCleanly) pages=\(pagesFetched)")
                logger.info("sync pass ended pass=\(isReplay ? "replay" : "incremental", privacy: .public) clean=\(passCompletedCleanly) notReady=\(lastResponseNotReady) stillLinked=\(self.isStillLinked(itemID))")
                // Only a pass that finished (`has_more == false`, every page handled, not a
                // not-ready empty page) for an item that is still linked counts; anything
                // else (error, cancellation, unlink, unhandled page) stops here, leaves the
                // flag unset, and the next run starts over.
                guard passCompletedCleanly, isStillLinked(itemID) else { break }
                // The flag is set by the last pass of the item's plan: the replay when one
                // was needed, otherwise the (fresh-link or already-backfilled) incremental pass.
                if isReplay || !needsBackfillReplay {
                    backfillStore.setComplete(for: environment, itemID: itemID)
                    failedBackfillItemIDs.remove(itemID)
                }
            }
        }

        defer {
            syncLog.append("run end added=\(summary.added) modified=\(summary.modified) removed=\(summary.removed) error=\(sawError)")
        }
        // Only when every item in scope finished a clean pass: a skipped, unlinked, failed or
        // not-ready item means some data is stale, so the caption must not claim a sync.
        if !sawError, cleanItemIDs.count == items.count {
            let finished = now()
            lastSyncStore.setLastSuccessfulSync(finished)
            lastSuccessfulSync = finished
        }
        guard sawAnyAccessToken else {
            // Every linked item's keychain read failed — nothing was actually imported
            // this run. `needsAttention` was already resynced by `refreshNeedsAttention()`
            // above; no summary to publish.
            return
        }

        // A failed run cleared the flag when it presented its error (above); an ordinary
        // run while a post-link poll is active leaves it to the poll, which owns the
        // not-ready state of the item it is waiting on.
        if !sawError, pollsUntilReady || initialImportItemID == nil { isInitialDataPending = anyItemStillNotReady }
        lastImportSummary = summary
    }

    /// Last four characters of an item ID: enough to tell items apart in the log without
    /// writing the full identifier.
    private static func passName(_ isReplay: Bool) -> String { isReplay ? "replay" : "incremental" }

    private static func tag(_ itemID: String) -> String { "…" + itemID.suffix(4) }

    /// Counts, pending counts and the newest `added` date for one page. No names or amounts.
    private static func describe(_ response: PlaidSyncResponseBody) -> String {
        let addedPending = response.added.filter { $0.pending == true }.count
        let modifiedPending = response.modified.filter { $0.pending == true }.count
        let newest = response.added.map(\.date).max() ?? "-"
        return "added=\(response.added.count)(pending \(addedPending)) modified=\(response.modified.count)(pending \(modifiedPending)) "
            + "removed=\(response.removed.count) newestAdded=\(newest) hasMore=\(response.has_more) "
            + "status=\(response.transactions_update_status ?? "-") cursor=\(response.next_cursor.map { $0.isEmpty ? "empty" : "returned" } ?? "absent")"
    }

    private static func describe(_ error: Error) -> String {
        if let api = error as? PlaidAPIError { return "plaid \(api.errorType ?? "-")/\(api.errorCode ?? "-")" }
        if let url = error as? URLError { return "network \(url.code.rawValue)" }
        return String(describing: type(of: error))
    }

    private func upsertAccounts(_ accounts: [PlaidAccount]?, item: LinkedItem) {
        guard let accounts, !accounts.isEmpty else { return }
        linkedAccountStore.upsert(accounts.map {
            LinkedAccount($0, itemID: item.itemID, institutionName: item.institutionName)
        })
    }

    private func isStillLinked(_ itemID: String) -> Bool {
        linkedItemStore.loadAll().contains { $0.itemID == itemID }
    }

    /// True for the ways a cancelled import surfaces: structured-concurrency cancellation,
    /// a cancelled task, or `URLSession` reporting `URLError.cancelled`.
    static func isCancellation(_ error: Error) -> Bool {
        Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    /// Resolves the current `pendingMergeDecision` (the queue's head). Synchronous — no
    /// network call needed, only local persistence — so the next pending decision (if
    /// any) is picked up reactively by the view's binding to `pendingMergeDecision`.
    func resolveMergeDecision(_ choice: MergeChoice) {
        guard !mergeQueue.isEmpty else { return }
        let decision = mergeQueue.removeFirst()

        switch choice {
        case .merge:
            applyMergeDecision(decision)
        case .keepBoth:
            applyKeepBothDecision(decision)
        }
    }

    // MARK: - Page processing

    /// One pass of an item's sync loop: the ordinary incremental sync, or the stamp-only
    /// replay that backfills `plaidAccountID` (see `performImport`).
    private enum SyncPass { case incremental, stampOnlyReplay }

    private struct PageResult {
        var summary = ImportSummary()
        var allHandled = true
    }

    private func processPage(
        _ response: PlaidSyncResponseBody,
        manualTransactions: inout [SpendTransaction],
        importedByPlaidID: inout [String: SpendTransaction],
        rules: [MerchantRule],
        attributableGoals: [SavingsGoal],
        sourceItemID: String,
        stampOnly: Bool = false
    ) -> PageResult {
        var result = PageResult()

        // A concurrent run (ordinary sync vs. post-link poll, other item) may have queued a
        // decision for a manual row since this run fetched its candidate pool at start;
        // re-exclude those so one manual row is never offered for merge twice.
        if !mergeQueue.isEmpty {
            let queuedManualIDs = Set(mergeQueue.map(\.manualTransaction.persistentModelID))
            manualTransactions.removeAll { queuedManualIDs.contains($0.persistentModelID) }
        }

        var rowStamps: [(row: SpendTransaction, accountID: String)] = []
        var pendingFixes: [RowRefresh] = []
        var queuedStamps: [(plaidTransactionID: String, accountID: String)] = []

        for raw in response.added {
            guard let mapped = PlaidTransactionMapper.map(raw) else { continue }

            // SAFE REPLAY (reservoir-j8t): an `added` entry for a transaction we already
            // hold (the account backfill's stamp-only replay, and a pagination restart that
            // re-delivers pages) must change nothing except stamping a
            // nil `plaidAccountID`. Handled BEFORE dedup matching so a replay can never
            // queue a merge prompt, and before any `insert` so `@Attribute(.unique)`'s
            // upsert-on-conflict can never silently replace a row's overrides, goal link
            // or merge state.
            if let existing = importedByPlaidID[mapped.plaidTransactionID] {
                if existing.plaidAccountID == nil, let accountID = mapped.accountID {
                    rowStamps.append((existing, accountID))
                }
                // Rows imported before `isPending` existed read as not pending; the one-time
                // replay (and any redelivered page) refreshes the flag from Plaid (reservoir-z4p).
                // Same for the Plaid category (reservoir-27a).
                if existing.isPending != mapped.isPending
                    || existing.category != mapped.category || existing.categoryDetailed != mapped.categoryDetailed {
                    pendingFixes.append(RowRefresh(row: existing, mapped: mapped))
                }
                continue
            }
            if let queuedIndex = mergeQueue.firstIndex(where: { $0.id == mapped.plaidTransactionID }) {
                if let accountID = mapped.accountID, mergeQueue[queuedIndex].incoming.accountID == nil {
                    queuedStamps.append((mapped.plaidTransactionID, accountID))
                }
                continue
            }

            // A posted transaction that replaces a pending one we hold (reservoir-z4p): update
            // that row in place (new Plaid ID, Plaid's amount/date/merchant/account,
            // `isPending` off) so the user's type, goal and merge state survive, rather
            // than adding a new row and letting `removed` delete the old one. The later
            // `removed` entry for the pending ID finds no row and is a no-op. (If Plaid
            // delivers `removed` on an earlier page than this `added`, the pending row is
            // already gone and this falls through to an ordinary insert.)
            if !stampOnly, let pendingID = mapped.pendingTransactionID, !mapped.isPending,
               let pendingRow = importedByPlaidID[pendingID] {
                let original = SnapshotForRollback(pendingRow)
                let failureMessage = PersistenceSaveHelper.saveOrRollback(
                    modelContext: modelContext,
                    mutate: { Self.applyPosted(pendingRow, mapped: mapped, rules: rules) },
                    rollback: { original.restore(to: pendingRow) },
                    logger: logger
                )
                if let failureMessage {
                    logger.error("Failed to update pending transaction in place \(pendingID, privacy: .public): \(failureMessage, privacy: .public)")
                    result.allHandled = false
                } else {
                    importedByPlaidID.removeValue(forKey: pendingID)
                    importedByPlaidID[mapped.plaidTransactionID] = pendingRow
                    result.summary.modified += 1
                }
                continue
            }
            // Stamp-only replay: a transaction with no local row (the user deleted it, it
            // was a credit or otherwise never imported, or it is genuinely new — the
            // incremental pass owns new rows) is skipped, never inserted or queued.
            if stampOnly { continue }

            if let match = TransactionDedupMatcher.findMatch(for: mapped, existingManualTransactions: manualTransactions) {
                // Persist the decision (review findings 2+5) so it survives process
                // death and can't be independently re-queued by a later sync run — see
                // `SchemaV5`'s doc comment. Only append to the in-memory `mergeQueue`
                // (and remove `match` from this run's remaining candidates) once the
                // persisted row actually saved; a save failure here is handled the same
                // way a save failure elsewhere in this loop is — logged, counted as
                // unhandled so the page's cursor doesn't advance, retried next sync.
                let record = PendingTransactionMerge(
                    plaidTransactionID: mapped.plaidTransactionID,
                    incomingAmount: mapped.amount,
                    incomingDate: mapped.date,
                    incomingMerchantName: mapped.merchantName,
                    manualTransaction: match,
                    plaidItemID: sourceItemID,
                    plaidAccountID: mapped.accountID,
                    incomingCategory: mapped.category,
                    incomingCategoryDetailed: mapped.categoryDetailed
                )
                let failureMessage = PersistenceSaveHelper.saveOrRollback(
                    modelContext: modelContext,
                    mutate: { modelContext.insert(record) },
                    rollback: { modelContext.delete(record) },
                    logger: logger
                )
                if let failureMessage {
                    logger.error("Failed to queue merge decision for \(mapped.plaidTransactionID, privacy: .public): \(failureMessage, privacy: .public)")
                    result.allHandled = false
                } else {
                    mergeQueue.append(PendingMergeDecision(id: mapped.plaidTransactionID, manualTransaction: match, incoming: mapped))
                    // Remove the matched manual transaction from further matching this
                    // run — a manual entry should be offered for merge against at most
                    // one incoming transaction per import.
                    manualTransactions.removeAll { $0.persistentModelID == match.persistentModelID }
                    result.summary.queuedForMerge += 1
                }
                continue
            }

            let newTransaction = buildNewImportedTransaction(from: mapped, rules: rules, attributableGoals: attributableGoals, sourceItemID: sourceItemID)
            let failureMessage = PersistenceSaveHelper.saveOrRollback(
                modelContext: modelContext,
                mutate: { modelContext.insert(newTransaction) },
                rollback: { modelContext.delete(newTransaction) },
                logger: logger
            )
            if let failureMessage {
                logger.error("Failed to save imported transaction \(mapped.plaidTransactionID, privacy: .public): \(failureMessage, privacy: .public)")
                result.allHandled = false
            } else {
                importedByPlaidID[mapped.plaidTransactionID] = newTransaction
                result.summary.added += 1
            }
        }

        if !rowStamps.isEmpty || !queuedStamps.isEmpty || !pendingFixes.isEmpty {
            if !applyAccountStamps(rowStamps, queuedStamps, pendingFixes) { result.allHandled = false }
        }

        // A replay page from a nil cursor is a snapshot of `added` only, and its
        // `modified`/`removed` (normally empty) describe history the incremental pass has
        // already applied, so they are ignored here.
        guard !stampOnly else { return result }

        for raw in response.modified {
            // A queued-not-saved decision is a frozen snapshot that was never added to
            // `importedByPlaidID`, so the checks below it would silently miss a later
            // `modified` event for the same `transaction_id` (review finding 3) — check
            // `mergeQueue` first. A non-positive new amount (e.g. reclassified as a
            // refund) means this is no longer a live duplicate to resolve — the pending
            // decision is dropped rather than left pointing at stale/invalid Plaid data
            // (UX call: the merge prompt simply disappears, same as if it had never
            // matched; the manual transaction is left untouched and becomes eligible
            // for matching again on a future sync). Otherwise, the queued snapshot's
            // data is refreshed so a later "Merge" resolution uses current data.
            if let queuedIndex = mergeQueue.firstIndex(where: { $0.id == raw.transaction_id }) {
                if let mapped = PlaidTransactionMapper.map(raw) {
                    if updateQueuedDecision(at: queuedIndex, with: mapped) {
                        result.summary.modified += 1
                    } else {
                        result.allHandled = false
                    }
                } else {
                    if removeQueuedDecision(at: queuedIndex) {
                        result.summary.removed += 1
                    } else {
                        result.allHandled = false
                    }
                }
                continue
            }

            // A `modified` event whose new amount is non-positive (review finding 4)
            // maps to `nil` via `PlaidTransactionMapper.map` before `raw.transaction_id`
            // is ever looked up — checking `mapped == nil` alone can't distinguish that
            // from a malformed date, so this checks `raw.amount` directly and, only for
            // the non-positive-amount case, applies the same delete-or-revert handling
            // as a genuine `removed` event: the existing row's stale (pre-refund) amount
            // must not be left in place forever.
            if raw.amount <= 0 {
                if let existing = importedByPlaidID[raw.transaction_id] {
                    let failureMessage = deleteOrRevertExisting(existing)
                    if let failureMessage {
                        logger.error("Failed to apply non-positive modified transaction \(raw.transaction_id, privacy: .public): \(failureMessage, privacy: .public)")
                        result.allHandled = false
                    } else {
                        importedByPlaidID.removeValue(forKey: raw.transaction_id)
                        result.summary.removed += 1
                    }
                }
                continue
            }

            guard let mapped = PlaidTransactionMapper.map(raw) else { continue }
            guard let existing = importedByPlaidID[mapped.plaidTransactionID] else {
                // Nothing locally to update (e.g. it was a credit we never imported, or
                // predates this app's import history) — no-op, still handled.
                continue
            }

            let original = SnapshotForRollback(existing)
            let failureMessage = PersistenceSaveHelper.saveOrRollback(
                modelContext: modelContext,
                mutate: { Self.applyModified(existing, mapped: mapped, rules: rules) },
                rollback: { original.restore(to: existing) },
                logger: logger
            )
            if let failureMessage {
                logger.error("Failed to apply modified transaction \(mapped.plaidTransactionID, privacy: .public): \(failureMessage, privacy: .public)")
                result.allHandled = false
            } else {
                result.summary.modified += 1
            }
        }

        for raw in response.removed {
            // Same reasoning as the `modified` loop above (review finding 3): a
            // queued-not-saved decision is invisible to `importedByPlaidID`, so a
            // `removed` event for it must be checked against `mergeQueue` directly, or
            // the decision would be left pointing at a since-voided Plaid transaction.
            if let queuedIndex = mergeQueue.firstIndex(where: { $0.id == raw.transaction_id }) {
                if removeQueuedDecision(at: queuedIndex) {
                    result.summary.removed += 1
                } else {
                    result.allHandled = false
                }
                continue
            }

            guard let existing = importedByPlaidID[raw.transaction_id] else {
                continue
            }

            let failureMessage = deleteOrRevertExisting(existing)
            if let failureMessage {
                logger.error("Failed to apply removed transaction \(raw.transaction_id, privacy: .public): \(failureMessage, privacy: .public)")
                result.allHandled = false
            } else {
                importedByPlaidID.removeValue(forKey: raw.transaction_id)
                result.summary.removed += 1
            }
        }

        return result
    }

    /// Writes the account stamps gathered by `processPage`'s safe-replay branch in one
    /// save: only `plaidAccountID` on rows/records where it is still nil, and the
    /// matching in-memory queued decision's `incoming` so a later "Merge" carries it.
    /// Returns `false` (and rolls back) on a save failure.
    private func applyAccountStamps(
        _ rowStamps: [(row: SpendTransaction, accountID: String)],
        _ queuedStamps: [(plaidTransactionID: String, accountID: String)],
        _ pendingFixes: [RowRefresh] = []
    ) -> Bool {
        let originalRefresh = pendingFixes.map { RowRefresh.Original($0.row) }
        let records: [(record: PendingTransactionMerge, accountID: String)] = queuedStamps.compactMap { stamp in
            fetchPendingMerge(plaidTransactionID: stamp.plaidTransactionID).map { ($0, stamp.accountID) }
        }
        let failureMessage = PersistenceSaveHelper.saveOrRollback(
            modelContext: modelContext,
            mutate: {
                for stamp in rowStamps where stamp.row.plaidAccountID == nil { stamp.row.plaidAccountID = stamp.accountID }
                for fix in pendingFixes { fix.apply() }
                for stamp in records where stamp.record.plaidAccountID == nil { stamp.record.plaidAccountID = stamp.accountID }
            },
            rollback: {
                for stamp in rowStamps where stamp.row.plaidAccountID == stamp.accountID { stamp.row.plaidAccountID = nil }
                for (fix, original) in zip(pendingFixes, originalRefresh) { original.restore(to: fix.row) }
                for stamp in records where stamp.record.plaidAccountID == stamp.accountID { stamp.record.plaidAccountID = nil }
            },
            logger: logger
        )
        if let failureMessage {
            logger.error("Failed to stamp plaidAccountID: \(failureMessage, privacy: .public)")
            return false
        }
        for stamp in queuedStamps {
            guard let index = mergeQueue.firstIndex(where: { $0.id == stamp.plaidTransactionID }) else { continue }
            let decision = mergeQueue[index]
            mergeQueue[index] = PendingMergeDecision(
                id: decision.id,
                manualTransaction: decision.manualTransaction,
                incoming: decision.incoming.withAccountID(stamp.accountID)
            )
        }
        return true
    }

    /// Shared by the `removed` loop and the `modified` loop's non-positive-amount path
    /// (review finding 4) — both need to either hard-delete a pure import or revert a
    /// merge-derived row back to `.manual`, identically (STANDARDS §3, no near-duplicate
    /// logic).
    private func deleteOrRevertExisting(_ existing: SpendTransaction) -> String? {
        if existing.wasMergedFromManual {
            let original = SnapshotForRollback(existing)
            return PersistenceSaveHelper.saveOrRollback(
                modelContext: modelContext,
                mutate: {
                    existing.entryMethod = .manual
                    existing.plaidTransactionID = nil
                    existing.plaidAccountID = nil
                    existing.wasMergedFromManual = false
                },
                rollback: { original.restore(to: existing) },
                logger: logger
            )
        } else {
            return PersistenceSaveHelper.deleteWithRollback(existing, modelContext: modelContext, logger: logger)
        }
    }

    /// Refreshes a still-queued decision's persisted snapshot with newer Plaid data
    /// (review finding 3). Returns `false` on a persistence failure (logged; caller
    /// marks the page unhandled so it's retried), `true` on success — mirrors every
    /// other `Bool`-via-`failureMessage` handling pattern in this file.
    private func updateQueuedDecision(at index: Int, with mapped: MappedPlaidTransaction) -> Bool {
        let decision = mergeQueue[index]
        guard let record = fetchPendingMerge(plaidTransactionID: decision.id) else {
            // Persisted row is missing (shouldn't happen outside test doubles/manual DB
            // surgery) — nothing durable to update; drop the stale in-memory entry too.
            mergeQueue.remove(at: index)
            return true
        }

        let originalAmount = record.incomingAmount
        let originalDate = record.incomingDate
        let originalMerchantName = record.incomingMerchantName
        let originalAccountID = record.plaidAccountID
        let failureMessage = PersistenceSaveHelper.saveOrRollback(
            modelContext: modelContext,
            mutate: {
                record.incomingAmount = mapped.amount
                record.incomingDate = mapped.date
                record.incomingMerchantName = mapped.merchantName
                if let accountID = mapped.accountID { record.plaidAccountID = accountID }
            },
            rollback: {
                record.plaidAccountID = originalAccountID
                record.incomingAmount = originalAmount
                record.incomingDate = originalDate
                record.incomingMerchantName = originalMerchantName
            },
            logger: logger
        )
        if let failureMessage {
            logger.error("Failed to update queued merge decision \(decision.id, privacy: .public): \(failureMessage, privacy: .public)")
            return false
        }
        mergeQueue[index] = PendingMergeDecision(id: decision.id, manualTransaction: decision.manualTransaction, incoming: mapped)
        return true
    }

    /// Deletes a still-queued decision's persisted row and its in-memory mirror (review
    /// finding 3) — used when a `modified` (non-positive amount) or `removed` event
    /// reports that the incoming side of a pending decision is no longer live. Returns
    /// `false` on a persistence failure (logged; caller marks the page unhandled).
    private func removeQueuedDecision(at index: Int) -> Bool {
        let decision = mergeQueue[index]
        guard let record = fetchPendingMerge(plaidTransactionID: decision.id) else {
            mergeQueue.remove(at: index)
            return true
        }

        let failureMessage = PersistenceSaveHelper.deleteWithRollback(record, modelContext: modelContext, logger: logger)
        if let failureMessage {
            logger.error("Failed to clear queued merge decision \(decision.id, privacy: .public): \(failureMessage, privacy: .public)")
            return false
        }
        mergeQueue.remove(at: index)
        return true
    }

    /// Captures the fields `applyModified`/the `removed`-revert path mutate, so a failed
    /// save can be rolled back to exactly what was there before — `SpendTransaction` has
    /// no `.nullify`-relationship rollback caveat here (see `SchemaV4`'s migration doc
    /// comment), so a plain field snapshot/restore is sufficient.
    private struct SnapshotForRollback {
        let amount: Decimal
        let date: Date
        let merchantName: String
        let type: TransactionType
        let entryMethod: EntryMethod
        let plaidTransactionID: String?
        let plaidAccountID: String?
        let wasMergedFromManual: Bool
        let isPending: Bool
        let category: String?
        let categoryDetailed: String?

        init(_ transaction: SpendTransaction) {
            amount = transaction.amount
            date = transaction.date
            merchantName = transaction.merchantName
            type = transaction.type
            entryMethod = transaction.entryMethod
            plaidTransactionID = transaction.plaidTransactionID
            plaidAccountID = transaction.plaidAccountID
            wasMergedFromManual = transaction.wasMergedFromManual
            isPending = transaction.isPending
            category = transaction.category
            categoryDetailed = transaction.categoryDetailed
        }

        func restore(to transaction: SpendTransaction) {
            transaction.amount = amount
            transaction.date = date
            transaction.merchantName = merchantName
            transaction.type = type
            transaction.entryMethod = entryMethod
            transaction.plaidTransactionID = plaidTransactionID
            transaction.plaidAccountID = plaidAccountID
            transaction.wasMergedFromManual = wasMergedFromManual
            transaction.isPending = isPending
            transaction.category = category
            transaction.categoryDetailed = categoryDetailed
        }
    }

    /// A replayed row's refresh from Plaid: the fields Plaid owns that older rows lack
    /// (`isPending`, reservoir-z4p; the category pair, reservoir-27a).
    private struct RowRefresh {
        let row: SpendTransaction
        let isPending: Bool
        let category: String?
        let categoryDetailed: String?

        init(row: SpendTransaction, mapped: MappedPlaidTransaction) {
            self.row = row
            isPending = mapped.isPending
            category = mapped.category
            categoryDetailed = mapped.categoryDetailed
        }

        func apply() {
            row.isPending = isPending
            row.category = category
            row.categoryDetailed = categoryDetailed
        }

        struct Original {
            let isPending: Bool
            let category: String?
            let categoryDetailed: String?

            init(_ row: SpendTransaction) {
                isPending = row.isPending
                category = row.category
                categoryDetailed = row.categoryDetailed
            }

            func restore(to row: SpendTransaction) {
                row.isPending = isPending
                row.category = category
                row.categoryDetailed = categoryDetailed
            }
        }
    }

    /// `modified` upsert: Plaid wins on amount/date/merchantName (same as the Merge
    /// resolution path); `type` is re-derived via `MerchantMatcher` only when the
    /// transaction hasn't been manually overridden — an explicit user choice must never
    /// be silently clobbered by an upstream Plaid edit. `savingsGoal` is left untouched.
    /// A pending row's posted replacement (reservoir-z4p): `applyModified` plus the new Plaid ID.
    private static func applyPosted(_ existing: SpendTransaction, mapped: MappedPlaidTransaction, rules: [MerchantRule]) {
        existing.plaidTransactionID = mapped.plaidTransactionID
        applyModified(existing, mapped: mapped, rules: rules)
    }

    private static func applyModified(_ existing: SpendTransaction, mapped: MappedPlaidTransaction, rules: [MerchantRule]) {
        existing.amount = mapped.amount
        existing.date = mapped.date
        existing.merchantName = mapped.merchantName
        existing.isPending = mapped.isPending
        existing.category = mapped.category
        existing.categoryDetailed = mapped.categoryDetailed
        // Stamp (or refresh) the account when Plaid supplies one (reservoir-j8t).
        if let accountID = mapped.accountID { existing.plaidAccountID = accountID }
        if !existing.isManualOverride {
            existing.type = MerchantMatcher.match(rules: rules, merchantName: mapped.merchantName) ?? .variable
        }
    }

    // MARK: - Merge-decision resolution

    /// Both resolution paths below fold the persisted `PendingTransactionMerge` row's
    /// deletion into the same `saveOrRollback` transaction as the rest of the
    /// resolution's mutation — not a separate save afterward — so a failure can't leave
    /// the manual transaction merged/a new row inserted while the persisted decision
    /// record is still sitting there (which would resurrect the resolved decision the
    /// next time `hydrateMergeQueue()` runs). `resolveMergeDecision` has already removed
    /// `decision` from the in-memory `mergeQueue` before either of these run; on failure
    /// the persisted row is rolled back (re-inserted), so it's picked back up by the
    /// next `hydrateMergeQueue()` call rather than silently lost.
    private func applyMergeDecision(_ decision: PendingMergeDecision) {
        let original = SnapshotForRollback(decision.manualTransaction)
        let record = fetchPendingMerge(plaidTransactionID: decision.id)
        let failureMessage = PersistenceSaveHelper.saveOrRollback(
            modelContext: modelContext,
            mutate: {
                TransactionDedupMatcher.applyMerge(to: decision.manualTransaction, incoming: decision.incoming)
                if let record { modelContext.delete(record) }
            },
            rollback: {
                original.restore(to: decision.manualTransaction)
                if let record { modelContext.insert(record) }
            },
            logger: logger
        )
        if let failureMessage {
            logger.error("Failed to apply merge for \(decision.incoming.plaidTransactionID, privacy: .public): \(failureMessage, privacy: .public)")
        }
    }

    private func applyKeepBothDecision(_ decision: PendingMergeDecision) {
        let rules = fetchRules()
        let attributableGoals = fetchAttributableGoals()
        // The persisted `PendingTransactionMerge` row (reservoir-loc.2, `SchemaV7`) is
        // the only durable record of which linked item the incoming transaction came
        // from — `PendingMergeDecision` (the in-memory mirror) carries no item ID of its
        // own, so this is read back off the record rather than threaded through
        // `resolveMergeDecision`'s call site.
        let record = fetchPendingMerge(plaidTransactionID: decision.id)
        let newTransaction = buildNewImportedTransaction(
            from: decision.incoming,
            rules: rules,
            attributableGoals: attributableGoals,
            sourceItemID: record?.plaidItemID,
            sourceAccountID: record?.plaidAccountID ?? decision.incoming.accountID
        )
        let failureMessage = PersistenceSaveHelper.saveOrRollback(
            modelContext: modelContext,
            mutate: {
                modelContext.insert(newTransaction)
                if let record { modelContext.delete(record) }
            },
            rollback: {
                modelContext.delete(newTransaction)
                if let record { modelContext.insert(record) }
            },
            logger: logger
        )
        if let failureMessage {
            logger.error("Failed to save keep-both transaction \(decision.incoming.plaidTransactionID, privacy: .public): \(failureMessage, privacy: .public)")
        }
    }

    // MARK: - Construction

    /// Shared by the no-dedup-match `added` path and the "Keep both" resolution path —
    /// both build an identical new `SpendTransaction` from a `MappedPlaidTransaction`,
    /// so this is the one place that construction happens (per STANDARDS §3, no
    /// near-duplicate constructors).
    ///
    /// `sourceItemID` (reservoir-loc.1) is stamped directly onto `SpendTransaction
    /// .plaidItemID` and (reservoir-loc.2) also drives goal attribution: rather than
    /// `TransactionEntryValidator.goalAttributionRequirement(activeGoals:)`'s
    /// goal-count-driven auto-select/no-op/explicit-choice policy (still the manual-entry
    /// picker's behavior, unchanged), an imported transaction attributes to whichever
    /// goal `GoalAccountAssociationService` reports as associated with `sourceItemID` —
    /// regardless of how many other goals exist. A transaction from an item with no
    /// associated goal, or with no `sourceItemID` at all (the "Keep both" path, when the
    /// originating `PendingTransactionMerge` predates `SchemaV7`), stays unattributed.
    /// `attributableGoals` is `activeGoals + completedUndismissedGoals` — a goal that just
    /// completed but hasn't been dismissed yet must still be a valid attribution target
    /// for a transaction landing today, same as manual entry already treats it via
    /// `TodayScreenCalculator.spentToday`.
    private func buildNewImportedTransaction(
        from mapped: MappedPlaidTransaction,
        rules: [MerchantRule],
        attributableGoals: [SavingsGoal],
        sourceItemID: String? = nil,
        sourceAccountID: String? = nil
    ) -> SpendTransaction {
        let type = MerchantMatcher.match(rules: rules, merchantName: mapped.merchantName) ?? .variable
        let goal = sourceItemID.flatMap { GoalAccountAssociationService.associatedGoal(for: $0, in: attributableGoals) }

        return SpendTransaction(
            amount: mapped.amount,
            date: mapped.date,
            merchantName: mapped.merchantName,
            type: type,
            entryMethod: .imported,
            plaidTransactionID: mapped.plaidTransactionID,
            plaidItemID: sourceItemID,
            plaidAccountID: sourceAccountID ?? mapped.accountID,
            isManualOverride: false,
            savingsGoal: goal,
            isPending: mapped.isPending,
            category: mapped.category,
            categoryDetailed: mapped.categoryDetailed
        )
    }

    // MARK: - Merge-queue persistence (review findings 2+5 — see `SchemaV5`'s doc comment)

    /// Rebuilds `mergeQueue` from every persisted `PendingTransactionMerge` row. Called
    /// at `init` (so a relaunch immediately surfaces any decision left unresolved from a
    /// prior session, without waiting on a network call) and at the start of every
    /// `runImport()` (so a second, independent sync run sees decisions queued since this
    /// instance was constructed). A row whose `manualTransaction` relationship has gone
    /// nil (the referenced `SpendTransaction` was deleted out from under it — not
    /// expected in normal flow, no UI deletes a manual transaction with an unresolved
    /// merge prompt) is dropped as orphaned rather than surfaced as an unresolvable
    /// decision.
    private func hydrateMergeQueue() {
        let persisted = (try? modelContext.fetch(FetchDescriptor<PendingTransactionMerge>())) ?? []
        mergeQueue = persisted.compactMap { record in
            guard let manual = record.manualTransaction else { return nil }
            let incoming = MappedPlaidTransaction(
                plaidTransactionID: record.plaidTransactionID,
                amount: record.incomingAmount,
                date: record.incomingDate,
                merchantName: record.incomingMerchantName,
                accountID: record.plaidAccountID,
                category: record.incomingCategory,
                categoryDetailed: record.incomingCategoryDetailed
            )
            return PendingMergeDecision(id: record.plaidTransactionID, manualTransaction: manual, incoming: incoming)
        }
    }

    // MARK: - Unlink cleanup (reservoir-wo1)

    /// Local-data cleanup for an unlinked item. Always discards that item's queued merge
    /// decisions (they reference an incoming Plaid transaction that can never be resolved
    /// once the item is gone); when `deleteTransactions` is `true`, also deletes the item's
    /// imported `SpendTransaction` rows so a relink starts fresh instead of duplicating
    /// kept rows (relinking mints a new Plaid item_id and restarts the sync cursor).
    ///
    /// Scoping: only rows with `plaidItemID == itemID`, `entryMethod == .imported`, and
    /// `wasMergedFromManual == false`. A manual entry the user merged with an import
    /// (`TransactionDedupMatcher.applyMerge`) flips to `.imported` but is user-authored,
    /// so it is always kept. Goal totals are derived from `SavingsGoal.transactions`
    /// (inverse relationship, nullify rule) rather than stored, so deleting rows keeps
    /// them consistent; the goal link is restored on rollback. All of it is one
    /// `saveOrRollback`. Returns `nil` on success or a user-facing failure message.
    func removeLocalData(forItemID itemID: String, deleteTransactions: Bool) -> String? {
        let records = fetchPendingMerges().filter { $0.plaidItemID == itemID }
        let doomed: [SpendTransaction] = deleteTransactions
            ? fetchAllTransactions().filter { $0.plaidItemID == itemID && Self.isPureImported($0) }
            : []
        return deleteLocalData(
            records: records,
            doomed: doomed,
            failureMessage: "The account's data couldn't be removed. Please try again."
        )
    }

    // MARK: - Orphaned-data cleanup (reservoir-xxm)

    /// What `removeOrphanedLocalData()` would remove right now. `isEmpty` backs Settings'
    /// hide-when-nothing-to-do convention.
    struct OrphanedDataSummary: Equatable {
        var transactionCount = 0
        var pendingMergeCount = 0
        var cursorCount = 0
        var isEmpty: Bool { transactionCount == 0 && pendingMergeCount == 0 && cursorCount == 0 }
    }

    /// True while any sync (ordinary or post-link) is running; orphan cleanup must not
    /// race it. Reading the observable properties also lets Settings react to changes.
    var isSyncActive: Bool {
        isImporting || initialImportItemID != nil || !inFlightItemIDs.isEmpty
    }

    /// Everything tied to an item that is no longer linked (`linkedItemStore.loadAll()`).
    ///
    /// **Legacy rows with a nil/empty `plaidItemID` are deliberately left alone** (rows
    /// and pending merges alike): without an item ID there is no way to tell they belong
    /// to an unlinked account rather than one that is linked today, and deleting a linked
    /// account's data is worse than leaving a few stale rows. They are only removed by
    /// deleting the rows individually.
    private func orphanedTargets() -> (records: [PendingTransactionMerge], doomed: [SpendTransaction], cursors: [(environment: PlaidEnvironment, itemID: String)]) {
        let linkedIDs = Set(linkedItemStore.loadAll().map(\.itemID))
        func isOrphanedID(_ id: String?) -> Bool {
            guard let id, !id.isEmpty else { return false }
            return !linkedIDs.contains(id)
        }
        return (
            fetchPendingMerges().filter { isOrphanedID($0.plaidItemID) },
            fetchAllTransactions().filter { isOrphanedID($0.plaidItemID) && Self.isPureImported($0) },
            cursorStore.storedEntries().filter { isOrphanedID($0.itemID) }
        )
    }

    func orphanedDataSummary() -> OrphanedDataSummary {
        let targets = orphanedTargets()
        return OrphanedDataSummary(
            transactionCount: targets.doomed.count,
            pendingMergeCount: targets.records.count,
            cursorCount: targets.cursors.count
        )
    }

    /// Deletes imported transactions (same scoping as `removeLocalData`), discards queued
    /// merges, and clears sync cursors, account-backfill flags and cached accounts for
    /// every item that is not currently linked. One `saveOrRollback`; the cursor, flag and
    /// account cleanup (not transactional) happens only after it succeeds.
    /// No-ops with a message while a sync is running. Returns `nil` on success.
    func removeOrphanedLocalData() -> String? {
        guard !isSyncActive else {
            return "An import is in progress. Try again when it finishes."
        }
        let targets = orphanedTargets()
        let failure = deleteLocalData(
            records: targets.records,
            doomed: targets.doomed,
            failureMessage: "The transactions couldn't be removed. Please try again."
        )
        if failure == nil {
            for entry in targets.cursors {
                cursorStore.clearCursor(for: entry.environment, itemID: entry.itemID)
                backfillStore.clear(for: entry.environment, itemID: entry.itemID)
                linkedAccountStore.removeAll(itemID: entry.itemID)
            }
        }
        return failure
    }

    /// Imported by Plaid and not user-authored: a manual entry merged with an import
    /// (`TransactionDedupMatcher.applyMerge`) flips to `.imported` but is always kept.
    private static func isPureImported(_ transaction: SpendTransaction) -> Bool {
        transaction.entryMethod == .imported && !transaction.wasMergedFromManual
    }

    /// Shared single-save delete for `removeLocalData` and `removeOrphanedLocalData`:
    /// rollback re-inserts the rows and their goal links; on success the in-memory
    /// `mergeQueue` is pruned to match.
    private func deleteLocalData(records: [PendingTransactionMerge], doomed: [SpendTransaction], failureMessage: String) -> String? {
        let goalLinks = doomed.map { ($0, $0.savingsGoal) }

        let failure = PersistenceSaveHelper.saveOrRollback(
            modelContext: modelContext,
            mutate: {
                for record in records { modelContext.delete(record) }
                for transaction in doomed { modelContext.delete(transaction) }
            },
            rollback: {
                for record in records { modelContext.insert(record) }
                for (transaction, goal) in goalLinks {
                    modelContext.insert(transaction)
                    transaction.savingsGoal = goal
                }
            },
            logger: logger,
            failureMessage: failureMessage
        )
        if failure == nil {
            let removedIDs = Set(records.map(\.plaidTransactionID))
            mergeQueue.removeAll { removedIDs.contains($0.id) }
        }
        return failure
    }

    private func fetchPendingMerges() -> [PendingTransactionMerge] {
        (try? modelContext.fetch(FetchDescriptor<PendingTransactionMerge>())) ?? []
    }

    private func fetchPendingMerge(plaidTransactionID: String) -> PendingTransactionMerge? {
        var descriptor = FetchDescriptor<PendingTransactionMerge>(
            predicate: #Predicate { $0.plaidTransactionID == plaidTransactionID }
        )
        descriptor.fetchLimit = 1
        return (try? modelContext.fetch(descriptor))?.first
    }

    // MARK: - Fetches (this service owns its own reads — see type doc comment)

    /// Fetches every `SpendTransaction` and filters in Swift rather than via a
    /// `#Predicate` on `entryMethod`/`plaidTransactionID` — this app's transaction
    /// volume is personal-scale, and every existing fetch site (`MerchantRuleEntryView`
    /// being the sole `#Predicate` precedent) only ever predicates on plain `String`
    /// properties, not this model's `Codable` enum or optional-comparison fields, so
    /// filtering in-memory avoids relying on unproven predicate-macro behavior for
    /// those shapes.
    private func fetchAllTransactions() -> [SpendTransaction] {
        (try? modelContext.fetch(FetchDescriptor<SpendTransaction>())) ?? []
    }

    private func fetchManualTransactions() -> [SpendTransaction] {
        fetchAllTransactions().filter { $0.entryMethod == .manual }
    }

    private func fetchImportedIndex() -> [String: SpendTransaction] {
        var index: [String: SpendTransaction] = [:]
        for transaction in fetchAllTransactions() {
            if let id = transaction.plaidTransactionID {
                index[id] = transaction
            }
        }
        return index
    }

    private func fetchRules() -> [MerchantRule] {
        (try? modelContext.fetch(FetchDescriptor<MerchantRule>())) ?? []
    }

    /// Active goals plus completed-but-undismissed ones (reservoir-loc.2) — a goal whose
    /// `targetDate` has just passed but whose completion banner the user hasn't dismissed
    /// yet is still a valid attribution target for a transaction landing today, same
    /// lifecycle window `TodayScreenCalculator.spentToday` already treats as "current".
    /// The single fetch shared by both `runImport()`'s per-item loop and
    /// `applyKeepBothDecision` — one source of "which goals can an import attribute to
    /// right now", not two independently-derived lists.
    private func fetchAttributableGoals() -> [SavingsGoal] {
        let goals = (try? modelContext.fetch(FetchDescriptor<SavingsGoal>())) ?? []
        return TodayScreenCalculator.activeGoals(goals, referenceDate: .now)
            + TodayScreenCalculator.completedUndismissedGoals(goals, referenceDate: .now)
    }

    // MARK: - Plaid REST call (direct from device, environment-aware)

    /// Duplicates `PlaidServiceLive`'s small `post(_:body:)` networking helper (build
    /// request, POST, decode, map non-2xx to `URLError`) rather than extracting a shared
    /// client — this is boilerplate glue, not the business-logic duplication STANDARDS §3
    /// is aimed at, and there are only two Plaid REST call sites in the app today (rule
    /// of three — a third now exists, `PlaidServiceLive.createRelinkToken`, but that one
    /// doesn't need this method's non-2xx body-decoding behavior below, so extraction
    /// still isn't a clear win; revisit if a fourth call site needs the same decoding).
    private func syncPage(accessToken: String, cursor: String?, environment: PlaidEnvironment) async throws -> PlaidSyncResponseBody {
        let body = PlaidSyncRequestBody(
            client_id: PlaidCredentials.clientID,
            secret: PlaidCredentials.secret(
                for: environment,
                sandboxSecret: PlaidCredentials.sandboxSecret,
                productionSecret: PlaidCredentials.productionSecret
            ),
            access_token: accessToken,
            cursor: cursor,
            count: 100
        )
        return try await post("/transactions/sync", body: body, baseURL: environment.baseURL)
    }

    /// **Behavior change (reservoir-adq.6.5)**: on a non-2xx response, this now attempts
    /// to decode the body as `PlaidAPIErrorBody` before falling back to the old
    /// `URLError(.badServerResponse)`. Previously the body was discarded outright on any
    /// non-2xx status, which made `ITEM_LOGIN_REQUIRED` (carried in that body)
    /// unreachable — `runImport()`'s catch block had no way to distinguish a genuine item
    /// auth error from a transient/network one. Every other non-2xx failure path is
    /// unchanged: a body that fails to decode as `PlaidAPIErrorBody`, or one that decodes
    /// but has both `error_type`/`error_code` nil (not a recognizable Plaid error shape —
    /// an HTML error page, an empty body, a malformed JSON blob), still throws
    /// `URLError(.badServerResponse)` exactly as before, which `PlaidErrorClassifier`
    /// still classifies as `.plaidSide` via the `.exchangeError(_:)` path in `runImport()`.
    /// Only a body that decodes with at least one of those two fields present takes the
    /// new `PlaidAPIError` path.
    private func post<Body: Encodable, Response: Decodable>(_ path: String, body: Body, baseURL: URL) async throws -> Response {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            if let errorBody = try? JSONDecoder().decode(PlaidAPIErrorBody.self, from: data),
               errorBody.error_type != nil || errorBody.error_code != nil {
                throw PlaidAPIError(errorType: errorBody.error_type, errorCode: errorBody.error_code)
            }
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(Response.self, from: data)
    }
}
