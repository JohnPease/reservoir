import Foundation

/// Runs a validated `QueryRequest` over a `SpendingDataset`. Pure: all arithmetic is here or in
/// `CategorySpendCalculator`; the model supplies none of it. Month-by-category answers go through
/// `CategorySpendCalculator.month` so they equal the Spending by category screen exactly.
enum SpendingQueryExecutor {
    static let maximumGroups = 8
    static let maximumTransactions = 10
    static let maximumMovers = 10
    /// A charge is "about" an amount when within this share of it, or a dollar.
    static let approximateTolerance: Decimal = 0.05

    private static let supportedBreakdowns: Set<RawQuery.Dimension> = [.category, .merchant, .fixedVariable]

    static func execute(_ request: QueryRequest, in dataset: SpendingDataset) -> QueryResult {
        switch request.intent {
        case .budget:
            return .budget(dataset.budget ?? .notSet)
        case .total:
            return total(request, dataset)
        case .breakdown:
            return breakdown(request, dataset)
        case .compare:
            return compare(request, dataset)
        case .transactions:
            return transactions(request, dataset)
        case .lastPurchase, .dayPattern, .unsupported:
            return .notYetSupported(request.intent)
        }
    }

    // MARK: - Intents

    private static func total(_ request: QueryRequest, _ dataset: SpendingDataset) -> QueryResult {
        guard request.metric == .sum || request.metric == .count else { return .notYetSupported(.total) }
        let matched = rows(in: request.period, matching: request.filters, dataset)
        guard !matched.isEmpty else { return .empty }
        return .total(TotalResult(
            amount: matched.reduce(0) { $0 + $1.amount }, count: matched.count, metric: request.metric
        ))
    }

    private static func breakdown(_ request: QueryRequest, _ dataset: SpendingDataset) -> QueryResult {
        // A breakdown sums; a count, average or smallest is never quietly run as a sum.
        guard request.metric == .sum else { return .notYetSupported(.breakdown) }
        if request.groupBy == [.month], isMonthRange(request.period, dataset.calendar) {
            return monthlyTrend(request, dataset)
        }
        guard request.groupBy.count == 1, let dimension = request.groupBy.first,
              supportedBreakdowns.contains(dimension)
        else { return .notYetSupported(.breakdown) }

        let groups: [SpendingGroup]
        if dimension == .category, isWholeMonth(request.period, dataset.calendar) {
            let entries = rows(matching: request.filters, dataset).map(\.entry)
            let month = CategorySpendCalculator.month(
                containing: request.period.start, entries: entries, now: dataset.now, calendar: dataset.calendar
            )
            groups = month.rows.filter { $0.count > 0 }.map { SpendingGroup(name: $0.name, amount: $0.amount, count: $0.count) }
        } else {
            groups = grouped(rows(in: request.period, matching: request.filters, dataset), by: dimension)
        }
        guard !groups.isEmpty else { return .empty }
        let listed = Array(groups.prefix(maximumGroups))
        let rest = groups.dropFirst(maximumGroups)
        return .breakdown(BreakdownResult(
            dimension: dimension,
            groups: listed,
            everythingElse: rest.isEmpty ? nil : SpendingGroup(
                name: "Everything else", amount: rest.reduce(0) { $0 + $1.amount }, count: rest.reduce(0) { $0 + $1.count }
            ),
            total: groups.reduce(0) { $0 + $1.amount }
        ))
    }

    /// Whether `period` is whole months a month-by-month answer can show: the months just gone, a
    /// calendar year, or everything since the 1st of a month.
    static func isMonthRange(_ period: ResolvedPeriod, _ calendar: Calendar) -> Bool {
        switch period.kind {
        case .lastNMonths, .wholeYear: true
        case .sinceDay: calendar.component(.day, from: period.start) == 1
        default: false
        }
    }

    /// Spending in each calendar month of the period, from `CategorySpendCalculator.month` over the
    /// filtered rows. Months that ended before the data starts are left out, and so are months still
    /// to come in a year in progress; the month the data starts in stays, marked incomplete unless
    /// the data reaches its first day.
    private static func monthlyTrend(_ request: QueryRequest, _ dataset: SpendingDataset) -> QueryResult {
        let calendar = dataset.calendar
        let entries = rows(matching: request.filters, dataset).map(\.entry)
        var months: [MonthlyTrend.Month] = []
        var cursor = request.period.start
        while cursor < request.period.end, cursor <= dataset.now, let interval = calendar.dateInterval(of: .month, for: cursor) {
            defer { cursor = calendar.date(byAdding: .month, value: 1, to: interval.start) ?? request.period.end }
            guard let earliest = dataset.earliestDate, interval.end > earliest else { continue }
            let month = CategorySpendCalculator.month(containing: interval.start, entries: entries, now: dataset.now, calendar: calendar)
            months.append(MonthlyTrend.Month(
                start: interval.start,
                amount: month.total,
                count: month.rows.reduce(0) { $0 + $1.count },
                isComplete: interval.end <= dataset.now && dataset.startsAfter(interval.start) == nil,
                isInProgress: interval.start <= dataset.now && dataset.now < interval.end
            ))
        }
        let count = months.reduce(0) { $0 + $1.count }
        guard count > 0 else { return .empty }
        return .monthlyTrend(MonthlyTrend(months: months, total: months.reduce(0) { $0 + $1.amount }, count: count))
    }

