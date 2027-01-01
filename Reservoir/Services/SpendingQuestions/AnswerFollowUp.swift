import Foundation

/// A button under a visual answer that shows a related answer without asking the model again: the
/// question's period and filters are already known, so Swift builds the new request itself.
enum AnswerFollowUp: String, CaseIterable, Sendable {
    case byCategory, versusMonthBefore, biggest
}

/// What a button press needs, kept with the answer: the validated request it came from, the
/// follow-ups offered and the screen "Open" goes to.
struct AnswerContext: Equatable, Sendable {
    struct Offer: Equatable, Sendable {
        var followUp: AnswerFollowUp
        /// "By category", "vs November", "Biggest".
        var label: String
        /// What VoiceOver says: "Compare with November", "Biggest purchases".
        var accessibilityLabel: String
    }

    var request: QueryRequest
    /// At most two, in display order.
    var offers: [Offer]
    var route: AppRoute
    /// The dataset's clock when the answer was made. A button's request holds dates fixed then, so
    /// once the calendar day changes the card is expired rather than answered for a different day.
    var answeredAt: Date

    /// Whether the calendar day has changed since the answer was made, by the calendar the answer used.
    func isExpired(now: Date, calendar: Calendar) -> Bool {
        !calendar.isDate(answeredAt, inSameDayAs: now)
    }
}

/// Which follow-ups an answer offers and the request each one runs. Pure.
enum AnswerFollowUps {
    static let maximumOffers = 2

    /// The context for a real result.
    static func context(for result: QueryResult, request: QueryRequest, dataset: SpendingDataset) -> AnswerContext {
        AnswerContext(
            request: request, offers: offers(for: result, request: request, dataset: dataset),
            route: route(for: result, request: request, dataset: dataset), answeredAt: dataset.now
        )
    }

    // MARK: - Offers

    /// Per answer: totals offer by category and the month before; a category breakdown offers the
    /// month before and the biggest purchases; any other breakdown, by category and the month
    /// before; a month-by-month trend, by category and the biggest purchases over the whole range; a comparison, a purchase list and an active budget offer by category. A follow-up
    /// is dropped when it names what the answer already narrowed to, or when running it now finds
    /// nothing, so a button never leads nowhere.
    static func offers(for result: QueryResult, request: QueryRequest, dataset: SpendingDataset) -> [AnswerContext.Offer] {
        let wanted: [AnswerFollowUp]
        switch result {
        case .total: wanted = [.byCategory, .versusMonthBefore]
        case .breakdown(let breakdown):
            wanted = breakdown.dimension == .category ? [.versusMonthBefore, .biggest] : [.byCategory, .versusMonthBefore]
        case .monthlyTrend: wanted = [.byCategory, .biggest]
        case .comparison, .transactions: wanted = [.byCategory]
        case .budget(let facts): wanted = facts.isActive ? [.byCategory] : []
        case .empty, .notYetSupported: wanted = []
        }
        let filters = request.filters
        let namesWhat = !filters.merchants.isEmpty || filters.categories.count == 1
        let phrase = PeriodPhrase(calendar: dataset.calendar, now: dataset.now)
        var offers: [AnswerContext.Offer] = []
        for followUp in wanted {
            if followUp == .byCategory, namesWhat, !isBudget(result) { continue }
            guard let next = self.request(for: followUp, from: request, dataset: dataset), isUseful(next, dataset) else { continue }
            offers.append(offer(followUp, request: request, dataset: dataset, phrase: phrase))
        }
        return Array(offers.prefix(maximumOffers))
    }

    private static func isBudget(_ result: QueryResult) -> Bool {
        if case .budget = result { return true }
        return false
    }

    private static func offer(
        _ followUp: AnswerFollowUp, request: QueryRequest, dataset: SpendingDataset, phrase: PeriodPhrase
    ) -> AnswerContext.Offer {
        switch followUp {
        case .byCategory:
            return .init(followUp: followUp, label: "By category", accessibilityLabel: "By category")
        case .biggest:
            return .init(followUp: followUp, label: "Biggest", accessibilityLabel: "Biggest purchases")
        case .versusMonthBefore:
            let start = SpendingQueryExecutor.priorMonth(of: request.period, filters: request.filters, in: dataset)?.start
            let name = start.map { phrase.monthName($0, includingYear: false) } ?? "last month"
            return .init(followUp: followUp, label: "vs \(name)", accessibilityLabel: "Compare with \(name)")
        }
    }

