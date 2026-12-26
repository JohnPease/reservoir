import SwiftUI
import SwiftData
import UIKit

/// Identifies each of `RootTabView`'s tabs, so its `TabView` can bind `selection:` to
/// `TabSelection.selected` below rather than relying on index-based selection. Originally
/// added (reservoir-adq.6.5) so `TodayView`'s connection-status badge could programmatically
/// switch to Settings on tap; that badge moved onto the Settings tab item itself as a
/// native `.badge(_:)` (code review follow-up on reservoir-adq.7), so `TodayView` no longer
/// consumes this — `RootTabView`'s own `selection:` binding is the sole remaining consumer.
enum AppTab: Hashable {
    case today, goals, transactions, statements, settings
}

/// The one shared, `@Observable` tab-selection binding — owned by `RootTabView`, injected
/// down to every tab via `.environment(_:)` (same idiom as `TodayClock`/
/// `TransactionImportService`). Backs `RootTabView`'s own `TabView(selection:)` binding;
/// no other view currently reads it (`TodayView`'s prior consumption, described in
/// `AppTab`'s doc comment above, was removed).
@Observable
final class TabSelection {
    var selected: AppTab = .today
    /// A screen on Today's stack that a link asked for. `TodayView` takes it (once) on appear and on
    /// change, so it also works on a cold launch, before Today exists.
    var pendingRoute: AppRoute?
}

struct RootTabView: View {
    @State private var tabSelection = TabSelection()
    /// Owns the app's one shared `TodayClock`, kept current by the one
    /// `ReferenceDateKeeper` applied below — see `TodayClock`'s doc comment for why this
    /// replaced each tab independently scheduling its own midnight-refresh `Task`.
    @State private var todayClock = TodayClock()
    private let calendar: Calendar = .current

    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    /// The app-lifetime services (import, widget publisher, budget warnings, background
    /// refresh), built once by `ReservoirApp` so a background run shares them with the tabs.
    /// The one `TransactionImportService` means exactly one `mergeQueue`/`isImporting` for
    /// the whole app (adq.6.4), injected down to every tab that needs it via
    /// `.environment(_:)` below. Nil when the store is degraded; see `AppServices`.
    let services: AppServices

    private var importService: TransactionImportService? { services.importService }
    private var widgetPublisher: WidgetSnapshotPublishing { services.widgetPublisher }
    private var budgetWarnings: BudgetWarningServices { services.budgetWarnings }
    @Environment(DeepLinkRouter.self) private var deepLinkRouter