    /// Month against the month before by category, via the same calculator as the category screen.
    private static func compare(_ request: QueryRequest, _ dataset: SpendingDataset) -> QueryResult {
        let calendar = dataset.calendar
        guard request.metric == .sum, request.groupBy == [.category],
              isWholeMonth(request.period, calendar),
              let compare = request.comparePeriod,
              isMonthBefore(compare, request.period, calendar)
        else { return .notYetSupported(.compare) }

        let entries = rows(matching: request.filters, dataset).map(\.entry)
        let month = CategorySpendCalculator.month(
            containing: request.period.start, entries: entries, now: dataset.now, calendar: calendar
        )
        guard month.total != 0 || month.previousTotal != 0 else { return .empty }
        let movers = month.rows
            .filter { $0.change != 0 }
            .sorted { abs($0.change) != abs($1.change) ? abs($0.change) > abs($1.change) : $0.name < $1.name }
            .prefix(min(request.limit, maximumMovers))
            .map { row in
                PeriodComparison.Mover(
                    name: row.name, amount: row.amount, previousAmount: row.previousAmount,
                    topMerchant: topMerchant(of: row, month: request.period.start, entries: entries, dataset: dataset)
                )
            }
        return .comparison(PeriodComparison(
            total: month.total, previousTotal: month.previousTotal,
            comparesPartialMonth: month.comparesPartialMonth, movers: Array(movers)
        ))
    }

    private static func transactions(_ request: QueryRequest, _ dataset: SpendingDataset) -> QueryResult {
        let matched = rows(in: request.period, matching: request.filters, dataset)
        guard !matched.isEmpty else { return .empty }
        let ordered = matched.sorted { lhs, rhs in
            switch request.sort {
            case .largestFirst: return lhs.amount != rhs.amount ? lhs.amount > rhs.amount : lhs.date > rhs.date
            case .newestFirst: return lhs.date != rhs.date ? lhs.date > rhs.date : lhs.amount > rhs.amount
            case .oldestFirst: return lhs.date != rhs.date ? lhs.date < rhs.date : lhs.amount > rhs.amount
            }
        }
        let lines = ordered.prefix(min(request.limit, maximumTransactions)).map {
            TransactionsResult.Line(
                merchant: $0.merchant, amount: $0.amount, date: $0.date, isPending: $0.isPending,
                categoryName: CategorySpendCalculator.displayName(for: $0.category)
            )
        }
        return .transactions(TransactionsResult(
            lines: Array(lines), matchedCount: matched.count, matchedTotal: matched.reduce(0) { $0 + $1.amount }
        ))
    }

    // MARK: - Filtering and grouping

    /// Rows passing every filter, in any period.
    static func rows(matching filters: ResolvedFilters, _ dataset: SpendingDataset) -> [SpendingDataset.Row] {
        guard !filters.isEmpty else { return dataset.rows }
        let merchantKeys = Set(filters.merchants.map(CategorySpendCalculator.merchantKey))
        let accountIDs = Set(filters.accountIDs)
        return dataset.rows.filter { row in
            if !merchantKeys.isEmpty, !merchantKeys.contains(CategorySpendCalculator.merchantKey(row.merchant)) { return false }
            if !filters.categories.isEmpty, !filters.categories.contains(where: { matches($0, row) }) { return false }
            if !accountIDs.isEmpty, !(row.accountID.map(accountIDs.contains) ?? false) { return false }
            if let kind = filters.fixedVariable, row.isFixed != (kind == .fixed) { return false }
            if let target = filters.approximateAmount {
                let tolerance = max(1, target * approximateTolerance)
                if abs(row.amount - target) > tolerance { return false }
            }
            if let low = filters.minAmount, row.amount < low { return false }
            if let high = filters.maxAmount, row.amount > high { return false }
            if filters.pendingOnly, !row.isPending { return false }
            if filters.manualOnly, !row.isManual { return false }
            return true
        }
    }

