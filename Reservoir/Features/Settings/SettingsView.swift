import SwiftUI
import SwiftData

/// The Settings tab (reservoir-adq.7) — owns linked-account management only: the Plaid
/// Link entry point, relink, unlink, and the Sandbox/Production environment toggle. Goal
/// management lives entirely on the Goals tab (adq.5); there is deliberately no
/// starting-balance field here — that's a per-goal value collected at goal creation
/// (`GoalFormView`) and immutable after, not an app-wide setting.
///
/// Replaces the `#if DEBUG`-only `PlaidDebugLinkView`, which stood in for this screen
/// (and the "Transaction import (debug)"/"Keychain verification" scaffolding, neither of
/// which carries any shipped-UX value and isn't reproduced here) until this story shipped.
/// The Environment-picker/confirmation and Plaid-Link/relink/error-display logic below is
/// rebuilt against this view's own state, not copy-pasted — see that file's history for
/// the original.
struct SettingsView: View {
    @State private var service: PlaidServiceLive
    private let environmentStore: PlaidEnvironmentStoring
    @State private var environment: PlaidEnvironment
    @State private var pendingEnvironment: PlaidEnvironment?
    @State private var pendingUnlink: LinkedItem?
    @State private var unlinkError: String?
    @State private var didCopyRescanResult = false
    /// Leftovers from accounts that are no longer linked (reservoir-xxm); refreshed by
    /// `refreshOrphanedData()`. `pendingOrphanCleanup` holds the summary being confirmed.
    @State private var orphanedData = TransactionImportService.OrphanedDataSummary()
    @State private var pendingOrphanCleanup: TransactionImportService.OrphanedDataSummary?

    /// The one shared `TransactionImportService` instance, owned by `RootTabView` and
    /// injected via `.environment(_:)` — read here only to refresh it immediately after a
    /// successful unlink/relink, same as `onRelinkSuccess` does. This view never calls
    /// `runImport()` itself. Its own `needsAttention` (an OR across every linked item,
    /// reservoir-adq.6.5/loc.2) still backs `RootTabView`'s tab badge, but each row below
    /// reads its own item's `needsAttention` directly (reservoir-loc.3) rather than this
    /// service's app-wide OR.
    @Environment(TransactionImportService.self) private var importService: TransactionImportService?

    /// Needed only to call `GoalAccountAssociationService.dissociate(itemID:modelContext:)`
    /// as part of unlinking an item (reservoir-loc.3) — this view had no `ModelContext`
    /// dependency before, since unlink previously only touched `LinkedItemStore`/Keychain
    /// via `PlaidServiceLive`, neither of which needs SwiftData.
    @Environment(\.modelContext) private var modelContext

    /// Budget warning notifications (reservoir-nka.3), owned by `RootTabView`.
    @Environment(BudgetWarningSettings.self) private var budgetWarnings

