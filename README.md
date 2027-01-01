# reservoir

> Single place to track finances with an emphasis on daily spending tracking

---

## Background

A personal, single-user iOS app for tracking spending against a rolling
daily limit derived from savings goals. There's no backend and no other
users — it's sideloaded via Xcode for one person's own finances. See
[`docs/PROJECT_SPEC.md`](docs/PROJECT_SPEC.md) for the full product spec,
including the core carry-forward mechanic and UX design.

## Running locally

**Prerequisites**: Xcode 16+ (iOS 17 SDK or later) and
[XcodeGen](https://github.com/yonaskolb/XcodeGen):

```
brew install xcodegen
```

**Open in Xcode**:

```
git clone https://github.com/JohnPease/reservoir.git
cd reservoir
xcodegen generate   # generates Reservoir.xcodeproj from project.yml — not committed, see Technical details
open Reservoir.xcodeproj
```

In Xcode, select the `Reservoir` scheme and an iOS Simulator (e.g. iPhone
16) from the destination picker, then hit **⌘R** to build and run, or
**⌘U** to run the test suite.

**Re-run `xcodegen generate`** any time you pull changes to `project.yml`
or add/remove source files — the `.xcodeproj` is a build artifact, not
tracked in git, so it can go stale otherwise.

**Local config (Plaid)**: the app builds and runs out of the box with no
setup — `Config/Plaid.xcconfig` is committed with safe empty placeholder
defaults, so Plaid calls simply fail until configured. To actually exercise
the Plaid Link flow, copy `Config/Plaid.local.xcconfig.example` to
`Config/Plaid.local.xcconfig` (gitignored — never commit real credentials)
and fill in your own Plaid dashboard keys — see "Plaid setup" under
Technical details below for the full walkthrough.

**Command line**, as an alternative to the Xcode GUI:

```
xcodebuild -project Reservoir.xcodeproj -scheme Reservoir \
  -destination 'platform=iOS Simulator,name=<device>,OS=<version>' build
```

Substitute an available simulator name/OS from `xcrun simctl list devices`.
No signing setup or Apple ID is needed to run in the Simulator; a
development team is only required to run on a physical device (see
Technical details below).

## Architecture

- **Platform**: iOS 17+, Swift + SwiftUI
- **Persistence**: SwiftData, wrapped in a `VersionedSchema` (currently
  `SchemaV9`) from day one so migrations don't require retrofitting. Bumping
  the schema version (rather than editing the current `VersionedSchema` in
  place) is required any time a `@Model` type's shape changes — see "Data
  model" below
- **Bank integration**: Plaid iOS LinkKit SDK, called directly from the app
  — no backend, no hosted infrastructure
- **Pattern**: MV (plain `@Observable` models/services bound directly from
  views), not MVVM or TCA — see `STANDARDS.md` §4 for rationale

Project layout:

```
Reservoir/
  App/            — entry point, RootTabView, AppServices (app-lifetime services), ModelContainerFactory
  Features/       — one folder per tab (Today, Plans, Transactions, Settings; Plans = the Goals/ and Budget/ folders; wide layouts and landscape are described under "Wide screens, landscape and the month strip")
  Models/         — SwiftData @Model types
    Migrations/   — VersionedSchema (SchemaV1, SchemaV2, …) + SchemaMigrationPlan
  Services/       — I/O boundaries (Plaid, persistence) and business logic
  Shared/         — reusable views, extensions
    Widget/       — snapshot/planner/presentation code compiled into BOTH the app and the widget extension
  Services/Widget/ — WidgetSnapshotBuilder + WidgetSnapshotPublisher (app only)
  Services/Notifications/ — budget warning notifications: planner, record store, notifier, monitor, settings model, notification center client
  Services/BackgroundRefresh/ — background app refresh: runner and scheduler (reservoir-kqy)
  Resources/      — assets
ReservoirWidget/   — WidgetKit extension (provider, views, Info.plist, entitlements)
ReservoirTests/    — XCTest
ReservoirUITests/  — XCUITest
```

**Data model** (current — `Models/Migrations/SchemaV9.swift`; the app-wide
type aliases in `Models/CurrentSchema.swift` always point at the current
version, so the rest of the app never references a `SchemaVN` directly):

| Entity | Key fields |
|---|---|
| `SavingsGoal` | `targetAmount`, `targetDate`, `startDate` (user-editable/backdatable at creation — see "Goals screen" below), `startingBalance`, `dailyBase` (fixed at creation/edit), `dismissedAt` (set when the user dismisses a completion banner; added in `SchemaV2`), `createdAt` (real creation timestamp, never user-editable; added in `SchemaV3` — see "Goals screen" below), `associatedItemIDs: [String]` (linked-item IDs this goal is associated with, at most one goal per item ID at a time, enforced by `GoalAccountAssociationService`; added in `SchemaV6`, defaults to `[]`) |
| `SpendTransaction` | `amount`, `date`, `merchantName`, `type` (variable/fixed), `entryMethod` (manual/imported), `plaidTransactionID`, `plaidItemID` (which linked item this row was imported from; nil for manual entries, same convention as `plaidTransactionID`; added in `SchemaV6`, backfilled for existing imported rows — see "Migrations" below), `plaidAccountID` (which Plaid account — checking, credit card, ... — the row belongs to; nil for manual entries and not-yet-backfilled rows; the backfill replay and a merge never overwrite it, only a Plaid `modified` event refreshes it; added in `SchemaV8`, stamped by the one-time account backfill — see "Account capture and backfill" in the Plaid section), `isManualOverride`, `createdAt` (record-creation time, distinct from the user-facing `date`; breaks ties when ordering same-day transactions; added in `SchemaV2`), `wasMergedFromManual` (added in `SchemaV4`) |
| `Budget` | the one app-wide monthly budget (added in `SchemaV9`): `monthlyAmount`, `startDate`, `carriesAcrossMonths` (true = "Carry over", the default; false = "Start fresh"), `selectedAccountIDs: [String]` (Plaid account IDs whose transactions count), `createdAt`. No relationship to `SpendTransaction` and no revision history — see "Monthly budget" below |
| `MerchantRule` | `merchantName` (exact, case-insensitive match), `type` |
| `PendingTransactionMerge` | durable form of a queued merge-prompt decision (added in `SchemaV5`); carries `plaidItemID` (`SchemaV7`) and `plaidAccountID` (`SchemaV8`) of the incoming transaction |

**Migrations**: `Models/Migrations/MigrationPlan.swift`'s
`ReservoirMigrationPlan` lists every `VersionedSchema` in order and the
`MigrationStage`s between them. `SchemaV1` -> `SchemaV2`, `SchemaV2` ->
`SchemaV3`, `SchemaV3` -> `SchemaV4`, `SchemaV4` -> `SchemaV5`,
`SchemaV6` -> `SchemaV7`, `SchemaV7` -> `SchemaV8` (reservoir-j8t: the
nil-defaulted `plaidAccountID` fields; existing rows are stamped by the
importer's account backfill, not by the migration), and `SchemaV8` ->
`SchemaV9` (reservoir-j8t: the new `Budget` model) are all
lightweight (inferred) stages — every new field is optional, or non-optional
with a property-level default (see `SchemaV3`'s `createdAt` note below). Any
change to a `@Model` type's shape (new/removed/retyped field) requires a new
`SchemaVN`, not an in-place edit to the current one — an in-place edit means
a store created from an older build no longer matches the version its data
was validated against, and `ModelContainer(for:migrationPlan:)` fails to open
it (see `ModelContainerFactory`'s corrupted-store fallback, which
deletes the on-disk store as a last resort — exactly what a missing
migration stage would trigger for real user data).

`SchemaV5` -> `SchemaV6` (reservoir-loc.1) is this codebase's first **custom**
(non-lightweight) migration stage: `SavingsGoal.associatedItemIDs` is a plain
defaulted new field (lightweight-safe on its own), but
`SpendTransaction.plaidItemID` needs every *existing* imported row
(`plaidTransactionID != nil`) backfilled to the single linked item's ID —
read from the pre-migration `LinkedItemStore` inside `migrateV5toV6`'s
`willMigrate` closure and applied to the migrated rows inside `didMigrate`
(a plain lightweight migration would have left every existing imported row's
`plaidItemID` incorrectly `nil`). See `SchemaV6`'s and
`ReservoirMigrationPlan.migrateV5toV6`'s doc comments, and
`MigrationPlanTests.testV5StoreMigratesToV6WithPlaidItemIDBackfilledAndAssociatedItemIDsDefaulted`
for the regression test that actually creates pre-migration data and asserts
the backfill.

A **non-optional** new field (like `SchemaV3.SavingsGoal.createdAt`) needs its
default declared directly on the stored property (`var createdAt: Date =
Date.now`), not only as an `init` parameter default — SwiftData's lightweight
migration reads the property-level default to backfill existing rows; an
`init`-only default has no effect on migration, only on newly constructed
Swift objects. Any goal that existed before the `SchemaV3` migration lands
gets `createdAt` backfilled to the migration run's timestamp, which — under
the `effectiveStartDate = max(startDate, createdAt)` mapping below —
retroactively zeroes that goal's carry-forward history the moment the app
updates. Accepted as a one-time, flagged consequence: this is pre-release,
single-device, personal use with no installed base to protect.

`SavingsGoal.currentBalance` (per `docs/PROJECT_SPEC.md`'s data model) is
intentionally **not** a stored field — it's derived from `startingBalance`
and the goal's transactions, so it's computed on demand by the daily-limit
calculator (`Services/`) rather than persisted and kept in sync.

**Daily limit / carry-forward**: `Services/DailyLimitCalculator.swift`
implements the core mechanic (see `docs/PROJECT_SPEC.md` "Core mechanic") as
plain Swift — no `SwiftUI`/`SwiftData` imports, so it's unit-testable without
a `ModelContainer` or the simulator. `SavingsGoal`/`SpendTransaction` are
mapped into its `GoalCarryForwardInput` value type by the calling layer.
Carry-forward is summed per complete calendar day (device-local midnight)
from each goal's `effectiveStartDate` forward; only `.variable`-kind spend
counts, `.fixed` is excluded. `totalDailyLimit(for goals:)` sums each active
goal's independent base + carry-forward — goals are never pooled. Covered by
`ReservoirTests/DailyLimitCalculatorTests.swift`.

`effectiveStartDate` is `lastEditedDate ?? max(startDate, createdAt)`
(`Services/TodayScreenCalculator.carryForwardInput(for:)`) — not
`lastEditedDate ?? startDate` alone. An edit still wins outright and resets
carry-forward from the edit date, per PROJECT_SPEC's "Core mechanic". The
`max(startDate, createdAt)` floor exists because `startDate` is user-editable/
backdatable at creation (see "Goals screen" below): `SpendTransaction
.savingsGoal` is only ever set at transaction-entry time — there's no
retroactive-attribution UI — so days before a goal's real `createdAt`
genuinely have zero attributable transactions, not zero real spend. Without
the floor, backdating `startDate` 14 days at a $10/day base would hand the
user an immediate, fabricated $140 "banked surplus" the moment the goal is
created. `dailyBase` itself is unaffected by the floor and still reflects the
full backdated-to-target day count (`totalDaysFromStart` uses the raw
`startDate`) — a softer, not harsher, daily number for a backdated goal.

No `User` entity — single-user, single-device, no auth. App-wide settings
live outside SwiftData (`UserDefaults`/a settings singleton).

**Today screen**: `Features/Today/TodayView.swift` is the app's launch tab
(see `docs/PROJECT_SPEC.md` "UX design — Today screen"). All calculation —
which goals are "active" (`targetDate >= today`), which have completed but
not been dismissed, the `SavingsGoal`/`SpendTransaction` ->
`GoalCarryForwardInput` mapping, and the spent/remaining summary — lives in
`Services/TodayScreenCalculator.swift`, not the view, so it's unit-testable
without driving the UI. A goal stays active through `targetDate` inclusive;
the day after, if `dismissedAt` is still nil, the Today screen shows a
completion banner instead of a daily-limit hero for that goal. Dismissing the
banner sets `dismissedAt`, which permanently excludes the goal from both
"active" and "completed."

The completion banner's copy is keyed off `DailyLimitCalculator.isGoalMet`
(wrapped for SwiftData by `TodayScreenCalculator.isGoalMet`), not merely
whether `targetDate` has passed: it's an end-state check on the goal's
cumulative carry-forward balance through `targetDate` inclusive
(`carryForward(asOf: targetDate + 1 day) >= 0`), so a day where the user
overspent but recovered later still counts as met — carry-forward is
designed to absorb exactly that. The banner shows celebratory copy ("You
reached your goal — nice work!") when met, or factual, non-punitive copy
("Your target date has arrived" / "You spent more than planned along the
way.") when not — no shortfall amount is shown in either case.

The empty-state "no active goal" prompt only renders when there are truly no
goals at all — no active *and* no completed-undismissed goal. A
completed-undismissed goal (banner showing, no active goal) is a distinct
state from true emptiness, and shows its own compact "Spent today" card
instead: today's spend is still surfaced even with no active goal to attach a
daily limit to. Orphaned transactions (`savingsGoal == nil`) always count
toward spent/remaining, as does spend attributed to a completed-undismissed
goal — a goal's spend doesn't disappear from tracking the instant
`targetDate` passes, only once the user actually dismisses its banner.

Settings still uses the parameterized `StubSheet`
(`Features/Today/TodayStubSheets.swift`) — its real flow is a separate,
future story. "Add transaction" now opens the real `TransactionEntryView`
(see "Transactions tab" below) — `AddTransactionStubSheet` was retired in
adq.3, same as `CreateGoalStubSheet` was retired in adq.5 when goal creation
started opening the real `GoalFormView`. Covered by
`ReservoirTests/TodayScreenCalculatorTests.swift` and
`ReservoirUITests/TodayScreenUITests.swift`.

**Monthly budget** (reservoir-j8t): one optional, app-wide monthly budget,
tracked independently of savings goals. A transaction counts toward it only
if its `plaidAccountID` is in the budget's `selectedAccountIDs`, it isn't
tagged fixed, and it falls on/after `startDate` — manual and not-yet-backfilled
rows (no account) never count. That rule lives in one predicate,
`BudgetCalculator.countsTowardBudget` (an overload only pre-normalizes the start day). The same transaction may also count
toward a goal; selecting budget accounts never touches
`GoalAccountAssociationService` or any goal's `associatedItemIDs`.

The daily base on a day is `monthlyAmount / daysInMonth(that day)` (so a month
always sums to exactly the monthly amount; shares are rounded to 10 decimal
places and the month's last day absorbs the remainder). The math reuses
`DailyLimitCalculator`'s single carry-forward loop: `GoalCarryForwardInput`
carries a `BaseSchedule` (`.constant` for goals, `.monthly` for the budget) and
a `MonthBoundary` (`.carry`, or `.reset` for "Start fresh", which zeroes carry
on every 1st). The budget has no revision history — `BudgetCalculator`
recomputes the whole window from `startDate` with the budget's *current* fields,
so editing a setting recalculates everything as if it had always applied.
`BudgetValidator` (pure) owns form validation and the start-date floor
(`today - 730 days`; deliberately not tied to the earliest imported transaction, so a new
budget can start on the 1st of the month even right after relinking, with quiet days
accruing their full base); `BudgetService` enforces "only one budget" and wraps saves in
`PersistenceSaveHelper`; `BudgetAccountService` shapes the account picker
(grouped by institution, "Name ••mask", "Closed account" rows for selected
accounts that are no longer linked) and prunes a budget's selection when an
item is unlinked or the Plaid environment changes (read from
`LinkedAccountStore` before it is cleared). While
`TransactionImportService.isAccountBackfillComplete` is false the budget cards
show "Syncing account data..." instead of numbers; an empty selection shows
"Choose accounts" (`BudgetCalculator.cardState`). The flag is false until every
HEALTHY linked item has completed its backfill. Items flagged `needsAttention`
(for example after `ITEM_LOGIN_REQUIRED`) are excluded so a broken connection
never blocks the budget; the breakdown's "Needs relink" row covers them. The gate
recomputes when an item flips to needs-attention (in the failed-sync path) and on
relink (`refreshLinkedItemState()`); the relinked item's backfill flag is still
unset, so its backfill runs to completion on the next sync and it then counts
toward the gate again. Accepted limitations: if Plaid issues new account IDs
after a relink, the budget's accounts may need to be re-picked (old ones show as
Closed/Removed); and local transactions that Plaid no longer reports can't be
stamped by the account backfill, so they never get an account and never count
toward the budget. `BudgetValidator` also caps the monthly amount at $1,000,000
inclusive ("Enter an amount of $1,000,000 or less.", Save disabled). The flag is a
cached copy of `UserDefaults`-backed state, refreshed at the start and end of
every import run and by `refreshLinkedItemState()` after link, relink, unlink
and environment changes.

**Budget insights** (reservoir-j8t PR3): `BudgetSummaryCalculator` (pure; SwiftData
for model types only) resolves a single Codable `BudgetInsights` value that the
views just render. Everything is month-local (calendar month, `Calendar.current`)
and identical in carry and reset mode, except where noted (the carry-mode projection
text and the recovery warnings below count the carry). `windowStart` is the later of the 1st of
the month and `budget.startDate`; `spent` is counted spend
(`BudgetCalculator.countsTowardBudget`) from `windowStart` through today;
`budgetedToDate` is the sum of the `BaseSchedule` daily bases over those days;
`paceDelta = budgetedToDate - spent` (positive = under pace).
- *Progress sentence* (Today budget hero and Plans card): "Day 14 of 31. You've
  spent $1,240, about $60 under pace." (or "over pace", or "right on pace" within
  $1). The sentence is fully neutral text: since reservoir-nka.1 no part of it uses
  `ReservoirDeficit` (the recovery banner carries the warning instead), and its
  wording stays month-local. Variants: "No spending yet this month." on day 1
  with no spend; "(tracking since Oct 12)" for a mid-month start; "You've spent
  $3,150 of your $3,000 budget, $150 over for the month." once month spend
  exceeds the window budget by at least $1 (for a mid-month start the window budget
  is the prorated sum of daily bases from the start date through month end, the same
  reference the projection uses, and the copy reads "of your $2,000 budget for this
  period, $500 over.") (a few cents over reads as "right on pace");
  on the 1st only, a carry clause ("$X carried over from
  last month.", "Starting $X in the hole from last month.", or in reset mode
  "Fresh month, nothing carried over.").
- *Projection* (Plans card only): `rate = spend through yesterday / completed
  days`; `projected = spent + rate * (days left in month)`, compared with the
  budget for the window (the monthly amount, or the sum of daily bases from a
  mid-month start). Hidden until `projectionMinimumCompletedDays` (7) days have
  completed, and on the month's last day. `projectedDelta` stays month-local; in
  carry mode the text reads `finishDelta = projectedDelta + carryIn` ("At this pace
  you'll finish November about $180 over, counting the $300 you started behind." /
  "...about $X under, counting the $500 carried over." / "...finish November even.");
  reset mode keeps "...about $X over budget." / "right on budget."
- *Recovery and month warnings* (reservoir-nka.1, Today; reservoir-nka.2, widget; reservoir-nka.4, the Plans month strip marks the same level-3 crossing day): `BudgetRecoveryCalculator`
  (pure, no SwiftData/SwiftUI) runs only when a caller of `insights` passes
  `includeRecovery: true` (Today and the widget do; Plans doesn't) and is returned as the optional `BudgetInsights.recovery`. Carry
  into the month `C = remaining - paceDelta` (carry mode; an exact identity with the
  carry walk, so no new walk, which is why a passed-in `summary` must match the same
  reference date and transactions) or 0 (reset); the carry-aware projection computes
  it either way. When today's remaining is at least $1 negative, it counts the no-spend
  days needed to get the full daily limit back: from tomorrow it adds each day's base
  (following the schedule into later months) until the sum covers the debt, and names
  the day after the last one ("3 no-spend days from tomorrow get your full $100 limit
  back on Sat, Nov 14."). In reset mode, when that day would be on or after the 1st it
  says the reset clears it instead ("You'd need 8 no-spend days to catch up, but your
  limit resets to full on Dec 1."). One month warning at a time (`BudgetWarningLevel`,
  highest wins): *tracking over* (projection + carry at least $1 over), *hard to
  recover* (finishing even needs less a day than the 10th-percentile rolling 7-day
  average of the last 90 days, computed only once tracking over holds; needs 28 days of
  history), *point of no return* (month spend past the window budget plus the carry by
  at least $1; its bold phrase is the only `ReservoirDeficit` text, while a tracking-over or hard-to-recover section is tinted the lighter `ReservoirDropletDeficit`, e.g. "November's
  budget can't cover the $300 you started behind, $50 over."). Within $1 of that point
  the other warnings say "Finishing even means no more spending this month." or "Keep
  to under $1 a day". In carry mode the warnings count the carried-over surplus or debt.
  Rendered by `Features/Today/BudgetRecoveryBannerView.swift` as a card (id
  `today.recoveryBanner`) under the hero or tank in every Today layout, with up to two
  sections split by a divider: "Daily limit" (the no-spend count) and "November budget"
  with a status chip (Tracking over / Hard to recover / Over budget) and the warning.
- *Per-account breakdown* (Plans card only): this month's counted spend per
  selected account, highest first, zero-spend accounts included; names/masks come
  from `LinkedAccountStore` ("Unknown account" if the account's item is still
  linked but its metadata isn't cached; "Removed account", plus an "N accounts no
  longer linked." caption, when it isn't); a muted "Needs relink" shows for items
  flagged `needsAttention`. Hidden for a single selected account.
- Insights are withheld while the card is "Syncing account data..." or "Choose
  accounts". `BudgetInsights.monthResult` (budgeted, spent, delta, endingCarry) is
  computed but nothing is persisted; the widget does not use it (it reads `spent` and
  the progress sentence). Completed months are served by
  `BudgetMonthReviewCalculator`, below.

**Month-end review** (reservoir-62p): a "Past months" row on the Plans budget card
opens `BudgetMonthReviewView`, a list of every completed month (budget start month
through last month; the current month is excluded), newest first. It is recomputed
from the current budget and transactions on every render by `BudgetMonthReviewCalculator` (pure; SwiftData for model types
only) with no schema change and no stored snapshots. Per month: budgeted (sum of the
daily bases over tracked days; a partial first month is labeled "from Sep 14"),
counted spend, "$X under" / "$X over" / "right on" (within the $1 tolerance), days
over (days whose spend exceeded that day's base + carry; zero-spend days never
count), and the ended carry ("Fresh start" in Start fresh mode). One day walk uses
the same stepping and reset-on-the-1st rule as `DailyLimitCalculator.carryForward`,
so a carry-mode `endingCarry` equals `carryForward(asOf:)` on the next 1st. The
screen is gated like the budget cards (syncing / choose accounts show the message,
not zeros) and shows "No completed months yet" when there is nothing to list.
Accessibility ids: `budget.pastMonths.row` (on the card), `.sheet`, `.done`, `.status`,
`.empty`, and per month (`yyyy-MM`) `.row.`, `.delta.`, `.daysOver.`, `.carry.`.

**Plans tab** (formerly "Goals"): the tab is labeled Plans (SF symbol and
`AppTab.goals`/`GoalsView`/`goals.*` accessibility ids unchanged). It shows a
"Monthly budget" section (budget card with Edit/Delete via `BudgetFormView`, or
a quiet "Set a monthly budget" row) above "Savings goals" (the existing goals
content). On Today, the budget hero (titled "Daily budget"; the Plans section keeps
"Monthly budget") renders above the savings hero (titled
"Savings limit" only when both show) using the shared
`Shared/HeroSection.swift`; a budget with no goal shows no goal prompt, and
the no-goal-no-budget empty state adds an "Or set a monthly budget instead."
link. The Today budget hero ends with the progress sentence; the Plans budget card
shows the sentence, projection, and breakdown (accessibility ids
`budget.progressSentence`, `budget.projection`, `budget.breakdown`,
`budget.breakdown.row.<accountID>`).

**Goals screen**: `Features/Goals/GoalsView.swift` lists every goal in three
sections — active (sorted by `targetDate` ascending), completed-but-
undismissed, and (never shown) dismissed — reusing
`TodayScreenCalculator.activeGoals`/`completedUndismissedGoals` as the single
source of truth for goal lifecycle; no second lifecycle model. The
zero-goals empty state and the completed-goal card both reuse shared views
(`Shared/NoActiveGoalPromptView.swift`, `Shared/CompletionBannerView.swift`)
extracted out of `TodayView` so the Goals tab's second entry point to the
same states doesn't duplicate copy or logic (STANDARDS.md §3), as does the
`hasNoGoalsAtAll` predicate itself, now on `TodayScreenCalculator`.

`TodayView` and `GoalsView` both read the app's single "now" from
`Shared/TodayClock.swift`, an `@Observable` holder injected into the
environment once by `RootTabView` (`.environment(todayClock)`) and kept
current there by the one shared `Shared/ReferenceDateKeeper.swift` view
modifier (`.keepingReferenceDateCurrent(_:calendar:)`): refreshed on first
appearance, on foreground resume (`scenePhase == .active`), and at each
midnight boundary via a long-lived `.task`, so a goal's active/completed
status and the Today screen's daily limit both roll over without requiring a
relaunch. This used to be two independent per-tab clocks — `TodayView` and
`GoalsView` each held their own `@State private var referenceDate` and each
applied `.keepingReferenceDateCurrent(...)` themselves, meaning two
concurrent midnight-sleep `Task`s and two `scenePhase` observers running for
the app's lifetime (since `TabView` keeps both tabs' content mounted once
visited). Consolidating to one `TodayClock` owned by `RootTabView` collapses
that to a single `Task`/observer pair with identical refresh behavior.

Goal-specific math — `currentBalance`, progress percentage, and the two
pace-projection reads — lives in `Services/GoalsScreenCalculator.swift`, a
second SwiftData-aware mapping layer alongside `TodayScreenCalculator` (see
STANDARDS.md §4's `*Calculator` exception): lifecycle primitives stay in
`TodayScreenCalculator`, and `GoalsScreenCalculator` calls into those rather
than duplicating them. Each active goal's card (`GoalCardView.swift`) shows a
progress bar (`(currentBalance - startingBalance) / (targetAmount -
startingBalance)`, clamped to `[0, 1]` for the bar fill only — the percentage
text can show negative/over-100% truthfully) and a per-card "Pace"/
"Simulation" segmented control (local `@State`, resets to "Pace" each time
the screen opens, not persisted):

- **Pace** — the light, `carryForward`-sign-based read already used
  elsewhere: on pace by `targetDate` if `carryForward >= 0`, else "~N days
  behind schedule" (`N = ceil(abs(carryForward) / dailyBase)`).
- **Simulation** — a heavier extrapolation: `avgDailyNet` is the average of
  `dailyBase - variableSpendThatDay` over a trailing 14-calendar-day window
  (or fewer, if the goal is younger than 14 days — truncated to
  `daysSince(effectiveStartDate, today)`; 14, not 7, so the read isn't skewed
  by which weekday "today" happens to be). Outputs a projected dollar
  surplus/shortfall at `targetDate` (`avgDailyNet * daysRemaining`) and a
  projected completion date. A goal with zero data in the window (created
  today, or genuinely no spend logged) shows "Not enough spending history
  yet" rather than fabricating a zero-average read — the control stays
  enabled, no silent redirect to Pace.

Both segments show "Pace unavailable" if `dailyBase == 0` (same-day start/
target) — defensive; not reachable through the validated creation/edit flow,
since `targetDate > startDate` is always enforced.

**Goal creation/edit/delete** all go through `Features/Goals/GoalFormView.swift`
(one form, reached from both `TodayView`'s empty-state button and the Goals
tab's own "+" button) and `GoalsView.swift`'s delete confirmation, validated
by `Services/GoalFormValidator.swift` (pure, unit-tested — targetAmount >
startingBalance, targetDate after today/startDate, startingBalance >= 0, and
`startDate` bounded to `[today - 90 days, today]`, both bounds with exact
inline error copy). `targetAmount`/`startingBalance` are non-optional
`Decimal` (matching `GoalFormView`'s bound `@State`, which is never actually
empty/unparsable) — there is no "field is required" case to validate. `startDate` is now user-backdatable at creation — see the
`createdAt` floor above. Editing is limited to `targetAmount`/`targetDate`
(`startingBalance`/`startDate`/`createdAt` are shown read-only) and requires
an explicit confirmation dialog before saving, since it resets the
carry-forward baseline (`lastEditedDate = .now`, `dailyBase` recomputed).
Deletion is an explicit trash-icon button (goal cards render in a
`ScrollView`/`VStack`/`ForEach`, not a `List`, so `.swipeActions` isn't
available without a layout change) with a confirmation naming the count of
attributed transactions, which are orphaned (`savingsGoal = nil`), not
deleted, via the existing `.nullify` delete rule — no calculator change
needed for that part.

All four flows (create, edit, delete, and the completion-banner dismiss
shared with `TodayView`) go through one shared `modelContext.save()` +
rollback-on-failure + error-alert helper, `Services/PersistenceSaveHelper.swift`
— extracted from `TodayView.dismiss(_:)`'s original inline implementation so
the pattern isn't duplicated four times (STANDARDS.md §3).

**Transactions tab** (adq.3): `Features/Transactions/TransactionsView.swift`
lists every `SpendTransaction`, day-grouped into `List` `Section`s ("Today,"
"Yesterday," then full dates) and sorted date-descending (`createdAt`-desc
same-day tiebreak, matching `TodayView`'s `@Query` convention), with an All/
Variable/Fixed filter segmented control. Grouping/filtering/section-title
logic lives in `Services/TransactionsScreenCalculator.swift`, not the view.
Each row shows the same type icon/muted-fixed-styling convention as
`TodayView.TransactionRow`, plus a goal-attribution caption (goal label or
"Unattributed") — `SavingsGoal` has no `name` field, so
`Shared/SavingsGoalDisplayName.swift` derives a short display label
(`$1,000 by Mar 1`) from existing fields rather than adding one. A toolbar
"+" and tapping a row both open `Features/Transactions/TransactionEntryView.swift`
(create/edit, shared with `TodayView`'s "Add transaction" sheet); swipe-to-
delete requires a confirmation.

`TransactionEntryView` validates amount > 0, date <= today (no lower bound —
backdating is a legitimate fallback), and non-empty trimmed merchant name via
`Services/TransactionEntryValidator.swift` (pure, unit-tested). Typing a
merchant name that case-insensitively matches a `MerchantRule`
(`Services/MerchantMatcher.swift`) auto-suggests that rule's `type` until the
user directly edits the type control themselves; if the final saved `type`
diverges from the rule's suggestion, `isManualOverride = true` is set,
protecting that transaction from future retag passes. No match (or the user
accepting the suggestion as-is) means `isManualOverride = false`. Goal
attribution auto-selects the sole active goal when exactly one exists;
otherwise (zero or 2+ active goals) it defaults to "Unattributed" and — only
when 2+ active goals exist — requires an explicit pick or confirm before save
is enabled (`TransactionEntryValidator.goalAttributionRequirement`, reusing
`TodayScreenCalculator.activeGoals` as the sole "active goal" source of
truth, not a second lifecycle model).

**Merchant rules** (adq.3): `Features/Transactions/MerchantRulesView.swift`
(reachable via a toolbar link from the Transactions tab, not its own tab —
the spec's 4-tab IA is locked) lists/creates/edits/deletes `MerchantRule`s
through `Features/Transactions/MerchantRuleEntryView.swift`, validated by
`Services/MerchantRuleValidator.swift` (non-empty merchant name, required
type with no silent default, case-insensitive duplicate-name rejection).
Creating or editing a rule such that its `merchantName`/`type` actually
changes immediately retags every existing, non-manually-overridden
`SpendTransaction` with a case-insensitively matching `merchantName` to the
rule's `type` — the diff (does this edit even need to retag) and the
match/mutation logic live in `Services/MerchantRuleRetagCalculator.swift`
(pure, unit-tested), and the rule mutation + retag mutation are combined into
one atomic `modelContext.save()` via `PersistenceSaveHelper`, not two
sequential saves. A no-op edit (same name/type) never refires the retag.
Deleting a rule is inert with respect to existing transactions — no
retroactive untagging.

`MerchantMatcher` is the single shared matching engine behind both the entry
form's auto-suggest and the retag pass, exposed as a standalone `Services/`
type (not private to a view) so reservoir-adq.4's Plaid import-time
auto-tagging can call it directly without reimplementing the match rule.

**Plaid Link + Keychain token storage** (adq.6.1, foundation only —
transaction import itself is documented separately below, adq.6.3):
`Services/Plaid/` is a new
architectural boundary isolating the Plaid LinkKit SDK per STANDARDS §4.
`PlaidService` (`Services/Plaid/PlaidService.swift`) is a LinkKit-free
protocol — no `LinkKit` type appears in its public surface — exposing
`startLink()`, `handleLinkSuccess`/`handleLinkExit`, and observable
`isPresentingLink`/`linkToken`/`isExchangingToken`/`linkedItem`/
`presentedError` state. `PlaidServiceLive` is the concrete implementation and,
together with `PlaidLinkPresentationView`, the only place `import LinkKit`
appears anywhere in the app. It owns two responsibilities:
  - The LinkKit 7.x session lifecycle (`Plaid.createPlaidLinkSession`,
    session-based, not the older `Handler` API), presented via
    `PlaidLinkPresentationView`'s `.sheet()` modifier.
  - Direct-from-device REST calls to Plaid's Sandbox or Production API
    (`/link/token/create`, `/item/public_token/exchange`) — no backend/proxy,
    consistent with this app's no-backend architecture; `client_id`,
    `PLAID_SANDBOX_SECRET`, and `PLAID_PRODUCTION_SECRET` are embedded via
    `Config/Plaid.xcconfig` (committed, safe placeholder defaults — see
    "Plaid setup" under Technical details below for how real credentials get
    layered in via the gitignored `Config/Plaid.local.xcconfig`) into the
    app's Info.plist at build time. `client_id` is a single value shared
    across both environments (Plaid's own account model) — only the
    `secret` differs.

  **Sandbox/Production environment switching** (adq.6.2): `PlaidEnvironment`
  (`Services/Plaid/PlaidEnvironment.swift`) is a `.sandbox`/`.production`
  enum resolving each environment's base URL. `PlaidEnvironmentStore` (also
  in that file, behind a `PlaidEnvironmentStoring` protocol) persists the
  chosen environment in `UserDefaults` — a mode flag, not a secret, so it
  is deliberately not Keychain — and defaults to `.sandbox`. `PlaidServiceLive`
  reads `environmentStore.current` at the top of every Link/token call
  (`createLinkToken()`, `exchangePublicToken(_:)`), not once at init, so
  flipping the in-app toggle takes effect on the next call with no rebuild
  or relaunch. The toggle lives on the Settings tab (`SettingsView`, adq.7):
  a segmented Sandbox/Production picker whose binding intercepts any attempt
  to select Production and routes it through a confirmation dialog ("This
  will use real bank data...") before applying — selecting Sandbox applies
  immediately, given the asymmetric real-money risk.

  OAuth-institution redirects are handled by LinkKit itself
  (`ASWebAuthenticationSession` under the hood) once the app has the
  Associated Domains entitlement (`Reservoir.entitlements`, generated from
  `project.yml`'s `targets.Reservoir.entitlements` —
  `applinks:johnpease.github.io`) and an `apple-app-site-association` file is
  hosted at `https://johnpease.github.io/.well-known/apple-app-site-association`
  (a separate `johnpease.github.io` GitHub Pages repo, not part of this repo)
  naming this app's `appID` and the `/oauth` path. The redirect URI passed to
  `/link/token/create` (`PlaidOAuthRedirect.url` in `PlaidServiceLive.swift`,
  `https://johnpease.github.io/oauth`) must also be registered as an allowed
  redirect URI in the Plaid dashboard. Plaid's dashboard now requires an
  `https` redirect URI — the custom URL scheme this app originally used
  (`com.johnpease.reservoir.plaid://oauth`) is no longer accepted. No
  app-side URL-handling code (`onOpenURL`, `application(_:continue:)`, or any
  LinkKit continuation call) is needed: LinkKit's session-based `.sheet()`
  presentation resumes automatically once the system completes the
  associated-domains-backed `ASWebAuthenticationSession` — confirmed against
  LinkKit 7.0.2's public interface (no `continue`/`resume`-style API exists)
  and Plaid's own `LinkDemo-SwiftUI` sample app, which has no URL-handling
  code anywhere in its `App` entry point or session example view.

  **Sync log (reservoir-bz5)**: every `/transactions/sync` run is recorded in a
  capped (500 lines) JSON file in Application Support (`SyncLogStore`,
  `Services/Plaid/SyncLogStore.swift`) and shown under Settings > Sync log, with
  share and clear buttons. Each line is a trigger, per-page counts (including how
  many transactions Plaid flagged `pending`), the newest `added` date, `has_more`,
  Plaid's update status, or the error code. It never records merchants, amounts,
  full item IDs or tokens.

  **Pending transactions (reservoir-z4p)**: Plaid pending charges are imported like
  any other and keep counting toward the limit, budget and goals. `SchemaV10` adds
  `SpendTransaction.isPending` (lightweight migration); rows show a "Pending" tag on
  Today and Transactions (`TransactionRowView`). When the posted version arrives
  (`pending_transaction_id`), the importer updates the same row in place (new Plaid ID,
  Plaid's amount/date/merchant, `isPending` off) so type, goal and merge state survive;
  a pending charge Plaid drops is deleted. If Plaid delivers `removed` on an earlier
  page than the posted `added`, the edits on that row are lost. The account-backfill
  flag key was bumped to `v2` so every item replays once and refreshes `isPending` on
  rows imported before the field existed.

  **Categories (reservoir-27a)**: `SchemaV11` adds `SpendTransaction.category` and
  `categoryDetailed` (lightweight migration), Plaid's `personal_finance_category`
  primary and detailed labels stored raw (for example `FOOD_AND_DRINK`). New and
  modified imports fill them in. The account-backfill flag key was bumped to `v3` so
  every item replays once and fills them on existing rows. A card above Recent
  transactions on Today (`CategorySummaryCard`: the month's top category and total)
  opens "Spending by category" (`CategoryBreakdownView`, grouping in
  `CategorySpendCalculator`): one month at a time, largest first, with an
  "Uncategorized" row for manual entries and anything Plaid did not label. Each row
  shows its change against the month before (reservoir-hnt); for the month in progress
  that is the same days of last month, not all of it. Tapping a row opens
  `CategoryTrendView`, six monthly bars for that category plus the earlier-months
  average, a "See [month] charges" link to that month's charges
  (`CategoryChargesView`), and (reservoir-e1y) a "Within [category]" split by Plaid's
  detailed label (Restaurant, Coffee, Groceries...), each row linking to its charges.
  Rows on Today and Transactions show the category after the time, and the
  Transactions tab has a category menu (reservoir-473) that appears once any charge is
  categorized. "Higher than usual" callouts (reservoir-qj2, `CategorySpendCalculator.callouts`)
  flag a category at least 1.5x and $25 above its average for up to five earlier months
  (at least two, none before the first month with data, usual at least $20); they show
  on the breakdown, the category's trend screen and, for the top one, Today's card. The
  medium widget's month panel adds a "Top: [category] $X" line (reservoir-x19, optional
  `topCategory` in `WidgetSnapshot.MonthProgress`).

  **More on categories**: the category screen also has a 6/12-month toggle (reservoir-35r)
  and, when the history reaches back a year, a "last year" line; a "Top merchants" list
  (reservoir-9n1, five largest, each linking to its charges); and a day-of-week chart
  (reservoir-me1, needs at least 8 charges in the range). The breakdown links to
  "Recurring charges" (reservoir-o0a, `RecurringChargeCalculator`): merchants with one
  charge in each of at least three months, about a month apart, similar amounts (60%
  within 15% of the median), charged again in the last 45 days; flagged "New" (first seen
  within 100 days, and only when the data reaches back at least 60 days before that first charge) or with the previous amount when the price moved by at least 5% and
  $1. A best guess from stored history. Past months in the budget review list each
  month's top three categories among the counted spend (reservoir-d5m). Active goal
  cards add a line (reservoir-11z, `GoalImpactCalculator`) estimating how many days
  sooner the goal would finish if the biggest discretionary category (food and drink,
  entertainment, general merchandise, personal care or travel, averaged over the last
  up-to-three full months, at least two) were cut by a quarter; it uses the Simulation
  segment's model, so days sooner = extra per day x days remaining / daily base. Hidden
  when under a week remains or the result rounds to under a day. Read-only: there is no
  way to change a category yet.

  **Card statements (reservoir-17g)**: the Statements tab draws each statement as a bar over its date range, one lane per card, with a summary and its charges under the selected bar. It covers each linked
  credit card (account `type` "credit") showing what it will bill. You choose the day each card's statement
  closes and the day its payment is due (stored per account by `CardCycleStore` in `UserDefaults`, beside the
  linked accounts, so no SwiftData migration). `StatementCycleCalculator` builds the cycles: a cycle runs from
  the day after the previous closing to the closing day inclusive, a closing or due day past the end of a short
  month is clamped, and the due date is the first due day after the closing. The lanes show each
  statement as a bar over its dates with a flag at its due date and a line for today; tapping a bar selects
  it and shows its summary (range, open or due status, total) with every charge inside it listed below, which
  can be sorted by date or amount and grouped by category; tapping the bar again hides them. A statement's total is every imported charge on that card in the cycle,
  fixed charges included because the bill includes them; refunds and credits are not imported, so a bill with
  refunds will be a little lower. There is no Plaid Liabilities lookup.

  **Looking ahead (reservoir-nm8, 2zf, 1cm, cn4)**: Today shows a "Coming up" card (below Recent transactions)
  (`UpcomingBillsCard`) listing recurring charges expected from two days ago through the
  next seven days, with a combined total, linking to the recurring list. The expected date
  is the charge's usual day of the month in the month after its last charge (clamped to
  the month's length; a date within 15 days of the last charge, as when a bill posted early,
  moves a month on); one more than two days late drops off. Amounts are the current
  price. It is informational and does not change the daily limit. The recurring list's
  header gives the monthly and yearly total and, when prices moved, the net monthly
  change. The breakdown adds "On pace to run high" (`CategorySpendCalculator.projections`):
  from the seventh day of the month, categories with at least two charges whose spend so
  far, spread over the whole month, would end at least 1.25x and $25 above their usual
  (same data rules as the callouts; whatever "Higher than usual" already reports is left
  out). A charge at least 2.5x and $40 above its merchant's median over the last year (at
  least three strictly earlier charges; subscriptions excluded) shows "Usually about $X"
  in red on its row (`CategorySpendCalculator.outliers`).

  A manual entry merged with its Plaid match takes Plaid's category, and a queued merge
  decision remembers the incoming category (`PendingTransactionMerge`, `SchemaV12`) so
  "Merge" or "Keep both" after a relaunch categorizes the row too. The category trend
  screen's "Average of the earlier N months" uses the same rule as the callouts (up to five
  months, none before the data begins, at least two).

  **Re-scan (reservoir-kuc)**: Settings > Re-scan Plaid (read-only) pulls each
  item's full history from a nil cursor (`runDiagnosticRescan()`) and reports how
  many transactions Plaid holds, the newest date, and how many are missing from the
  app. It writes no transactions, accounts, cursor or backfill flag, and the result
  is counts and dates only. Use it to tell a stale cursor from data Plaid has not
  received yet.

  **Data freshness (reservoir-3oe)**: Chase data reaches Plaid about a day late,
  so Today and Transactions show a caption like "Synced 3:12 PM · latest imported
  charge yesterday" (`DataFreshnessCalculator`, `DataFreshnessLabel`). The sync
  time is the last run that finished a clean pass with no error
  (`LastSyncStore`, `UserDefaults`); it is hidden for manual-only users.

  `KeychainService` (`Services/Plaid/KeychainService.swift`) wraps the
  `Security` framework's generic-password APIs directly — no third-party
  dependency, since iOS ships no SwiftData/Keychain bridge. The Plaid
  `access_token` is stored with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`
  (survives background refresh, never iCloud-synced/exportable). **Multi-item
  storage (reservoir-loc.1)**: `KeychainService` itself stays generically keyed
  (`save(_:for:)`/`read(for:)`/`delete(for:)` take a plain `String`), but the
  key each linked item's token is stored under is now scoped per item ID —
  `PlaidKeychainKey.accessToken(itemID:)`, a function, not the fixed constant
  an earlier single-item version of this story used. Non-secret linked-item
  metadata (institution name, item ID, linked date, and — since adq.6.5 —
  a `needsAttention` flag) lives in `UserDefaults` behind `LinkedItemStore`
  (`Services/Plaid/LinkedItemStore.swift`, a `LinkedItemStoring` protocol +
  `UserDefaults`-backed live implementation, same pattern as
  `KeychainServicing`/`PlaidSyncCursorStoring`), consistent with PROJECT_SPEC's
  "no `User` entity" note that app-wide settings outside SwiftData belong
  there. `LinkedItemStore` persists an **unbounded collection** of `LinkedItem`
  (still a plain `Codable` struct, not a SwiftData `@Model` — an explicit
  product-lead call, since a struct collection JSON-encoded into one
  `UserDefaults` entry is sufficient at this app's scale), keyed by item ID:
  `loadAll()` returns every linked item; `save(_:)` **upserts by `itemID`**
  (replaces a matching entry in place, appends otherwise) rather than
  overwriting the whole collection — the fix for a real data-loss bug where
  linking a second account used to silently destroy the first account's
  stored token/metadata; `remove(itemID:)` and `setNeedsAttention(_:itemID:)`
  round out the surface. `PlaidSyncCursorStore` is keyed by `(environment,
  itemID)` for the same reason — two linked items within the same environment
  have unrelated transaction histories and must not share a `/transactions
  /sync` cursor. Both `PlaidServiceLive` (owns *when* to read/write it — init,
  a successful Link/relink/unlink, an environment change, always upserting/
  removing only the one item a given operation concerns) and
  `TransactionImportService` (sets `needsAttention` on a classified item-auth
  error, reads it for the Today-screen badge — still single-item-at-a-time
  usage; iterating every linked item's own sync/dedup is reservoir-loc.2's
  scope, not this story's) depend on this one store via constructor-parameter
  DI — see "Item relink / connection-status UX" and "Settings tab" below.
  `SavingsGoal.associatedItemIDs: [String]` (`SchemaV6`) records which linked
  item(s) a goal is associated with; `GoalAccountAssociationService`
  (`Services/GoalAccountAssociationService.swift`) is the single choke point
  enforcing "at most one goal per item ID at a time" — associating an item
  already held by another goal moves it (an implicit "steal," not an error),
  atomically via `PersistenceSaveHelper`. No UI to manage more than one
  account exists yet (reservoir-loc.3); this story is the storage/schema
  foundation underneath it.

  `PlaidErrorClassifier` (`Services/Plaid/PlaidErrorClassifier.swift`) is a
  pure function classifying any Link or exchange failure into `.network` vs
  `.plaidSide`, driving the two distinct, coarse user-facing messages shown
  by default (raw Plaid `errorCode`/`errorType` strings never drive that
  default copy). `TransactionImportService` separately retains the raw error
  as `presentedErrorDetail` for an opt-in "technical details" reveal
  (adq.6.4, `TransactionsView`'s tappable error banner) rather than
  discarding it. It takes a LinkKit-free `PlaidFailureInput` so it stays reusable
  without pulling in the SDK — reservoir-adq.6.5 (item relink / connection-
  status UX) reuses this same classifier for `ITEM_LOGIN_REQUIRED`-style
  import-time errors rather than duplicating the logic.

  The Settings tab (`SettingsView`, adq.7 — see "Settings tab" below) is the
  permanent, real entry point for all of this: linking, relinking, and
  unlinking, plus the Sandbox/Production toggle above.

**Transaction import + dedup/merge prompt** (adq.6.3, absorbs adq.4's
former "MerchantRule auto-tagging at import" scope): pulls transactions from
the linked Plaid item via `/transactions/sync` (cursor-based, no
`/transactions/get` fallback), maps them to `SpendTransaction`, and — the
core trust-preserving mechanic PROJECT_SPEC calls out as non-deferrable for
MVP — dedups against existing manual entries before saving, so nothing gets
double-counted.
  - `TransactionImportService` (`Services/Plaid/TransactionImportService.swift`,
    `@Observable @MainActor`, same idiom as `PlaidServiceLive`) owns
    orchestration: it takes a `ModelContext` directly and performs its own
    `FetchDescriptor` fetches rather than requiring a caller to pass in
    already-`@Query`'d arrays, since a future story (adq.6.4) will trigger
    imports from app-lifecycle events with no view necessarily present. It
    also declares the `/transactions/sync` wire DTOs and makes the direct
    REST call itself (a small, duplicated `post(_:body:)` helper mirroring
    `PlaidServiceLive`'s own — accepted boilerplate duplication, not the
    business-logic duplication STANDARDS §3 targets, with only two Plaid
    REST call sites in the app today).
  - `PlaidTransactionMapper` (`Services/PlaidTransactionMapper.swift`, pure)
    maps Plaid's wire shape to `MappedPlaidTransaction`. Plaid's `amount` is
    positive for a debit/expense and negative for a credit/income (verified
    against Plaid's `/transactions/sync` docs) — this app has no
    income-tracking concept, so a Plaid `amount <= 0` is skipped entirely
    (`map` returns `nil`) rather than sign-flipped into positive spend.
  - `TransactionDedupMatcher` (`Services/TransactionDedupMatcher.swift`,
    pure) finds a same-day (device-local calendar day) + exact-amount +
    case-insensitive-exact-merchant match against existing *manual* entries
    (no fuzzy/substring matching, per PROJECT_SPEC), and applies the
    "Merge" resolution (Plaid's amount/date/merchantName win; `type`/
    `isManualOverride`/`savingsGoal` are preserved from the manual entry).
  - On a dedup match, the transaction is queued (`pendingMergeDecision`) and
    surfaced via `MergePromptConfirmation` (`Shared/MergePromptConfirmation.swift`,
    a `deleteConfirmation`-style but distinct two-choice — "Merge" / "Keep
    both" — confirmation, since neither choice is destructive and there's no
    "Cancel"). On no match (or "Keep both"), the transaction is saved as a
    new `SpendTransaction` with `entryMethod = .imported`, run through the
    same `MerchantMatcher` used by manual entry (adq.3), and attributed to a
    `SavingsGoal` per the existing `TransactionEntryValidator
    .GoalAttributionRequirement` policy (0 goals → unattributed, 1 active
    goal → auto-assigned, 2+ → unattributed, no silent guessing).
  - `/transactions/sync`'s `modified` and `removed` lists are also handled,
    not just `added`: `modified` upserts Plaid's values (re-running
    `MerchantMatcher` only when `isManualOverride == false`); `removed`
    auto-deletes a pure import but *reverts* a merge-derived row back to
    `entryMethod = .manual` instead of deleting it, protecting the user's
    original manual entry — distinguished by the new
    `SpendTransaction.wasMergedFromManual` field (`SchemaV4`, see "Data
    model" below).
  - `PlaidSyncCursorStore` (`Services/Plaid/PlaidSyncCursorStore.swift`,
    `UserDefaults`-backed, behind `PlaidSyncCursorStoring`, mirroring
    `PlaidEnvironmentStore`'s shape) persists the sync cursor scoped
    per-`(PlaidEnvironment, itemID)` (reservoir-loc.1 — originally
    environment-only) — Sandbox and Production are unrelated transaction
    histories, and so are two distinct linked items within the same
    environment — and is invalidated via the same `onChange` hook
    `PlaidServiceLive` already uses to clear the linked-item/Keychain state
    on an environment switch (one invalidation path, not two), which now
    iterates every item `LinkedItemStore.loadAll()` reports rather than a
    single fixed one. A sync page's cursor only advances past transactions
    that saved successfully
    or were queued for a merge decision (a queued item counts as
    "handled" — Plaid won't redeliver an already-acknowledged `added` item
    once the cursor moves past it); a genuine save failure blocks the
    advance so that item is retried on the next sync. Each write goes
    through the existing `PersistenceSaveHelper.saveOrRollback`/
    `deleteWithRollback`, with a failed transaction's save logged and
    skipped rather than failing the whole import batch.
  - No manual "Import transactions" trigger exists in the shipped UI —
    foreground/pull-to-refresh triggers (adq.6.4, below) are the only
    production-facing ways an import runs.

**Foreground refresh + pull-to-refresh triggers** (adq.6.4): wires
`TransactionImportService` to its two real, permanent triggers per
PROJECT_SPEC's locked "no webhooks/no background timer" decision (since
relaxed for one best-effort iOS background refresh, see "Background refresh
(reservoir-kqy)") — a manual debug button is no longer the only way to run an import.
  - `AppServices` (`App/AppServices.swift`), built once by `ReservoirApp`, owns the
    app's one shared `TransactionImportService` instance, which `RootTabView`
    injects to every tab via `.environment(_:)` — exactly one
    `mergeQueue`/`isImporting` for the whole app, not one per tab/view (and
    the background refresh shares it rather than building a second).
  - `RootTabView` observes `\.scenePhase` and calls
    `TransactionImportService.handleScenePhaseTransition(to:)` on every
    change. SwiftUI fires `.onChange(of: scenePhase)` once per discrete phase
    change, not once per multi-step transition — a real return from
    background arrives as separate `.background`, `.inactive`, `.active`
    calls, not one call spanning both endpoints — so this method tracks
    `hasBackgroundedSinceActive` across calls rather than comparing a single
    call's old/new pair: cold launch's `.inactive → .active` sequence never
    passes through `.background` first, so it's correctly excluded, while a
    genuine backgrounding arms the next `.active` transition to trigger
    exactly one import (code-review finding on this same PR — the original
    `(oldPhase, newPhase)` comparison could never match a real device
    transition).
  - `TransactionsView` (`Features/Transactions/TransactionsView.swift`) adds
    `.refreshable { await importService?.runImport() }` on its transaction
    list — pull-to-refresh calls the exact same `runImport()` entry point,
    no duplicated import logic. A failed import (foreground- or
    pull-to-refresh-triggered) now also surfaces `presentedError` as a
    tappable, non-blocking red banner above the list — tapping it reveals
    `presentedErrorDetail` (the underlying raw error, retained by
    `TransactionImportService` rather than discarded at classification time)
    in a "Technical details" sheet. Previously this failure was silent
    (code-review finding); the raw detail is an explicit, opt-in reveal
    rather than shown by default, keeping `PlaidErrorCategory`'s coarse
    default copy unchanged.
  - The merge-prompt confirmation (`mergePromptConfirmation`) moved from
    `PlaidDebugLinkView` up to `RootTabView`, bound to the shared instance's
    `pendingMergeDecision`, so a merge prompt raised by a foreground- or
    pull-to-refresh-triggered import surfaces regardless of which tab is
    active.

**Item relink / update-mode + connection-status UX** (adq.6.5): without
webhooks, this app only discovers a broken bank connection (most commonly
Plaid's `ITEM_LOGIN_REQUIRED` — the bank requires re-authentication after a
password change, MFA re-verification, etc.) the next time it tries to fetch,
so a persistent "needs attention" state is required rather than a one-time
error toast a flaky connection would falsely trigger.
  - **Bug fix, not just a classifier extension**: `TransactionImportService
    .post(_:body:baseURL:)` previously discarded the response body on any
    non-2xx status, throwing a bare `URLError(.badServerResponse)` — this
    made `ITEM_LOGIN_REQUIRED` (carried in that JSON body) unreachable. It
    now decodes the body as `PlaidAPIErrorBody` on failure and throws a
    `PlaidAPIError(errorType:errorCode:)` when at least one of those fields
    is present, preserving the old `URLError(.badServerResponse)` behavior
    exactly for every other failure shape (malformed JSON, an HTML error
    page, a genuine network/transport error never reaching this method at
    all).
  - `PlaidErrorClassifier` gained a new `.itemLoginRequired` category and
    `.itemError(errorType:errorCode:)` input case: `errorCode ==
    "ITEM_LOGIN_REQUIRED"` classifies distinctly (drives the persistent UI
    below); any other item-level code falls back to the existing
    `.plaidSide` generic-error-plus-retry treatment — this story only
    resolves the one well-defined case Plaid's own model requires user
    action for.
  - `TransactionImportService.needsAttention` (published, synced from
    `LinkedItemStore` at init and at the start of every `runImport()`) is set
    `true` only when a genuine `ITEM_LOGIN_REQUIRED` is classified — a
    transient/network error during a foreground or pull-to-refresh import
    never sets it, so a flaky connection can't falsely trip the persistent
    UI. A `refreshNeedsAttention()` method re-reads the flag on demand, used
    right after a successful relink so the UI clears immediately rather than
    waiting for the next import.
  - **Reconnect flow**: `PlaidService`/`PlaidServiceLive` gained
    `startRelink(for:) async`, opening Plaid Link in **update mode** — a
    `link_token` scoped to the existing item's `access_token`, with
    `products` omitted entirely, per Plaid's update-mode API contract. No
    `LinkKit` client-side changes were needed: the existing
    `PlaidLinkPresentationView` `.sheet()` wiring works unchanged once handed
    an update-mode-flavored token. On success, `handleRelinkSuccess()` clears
    `needsAttention` via `LinkedItemStore` — no token re-exchange, since
    Plaid's `access_token` doesn't change in update mode.
  - **UI**: the reconnect affordance is a "Relink" button on the Settings
    tab (`SettingsView`, adq.7 — see "Settings tab" below), which calls
    `startRelink(for:)` (not `startLink()`, which would create a duplicate
    item/token rather than repairing the existing one). `needsAttention`
    surfaces as a native `.badge(_:)` on the Settings tab item itself
    (`App/RootTabView.swift`) rather than a separate indicator elsewhere —
    Settings already has its own tab-bar entry point, so a second gear-icon
    overlay on the Today screen (this story's original design, since removed
    as a code-review follow-up) was a redundant navigation affordance with
    only its status-signal half actually earning its place; a badge on the
    tab that owns the state is the more direct home for it.
  - **Testing**: `ITEM_LOGIN_REQUIRED` classification and the
    `needsAttention`-setting/not-setting behavior (item error vs. transient/
    network error) are unit tested (`PlaidErrorClassifierTests`,
    `TransactionImportServiceTests`). `startRelink(for:)`'s exact update-mode
    request shape (`access_token` present, `products` absent) is unit tested
    against `PlaidServiceLive` (`PlaidServiceLiveTests`). Tapping "Relink"
    and the Settings tab-bar badge are covered by
    `ReservoirUITests/PlaidRelinkUITests.swift` via a new scripted
    `URLProtocol` (`UITEST_PLAID_IMPORT_SCENARIO=itemLoginRequired`,
    consistent with the existing `PlaidForcedFailureURLProtocol`/
    `PlaidImportMergePromptURLProtocol` convention) — XCUITest exposes a
    SwiftUI tab-bar badge as the tab button's `.value` (`"!"` when set,
    `""` when absent, confirmed empirically). The full "reconnect
    clears needsAttention, next refresh resumes normally" round trip against
    Plaid Sandbox is **manual verification only** (matches the existing
    posture for transient-error coverage; this test area already has two
    flakiness beads, reservoir-bdy/reservoir-tq7) — see the manual-steps
    comment at the bottom of `PlaidRelinkUITests.swift`.

**Post-link auto-import** (reservoir-xle): after a successful fresh Link,
`PlaidServiceLive.handleLinkSuccess` fires its opt-in `onLinkSuccess(itemID)`
hook only once the Keychain token AND `LinkedItem` are saved (never on an
exchange/Keychain failure). `SettingsView` wires it (alongside
`onRelinkSuccess`, in `onAppear` and when the shared import service arrives) to
`TransactionImportService.runImportAfterLink(itemID:)`, so the hook is live
once Settings has appeared, which is always true because Link is launched from
Settings. That entry point shares one core (`performImport`) with
`runImport()` but tracks the poll separately (`initialImportItemID`) and does
NOT set `isImporting`, so pull-to-refresh and foreground syncs keep working
during the up-to-~89s wait: they sync every other linked item, skip the polled
item, never poll on NOT_READY themselves, and hand any queued post-link items
to a detached drain rather than waiting on them. No item is ever synced by two
runs at once (an in-flight item set guards cursor writes). If the item is
unlinked mid-poll, the loop exits without inserting rows or writing a cursor.
Cancelled requests end quietly with no error banner. Plaid's
`/transactions/sync` does not error while an item's first pull runs; it returns
empty arrays with `transactions_update_status: NOT_READY`, so the loop re-calls
with backoff (2, 4, 8, 15, 30, 30s; injectable sleeper) until data arrives,
then stops; the remainder backfills on the next normal sync. Pure helpers
live in `PlaidSyncReadiness`; an empty not-ready page or a nil/empty
`next_cursor` never persists a cursor. Fresh-link tokens request
`transactions.days_requested = 730` (`PlaidLinkOptions`); relink tokens don't.
UI: the Transactions empty state shows "Importing your transactions…" while the
loop runs, then (if Plaid still isn't ready) a non-error "Still fetching your
transactions" state with a Refresh button; the empty state is also
pull-to-refreshable. The linked-account row in Settings shows a small spinner.
Callers that find a fully linked app unsynced still self-heal on the next
foreground sync or pull-to-refresh. Link-flow state (`isPresentingLink`, session, pin,
relink target) is reset on unlink and at the start of every flow, and the
"Link another account" button is disabled while Link is presenting
(reservoir-brn; root cause of the dead-button report is not proven, so
`startLink`/exit/success paths also log via os_log).

**Settings tab** (adq.7): `Features/Settings/SettingsView.swift` is the real,
shipped Settings screen, replacing the `#if DEBUG`-only `PlaidDebugLinkView`
that stood in for it during adq.6.1–6.5. Scoped to linked-account management
only — goal management (create/edit/delete) lives entirely on the Goals tab
(adq.5), and there is no starting-balance field here: that's a per-goal value
collected at goal creation (`GoalFormView`) and immutable after, not an
app-wide setting.
  - **Environment section**: the Sandbox/Production segmented picker and its
    switch-to-Production confirmation dialog, described under "Sandbox/
    Production environment switching" above.
  - **Linked accounts section** (reservoir-loc.3 rebuilt this from a single
    `if let linkedItem` block into an unbounded `ForEach` over
    `PlaidServiceLive.linkedItems` — no fixed cap on how many accounts can be
    linked): one row per linked item, each showing that item's institution
    name/item ID, its own inline "needs attention" message
    (`PlaidErrorText(error: .itemLoginRequired)`, reading the item's own
    `LinkedItem.needsAttention` — genuinely per-item data now, not a shared
    scalar), and its own "Relink"/"Unlink" buttons scoped to that specific
    item. A persistent "Link another account" button below the list is
    always available (never gated on whether anything is already linked) and
    calls `startLink()`, which appends a new item without disturbing any
    existing one. See "Plaid Link + Keychain token storage" and "Item relink
    / update-mode + connection-status UX" above.
  - **Unlink**: each row's destructive "Unlink" button, gated by a
    confirmation dialog ("Unlink \<institution\>?") offering two choices plus
    Cancel: "Unlink and delete its transactions" (first/default, so relinking
    starts fresh) and "Unlink and keep transactions". The message warns that
    deleting also removes any edits or goal assignments on those
    transactions, and that keeping may create duplicates if the account is
    relinked (relinking mints a new Plaid item_id and restarts the sync
    cursor). The dialog is the shared `deleteConfirmation` modifier with an
    optional secondary action. On confirm, `SettingsView` auto-dissociates the
    item from its goal (`GoalAccountAssociationService.dissociate`), then calls
    `TransactionImportService.removeLocalData(forItemID:deleteTransactions:)`,
    which in one save discards that item's queued merge decisions and, for the
    delete choice, deletes `SpendTransaction` rows with that `plaidItemID` that
    are purely imported. Manual rows and manual rows merged with an import
    (`wasMergedFromManual`) are always kept; goal totals are derived from
    `SavingsGoal.transactions`, so they stay consistent. A failure is shown in
    a "Couldn't save" alert and the item stays linked. Finally
    `PlaidServiceLive.unlink(_ item:)` clears that item's `LinkedItemStore`
    entry, Keychain access token, sync cursor, account-backfill flag and
    `LinkedAccountStore` accounts (reservoir-wo1; both choices, since the
    cursor is orphaned either way). If the monthly budget includes any of the
    item's accounts the confirmation adds a line saying so, and the accounts are
    pruned from the budget's selection (`BudgetAccountService.prune`, before the
    store is cleared); kept transactions then stop counting toward the budget.
  - **Account capture and backfill** (reservoir-j8t; feeds the monthly budget).
    `/transactions/sync` transactions carry an `account_id` (decoded
    optionally, also on `removed` entries) and each response a top-level
    `accounts` array. `account_id` flows through `PlaidTransactionMapper`
    (`MappedPlaidTransaction.accountID`) and is stamped onto
    `SpendTransaction.plaidAccountID` / `PendingTransactionMerge.plaidAccountID`
    on new imports, "Keep both", "Merge" (`TransactionDedupMatcher.applyMerge`),
    and `modified` events. Account metadata (`LinkedAccount`: account ID, item
    ID, name, official name, mask, type, subtype, institution name) is kept in
    `LinkedAccountStore` (`Services/Plaid/LinkedAccountStore.swift`,
    `UserDefaults` JSON behind `LinkedAccountStoring`, same pattern as
    `LinkedItemStore`). Each page lists only the accounts its own transactions
    reference and a no-change sync returns `accounts: []`, so pages are
    **upsert-merged by `account_id` and absence never deletes**. An item's
    accounts are removed on unlink and on environment change.
    **Safe replay**: in the `added` loop, before dedup matching, a transaction
    whose `plaidTransactionID` already exists locally only gets a nil
    `plaidAccountID` stamped (never overwritten); type, overrides, goal link,
    merge state, amount/date/merchant are untouched and no merge prompt is
    queued (this also keeps `@Attribute(.unique)` from ever upserting over an
    existing row). **One-time backfill**: `PlaidAccountBackfillStore` holds a
    per-`(environment, itemID)` "done" flag beside the sync cursor. An item with
    a stored cursor and no flag gets two passes in one run: (1) the ordinary
    incremental sync from the stored cursor, so anything added, modified or
    removed since that cursor is applied normally and the cursor advances as
    usual; then (2) a **stamp-only replay** of full history from a nil cursor
    (up to 730 days) that only writes `plaidAccountID` onto rows (and queued
    merge decisions) that already exist locally. The replay inserts, updates and
    deletes nothing, ignores `modified`/`removed`, and its cursors are never
    persisted. Consequences worth knowing: a Plaid transaction with no local row
    (one you deleted, a credit that was never imported) is **not** re-added by
    the backfill, and a local row Plaid no longer reports stays without an
    account (so it never counts toward a budget). The flag is set only when the
    replay pass completes (`has_more == false`, every page handled, item still
    linked); an error, cancellation or unlink mid-pass leaves it unset and the
    next sync repeats both passes. A fresh link has no stored cursor, so it needs
    no replay and sets the flag after its first complete pass. `TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION` restarts the
    pagination from its starting cursor (up to 3 times) instead of surfacing an
    error. `TransactionImportService.isAccountBackfillComplete` tells later UI
    whether every healthy linked item has finished (to show "Syncing account
    data..."); items needing relink are excluded.
    - **Launch trigger and stuck cursors** (reservoir-0fq): imports otherwise start only on a
      background-to-active transition or pull-to-refresh, so `RootTabView` and the budget form call
      `runAccountBackfillIfNeeded()` when any healthy item has no backfill flag (an upgraded item
      owing the replay, or a fresh link whose first pass never finished), and the account picker
      shows "Syncing account data…" until it completes. An item whose attempt fails this session
      stops gating the budget: `hasUnsyncedAccounts` makes the Plans card say spending may be
      missing, and the picker says account details couldn't be loaded; a later success clears it. If Plaid rejects an item's
      stored cursor with `TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION` before returning any page,
      the cursor is dropped once and that item re-syncs from the beginning (idempotent for rows we
      already hold; a transaction deleted locally can reappear). If the fresh start fails too, the
      old cursor is restored and the error surfaces.
  - **Remove transactions from unlinked accounts** (reservoir-xxm): a
    destructive button in its own Settings section, shown only when leftovers
    exist (hidden otherwise) and disabled while any import is running. It
    cleans up data stranded by unlinks that predate the delete/keep choice (or
    chose "keep"). `TransactionImportService.removeOrphanedLocalData()` deletes
    imported `SpendTransaction` rows whose `plaidItemID` is not among
    `LinkedItemStore.loadAll()`, discards `PendingTransactionMerge` records for
    non-linked items, and, after the save succeeds, clears
    `plaid.syncCursor.<env>.<itemID>` cursors for non-linked items in every
    environment (`PlaidSyncCursorStoring.storedEntries()` enumerates them).
    Scoping matches unlink-delete: manual rows and manual rows merged with an
    import are never deleted, and rows or pending merges with a nil/empty
    `plaidItemID` (legacy) are left alone because they can't be attributed to
    an unlinked account. A confirmation (the shared `deleteConfirmation`) states
    the transaction count and that edits/goal assignments are lost. One
    `saveOrRollback` (rollback restores rows and goal links), shared with
    `removeLocalData` via a private helper; failure shows the "Couldn't save"
    alert.
  - Both "Relink" and "Unlink" call `TransactionImportService
    .refreshNeedsAttention()` on success so the Settings tab-bar badge
    clears immediately rather than waiting for the next import.
  - `SettingsView` has no goal-picker UI of its own — associating a linked
    account with a goal happens on the Goals side, in `GoalFormView` (see
    "Goal <-> account association" below). JP's call (2026-07-23): since a
    goal can span multiple accounts, "from a goal, pick which accounts feed
    it" is the natural direction, not "from an account, pick one goal."

**Goal <-> account association** (reservoir-loc.3): `GoalFormView` (both
create and edit mode) has a "Linked accounts" section listing every linked
Plaid item with a toggle, letting a goal claim zero or more accounts as its
own via `SavingsGoal.associatedItemIDs`. An item already tied to a
*different* goal shows "Currently linked to \<that goal's `displayName`\>" so
reassigning it is an informed action, not a silent steal. Enforcement of "at
most one goal per account at a time" lives entirely in
`GoalAccountAssociationService.associate(itemID:with:modelContext:)` — it
atomically detaches the item from whatever goal previously held it before
attaching it to the new one, in one `PersistenceSaveHelper.saveOrRollback`
call, so there's never a partial-move state visible to any reader. With zero
linked accounts, the section shows an inline hint ("Link an account in
Settings to associate it with this goal") rather than hiding — JP's call
(2026-08-01) — so the feature stays discoverable even before anything's
linked.
  - **Edit mode**: each toggle reads/writes `goal.associatedItemIDs`
    directly (the live SwiftData reference already held via
    `case .edit(let goal)`) and calls `associate`/`dissociate` inline,
    immediately, in the toggle's own `set`.
  - **Create mode**: the goal doesn't exist yet to associate anything
    against. Toggles instead write to a purely local
    `@State private var stagedAssociatedItemIDs: Set<String>` — never
    calling `GoalAccountAssociationService` directly — and `createGoal()`
    applies the staged selection only *after* its existing
    `saveOrRollback(mutate: insert, rollback: delete)` call returns success
    (a stable `persistentModelID` to associate against), looping
    `associate(itemID:with:modelContext:)` per staged item. This is a
    second, separate step, not folded into the goal-insert's own `mutate`
    closure — `associate` is its own self-contained atomic unit (own fetch,
    own `saveOrRollback`), and composing it into the outer `mutate` would let
    its internal `save()` commit the not-yet-validated goal insert as a side
    effect. If an item partway through the staged loop fails to associate,
    the loop stops (remaining items aren't attempted, already-associated
    ones aren't rolled back — the goal itself is validly persisted either
    way) and surfaces "Goal created, but not all accounts could be linked.
    Edit the goal to retry." via the existing `saveErrorAlert` mechanism,
    without dismissing the sheet. Cancelling out of creation is a pure no-op
    for this state — `stagedAssociatedItemIDs` is local and nothing reads it
    outside `createGoal()`.
  - The Today screen no longer has a Settings entry point of its own — the
    tab bar's Settings tab is the only way in, and (code-review follow-up)
    it now also carries the `needsAttention` badge directly, replacing the
    Today-screen gear icon this story originally shipped with. The
    placeholder `StubSheet` this tab previously fell back to when
    `needsAttention == false` is gone, along with `StubSheet` itself
    (`Features/Today/TodayStubSheets.swift`, now unused and removed — its
    other two call sites, goal creation and add-transaction, were already
    retired onto real forms in adq.5/adq.3).

**Visual design system** (Today screen redesign): the app's color/iconography
treatment is token-based rather than system-default — see `docs/DESIGN_STANDARDS.md`
for the living conventions and `docs/TODAY_SCREEN_REDESIGN_REQUIREMENTS.md` for
the screen-specific spec these were first derived from. All 13 `Reservoir*`
tokens (backgrounds, surfaces, text, and droplet-fill colors, sampled from the
app icon) are `Resources/Assets.xcassets` color sets with Any/Dark variants —
never hardcoded hex or `colorScheme ==` branching in view code. The Today
screen's hero number now sits beside a droplet-shaped fill-gauge
(`Shared/FillGaugeView.swift`) whose fill percentage/color-regime calculation
lives in `Services/FillGaugeCalculator.swift` (pure, unit-tested, no
SwiftUI/SwiftData import): `fillPercent = clamp(currentBalance / (7 *
baseDailyAmount), -1, 1)`, healthy/deficit color switch at zero, and a 0.06
floor on the deficit side so a small deficit never renders as a false-empty
gauge (see that file's doc comment for the full reasoning, and
`docs/DESIGN_STANDARDS.md` §4 for the general "derive a reference window from
an existing rate field, don't add a new persisted capacity" pattern this
established). `TodayView`'s hero number and gauge both key off
`TodayScreenCalculator.Summary.limit`/`.dailyBase`, not `.remaining` — the
gauge ties to the hero number's own tank, not the separately-colored
"Remaining" stat card. Transaction rows (`Shared/TransactionRowView.swift`)
replaced the old lock/cart glyphs with a 30x30pt circular direction-icon
backdrop (`arrow.down.right`/`arrow.up.right`, derived from
`SpendTransaction.amount`'s sign) for every row regardless of fixed/variable
type — `SpendTransaction.amount` is always positive today (`PlaidTransactionMapper`
drops credits/income entirely at import), so every row currently renders as a
debit; the sign check is still the general rule so a credit renders correctly
the moment one exists in the data model, with no further code change. The tab
bar's active-item tint (`ReservoirAccent`) and inactive-item tint
(`ReservoirTextMuted`) are applied in `App/RootTabView.swift`; the spec's
pill-shaped background behind the active tab item is **not** implemented —
stock SwiftUI `TabView` has no public API for a per-item selection
background short of a fully custom tab bar, which was out of proportion to
this visual-only story's scope (flagged, tracked as `reservoir-d2s`).

**Visual design system, rest of the app** (`reservoir-jog`): the token-based
treatment above was extended from the Today screen to Goals, Transactions, and
Settings, mirroring Today's patterns rather than inventing new ones. The
primary/accent `ButtonStyle` (`ReservoirAccent` fill, `ReservoirOnAccent`
label) was extracted from `TodayView` into `Shared/ReservoirPrimaryButtonStyle.swift`
once a second screen needed the identical CTA treatment (STANDARDS.md §3) —
`TodayView`'s "Add transaction", `NoActiveGoalPromptView`'s "Create a goal",
and `SettingsView`'s "Link a bank account"/"Relink" all use it now. The
completed-goal banner (`Shared/CompletionBannerView.swift`) and goal pace/
simulation copy (`Features/Goals/GoalCardView.swift`) reuse the same
`ReservoirSurfaceDeficit`/`ReservoirDeficit` pairing `TodayView.StatCard`
already established for `isOverLimit`, applied to "behind pace"/"goal not met"
states. Two judgment calls worth flagging: (1) form screens (`GoalFormView`,
`TransactionEntryView`, `MerchantRuleEntryView`, `SettingsView`) now paint
their `Form` sections with `ReservoirSurface` via `.scrollContentBackground(.hidden)`
+ `.listRowBackground(_:)` — Today itself has no `Form` on its main screen, so
this is new territory rather than a mirrored pattern, decided to keep those
screens off native gray rather than leave them unstyled; (2) `LabeledField`'s
inline validation-error text and `PlaidErrorText` both reuse `ReservoirDeficit`
for "something's wrong" red text, even though that token's documented meaning
(`docs/DESIGN_STANDARDS.md` §1) is negative-amount/over-target financial text,
not general-purpose errors — no dedicated error token exists, and introducing
one wasn't obviously justified for two call sites; flagged for product-lead/JP
to confirm rather than decided unilaterally.

### Wide screens, landscape and the month strip (reservoir-h2k)

Landscape is allowed. `ScreenLayout` (`Shared/ScreenLayout.swift`, pure) picks a layout from the
container's size, not the device: under 600 pt wide is one column, 600 pt or wider and taller than
wide is a "wide column", and 600 pt or wider and wider than tall is two "panes". That covers a
rotated phone and both displays of a foldable (cover about 466 x 678 pt, inner about 626 x 890 pt)
with one rule. Screens read it through a `GeometryReader`:

- **Today** keeps its single column when narrow. The wide column (the inner display held upright) splits
  into **Now** (the limit, recent transactions, Add) and, under a dashed "fold" line, **Next** (Coming up,
  "Where the month is heading" from the category callouts and pace projections, the category card).
  Panes pin the budget as a **sliced droplet** (`TodayTankView`) and the Add button on the left and scroll
  the other cards on the right: the whole drop is today's limit, the water is what is left, each purchase is
  a faint band above the water at the height it took, and a dashed line marks the daily base (so what sits
  above it is carried-forward money). The bands and written steps come from `DayStepsCalculator` (pure; the
  steps use the same counted transactions as the hero, in the order the app entered them, since Plaid dates
  carry no time of day). In every other layout the budget hero is **the number in the drop**
  (`DropletHeroView`): the amount left printed inside a large droplet with the water rising behind it. Both
  are for the budget only; the savings-goal hero is unchanged.
- **Month droplet** (reservoir-kjk): swipe the budget hero sideways (or tap beside the system page dots under it, "Today" and
  "This month") to see the whole month as a droplet, in every Today layout. Today opens on the daily page every
  launch; the page is held in `TodayView` so it survives a fold, an unfold or a rotation. The month page (`MonthDropletHeroView`, or
  `MonthTankView` in the landscape layout) shows what is left of this month's budget, a dashed "pace" line where the
  water should be by the end of today, and "Spent this month" / "Left this month" in place of the daily stat cards.
  The pace sentence and the recovery banner stay under either page. Figures come from `MonthDropletCalculator`
  (pure), resolved inside `BudgetSummaryCalculator.insights` as `BudgetInsights.month`: `capacity` is the window budget
  plus any carried surplus (a carried debt starts the drop partly empty instead of shrinking it), `left` is the
  budget plus the carry minus spend, and `paceLevel` is that start minus the budgeted-to-date, so the gap between
  the water and the pace line is exactly the sentence's "under/over pace" amount. In the landscape tank each band is
  one day's spend (the daily tank's list of purchases becomes a list of days). Identifiers: `today.heroPager`,
  `today.heroPager.dots`, `today.monthHero`, `today.monthHero.amount`, `today.monthHero.stats`,
  `today.monthTank`, `today.monthTank.remaining`, `today.monthTank.days`. While swiping, `PagerLayout` blends the two pages'
  heights by how far the month page has come in (so the pager grows or shrinks with the finger instead of jumping), and
  the daily and month stat rows crossfade by the same progress (only the row showing is read by VoiceOver). A month over
  by less than the sentence's $1 tolerance reads "$0 left", not "$0.40 over". The droplet's dashed marker is the shared
  `DropMarker`. Over budget, the daily and month droplets (and the landscape tanks) are empty, with no water drawn;
  the red number says how far over (reservoir-4g0). The savings gauge keeps its deficit floor.
- **Moving water** (`WaterMotion`, `WaterMotionModel`): both droplets tilt their water surface against the phone's lean, so it stays level and pools on the low side, using
  Core Motion gravity (nothing moves until about 10 degrees of lean, then 1.6x) plus the push of the hand, through a damped spring so it sloshes and settles. The
  angle follows the interface orientation, is clamped to about 50 degrees, runs only while a droplet is on
  screen, ripples more the faster it swings (two travelling waves plus a paler one behind), throws droplets off the surface on a hard shake (`SplashModel`), moves like a thick liquid (heavily damped, slow waves), and stays level under Reduce Motion or with no motion hardware (the simulator).
- **Spending by category** shows each row's spend against its usual month (a tick on the bar, from
  `CategorySpendCalculator.usualMonthly`). When wide it becomes a **ledger spread**: the list on the left,
  and on the right the selected category's usual and charges (`CategoryChargesView`, embedded) with a Trend
  link, instead of pushing a screen.
- **Transactions** shows the list with a detail pane when wide (`TransactionDetailPane`: Edit and
  Delete, usual-amount note). The selection is held as a persistent id and resolved from the visible
  list each render, so a row that a sync, the filter or the edit sheet removes never leaves a stale
  pane. Narrow screens still open the edit sheet on tap.
- **Plans** puts the Month strip on the right when wide, with the budget card and any goals stacked on
  the left; with no strip (no budget, or still syncing) it stays one column at a readable width.
- Forms cap their width with `readableFormWidth()` so they do not stretch across a wide screen.

The **Month strip** (`Features/Budget/BudgetMonthStripView.swift`, below the budget card on Plans)
draws each day of a month as a bar against the daily base (red when over the base) with the cumulative
carryover underneath, a Week/Month switch (Week is always the seven days ending today, reaching into the
previous month early in a month), month paging back to the budget's first month, tap-a-day for that
day's counted transactions, and a full-screen mode. `BudgetMonthStripCalculator` (pure apart from the
model types) walks the days exactly like `DailyLimitCalculator.carryForward` (same `startOfDay` stepping,
same reset-on-the-1st rule), so the carry shown matches the Today hero's carried-forward figure; its
tests pin that, including a skipped-midnight time zone. Today's own spend is not banked yet, so the
carry line stops at yesterday. The viewed month and range are held by `GoalsView` (a pinned month of
`nil` follows the current month), so a rotation, which rebuilds the card under a different parent,
keeps them; the selected day stays local so scrubbing never re-runs the day walk. The mockups these
follow are in `docs/design/foldable/` (open the HTML files in a browser).

Over budget (reservoir-nka.4): when the month's spending goes past what it had (its budget plus the
carry in), the spend chart draws a dashed red line on that day annotated "Budget spent", and a red caption
under it (`budget.strip.overBudget`) reads "Budget spent on Dec 14 · $120 over so far", or "... over at
month end" for a past month. The rule is `BudgetMonthStripCalculator.Strip.overBudget`, the same as the
Today banner's level 3 (`spent - (windowBudget + C)`, $1 tolerance), and a unit test pins the two
together; a refund that brings the month back under clears it, and a later re-cross moves it to the later
day. Week view draws the line only when that day is one of the seven bars; the caption shows either way.
Early in a month, Week's bars from the end of last month never show last month's line: the strip marks
only the month being viewed. The "Budget spent" label slides left to stay inside the chart when the line
is near its right edge, the gray selection line is skipped on the marked day so the dashes stay visible,
and the line and label are hidden from VoiceOver because the caption reads the same. Both appear in
full screen too.

### Home screen widget (reservoir-apd)

A `ReservoirWidget` app extension (`ReservoirWidget/`, bundle id
`com.johnpease.Reservoir.Widget`, embedded in the app) shows what is left to
spend today on the home screen (small, medium) and lock screen
(`accessoryRectangular`, `accessoryInline`). Tapping it opens the app on Today
(`reservoir://today`, handled by `RootTabView`'s `onOpenURL`).

- **Data flow**: the widget never computes and never opens SwiftData. The app
  writes a small JSON `WidgetSnapshot` (amounts and strings only, no identifiers
  or names) into the App Group container `group.com.johnpease.Reservoir`
  (`widget-snapshot.json`). The existing SwiftData store is not moved or shared;
  there is no schema change.
- **What the snapshot holds**: figures as of now and as of the start of the next
  day, produced by calling the same calculators the Today screen uses
  (`BudgetCalculator.cardModel`, `TodayScreenCalculator.summary`,
  `BudgetSummaryCalculator.insights`) via `WidgetSnapshotBuilder`
  (`Services/Widget/`). After local midnight the widget shows the next-day
  figures tagged "estimate"; after about 36 hours without an app launch it shows
  "Open Reservoir to refresh"; small and medium add an "Updated <time>" caption
  once the data is over about 3 hours old.
- **Recovery line** (reservoir-nka.2): small and medium show one short line under
  the budget sub-line when the budget is behind or warned, computed in the app by
  `WidgetRecoveryLineFormatter` from `BudgetRecoveryCalculator`'s structured result
  (`insights(includeRecovery: true)`, once per figures set) and carried as the optional
  `Figures.recovery` (`text`, `accessibilityText` = the chosen banner section in full,
  `tone`). One line, by precedence: "Over budget by $X", "Hard to recover: $X/day",
  daily-limit recovery ("N no-spend days to full" / "Resets to full Dec 1"), "Tracking
  over: $X/day"; a need under a dollar reads "<$1/day", none left reads "No room left
  this month". Today's and tomorrow's lines are each computed for their own reference
  day, so the estimate phase shows tomorrow's. `WidgetPresentation.recoveryLine` is set
  only when the budget leads with an amount; on small it replaces the savings row while
  it applies, and on medium the "Updated" caption flows under it rather than overlaying.
  Syncing, choose-accounts, set-up, needs-refresh and savings-only layouts are unchanged.
- **Snapshot versioning**: adding an optional field does not bump
  `WidgetSnapshot.currentVersion` (old JSON decodes with the field absent); bump it only
  for a breaking rename or type change.
- **Publishing**: `WidgetSnapshotPublisher`, owned by `RootTabView`, rebuilds
  the snapshot (debounced) on foreground, `ModelContext.didSave` (edits and
  imports), backfill completion and the midnight tick, skips the write if the
  figures are unchanged and the stored snapshot is under an hour old, then calls
  `WidgetCenter.reloadAllTimelines()`. It is a no-op under unit tests and
  `UITEST_*` launches.
- **Shared code**: `Reservoir/Shared/Widget/` is compiled into both the app and
  the extension (`WidgetSnapshot`, store, `WidgetTimelinePlanner`,
  `WidgetPresentation`, `CurrencyFormatting`, `DropletShape`). Calculators and
  SwiftData stay in the app target. The extension uses the app's Asset Catalog
  color tokens (same `Assets.xcassets`, listed as a source of both targets).
- Amounts are `.privacySensitive()` (redacted while the phone is locked).
  Out of scope: widget configuration, interactivity, per-account breakdown.

### Budget warning notifications (reservoir-nka.3)

A local notification when the month reaches **Hard to recover** or **Over budget** (the two
`BudgetWarningLevel`s the Today banner already shows: `hardToRecover` and
`pointOfNoReturn`). Off by default, switched on under Settings > Notifications > Budget
warnings. There is no backend and no push. The checks run while the app is in the foreground
and, best effort, in a background refresh (see "Background refresh (reservoir-kqy)" below).

- **Triggers (foreground)**: `RootTabView.requestDerivedStateRefresh()` asks both the
  widget publisher and `BudgetWarningMonitor` to refresh on launch, scene-active, backfill
  completion, a sync ending, the midnight tick, turning the toggle on, and any SwiftData
  save (so editing the budget in Plans or importing transactions re-evaluates). The monitor
  debounces (500 ms) and holds evaluation while a sync is active (`isSyncActive`), then
  re-evaluates when it ends. While the toggle is off (the default) it does nothing at all: no
  fetch, no calculation, no scheduled task. The background refresh calls the same monitor
  (`evaluateNow`) after its import, and the toggle still gates it: with warnings off a
  background run still imports and refreshes the widget, but never evaluates.
- **One entry point**: `BudgetWarningNotifier.evaluate(result:isAccountBackfillComplete:)` is
  UI-free and the only code that reads or writes the "already notified" record, so the
  foreground and the background refresh share one de-dup record (a level posted in the
  background is not posted again when the app opens). It awaits the permission status (its only
  suspension point), then synchronously loads the record, decides, writes the record and
  only then posts, so overlapping evaluations cannot post twice.
- **De-dup record**: `UserDefaults` key `budgetWarnings.notifiedRecord.v1` holds the month
  (year and month integers, so a time zone change cannot shift it) and the highest level
  already handled that month. The toggle is `budgetWarnings.enabled`. A corrupt record loads
  as "none", which baselines silently.
- **Decision rules** (`BudgetWarningNotificationPlanner.decide`, first match wins):
  disabled: nothing. Permission not determined or denied (provisional and ephemeral count as
  allowed): nothing. Account backfill incomplete: never notify, and drop any record. No
  result (no budget, card inactive): nothing, record kept. No record yet: record the current
  level **silently**, at any level (a budget first created mid-month already at a warning
  level, or the first launch after turning warnings on, baselines rather than announces).
  Record from an earlier month: treat as none, so a new month that starts at a warning level
  notifies. Same month: a rise to Hard to recover or Over budget notifies; a rise below that
  is recorded silently; no rise (including dip and re-rise, or a budget edit that lowers the
  level) does nothing. At most one notification per level per month.
- **Replacement**: one notification identifier per month (`budget-warning.<yyyy>-<MM>`, thread
  `budget-warnings`), so Over budget replaces Hard to recover in Notification Center rather
  than stacking.
- **Privacy**: the copy is generic and carries no amounts or dates ("Hard to recover this
  month" / "Over budget this month", body "Tap to see where you stand."); titles are built
  from `BudgetRecoveryCalculator.status(_:)` so they match the banner.
- **Tap**: the notification carries `reservoir://today`. `AppDelegate` installs
  `NotificationResponder` as the `UNUserNotificationCenter` delegate at launch (so a
  cold-launch tap is delivered), which hands the URL to `DeepLinkRouter`; `RootTabView`
  consumes it and selects Today (same handler as the widget's `onOpenURL`). While the app is
  open, `willPresent` still shows the banner.
- **Permission flow**: the system prompt appears only when the user turns the toggle on
  (`BudgetWarningSettings.setEnabled`). Allow: the toggle stays on and the record is reset so
  the level already showing is baseline. Deny, or already denied: the toggle snaps off and
  (only when iOS status is really denied, not on a failed request) Settings shows "Notifications are off for Reservoir in iOS Settings." with an Open
  Settings button (`UIApplication.openNotificationSettingsURLString`). Permission is
  re-read when the app becomes active and when Settings appears, so revoking it in iOS
  Settings turns the toggle off.
- **Evaluation quirk**: while account backfill is failing on every launch the card is not
  trustworthy, so the notifier stays quiet (the rule above) instead of guessing.
- **Test gate**: `TestProcessGate.isTestProcess` (unit-test host, or any `UITEST_*`
  variable) selects `NoOpNotificationScheduler` and `StubNotificationAuthorizer`, and skips
  installing the notification delegate, so tests never prompt or post. The stub is scripted
  by `UITEST_NOTIFICATION_PERMISSION=allow|deny|alreadyDenied` (absent: not determined and
  refuses). `UITEST_RESET_BUDGET_WARNINGS=1` clears the toggle and record at launch.
- **Coverage**: everything under `Services/Notifications/` is unit tested except
  `UserNotificationCenterClient`, the `UNUserNotificationCenter` I/O boundary (excluded like
  `PlaidServiceLive`; only its status mapping is tested). Real permission prompts, delivery and
  tap handling are manual (checklist under Testing).

### Ask Reservoir (reservoir-9li, spike)

"Hey Siri, ask Reservoir" is a two-turn App Shortcut: Siri asks "What do you want to know?", the answer
is spoken (1-3 sentences, always naming the dates and names it used) and a card is shown (see Answer cards below). The
spike proves the chain and measures the on-device model; it is not the finished feature.

```
question -> on-device model fills QuerySpec (@Generable form) -> RawQuery
         -> grounding in Swift (QuerySpec.grounded + QuestionGrounding.refine: the question's own words
            decide the period, amounts, measure, names and what cannot be answered) -> RawQuery
         -> QueryValidator (dates, names, clamps, refusals) -> QueryRequest
         -> SpendingQueryExecutor over a SpendingDataset snapshot -> QueryResult
         -> AnswerTemplates -> SpendingAnswer (spoken + card)
```

The rule behind every step: **when Reservoir cannot handle a date, name, amount or measure that the question states, it
says so. It never drops it and answers something else.** See "Answer or refuse" below.

- **Answer cards.** Under the spoken answer Siri shows a drawn card (`AnswerCardView`): a total with a bar
  against the month before, a category breakdown, a month-on-month comparison, the budget droplet, or a purchase
  list. `AnswerVisualBuilder` works out every figure and phrase from the same `QueryResult` that is spoken (the
  spoken text is untouched), and the views only draw; answers with no card of their own (fixed lines, nothing
  found, an inactive budget) keep the plain text layout. A card with its buttons stays within Siri's 340 pt guide
  at standard and larger text (text is capped at `.xLarge`; above `.large` the lists show fewer rows). Buttons:
  up to two follow-ups ("By category", "vs November", "Biggest") and "Open in Reservoir". A follow-up never calls
  the model: `AnswerFollowUps` builds the new `QueryRequest` from the answer's own period and filters and
  `LiveSpendingAnswerService.answer(_:to:)` runs it, and a follow-up that would find nothing is not offered.
  The main intent keeps the answer in `AnswerSnippetStore` (memory only, newest 10) and returns
  `AnswerSnippetIntent`; the buttons run `ShowFollowUpIntent` and `OpenReservoirScreenIntent`, whose parameters
  are only an opaque answer id (and a follow-up kind), never a name, amount or question.
- **Month by month.** "How has my Amazon spending changed over 6 months?" and "the last 3 months" are read in
  Swift, not by the model: `QuestionGrounding.lastNMonths` finds the count in the question's words ("over 6
  months", "the past few months"; not "6 months ago") and sets a `.lastNMonths` period (the current month and the
  ones before it, at most 24, which the model's form never lists). A question about how spending changed (or
  grouped by month, or "which month") becomes a month-by-month breakdown; a real two-range comparison and a
  category split are left alone. `SpendingQueryExecutor` returns `MonthlyTrend`, each month from
  `CategorySpendCalculator.month` (months before the data starts are left out, and the month it starts in counts as
  part of a month), `AnswerTemplates` says the first and last whole months, the month in progress, the highest
  month and the total, and `TrendCardBody` draws one bar per month with the lighter bars captioned. Follow-ups
  are "By category" and "Biggest" over the whole range; "Open" for a named merchant or category lists every charge
  in the range (first row: the range and its count and total, then a section per month), so it can be checked
  against the card.
- **Answer or refuse.** The model fills a small form; Swift checks it against the words of the question and refuses
  what it cannot answer. Nothing is added to the form or the prompt: everything below is read from the question in
  Swift (`QuestionPeriod`, `QuestionAmounts`, `QuestionNames`, `QuestionTokens`, all taking the dataset's clock, never
  `Date()`).
  - **Years and "since" are supported.** "October 2025", "in 2025", "last year", "this year" and "year to date",
    "December 3rd, 2025" or "12/3/25", "last October", "since December 3rd", "since October", "since Saturday",
    "since last month", "the week of December 7th", "last 120 days" (up to 730) and "last 3 weeks" are read from the words
    (`.wholeYear`, `.sinceDay`, `.sinceWeekday`, `.weekOfDay` and a `year` on the named month and day). The
    most-recent-occurrence rule applies only when no year is said ("this December" asked in January is the December just
    gone, in "this December than last" too; "December this year" is this year's, so it is refused in January as a future
    month). A year is shown in speech and on the card whenever it
    is not this year, and "which month this year" or "month by month in 2025" is a month-by-month trend over that year
    that stops at the current month.
  - **What is refused, and how.** The sentence for each is in `AnswerTemplates.rejection`; a refusal is set on
    `RawQuery.refusal` by grounding and returned first by the validator. A range or part of a year ("before March",
    "between October and December", "from X to Y", a quarter, a season, a weekend, a holiday, "3 weeks ago", "first
    two weeks of December", "March and April 2025", "since my birthday"): "I can't look at that stretch of time yet."
    The same goes for a part of a month or year ("the first week of last month", "the first half of this month", "at the end
    of the year", "early this month", "the first six months of the year"), a recurring day ("on Thursdays", "on weekdays", "on
    a Friday", "every Friday"), a time of day ("in the morning", "at night", "tonight") and two periods at once ("last month
    and this month"; "how does this month compare to last month" is read as the comparison it is). A choice between
    parts ("which half of the month", "weekdays or weekends") is still a day pattern. "Since the start of the year / last month
    / the week / October" is read ("since the 1st" and "since the start of the month" are the month so far), "a few days"
    is 3, "a couple of weeks" 14, and "per day / a week / per month" is a rate, an average, which is refused like one.
    "Ever", "all time" and "in my whole history", with no other period said, look back as far as Reservoir does (the 24
    months), and the answer says since when; a stated period ("the most I ever spent in October") is kept, and "the month
    before last" is two months ago.
    Some kinds of question are declined by name: a share ("what percent of my spending is rent"), the cheapest or the
    second biggest purchase, a habit ("how much do I usually spend" is an average), two names set against each other ("Starbucks
    versus Uber", "more at Starbucks or Uber"), filters of two kinds added together ("groceries and Uber"), money Reservoir does
    not hold ("what did I earn", "my balance", "what do I owe", "how much did I save") and a budget's history ("when did I
    last go over budget"). Names joined by and / or / a comma with no preposition ("Starbucks and Uber", "food and rent") are all used.
    **Leaving things out is refused** ("excluding rent", "not counting rent", "without bills", "except groceries", "besides
    rent", ...): "I can't leave things out of a total yet." It is checked first, for every intent.
    A period that ended before the first transaction: "I only have spending from June 3, 2026, so I can't answer for
    then" (never "nothing spent"); a comparison whose earlier period starts before the data
    (`.comparisonBeforeData`, one rule shared with the "vs last month" button); a period before the 24-month window
    ("I can only look back as far as January 2025"; one partly inside is cut and said). An amount that cannot be placed
    ("over a couple hundred"): "I'm not sure which amount you mean." A future period, an impossible date and an unknown
    name keep their sentences. A request to do something ("send $20 to Alex") is still "unsupported question". A budget question may look up to the
    end of the month ("until the end of the month", "will my budget last the month").
  - **Budget scope.** There is only this month's overall budget, with no history and no category budgets. The period comes
    from the question's words only (none, today, this month or this month's name); any other time, or a category, store or
    account that exists in the data ("budget for groceries", "my Netflix budget", "left for gas"), is "I can only tell you
    about this month's overall budget." A name that matches nothing ("my monthly budget") is ignored. Last month's real
    budget answer stays in reservoir-9li.3.
  - **Measures.** The model's metric is kept only when the words ask for it (how many, how often, times, visits, average,
    least/smallest/lowest/cheapest); otherwise it is a sum. A breakdown or comparison with a count, average or smallest
    ("which store do I go to most often", "average spend by category", "average monthly groceries") is "I can't answer that
    kind of question yet", and the executor never runs such a metric as a sum.
  - **Amounts come from the question.** `QuestionAmounts` reads "$84", "84 dollars", "fifty bucks", "a hundred dollars",
    "$1.5k" and a bare number right after a limit word ("over 50" but not "over 6 months", "more than 3 times" or "over
    20%"): over is a minimum, under a maximum, between both, anything else "about". These replace the model's figures, so
    a date's digits can never become an amount, and neither can a number in a store's name ("from 7-Eleven", "from 5 Guys":
    "from" makes an amount only with a second one, "from $20 to $40") or a bare year in a comparison. "That 84 charge" and
    "charges around 75" are about that much; "how many 20 charges" is unclear. "Have I spent over $3,000?" limits the total, not
    each purchase, so it answers the plain total. They are spoken as "over $500", "under $50", "between $50 and $100" or "of
    about $84" (one wording for the speech and the card), and "how many $20 charges" stays a count.
  - **Names are tied to the question.** A spoken name meets its written one ("seven eleven" is 7-Eleven, "door dash" is
    DoorDash: `NameMatcher`'s `respelled` tier), a name a letter or two off or said by a synonym is accepted, and the words
    after at / from / on / for / with / to that are not ordinary words are looked up when the model left them out, so an
    unknown store is refused by name instead of answered as all spending. A merchant found only because the asked name
    contains it says so ("I didn't find Uber Eats, so this is for Uber."); so does a category or account found only inside
    the asked name ("Ace Hardware" answered for the Hardware category), except when the rest of the words only describe the
    kind of thing ("coffee shops", "my Chase card": `QueryValidator.kindOfThingWords`); each part of a list is checked on its own. A
    period that starts before the 24-month window is cut to it and says where it counts from ("This counts from February
    2025, as far back as I can look.", `Clamp.startedAtWindow`), unless the data starts later, which is said instead. Every name the question states is used: "groceries at
    Whole Foods", "Starbucks and Uber" and "at Starbucks with my Chase" add each name (`RawQuery.otherNames`, looked up by the
    validator; only their count is logged), an unknown one is refused by name, and two of one kind in a comparison are
    "can't answer that kind of question yet". Bills are "fixed bills" in speech and on the
    card: the app cannot tell a subscription from other fixed bills, so rent is included.
  - **Differences and old cards.** Every "more/less than" is the difference of the two whole-dollar figures said
    (`WholeDifference`), and zero is "about the same". An answer card expires when the calendar day changes (the button
    shows the existing expired card; `AnswerContext.answeredAt`). `withDeadline` returns at the deadline even when the work
    ignores cancellation, the store read is inside it, and only the harness counts tokens.
- **Opening a screen.** `AppRoute` is the set of screens an answer can open on Today's stack, carried as
  `reservoir://today`, `budget`, `categories?month=2026-12` and `charges?month=2026-12` with `&merchant=`,
  `&category=`/`&detailed=` or `&uncategorized=1`; `charges` also takes `&from=2026-08`, the first month of a range
  whose last month is `month` (reservoir-yfd). Any app can open these URLs, so parsing rejects malformed
  links, months in the future or more than ten years back, and over-long text. `RootTabView` selects Today and
  hands the route to `TodayView`, which replaces its navigation path with it (once, also on a cold launch); the
  plain `reservoir://today` link (the widget's) still only selects the tab. "Open" on a purchase list or a
  one-merchant total shows `CategoryChargesView` in its all-categories mode, which lists the
  transactions the Total answer adds up. The list covers every calendar month the answer's period touches, from the month
  of its first day to the month of its last (never past now), so a six-month trend opens all six, not the empty current
  month; the categories screen, which shows one month, opens the latest month in the period with a matching charge
  (a comparison opens the month it is about). `AnswerFollowUps.route` decides this and
  `TransactionsScreenCalculator` (`interval`, `groupedByMonth`, `selection`) does the listing, both pure and unit tested.
- **On-device only, with one Siri exception.** Reservoir works out every answer on the phone: every
  `LanguageModelSession` uses `SystemLanguageModel.default`, the app makes no network calls, and
  `PrivateCloudComputeLanguageModel` is forbidden everywhere. The model only fills the form; it never computes a
  figure or writes a date. Swift does all the math, and a period is resolved to the most recent occurrence unless the
  question states a year (the model never supplies one; a year comes only from the question's words). The one exception, allowed on 2026-12-25: on iOS 27.3 and later Siri's assistant
  can pass a one-sentence question to Ask Reservoir as a tool (`AskReservoirTool.swift`). When it does, Siri sees
  the question and the answer, and Apple may process them on its Private Cloud Compute servers. The question is
  written by Siri's model, so it is cut to 500 characters, and it only goes into the on-device form and Swift
  checks. Asking from the Shortcuts app or Spotlight works as before. A reported side effect of adding a tool
  intent is that the App Shortcut phrases ("Ask Reservoir ...") stop being available to Siri itself; they are kept
  because they still work in Shortcuts and Spotlight. `OnDeviceOnlyGuardTests` fails if the cloud model appears
  anywhere, or if tool intents appear in any file other than `AskReservoirTool.swift`. The intent also returns the
  spoken answer as a text value next to the dialog and card.
- **Same numbers as the app.** Spending is every `SpendTransaction` (no account filter), mapped by
  `CategorySpendCalculator.Entry.init(_:)`; month-by-category answers and comparisons go through
  `CategorySpendCalculator.month(...)`, so they equal Spending by category (same-days comparison for a month
  in progress). Budget answers repeat `BudgetSummaryCalculator`'s own sentences word for word
  (`BudgetFacts`); spending answers say "in total" and never "budget".
- **Where it lives.** Pure logic, no availability gate, in `Services/SpendingQuestions/` (`SpendingDataset`,
  `RawQuery`, `QueryValidator`, `PeriodResolver`, `NameMatcher`, `SpendingQueryExecutor`, `AnswerTemplates`,
  `PeriodPhrase`, `SpendingQueryLog`, and the readers of the question's words: `QuestionGrounding`, `QuestionPeriod`,
  `QuestionAmounts`, `QuestionNames`, `QuestionTokens`). The FoundationModels pieces (`QuerySpec`, `LiveSpendingAnswerService`)
  are in `Services/SpendingQuestions/Model/` and the intent, shortcut, card view and registration in
  `App/Intents/`, all `@available(iOS 27.0, *)`. The deployment target stays iOS 17.0; FoundationModels is
  weak-linked (`LC_LOAD_WEAK_DYLIB`), so the app still launches on iOS 17.
- **Privacy.** Logs (`Logger`, category `siri`) record enum fields, month offsets, which form fields were
  filled, name-match kinds, clamps, timings and token counts. Never amounts, merchant, category or account
  names, or the question text.
- **Spike support.** Totals (sum, count), breakdowns by category, merchant or fixed/variable, month-over-month
  comparison by category, transaction lists and budget status. Anything else is understood and answered with
  "I can't answer that kind of question yet" (`QueryResult.notYetSupported`).
- **Debug harness.** In debug builds, Settings > Ask Reservoir harness asks a free-text question and shows the
  form, the validated request, the answer, the card, timings and token counts, or runs the phrasing catalog
  (`AskHarnessFixtures`, expectations written before running) and scores spec accuracy, the budget/this
  month/last month/yesterday group, name matching and latency. It runs on the phone's real data. Each
  catalog run also writes `Documents/ask-harness-results.json` in the app sandbox (`HarnessReport`: scores,
  timings, token counts (input, output, schema and instructions) and the model's form output for each synthetic phrase, never answers, amounts or
  anything else from the store); a second "Run held-out" button runs `AskHarnessFixtures.heldOut`, wordings nothing
  is tuned against, into `Documents/ask-harness-heldout.json` and "Run held-out 2" runs `AskHarnessFixtures.heldOut2` into `ask-harness-heldout2.json` (the report's `set` field
  says which list); "Run reviewed" runs `AskHarnessFixtures.reviewed` (30 questions: years, since, a week, "which
  month this year", "last 120 days", before/between, budgets for last month or a category, amounts in digits and words,
  "how many $20 charges", average by category, "most often", "at seven eleven", "Uber Eats", an unknown store) into
  `ask-harness-reviewed.json` (each outcome also carries the refusal's kind and the adjustments' case names, never a name, amount or date; an expected period is cut to the 24-month window before it is compared, and a fixture that expects `nameNotFound` also passes when the answer says the name was not found), with its own score that is not part of the go/no-go numbers. A fixture can say
  `endToEndRejection`: end to end it passes only if refused that way. The earlier scores did not cover this: the
  last-month budget items (28, in all three lists) passed while being answered for this month, so they now expect
  `.budgetScope` (and item 49 `.unsupportedPeriod`), annotated without editing any phrase or raw expectation, and a
  budget question is no longer scored on intent alone. Reports still hold no amounts, answers, resolved names or dates.
  Share it from the screen or pull it with `xcrun devicectl device copy from`.
- **Prompt.** `LiveSpendingAnswerService.instructions` lists every intent, period kind, name rule and metric with
  worked examples that deliberately avoid the catalog's wording; the `QuerySpec` guides describe every allowed
  value, `groupBy` elements are constrained to `RawQuery.Dimension`, and `QuerySpec.raw` drops empty or
  placeholder names. `QuerySpec.raw(question:)` also drops names the question does not contain, `false`
  flags, and sort/limit outside a transactions list; weekdays are named ("tuesday") and mapped to 1-7 in Swift.
  `QueryValidator` uses a category word found in the merchant field (or the reverse) as the other kind and
  records `Clamp.nameKindSwapped`. The harness reports a second, end-to-end score taken from the validated
  request (`endToEndScore` in the JSON: counts and field names only) next to the raw one; a budget question is scored on every
  field its expectation sets, and a refusal counts only when the fixture expects it.
- **Grounding.** `QuestionGrounding` ties every filter to the question's words in Swift: fixed/variable only with
  bills/everyday-type words, amounts only as the words state them (`QuestionAmounts`), pending/manual only with their
  words, and an explicit month-and-day (found with `NSDataDetector`, read from the matched text, with its year when
  there is one) replaces the model's period
  (`periodFromDate` in the trace and log). A day pattern with no time grouping gets one from the question's
  words. The validator also swaps merchant and account names, and splits "gas and groceries" into a union of
  categories. Accounts match by name, official name, bank name or last four digits (`SpendingDataset.accounts`);
  a bank shared by several accounts matches them all and is spoken as "your 2 Chase accounts". `QuestionGrounding.refine` also fixes the shape the question's words decide (count without split
  words is a total, average words set the metric, two named months fill a comparison, half/week/day-of-month
  phrases make a day pattern, card words add an account split, bills versus everyday is a split, a charge with an
  amount is a transaction list, counted lists ("five biggest", "top 10") set the limit, "last N days" is an exact
  day count, bills named as a category become the fixed filter, requests to send, set or transfer are unsupported, "what do I pay for X" is a last purchase).

## Technical details

- **Minimum iOS version**: 17.0 (required for SwiftData and `@Observable`)
- **Project generation**: the Xcode project is generated from
  [`project.yml`](project.yml) via [XcodeGen](https://github.com/yonaskolb/XcodeGen)
  rather than committing `Reservoir.xcodeproj` directly — see "Running
  locally" above for setup steps.
- **Signing/distribution**: sideloaded via Xcode, not App Store.
  `DEVELOPMENT_TEAM` is set in `project.yml` (team `H7B8E54884`; change it
  there if you build with a different team). The app and the widget extension
  share the App Group `group.com.johnpease.Reservoir`, which needs a paid
  Apple Developer Program membership with the current Program License
  Agreement accepted (xcodebuild with `-allowProvisioningUpdates` registers
  the identifiers and group automatically). In Xcode this appears as the App
  Groups capability on both the `Reservoir` and `ReservoirWidget` targets; it is
  defined in `project.yml` (entitlements), so after changing it run
  `xcodegen generate`. The Simulator needs none of this. Unsigned builds fall
  back gracefully (the snapshot store is a no-op without the container).
- **Plaid setup**: `Config/Plaid.xcconfig` is committed with safe empty
  placeholder defaults, so `xcodegen generate` and a plain build work on a
  fresh clone with no setup at all (Plaid calls just fail until configured).
  To develop against real Plaid credentials, copy
  `Config/Plaid.local.xcconfig.example` to `Config/Plaid.local.xcconfig`
  (gitignored — never commit real credentials) and fill in `PLAID_CLIENT_ID`,
  `PLAID_SANDBOX_SECRET`, and `PLAID_PRODUCTION_SECRET` (from the
  [Plaid dashboard](https://dashboard.plaid.com/team-settings/keys) —
  `client_id` is shared across environments; each environment has its own
  secret). `Config/Plaid.xcconfig` `#include?`s this file, so its values
  override the placeholder defaults when present. `PLAID_PRODUCTION_SECRET`
  only needs a real value once you're ready to link a real account — the app
  defaults to Sandbox and only calls Production once you flip the in-app
  Sandbox/Production toggle (see "Sandbox/Production environment switching"
  under Architecture above), which is gated by a confirmation step. These
  are embedded into the built app's Info.plist and readable from the `.app`
  bundle — acceptable only under this app's accepted risk posture for
  in-app API keys (personal, sideloaded, single-user, not distributed). The
  Plaid `access_token` itself is stored in Keychain, never `UserDefaults` or
  committed to the repo — see "Plaid Link + Keychain token storage" under
  Architecture above. OAuth-institution support also requires: the
  Associated Domains entitlement (already configured in
  `project.yml`, no per-developer setup), the `johnpease.github.io`
  GitHub Pages repo hosting `apple-app-site-association` staying live, and
  `https://johnpease.github.io/oauth` registered as an allowed redirect URI
  in the Plaid dashboard — see "Plaid Link + Keychain token storage" above
  for details.

## Product features

- **Today screen** (implemented): date header, hero daily-limit number
  (`$base + $carried forward`), spent-today/remaining stat row, last-3
  recent transactions (fixed expenses shown muted, "excluded from limit"),
  and a single "Add transaction" action. Empty state prompts goal creation
  when there's no active goal; a completion banner appears once a goal's
  `targetDate` passes, and dismissing it resets to the empty state. See
  "Today screen" under Architecture above.
- **Plans tab and monthly budget** (reservoir-j8t, implemented): the Goals
  tab is renamed Plans and gains a "Monthly budget" section — set one monthly
  amount, choose which linked accounts it tracks (account-level selection),
  pick Carry over or Start fresh for month ends, and choose a start date
  (default the 1st of this month, up to 730 days back). Today shows a budget
  hero (daily limit, spent today, remaining, plus a pace sentence) above the
  savings one; the Plans card adds an end-of-month projection and a per-account
  spend breakdown. See
  "Monthly budget" under Architecture above.
- **Budget recovery and month warnings** (reservoir-nka.1, implemented): when
  today's budget is overspent, Today says how many no-spend days get the full
  daily limit back (or, in reset mode, that the reset on the 1st clears it first);
  and one month warning when the month
  is tracking over, hard to recover, or already spent. In Carry over mode the
  warnings and the Plans projection count what was carried over or started
  behind. The pace sentence is now neutral text; only the point-of-no-return phrase
  is red.
  See "Budget insights" under Architecture above.
- **Goals screen** (implemented): active-goal cards with a progress bar,
  target/start dates, and a per-card Pace/Simulation toggle for "at current
  pace" projections; completed-but-undismissed goals with the same banner as
  Today; a shared zero-goals empty state; and full goal create/edit/delete,
  including backdatable `startDate` at creation. See "Goals screen" under
  Architecture above.
- **Automatic first import** (implemented): linking a bank account starts
  importing right away, with an "Importing your transactions…" state and a
  gentle "Still fetching" fallback with a Refresh button if the bank is slow;
  fresh links request 730 days of history. See "Post-link auto-import" above.
- **Transactions tab** (implemented): day-grouped, date-descending list of
  every transaction with an All/Variable/Fixed filter, goal-attribution
  indicator per row, tap-to-edit/swipe-to-delete, and a "+" that opens the
  same manual entry form as Today's "Add transaction" button (amount/date/
  merchant/type validation, merchant-rule auto-suggest with manual-override
  protection, goal-attribution picker). Merchant rule management
  (create/edit/delete, duplicate-name rejection, retroactive retag of
  matching transactions on rule create/edit) is reachable from this tab. See
  "Transactions tab" under Architecture above.
- **Plaid Link + Keychain token storage** (adq.6.1, implemented): from the
  Settings tab — links an institution (including OAuth institutions) via
  LinkKit, exchanges the resulting token directly from the device, and
  stores it in Keychain.
- **Sandbox/Production environment switching** (adq.6.2, implemented): an
  in-app toggle on the Settings tab switches which Plaid credential set/API
  host `PlaidServiceLive` uses, with no rebuild — see "Sandbox/Production
  environment switching" under Architecture above.
- **Transaction import + dedup/merge prompt** (adq.6.3, implemented): a
  `/transactions/sync` pull, triggered by foreground resume or pull-to-
  refresh (adq.6.4), that dedups new Plaid transactions against manual
  entries before saving — a matched pair prompts "Merge" (Plaid wins, keeps
  one row) vs. "Keep both" — auto-tags imports via the existing
  `MerchantRule`s, attributes them to a `SavingsGoal` under the same rules
  manual entry uses, and handles upstream `modified`/`removed` transactions
  too. See "Transaction import + dedup/merge prompt" under Architecture
  above.
- **Settings tab** (adq.7, implemented): linked-account management —
  Sandbox/Production toggle, link/relink/unlink a bank account. Does not
  manage goals or starting balances (see "Settings tab" under Architecture
  above for why). Also holds the Notifications section (budget warnings
  toggle, nka.3). See "Settings tab" under Architecture above.
- **Budget warning notifications** (nka.3, implemented): an optional local notification
  when the month gets hard to recover or goes over budget, at most one per level per month,
  checked while the app is open and, best effort, in the background. Turned on under Settings >
  Notifications; tapping a notification opens Today. See "Budget warning notifications" under
  Architecture above.
- **Over-budget day on the month strip** (nka.4, implemented): Plans' Month card marks the day the
  month's spending went past its budget (plus any carry in) with a red line and a caption, using the
  same rule as Today's "Over budget" warning. See "Wide screens, landscape and the month strip" under
  Architecture above.
- **Bank connection alert** (kqy, implemented): an always-on local notification, sent from a
  background refresh, when a bank needs you to sign in again; it names the bank and tapping it opens
  Settings. At most one per break, and needs notification permission already granted. See
  "Background refresh (reservoir-kqy)" under Architecture above.
- **Home screen widget** (apd, implemented): small, medium, lock screen
  rectangular and inline widgets showing the amount left to spend today (budget
  and/or savings limit), with over-budget, syncing, choose-accounts,
  set-up, estimate-after-midnight and needs-refresh states. See "Home screen
  widget" under Architecture above.
- **Ask Reservoir** (reservoir-9li spike, iOS 27 only): ask Siri a question about your spending or budget and
  hear a short answer plus a card. Spike scope only; see "Ask Reservoir" under Architecture above. Years and "since" a
  date are answered; a stretch of time, amount, budget or name it cannot handle is refused out loud, never answered as
  something else.
- 🚧 Everything else is still in progress — see
  [`docs/PROJECT_SPEC.md`](docs/PROJECT_SPEC.md) and the `reservoir-adq`
  epic (`bd show reservoir-adq`) for what's left.
- Planned MVP scope and build order are tracked in
  [`docs/PROJECT_SPEC.md`](docs/PROJECT_SPEC.md) and as beads under the
  `reservoir-adq` epic (`bd show reservoir-adq`).

### Background refresh (reservoir-kqy)

So a budget warning can fire while the app is closed, the app asks iOS for a
`BGAppRefreshTask` (identifier `com.johnpease.Reservoir.refresh`, declared in `project.yml` as
`UIBackgroundModes: fetch` plus `BGTaskSchedulerPermittedIdentifiers`). This is a JP-approved
exception to the earlier "no background timer" decision; there are still no webhooks, silent
push, server or `BGProcessingTask`.

- **Best effort**: iOS decides when, typically 0 to 3 runs a day, often overnight on the
  charger, and none at all after a force-quit, with Background App Refresh off for Reservoir,
  or in Low Power Mode. Zero runs is not a bug. Settings > Notifications says which case
  applies (`BudgetWarningsSection.footerText(for:isLowPowerMode:)`): Background App Refresh off,
  Low Power Mode on (both updated live while Settings is showing), or the normal wording, which also
  says that swiping Reservoir away pauses background checks (a force-quit can't be detected).
- **Scheduling**: `RootTabView` asks for the next run when the scene goes to `.background`
  (`BackgroundRefreshScheduling.scheduleNext()`, earliest begin one hour out), and every run
  reschedules itself first, so a skipped or cancelled run still leaves one pending. A failed
  submit is written to the sync log, never shown.
- **What a run does** (`BackgroundRefreshRunner.run()`, registered with the scene's
  `.backgroundTask(.appRefresh(...))` in `ReservoirApp`):
  1. reschedule;
  2. stop if the store is degraded (no import service, see below);
  3. stop if the app is active (the foreground triggers cover it);
  4. `runImport(trigger: "background", drainsQueuedPostLinkImports: false)`, the same
     incremental import as pull-to-refresh. It never starts the post-link poll, which would
     outlive the time budget; a just-linked item still waiting for it is polled by the next
     foreground run. The run counts as clean when `lastSuccessfulSync` advanced;
  5. evaluate bank connection alerts (below), clean import or not;
  6. refresh the widget now (`WidgetSnapshotPublishing.refreshNow`, not the debounced request).
     Steps 5 and 6 run even if iOS expired the task during the import: both are quick, and the
     import may already have saved rows (cursors persist per page);
  7. stop if the task was cancelled;
  8. only when the import was clean, account backfill is complete and no sync is still active,
     evaluate budget warnings (`BudgetWarningMonitor.evaluateNow`).

  The Budget warnings toggle gates only step 8; import, connection alerts, widget refresh and
  scheduling run regardless. The sync log shows `run start trigger=background`.
- **Bank connection alert**: when a background import finds a bank that needs a sign-in (a
  `LinkedItem` with `needsAttention`, set on `ITEM_LOGIN_REQUIRED`), the app posts "Bank
  connection needs attention" / "<bank> needs you to sign in again. Tap to reconnect.", and
  tapping it opens the Settings tab (`reservoir://settings`, `AppDeepLink`). Always on: there is
  no toggle, and it never prompts for permission (the prompt belongs to the Budget warnings
  toggle), so without permission it only records. `ConnectionAlertPlanner` is the pure rule and
  `ConnectionAlertNotifier` applies it: the `UserDefaults` record
  `connectionAlerts.notifiedItemIDs.v1` becomes exactly the set of currently broken item IDs
  after every evaluation, so each break notifies at most once and a relink (which drops the item
  out of the set) lets a later break notify again. The foreground records silently, without
  reading the permission status: when the scene becomes active, and whenever
  `TransactionImportService.needsAttentionItemIDs` changes while the app is active (a second
  bank breaking, a relink or an unlink; `AppServices` wires `onNeedsAttentionChange`). The
  Settings tab badge already shows the break, so a later background run must not announce it.
  Not while inactive: a background run in a suspended app changes the breaks too, and must
  deliver them itself.
  The notification identifier is `connection-<itemID>`, thread `connection-alerts`.
- **One import service**: `AppServices` owns the single `TransactionImportService` for the app's
  lifetime, shared by the tabs and the background run, so the two never race on cursors or the
  store.
- **Store safety** (`ModelContainerFactory`, `AppDataStack`): launch never deletes the store.
  At launch iOS reports even a tap on the icon as `.background` until the scene connects, so a
  launch can't tell a background refresh on a locked phone (where a healthy store may fail to
  open) from a normal one. A store that fails to open at launch falls back to an in-memory
  container and leaves the file alone. That fallback is a degraded store: `AppServices` builds
  no import service for it, because importing would advance the Plaid cursors while the rows
  vanish with the process. When the app becomes active, `AppDataStack.recoverStoreIfNeeded()`
  opens the store again and, if it is still unreadable while protected data is available,
  deletes and recreates it; it then rebuilds `AppServices` and the tabs on the real store. This
  also recovers a process that iOS started for a background refresh and the user later opened.
- **Manual device test** (cannot be automated). With the debugger attached and the app
  backgrounded, run `e -l objc -- (void)[[BGTaskScheduler sharedScheduler]
  _simulateLaunchForTaskWithIdentifier:@"com.johnpease.Reservoir.refresh"]`, then resume:
  1. the sync log shows `run start trigger=background` and the widget updates;
  2. with warnings on and a budget lowered so the next import crosses Hard to recover, the
     simulated launch posts the notification and opening the app afterwards does not post it
     again;
  3. `_simulateExpirationForTaskWithIdentifier:` mid-import does not crash, the widget still
     updates, the sync log shows the cancellation, and the next simulated launch still works;
  4. with warnings off, a simulated launch still imports and refreshes the widget, with no
     notification;
  5. overnight on the charger, the sync log shows at least one background run (best effort);
  6. with a bank that needs a sign-in (for example Plaid sandbox `ITEM_LOGIN_REQUIRED`), a
     simulated launch posts the connection alert once, tapping it opens Settings, and a second
     simulated launch does not repeat it; after relinking, a new break notifies again;
  7. the Settings footer wording with Background App Refresh on and off (iOS Settings >
     General > Background App Refresh; the footer updates on returning to Settings), and with
     Low Power Mode switched on from Control Center while Settings is showing (the footer
     changes without leaving the screen);
  8. with two banks linked and one already broken, breaking the second while the app is open
     (Plaid sandbox reset login) and then a simulated launch posts no alert for it.

## Testing

- Unit tests: `ReservoirTests/` (XCTest) — run via Xcode (⌘U) or:
  ```
  xcodebuild -project Reservoir.xcodeproj -scheme Reservoir \
    -destination 'platform=iOS Simulator,name=<device>,OS=<version>' test
  ```
- Release build check: `UITestScenario` and the other UI-test support code are `#if DEBUG`, with a small
  `#else` stand-in of production defaults, so call sites need no guards. Before any release-style build, confirm
  Release still compiles (the app and the embedded widget):
  ```
  xcodebuild build -project Reservoir.xcodeproj -scheme Reservoir -configuration Release \
    -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO
  ```
- UI tests: `ReservoirUITests/` (XCUITest) — run in the same `test` invocation.
  `PostLinkImportUITests` covers the post-link import states using
  `UITEST_PLAID_IMPORT_SCENARIO=notReadyThenReady|neverReady` (scripted
  NOT_READY responses, shortened poll waits) and a debug-only trigger enabled by
  `UITEST_ENABLE_POST_LINK_HOOK=1`. Real Plaid Link can't be automated, so the
  `onLinkSuccess` wiring is covered by unit tests and manual verification, and
  the UI test calls `runImportAfterLink(itemID:)` directly.
- UI tests create the app only through `XCUIApplication.reservoirApp()`
  (`ReservoirUITests/XCUIApplication+TestHelpers.swift`), which sets
  `UITEST_DISABLE_WIDGET_PUBLISH=1` so the widget publisher is a no-op and a UI
  test never writes the real App Group snapshot or reloads widget timelines.
- Ask Reservoir (9li): unit tests cover the dataset snapshot (rows, entries equal to `Entry.init`, budget facts equal
  to the calculator), the validator (every period kind, year resolution, clamps, a DST zone), name matching,
  the executor (parity with `CategorySpendCalculator.month`), answer wording, log redaction and the on-device-only
  scan. The `iOS 27` tests (`AskReservoirModelTests`, `AskReservoirIntentTests`) skip on older simulators; run them on an
  iOS 27 simulator. The model's wording, Siri routing and the debug harness are manual on the phone. Manual checklist:
  1. Settings > Ask Reservoir harness > Run catalog: read the accuracy figures against the spike go/no-go bar.
  2. "Hey Siri, ask Reservoir", then a question: it is heard, answered aloud and shows the card.
  3. Airplane mode: the same works.
  4. Compare 10 spoken numbers with Spending by category and Today.
  5. "How has my Amazon spending changed over 6 months?": ask it by voice, then compare the bars with the merchant's
     charges (Open, then the months) for two of the months.
- Ask Reservoir run-7 fixes (9li.10): `ReviewedQuestionsRunSevenTests` covers "this December" in January and on December 25, a year cut
  by the window, and a category or account found inside a store name; `AskHarnessScoringTests` and `HarnessReportTests` cover the
  harness scoring and the report's refusal kinds and adjustment names.
- Ask Reservoir review fixes (9li.9): `ReviewedQuestionTests` runs each review finding's exact question with the form the model
  plausibly gives (wrong forms too) to the exact spoken sentence, in UTC, three other time zones and January;
  `QuestionPeriodTests`, `YearAndSincePeriodTests`, `QuestionAmountsTests`, `QuestionNamesTests` and `MeasureAndBudgetTests` cover each
  reader, resolver, phrase and refusal with negative lists, `OrdinaryQuestionsTests` and `FixtureGroundingTests` check that ordinary
  questions and every catalog and held-out phrase are never refused or given a name, `DeadlineTests` an operation that
  ignores cancellation, and `ReviewedCardRenderTests` draws the changed cards in light and dark at standard and largest text
  (kept as attachments) and checks the 340 pt guide. A test that gets the wrong shape fails (`UnexpectedShape`) instead of skipping.
  Manual checks on the phone, after the harness's "Run reviewed":
  1. "How much did I spend in October 2025?" names October 2025 (or says your data starts later), never this year's October.
  2. "How much have I spent since December 3rd?" says "since December 3".
  3. "Did I hit my budget last month?" says it can only tell you about this month's overall budget.
- Month droplet (reservoir-kjk): unit tests cover `MonthDropletCalculator` and the identities with
  `BudgetSummaryCalculator.insights`; UI tests (`BudgetUITests`, `LandscapeUITests`) swipe and tap between the
  pages and check each page's stat row. Swipe slowly between the pages in portrait and landscape (no jump or clipping),
  dark mode legibility of the pace line, Reduce Motion (a dot tap switches with no animation), a month over by
  cents reads "$0 left", VoiceOver (only the visible page and the two dots are read) and the foldable's three layouts are manual.
- Background refresh (kqy): `BackgroundRefreshRunnerTests` cover every guard and ordering rule with fakes,
  `ModelContainerFactoryTests` a garbage store file (replaced when discarding is allowed, untouched
  otherwise), `AppDataStackTests` the launch-never-discards rule and the recovery when active,
  `AppServicesConnectionAlertTests` the silent recording only while active,
  `BackgroundRefreshSchedulingTests` the request and the Info.plist keys, and
  `ConnectionAlertTests` the planner, record and notifier (record written before delivery),
  `BackgroundRefreshFooterUITests` the Settings footer wordings (forced with
  `UITEST_BACKGROUND_REFRESH_STATUS=available|denied` and `UITEST_LOW_POWER_MODE=1|0`). Real background runs are manual (checklist under
  "Background refresh (reservoir-kqy)").
- Month strip over-budget marker (nka.4): `BudgetMonthStripCalculatorTests` cover the crossing rule
  and pin it to the banner's level 3; `BudgetUITests` check the caption on the over-budget scenario
  and its absence on the seeded one. The line itself is manual. Manual checklist:
  1. Over-budget month: the red "Budget spent" line is on the right day in Month and Week views, in
     both light and dark mode, and in full screen.
  2. Paging to a past over month shows "... over at month end".
- Budget warning notifications (nka.3): UI tests (`BudgetWarningSettingsUITests`) script the
  permission with `UITEST_NOTIFICATION_PERMISSION=allow|deny|alreadyDenied` and reset the toggle
  and record with `UITEST_RESET_BUDGET_WARNINGS=1`; the real system dialog never appears. Real
  prompt, delivery and tap handling are manual. Manual device checklist:
  1. Fresh install or update: no permission prompt at launch; Settings > Budget warnings is off.
  2. Turn it on: iOS prompt, Allow, the toggle stays on, and no notification fires even if Today
     already shows a warning (that is the baseline).
  3. Lower the budget in Plans until Today says "Hard to recover": within about a second a
     foreground banner "Hard to recover this month" appears, with no dollar amounts.
  4. Lower it further to "Over budget": a second banner, and Notification Center shows ONE entry.
  5. Raise then lower again: nothing. Relaunch: nothing.
  6. From the Settings tab, background the app and tap the notification: it opens on Today.
  7. Force-quit and tap the notification: a cold launch lands on Today.
  8. iOS Settings > Reservoir > Notifications off, return: the toggle is off with the denied
     text; Open Settings lands on Reservoir's notification page; re-allow, return, turn the
     toggle on: no prompt, it stays on, and it baselines silently.
  9. Turn the toggle off and push the level up: nothing.
  10. Restore the real budget.
- Manual widget checklist (on a device, or the simulator's home screen):
  1. Add each size: small, medium, lock screen rectangular and inline (the
     lock screen ones need a device or iOS 17+ simulator lock screen).
  2. Add and edit a transaction in the app; the widget amount updates within a
     few seconds of leaving or while the app is in the foreground.
  3. Cross local midnight (change the device clock): the widget shows the
     "estimate" figures after midnight, and "Open Reservoir to refresh" after
     about 36 hours with no app launch.
  4. Stale: with no launch for 3+ hours the small/medium widgets show
     "Updated <time>".
  5. Light and dark appearance (both home screen and over-budget deficit
     surface).
  6. Lock screen redaction: with the phone locked and the widget on the lock
     screen, amounts are redacted (privacy sensitive).
  7. Recovery line: with the budget behind, small and medium show it under the sub-line
     (a no-spend count in normal text, warnings in red); it is absent when on pace; after
     crossing midnight it shows tomorrow's line. Small with a savings goal: the line
     replaces the savings row while it applies. Medium: the "Updated" caption sits under
     the line and does not overlap it. Lock screen redaction hides its amounts.
  8. Tap the widget from another tab and from a cold launch: the app opens on
     Today (`reservoir://today`).
- Widget logic (`WidgetSnapshotBuilder`, `WidgetTimelinePlanner`,
  `WidgetPresentation`, snapshot store and publish policy) is unit tested in
  `WidgetTimelinePlannerTests`, `WidgetPresentationTests` and
  `WidgetSnapshotTests`. The widget's SwiftUI layout is verified manually
  (Xcode previews in `ReservoirWidget.swift`, or add the widget on a device).
- Coverage target: 80% minimum on business logic and data model code (see
  `STANDARDS.md` §5). Measure with:
  ```
  xcodebuild test -scheme Reservoir -enableCodeCoverage YES \
    -resultBundlePath TestResults.xcresult
  xcrun xccov view --report TestResults.xcresult
  ```
  `Services/Plaid/`'s pure logic is held to the same bar: `KeychainService`,
  `PlaidErrorClassifier`, and `PlaidEnvironment`/`PlaidEnvironmentStore` are
  all directly unit tested (no LinkKit/network dependency needed).
  `PlaidServiceLive`'s LinkKit session creation and its direct-to-Plaid REST
  calls are integration-level boundaries and intentionally excluded from the
  coverage bar (consistent with how `PlaidService` is designed to isolate
  them) — its pure mapping logic (`errorType(for:)`, `handleLinkExit`'s
  cancel-vs-error branching) is still unit tested, as is the environment-
  resolution behavior added in adq.6.2: `PlaidEnvironmentTests` stubs
  `PlaidEnvironmentStoring` and intercepts outgoing requests via a test
  `URLProtocol` to assert `PlaidServiceLive` dials the Sandbox vs. Production
  host matching the current flag, re-read on every call (flipping the flag
  between two calls on the same instance changes the second call's host with
  no new instance required). Driving an actual Sandbox Link session
  (including the OAuth-institution redirect and Sandbox's error-simulation
  institutions) is manual verification, noted in the relevant PR rather than
  automated.