    var body: some View {
        TabView(selection: Bindable(tabSelection).selected) {
            TodayView()
                .tabItem { Label("Today", systemImage: "sun.max") }
                .tag(AppTab.today)

            GoalsView()
                .tabItem { Label("Plans", systemImage: "target") }
                .tag(AppTab.goals)

            TransactionsView()
                .tabItem { Label("Transactions", systemImage: "list.bullet") }
                .tag(AppTab.transactions)

            NavigationStack { CardStatementsView() }
                .tabItem { Label("Statements", systemImage: "creditcard") }
                .tag(AppTab.statements)

            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
                // A broken bank connection (adq.6.5's needsAttention) now surfaces as a
                // native tab-bar badge instead of a separate gear-icon overlay on the
                // Today screen (code review follow-up, reservoir-adq.7) — Settings already
                // has its own tab-bar entry point, so a second, redundant navigation
                // affordance on Today added nothing; only the status signal itself was
                // worth keeping, and a badge on the tab that actually owns this state is
                // the more direct place for it.
                .badge(importService?.needsAttention == true ? "!" : nil)
        }
        // §3.6: active tab icon/label tinted ReservoirAccent (`.tint` colors whichever
        // tab item is currently selected); inactive tabs' `ReservoirTextMuted` tint is
        // set once via `UITabBar.appearance()` in `.task` below — SwiftUI's `TabView`
        // has no direct modifier for the unselected-item color. The pill-shaped
        // `ReservoirSurfaceAccent` background behind the active tab item is NOT
        // applied here: stock `TabView` (pre-Liquid-Glass tab bar) has no public API
        // for a per-item selection background, and the correct-but-heavyweight fix
        // (a fully custom bottom bar replacing `TabView` outright) was assessed and
        // rejected as disproportionate for this app; won't-fix, see reservoir-d2s.
        .tint(Color("ReservoirAccent"))
        .keepingReferenceDateCurrent($todayClock.referenceDate, calendar: calendar)
        .environment(todayClock)
        .environment(tabSelection)
        .environment(importService)
        .environment(budgetWarnings.settings)
        .mergePromptConfirmation(
            pendingItem: mergeDecisionBinding,
            title: { decision in
                "This looks like a transaction you already added: \(decision.manualTransaction.merchantName), "
                    + "\(decision.manualTransaction.amount.formatted(.currency(code: "USD"))), "
                    + decision.manualTransaction.date.formatted(.dateTime.month(.wide).day().year())
            },
            message: { _ in "Keep as one entry?" },
            mergeAccessibilityIdentifier: "plaidDebug.mergePrompt.merge",
            keepBothAccessibilityIdentifier: "plaidDebug.mergePrompt.keepBoth",
            onMerge: { _ in importService?.resolveMergeDecision(.merge) },
            onKeepBoth: { _ in importService?.resolveMergeDecision(.keepBoth) }
        )
        .task {
            // Set once per launch (idempotent to set repeatedly, but only needs to run
            // once) — UIKit's tab-bar appearance proxy is the only way to color the
            // *unselected* tab items; SwiftUI's `.tint(_:)` above only reaches the
            // selected one. Reads the asset catalog color, not a hardcoded value, so
            // light/dark switching still comes from the Asset Catalog per
            // `docs/DESIGN_STANDARDS.md` §1.
            UITabBar.appearance().unselectedItemTintColor = UIColor(named: "ReservoirTextMuted")
            // Cold launch after an upgrade: the one-time account backfill is owed but no
            // scene-phase transition will trigger it (reservoir-0fq).
            handlePendingDeepLink()
            requestDerivedStateRefresh()
            await importService?.runAccountBackfillIfNeeded()
        }
        .onChange(of: scenePhase) { _, newPhase in
            Task { await importService?.handleScenePhaseTransition(to: newPhase) }
            // Ask iOS for the next background refresh (reservoir-kqy) as the app leaves the
            // foreground; each background run also reschedules itself.
            if newPhase == .background { services.backgroundRefreshScheduler.scheduleNext() }
            if newPhase == .active {
                requestDerivedStateRefresh()
                // The user sees the Settings badge from now on, so a later background run must
                // not announce a break they already know of.
                services.recordConnectionAlertsSilently()
                // Permission may have been changed in iOS Settings while away.
                Task { await budgetWarnings.settings.refreshAuthorization() }
            }
        }
        // Widget snapshot and budget warning triggers: first launch / import service ready,
        // backfill finishing, a sync ending (warnings are held while one runs), the
        // midnight tick, turning warnings on, and any SwiftData save (transaction, goal,
        // budget or account-selection edits, import completion).
        .onChange(of: importService?.isAccountBackfillComplete) { requestDerivedStateRefresh() }
        .onChange(of: importService?.isSyncActive) { requestDerivedStateRefresh() }
        .onChange(of: budgetWarnings.settings.isEnabled) { requestDerivedStateRefresh() }
        .onChange(of: todayClock.referenceDate) { requestDerivedStateRefresh() }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
            requestDerivedStateRefresh()
        }
        .onOpenURL { url in handleDeepLink(url) }
        .onChange(of: deepLinkRouter.pending) { handlePendingDeepLink() }
    }

    /// Everything derived from the store that lives outside the app's own views: the widget
    /// snapshot and the budget warning evaluation.
    private func requestDerivedStateRefresh() {
        let isAccountBackfillComplete = importService?.isAccountBackfillComplete ?? true
        widgetPublisher.requestRefresh(
            modelContext: modelContext,
            isAccountBackfillComplete: isAccountBackfillComplete
        )
        budgetWarnings.monitor.requestEvaluation(
            modelContext: modelContext,
            isAccountBackfillComplete: isAccountBackfillComplete,
            isSyncActive: importService?.isSyncActive ?? false
        )
    }

    /// The widget and budget warning notifications open Today; a connection alert opens Settings; an
    /// answer card opens the screen behind it.
    private func handleDeepLink(_ url: URL) {
        if WidgetDeepLink.isToday(url) { tabSelection.selected = .today }
        if AppDeepLink.isSettings(url) { tabSelection.selected = .settings }
        // A screen behind an answer card: Today, with it pushed. The plain Today link above is the
        // widget's and leaves whatever Today is showing as it was.
        if let route = AppRoute(url: url, now: todayClock.referenceDate, calendar: calendar), route != .today {
            tabSelection.selected = .today
            tabSelection.pendingRoute = route
        }
    }

    private func handlePendingDeepLink() {
        if let url = deepLinkRouter.consume() { handleDeepLink(url) }
    }

    /// `mergePromptConfirmation`'s `pendingItem` binding, sourced from
    /// `importService.pendingMergeDecision` (the queue's head) rather than its own
    /// `@State` — the queue is the single source of truth, owned by the service. Setting
    /// this binding to `nil` (dismiss-by-swipe) is a deliberate no-op: per adq.6.3's UX
    /// spec, there's no free "Cancel" for a merge prompt, only "Merge"/"Keep both", both of
    /// which pop the queue themselves via `resolveMergeDecision(_:)`. Hoisted here from
    /// `SettingsView`'s predecessor (`PlaidDebugLinkView`, adq.6.4) so a merge prompt
    /// surfaced by a foreground- or pull-to-refresh-triggered import shows up regardless
    /// of which tab is active.
    private var mergeDecisionBinding: Binding<TransactionImportService.PendingMergeDecision?> {
        Binding(
            get: { importService?.pendingMergeDecision },
            set: { _ in }
        )
    }
}