    /// One shared `PlaidEnvironmentStore` instance backs `environmentStore`,
    /// `environment`'s initial value, and `service`'s own environment resolution — see
    /// `PlaidDebugLinkView`'s equivalent `init()` doc comment (PR #12 review finding) for
    /// why a second, independent instance would silently miss the
    /// linked-item/Keychain-invalidation hook `PlaidEnvironmentStore.onChange` fires.
    init() {
        let store = PlaidEnvironmentStore()
        self.environmentStore = store
        self._environment = State(initialValue: store.current)
        self._service = State(initialValue: PlaidServiceLive(
            urlSession: UITestScenario.plaidURLSession,
            environmentStore: store
        ))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Environment") {
                    Picker("Plaid environment", selection: environmentSelection) {
                        ForEach(PlaidEnvironment.allCases, id: \.self) { candidate in
                            Text(candidate.displayName).tag(candidate)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings.environmentPicker")

                    Text(environment == .production
                         ? "Using Production credentials — real bank data."
                         : "Using Sandbox credentials — test data only.")
                        .font(.footnote)
                        .foregroundStyle(Color("ReservoirTextSecondary"))
                }
                .deleteConfirmation(
                    pendingItem: $pendingEnvironment,
                    title: { _ in "Switch to Production?" },
                    message: { _ in "This will use real bank data. Only continue if you intend to link a real account." },
                    actionTitle: { candidate in "Switch to \(candidate.displayName)" },
                    actionAccessibilityIdentifier: "settings.confirmProductionSwitch",
                    cancelAccessibilityIdentifier: "settings.cancelProductionSwitch",
                    onDelete: applyEnvironment
                )

                // Rebuilt for reservoir-loc.3: an unbounded `ForEach` over every linked
                // item (via `service.linkedItems`), each with its own relink/unlink/
                // needsAttention state, replacing the old single `if let linkedItem`
                // section. No fixed cap — "Link another account" stays available
                // regardless of how many items are already linked.
                //
                // Accessibility identifiers are now per-item (`settings.relinkButton.
                // <itemID>` etc.) rather than the old single static
                // `settings.linkButton`/`settings.unlinkButton`/`settings.needsAttention` —
                // `ReservoirUITests/PlaidRelinkUITests.swift` predates this story and still
                // targets the old single-item identifiers/assumptions (e.g. "linkButton's
                // label switches between Relink/Link a bank account"), which no longer
                // holds now that adding and relinking are two permanently-separate
                // affordances. That suite needs a rewrite pass for the new multi-item
                // shape — flagged, not silently left broken.
                Section("Linked accounts") {
                    if service.linkedItems.isEmpty {
                        Text("No account linked yet.")
                            .foregroundStyle(Color("ReservoirTextSecondary"))
                    } else {
                        ForEach(service.linkedItems, id: \.itemID) { item in
                            LinkedAccountRow(
                                item: item,
                                // Both flags must gate these buttons, not just
                                // `isStartingLink`: `isStartingLink` covers only
                                // token-creation/session-presentation (cleared once the
                                // LinkKit sheet is up — see its own doc comment), while a
                                // fresh "Link another account" flow keeps going through
                                // `isExchangingToken` afterward (the public-token exchange).
                                // Without both, a row's Relink/Unlink stayed tappable
                                // during that exchange window, racing against it.
                                isBusy: service.isStartingLink || service.isExchangingToken,
                                // Post-link import in flight for this account (reservoir-xle).
                                isImporting: importService?.initialImportItemID == item.itemID,
                                onRelink: {
                                    // "Relink" opens Plaid's update-mode Link for this
                                    // specific item (re-authenticates in place, clears
                                    // needsAttention on success) rather than startLink(),
                                    // which would create a duplicate item/token instead of
                                    // repairing the existing one.
                                    Task { await service.startRelink(for: item) }
                                },
                                onUnlink: { pendingUnlink = item }
                            )
                        }
                    }

                    if service.isExchangingToken {
                        HStack {
                            ProgressView()
                            Text("Exchanging token…")
                                .foregroundStyle(Color("ReservoirTextPrimary"))
                        }
                        .accessibilityIdentifier("settings.exchanging")
                    } else {
                        Button {
                            Task { await service.startLink() }
                        } label: {
                            Text("Link another account")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(ReservoirPrimaryButtonStyle())
                        .listRowInsets(EdgeInsets())
                        // Clears the section's `ReservoirSurface` row background just for
                        // this row — the button style already paints its own
                        // `ReservoirAccent` fill, so stacking `ReservoirSurface` behind it
                        // would show as a mismatched border around the button's rounded
                        // corners.
                        .listRowBackground(Color("ReservoirBackground"))
                        // Also disabled while Link is presenting (reservoir-brn): a second
                        // tap can't start a competing flow over a live (or stale) session.
                        .disabled(service.isStartingLink || service.isPresentingLink)
                        .accessibilityIdentifier("settings.linkButton")
                    }

                    if let error = service.presentedError {
                        VStack(alignment: .leading, spacing: 8) {
                            PlaidErrorText(error: error)
                                .accessibilityIdentifier("settings.errorMessage")
                            Button("Try again") {
                                Task { await service.retry() }
                            }
                            .accessibilityIdentifier("settings.tryAgain")
                        }
                    }
                }
                .deleteConfirmation(
                    pendingItem: $pendingUnlink,
                    title: { item in "Unlink \(item.institutionName)?" },
                    message: { item in
                        var text = "You'll need to go through Plaid's login flow again to reconnect. "
                            + "Deleting this account's transactions also removes any edits or goal "
                            + "assignments on them. Keeping them may create duplicates if you relink "
                            + "this account. The connection itself still exists on Plaid's side until "
                            + "removed there separately — this only removes it from this app."
                        if BudgetAccountService.budgetIncludesAccounts(ofItem: item.itemID, budget: BudgetService.current(in: modelContext)) {
                            text += "\n\n" + BudgetAccountService.unlinkWarning
                        }
                        return text
                    },
                    actionTitle: { _ in "Unlink and delete its transactions" },
                    actionAccessibilityIdentifier: "settings.confirmUnlinkDelete",
                    cancelAccessibilityIdentifier: "settings.cancelUnlink",
                    secondaryActionTitle: { _ in "Unlink and keep transactions" },
                    secondaryActionAccessibilityIdentifier: "settings.confirmUnlink",
                    onSecondaryConfirm: { item in unlink(item, deleteTransactions: false) },
                    onDelete: { item in unlink(item, deleteTransactions: true) }
                )
                .saveErrorAlert($unlinkError)

                BudgetWarningsSection()

                #if DEBUG
                if #available(iOS 27.0, *) {
                    Section {
                        NavigationLink("Ask Reservoir harness") { AskHarnessView() }
                            .accessibilityIdentifier("settings.askHarness")
                    } footer: {
                        Text("Debug builds only. Tests how well the on-device model fills the question form.")
                            .foregroundStyle(Color("ReservoirTextSecondary"))
                    }
                }
                #endif

                Section {
                    NavigationLink("Sync log") { SyncLogView() }
                        .accessibilityIdentifier("settings.syncLog")
                    Button {
                        Task { await importService?.runDiagnosticRescan() }
                    } label: {
                        HStack {
                            Text("Re-scan Plaid (read-only)")
                            if importService?.isRescanning == true {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(importService == nil || importService?.isRescanning == true || importService?.isSyncActive == true)
                    .accessibilityIdentifier("settings.rescan")
                    if let result = importService?.rescanResult {
                        // Tap to copy, so the result can be pasted into a message.
                        Button {
                            UIPasteboard.general.string = result
                            didCopyRescanResult = true
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(result)
                                    .font(.footnote)
                                    .foregroundStyle(Color("ReservoirTextSecondary"))
                                    .multilineTextAlignment(.leading)
                                Text(didCopyRescanResult ? "Copied" : "Tap to copy")
                                    .font(.caption)
                                    .foregroundStyle(Color("ReservoirTextMuted"))
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("settings.rescanResult")
                        .accessibilityHint("Copies the result")
                        .onChange(of: result) { didCopyRescanResult = false }
                    }
                } footer: {
                    Text("The sync log shows when each sync ran and what Plaid returned. Re-scan asks Plaid for your full history and compares it with the app without changing anything. Counts only, no merchants or amounts.")
                        .foregroundStyle(Color("ReservoirTextSecondary"))
                }

                // Hidden (not disabled) when nothing is left over, matching the "Linked
                // accounts" section's own empty handling; disabled only while a sync runs.
                if !orphanedData.isEmpty {
                    Section {
                        Button(role: .destructive) {
                            pendingOrphanCleanup = orphanedData
                        } label: {
                            Text("Remove transactions from unlinked accounts")
                        }
                        .disabled(importService?.isSyncActive ?? true)
                        .accessibilityIdentifier("settings.removeOrphanedData")
                    } footer: {
                        Text("Imported transactions from accounts you've since unlinked.")
                            .foregroundStyle(Color("ReservoirTextSecondary"))
                    }
                    .deleteConfirmation(
                        pendingItem: $pendingOrphanCleanup,
                        title: { summary in
                            summary.transactionCount > 0
                                ? "Remove \(summary.transactionCount) imported transaction\(summary.transactionCount == 1 ? "" : "s")?"
                                : "Clear leftover sync data?"
                        },
                        message: { _ in
                            "These came from accounts that are no longer linked. Removing them also "
                                + "deletes any edits or goal assignments on them. Manual transactions "
                                + "and manual entries you merged with an import are kept."
                        },
                        actionTitle: { _ in "Remove" },
                        actionAccessibilityIdentifier: "settings.confirmRemoveOrphanedData",
                        cancelAccessibilityIdentifier: "settings.cancelRemoveOrphanedData",
                        onDelete: { _ in removeOrphanedData() }
                    )
                }
            }
            .scrollContentBackground(.hidden)
            .listRowBackground(Color("ReservoirSurface"))
            .background(Color("ReservoirBackground"))
            .navigationTitle("Settings")
            .plaidLinkPresentation(service: service)
        }
        // Wired here (not in init()) because `importService` is an @Environment value —
        // not yet populated at struct init time. Reassigned on every appearance, which is
        // harmless (idempotent) and keeps the closure pointed at whichever
        // TransactionImportService instance is current in the environment. See
        // `PlaidServiceLive.onRelinkSuccess`'s doc comment.
        .onAppear {
            wireServiceHooks()
            // Bug fix (JP, reservoir-loc.3): `service` is this view's own long-lived
            // `PlaidServiceLive` instance, constructed once in `init()`. Its `linkedItems`
            // only updates in response to its own mutation methods — it has no reactive
            // subscription to `LinkedItemStore`, so a write from a *different*
            // `LinkedItemStoring`-backed object (e.g. `TransactionImportService` flagging
            // `ITEM_LOGIN_REQUIRED` mid-import while the user was on another tab) left this
            // view showing a stale snapshot on return. Re-reading on every appearance
            // (harmless if nothing changed, same idempotent posture as the
            // `onRelinkSuccess` wiring above) fixes that.
            service.refreshLinkedItems()
            refreshOrphanedData()
            // Permission may have changed in iOS Settings since the app was last active.
            Task { await budgetWarnings.refreshAuthorization() }
        }
        .onChange(of: service.linkedItems.map(\.itemID)) { refreshOrphanedData() }
        .onChange(of: importService?.isSyncActive) { refreshOrphanedData() }
        // `importService` is nil until RootTabView's `.task` builds it; if it arrives after
        // this view first appeared, re-point the hooks at it (the closures capture the
        // instance, not the environment lookup).
        .onChange(of: importService.map(ObjectIdentifier.init)) {
            wireServiceHooks()
        }
    }

    /// Points `service`'s opt-in hooks at the current `importService`. Idempotent. Link is
    /// launched from this view, so `onLinkSuccess` (reservoir-xle) is always wired by the
    /// time a link can complete; see `PlaidServiceLive.onLinkSuccess`.
    private func wireServiceHooks() {
        service.onRelinkSuccess = { [importService] in
            importService?.refreshLinkedItemState()
        }
        service.onLinkSuccess = { [importService] itemID in
            // Refresh first: the new item has no backfill flag, so budget cards show
            // "Syncing account data..." from the moment the link succeeds.
            importService?.refreshLinkedItemState()
            Task { await importService?.runImportAfterLink(itemID: itemID) }
        }
    }

    /// Runs the confirmed unlink. Auto-dissociates the item from any goal first
    /// (reservoir-loc.3: an unlinked item's `itemID` must never linger in a goal's
    /// `associatedItemIDs`; failure there is logged by the service and self-heals), then
    /// removes the item's queued merges and — when `deleteTransactions` — its imported
    /// rows (reservoir-wo1), and only then severs the connection. If that local cleanup
    /// fails the item stays linked and the failure is surfaced, so the user can retry.
    private func unlink(_ item: LinkedItem, deleteTransactions: Bool) {
        Task {
            _ = GoalAccountAssociationService.dissociate(itemID: item.itemID, modelContext: modelContext)
            guard let importService else {
                unlinkError = "The account's data couldn't be removed. Please try again."
                return
            }
            if let failure = importService.removeLocalData(forItemID: item.itemID, deleteTransactions: deleteTransactions) {
                unlinkError = failure
                return
            }
            // Prune the budget's selection while `LinkedAccountStore` still holds this
            // item's accounts — `service.unlink` clears them.
            if let failure = BudgetAccountService.prune(itemID: item.itemID, modelContext: modelContext) {
                unlinkError = failure
            }
            await service.unlink(item)
            importService.refreshLinkedItemState()
        }
    }

    private func refreshOrphanedData() {
        orphanedData = importService?.orphanedDataSummary() ?? TransactionImportService.OrphanedDataSummary()
    }

    /// Runs the confirmed orphan cleanup (reservoir-xxm); failures use the same alert as unlink.
    private func removeOrphanedData() {
        if let failure = importService?.removeOrphanedLocalData() {
            unlinkError = failure
        }
        refreshOrphanedData()
    }

    /// Switching *to* Production requires the confirmation dialog above (real-money blast
    /// radius); switching back to Sandbox is immediate. The `Picker`'s selection binding
    /// intercepts the attempted change rather than applying it directly so Production can
    /// be gated.
    private var environmentSelection: Binding<PlaidEnvironment> {
        Binding(
            get: { environment },
            set: { newValue in
                if newValue == .production {
                    pendingEnvironment = newValue
                } else {
                    applyEnvironment(newValue)
                }
            }
        )
    }

    private func applyEnvironment(_ newValue: PlaidEnvironment) {
        // `environmentStore.set` fires the invalidation that clears every item's accounts,
        // so drop them from the budget's selection first (while they can still be read).
        if newValue != environment {
            BudgetAccountService.prune(itemIDs: service.linkedItems.map(\.itemID), modelContext: modelContext)
        }
        environmentStore.set(newValue)
        environment = newValue
        pendingEnvironment = nil
        // The store's invalidation hook clears items/cursors/flags/accounts synchronously;
        // re-read the import service's cached copies so nothing stale lingers.
        importService?.refreshLinkedItemState()
    }
}

/// One row in `SettingsView`'s "Linked accounts" list (reservoir-loc.3) — institution
/// name, this item's own `needsAttention` badge, and its own Relink/Unlink actions.
/// Extracted out of `SettingsView.body` (rather than inlined in the `ForEach`) purely for
/// readability at this nesting depth; it has no reuse elsewhere and takes no dependency
/// beyond what its caller already has in scope.
///
/// Reads `item.needsAttention` directly — unlike the pre-loc.3 single-item section, which
/// deliberately read `importService?.needsAttention` instead of `linkedItem.needsAttention`
/// because that scalar was `TransactionImportService`'s own fresher, live-checked copy (see
/// that property's doc comment). Now that `needsAttention` is genuinely per-item data
/// (`LinkedItemStore`), each row can read its own item's flag directly.
///
/// **Not automatically live**, though: `item` comes from `service.linkedItems`, which only
/// updates when `PlaidServiceLive` runs one of its own mutation methods or when
/// `SettingsView.onAppear` explicitly calls `service.refreshLinkedItems()` — sharing the
/// same underlying `LinkedItemStore` as `TransactionImportService` does **not**, by itself,
/// keep this in-memory copy current (this was a real bug — a live import elsewhere setting
/// `needsAttention` on the shared store left a since-constructed `PlaidServiceLive`
/// instance's `linkedItems` stale until the next appearance). See `refreshLinkedItems()`'s
/// doc comment for the actual fix.
private struct LinkedAccountRow: View {
    let item: LinkedItem
    /// True while *any* Link flow is in flight for this `service` instance — a fresh add,
    /// a relink of this row, or a relink of a different row. Every row shares the same
    /// underlying `PlaidServiceLive`, so disabling all rows' actions during any one
    /// in-flight flow (rather than just the row that started it) matches the existing
    /// reentrancy guard `PlaidServiceLive.isStartingLink` already enforces service-wide.
    let isBusy: Bool
    /// A post-link import is running for this account (reservoir-xle).
    let isImporting: Bool
    let onRelink: () -> Void
    let onUnlink: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                LabeledContent("Institution", value: item.institutionName)
                if isImporting {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityIdentifier("settings.importing.\(item.itemID)")
                        .accessibilityLabel("Importing transactions")
                }
            }
            LabeledContent("Item ID", value: item.itemID)

            // Reuses the shared `PlaidErrorText`/`.itemLoginRequired` copy (not a second
            // hardcoded string) so this and `RootTabView`'s tab badge never drift into
            // different wording for the same state.
            if item.needsAttention {
                PlaidErrorText(error: .itemLoginRequired)
                    .font(.footnote)
                    .accessibilityIdentifier("settings.needsAttention.\(item.itemID)")
            }

            // `.borderless` is required (reservoir-brn root cause): two default-style Buttons
            // in one Form/List row make the whole row the tap target, and a tap fires BOTH
            // actions. Tapping Unlink also started a Relink, whose Link sheet collided with
            // the unlink confirmation dialog, wedging SwiftUI's sheet presenter so later
            // "Link another account" taps silently did nothing until relaunch.
            HStack {
                Button("Relink", action: onRelink)
                    .buttonStyle(.borderless)
                    .disabled(isBusy)
                    .accessibilityIdentifier("settings.relinkButton.\(item.itemID)")

                Spacer()

                Button("Unlink", role: .destructive, action: onUnlink)
                    .buttonStyle(.borderless)
                    .disabled(isBusy)
                    .accessibilityIdentifier("settings.unlinkButton.\(item.itemID)")
            }
        }
        .padding(.vertical, 4)
    }
}