    private static func rows(
        in period: ResolvedPeriod, matching filters: ResolvedFilters, _ dataset: SpendingDataset
    ) -> [SpendingDataset.Row] {
        rows(matching: filters, dataset).filter { $0.date >= period.start && $0.date < period.end }
    }

    private static func matches(_ match: ResolvedFilters.CategoryMatch, _ row: SpendingDataset.Row) -> Bool {
        if let detailed = match.detailed { return row.categoryDetailed == detailed }
        return row.category == match.primary
    }

    /// Spend per `dimension`, largest first (ties by name). Merchants are matched
    /// case-insensitively and shown as last seen, like `CategorySpendCalculator.merchants`.
    private static func grouped(_ rows: [SpendingDataset.Row], by dimension: RawQuery.Dimension) -> [SpendingGroup] {
        var totals: [String: (name: String, date: Date, amount: Decimal, count: Int)] = [:]
        for row in rows {
            let (key, name) = label(for: row, dimension)
            var entry = totals[key] ?? (name, row.date, 0, 0)
            if row.date >= entry.date { entry.name = name; entry.date = row.date }
            entry.amount += row.amount
            entry.count += 1
            totals[key] = entry
        }
        return totals.values
            .map { SpendingGroup(name: $0.name, amount: $0.amount, count: $0.count) }
            .sorted { $0.amount != $1.amount ? $0.amount > $1.amount : $0.name < $1.name }
    }

    private static func label(for row: SpendingDataset.Row, _ dimension: RawQuery.Dimension) -> (key: String, name: String) {
        switch dimension {
        case .merchant:
            let name = row.merchant.isEmpty ? "No merchant name" : row.merchant
            return (CategorySpendCalculator.merchantKey(name), name)
        case .fixedVariable:
            let name = row.isFixed ? "Fixed" : "Variable"
            return (name, name)
        default:
            let name = CategorySpendCalculator.displayName(for: row.category)
            return (name, name)
        }
    }

    private static func topMerchant(
        of row: CategorySpendCalculator.Row, month: Date, entries: [CategorySpendCalculator.Entry], dataset: SpendingDataset
    ) -> String? {
        CategorySpendCalculator.merchants(
            for: row.category, month: month, entries: entries, now: dataset.now, calendar: dataset.calendar
        )
        .filter { row.change > 0 ? $0.change > 0 : $0.change < 0 }
        .max { abs($0.change) < abs($1.change) }?
        .name
    }

    // MARK: - The month before

    /// The month before a whole calendar month, as far as a card or a follow-up compares it.
    struct PriorMonth: Equatable, Sendable {
        /// The first day of the month before.
        var start: Date
        /// The last day compared: the same day as today's when the month is in progress (cut at the
        /// month's end, so March 30 against February stops at the 28th), else the month's last day.
        var lastComparedDay: Date
        /// Spend over the days compared; equals the comparison answer's `previousTotal`.
        var toDate: Decimal
        /// The whole month's spend.
        var total: Decimal
    }

    /// The month before `period`, with `filters`; nil unless `period` is a whole calendar month and
    /// the data reaches back to the start of the month before, so a missing history is never read as
    /// a month with no spending. Uses `CategorySpendCalculator.month` for both figures, the path the
    /// comparison answer takes, so the numbers agree.
    static func priorMonth(of period: ResolvedPeriod, filters: ResolvedFilters, in dataset: SpendingDataset) -> PriorMonth? {
        let calendar = dataset.calendar
        guard isWholeMonth(period, calendar),
              let prior = PeriodResolver.previousEquivalent(of: period, now: dataset.now, calendar: calendar),
              dataset.earliestDate != nil, dataset.startsAfter(prior.start) == nil,
              let lastDay = calendar.date(byAdding: .day, value: -1, to: prior.end)
        else { return nil }
        let entries = rows(matching: filters, dataset).map(\.entry)
        let current = CategorySpendCalculator.month(containing: period.start, entries: entries, now: dataset.now, calendar: calendar)
        let before = CategorySpendCalculator.month(containing: prior.start, entries: entries, now: dataset.now, calendar: calendar)
        return PriorMonth(start: prior.start, lastComparedDay: lastDay, toDate: current.previousTotal, total: before.total)
    }

    // MARK: - Month checks

    static func isWholeMonth(_ period: ResolvedPeriod, _ calendar: Calendar) -> Bool {
        guard let month = calendar.dateInterval(of: .month, for: period.start) else { return false }
        return month.start == period.start && month.end == period.end
    }

    private static func isMonthBefore(_ compare: ResolvedPeriod, _ period: ResolvedPeriod, _ calendar: Calendar) -> Bool {
        guard let day = calendar.date(byAdding: .day, value: -1, to: period.start),
              let prior = calendar.dateInterval(of: .month, for: day)
        else { return false }
        return compare.start == prior.start
    }
}