    private static func isUseful(_ request: QueryRequest, _ dataset: SpendingDataset) -> Bool {
        switch SpendingQueryExecutor.execute(request, in: dataset) {
        case .empty, .notYetSupported: false
        default: true
        }
    }

    // MARK: - Requests

    /// The request `followUp` runs, from the answer's own; nil when it does not apply (the month
    /// before is not wholly in the data, say). The period and filters carry over; nothing the model
    /// said is read again.
    static func request(for followUp: AnswerFollowUp, from request: QueryRequest, dataset: SpendingDataset) -> QueryRequest? {
        var next = request
        next.clamps = []
        next.comparePeriod = nil
        next.metric = .sum
        switch followUp {
        case .byCategory:
            if request.intent == .budget {
                guard case .success(let resolved) = PeriodResolver.resolve(
                    RawQuery.Period(.thisMonth), now: dataset.now, calendar: dataset.calendar
                ) else { return nil }
                next.period = resolved.period
                next.filters = ResolvedFilters()
            }
            next.intent = .breakdown
            next.groupBy = [.category]
            return next
        case .versusMonthBefore:
            guard request.intent != .budget, request.period.kind != .lastNMonths,
                  SpendingQueryExecutor.priorMonth(of: request.period, filters: request.filters, in: dataset) != nil,
                  let prior = PeriodResolver.previousEquivalent(of: request.period, now: dataset.now, calendar: dataset.calendar)
            else { return nil }
            next.intent = .compare
            next.groupBy = [.category]
            next.comparePeriod = prior
            next.limit = SpendingQueryExecutor.maximumMovers
            return next
        case .biggest:
            guard request.intent != .budget else { return nil }
            next.intent = .transactions
            next.groupBy = []
            next.sort = .largestFirst
            next.limit = 5
            return next
        }
    }

    // MARK: - Route

    /// Where "Open in Reservoir" goes: the charges list when the question named one merchant or one
    /// category (and always for a purchase list), the categories for a month otherwise, the budget
    /// page for a budget, Today when there is nothing to show.
    ///
    /// A charges list covers every calendar month the period touches, from the month of its first day to
    /// the month of its last (never past now), so it holds every charge the answer counted. The
    /// categories screen shows one month: for a total, a trend or a breakdown, the latest month in the
    /// period that has a charge matching the question; a comparison opens the month it is about.
    static func route(for result: QueryResult, request: QueryRequest, dataset: SpendingDataset) -> AppRoute {
        let calendar = dataset.calendar
        // A period still running (a year, "since") has no months to come to open.
        let lastDay = min(calendar.date(byAdding: .day, value: -1, to: request.period.end) ?? request.period.start, dataset.now)
        let month = AppRoute.MonthKey(containing: max(lastDay, request.period.start), calendar: calendar)
        let firstMonth = AppRoute.MonthKey(containing: request.period.start, calendar: calendar)
        let from = firstMonth < month ? firstMonth : nil
        let scope = chargesScope(request.filters)
        switch result {
        case .monthlyTrend, .total:
            if let scope { return .charges(month: month, from: from, scope: scope) }
            return .categories(month: latestMonthWithCharges(request: request, dataset: dataset) ?? month)
        case .breakdown:
            return .categories(month: latestMonthWithCharges(request: request, dataset: dataset) ?? month)
        case .comparison:
            return .categories(month: month)
        case .transactions:
            return .charges(month: month, from: from, scope: scope ?? .all)
        case .budget(let facts):
            return facts.isActive ? .budgetMonth : .today
        case .empty, .notYetSupported:
            return .today
        }
    }

    /// The latest month, not after now, in the request's period with a charge matching its filters.
    private static func latestMonthWithCharges(request: QueryRequest, dataset: SpendingDataset) -> AppRoute.MonthKey? {
        SpendingQueryExecutor.rows(matching: request.filters, dataset)
            .filter { $0.date >= request.period.start && $0.date < request.period.end && $0.date <= dataset.now }
            .map(\.date).max()
            .map { AppRoute.MonthKey(containing: $0, calendar: dataset.calendar) }
    }

    /// One merchant, or one category, and nothing else named; nil otherwise.
    private static func chargesScope(_ filters: ResolvedFilters) -> AppRoute.ChargesScope? {
        if filters.merchants.count == 1, filters.categories.isEmpty { return .merchant(filters.merchants[0]) }
        if filters.categories.count == 1, filters.merchants.isEmpty {
            let match = filters.categories[0]
            return .category(primary: match.primary, detailed: match.detailed)
        }
        return nil
    }
}
