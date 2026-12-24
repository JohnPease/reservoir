import Foundation

/// Checks what the model filled in and turns it into a `QueryRequest` Swift can run: concrete
/// date ranges, real merchant/category/account names, limits inside their bounds. Anything it
/// changes is recorded in `QueryRequest.clamps` so the answer can say so; anything it cannot make
/// sense of is rejected with a reason.
enum QueryValidator {
    static let defaultLimit = 10
    static let maximumGroups = 2

    private static let timeDimensions: Set<RawQuery.Dimension> = [.day, .weekday, .dayOfMonth, .weekOfMonth, .monthHalf, .month]

    static func validate(_ raw: RawQuery, in dataset: SpendingDataset) -> QueryValidation {
        guard raw.intent != .unsupported else { return .rejected(.unsupportedQuestion) }
        var clamps: [Clamp] = []

        let period: ResolvedPeriod
        switch resolvePeriod(raw, dataset: dataset, clamps: &clamps) {
        case .success(let resolved): period = resolved
        case .failure(let rejection): return .rejected(rejection)
        }

        var comparePeriod: ResolvedPeriod?
        if raw.intent == .compare {
            if let named = raw.comparePeriod {
                switch PeriodResolver.resolve(named, now: dataset.now, calendar: dataset.calendar) {
                case .success(let resolved): comparePeriod = resolved.period
                case .failure(let rejection): return .rejected(rejection)
                }
            } else {
                comparePeriod = PeriodResolver.previousEquivalent(of: period, now: dataset.now, calendar: dataset.calendar)
            }
        }

        var filters = ResolvedFilters()
        if raw.intent != .budget {
            if let rejection = resolveNames(raw, dataset: dataset, into: &filters, clamps: &clamps) { return .rejected(rejection) }
        }
        filters.fixedVariable = raw.fixedVariable
        filters.pendingOnly = raw.pendingOnly ?? false
        filters.manualOnly = raw.manualOnly ?? false
        resolveAmounts(raw, into: &filters, clamps: &clamps)

        return .valid(QueryRequest(
            intent: raw.intent,
            metric: raw.metric ?? .sum,
            period: period,
            comparePeriod: comparePeriod,
            groupBy: resolveGroupBy(raw, clamps: &clamps),
            filters: filters,
            limit: resolveLimit(raw.limit, clamps: &clamps),
            sort: raw.sort ?? (raw.intent == .lastPurchase ? .newestFirst : .largestFirst),
            clamps: clamps
        ))
    }

    // MARK: - Period

    /// The period, kept inside the 24-month window; notes when it starts before the data does.
    private static func resolvePeriod(
        _ raw: RawQuery, dataset: SpendingDataset, clamps: inout [Clamp]
    ) -> Swift.Result<ResolvedPeriod, QueryRejection> {
        let named: RawQuery.Period
        if let given = raw.period {
            named = given
        } else {
            named = RawQuery.Period(.thisMonth)
            if raw.intent != .budget { clamps.append(.periodDefaulted) }
        }
        switch PeriodResolver.resolve(named, now: dataset.now, calendar: dataset.calendar) {
        case .failure(let rejection):
            return .failure(rejection)
        case .success(let resolved):
            clamps.append(contentsOf: resolved.clamps)
            var period = resolved.period
            let calendar = dataset.calendar
            if let monthStart = calendar.dateInterval(of: .month, for: dataset.now)?.start,
               let windowStart = calendar.date(byAdding: .month, value: -(PeriodResolver.windowMonths - 1), to: monthStart),
               period.start < windowStart {
                period.start = windowStart
                period.end = max(period.end, windowStart)
                clamps.append(.limitedTo24Months)
            }
            if let earliest = dataset.earliestDate, raw.intent != .budget {
                let firstDay = calendar.startOfDay(for: earliest)
                if period.start < firstDay { clamps.append(.startedAtEarliestData(firstDay)) }
            }
            return .success(period)
        }
    }

    // MARK: - Names

    /// Fills the merchant, category and account filters; the rejection if a name matches nothing.
    /// A merchant name that matches no merchant but does match a category (or the reverse) is used
    /// as the other kind, unless that filter is already set.
    private static func resolveNames(
        _ raw: RawQuery, dataset: SpendingDataset, into filters: inout ResolvedFilters, clamps: inout [Clamp]
    ) -> QueryRejection? {
        let merchants = merchantCandidates(dataset)
        let categories = categoryCandidates(dataset)
        let merchantText = nonEmpty(raw.merchantText)
        let categoryText = nonEmpty(raw.categoryText)
        var swapped = false

        if let text = merchantText {
            if let found = NameMatcher.match(text, in: merchants) {
                filters.merchants = found.matches.map(\.name)
                filters.merchantMatch = found.kind
            } else if categoryText == nil, let found = NameMatcher.match(text, in: categories, useSynonyms: true) {
                filters.categories = found.matches.map(\.value)
                filters.categoryMatch = found.kind
                swapped = true
            } else {
                return .nameNotFound(.merchant, text: text)
            }
        }
        if let text = categoryText {
            if let found = NameMatcher.match(text, in: categories, useSynonyms: true) {
                filters.categories = found.matches.map(\.value)
                filters.categoryMatch = found.kind
            } else if merchantText == nil, let found = NameMatcher.match(text, in: merchants) {
                filters.merchants = found.matches.map(\.name)
                filters.merchantMatch = found.kind
                swapped = true
            } else {
                return .nameNotFound(.category, text: text)
            }
        }
        if swapped { clamps.append(.nameKindSwapped) }
        if let text = nonEmpty(raw.accountText) {
            guard let found = NameMatcher.match(accountQuery(text), in: accountCandidates(dataset)) else {
                return .nameNotFound(.account, text: text)
            }
            filters.accountIDs = found.matches.map(\.value)
            filters.accountNames = found.matches.map(\.name)
            filters.accountMatch = found.kind
        }
        return nil
    }

    private static func merchantCandidates(_ dataset: SpendingDataset) -> [(name: String, value: String)] {
        var latest: [String: (name: String, date: Date)] = [:]
        for row in dataset.rows where !row.merchant.isEmpty {
            let key = CategorySpendCalculator.merchantKey(row.merchant)
            if latest[key].map({ row.date >= $0.date }) ?? true { latest[key] = (row.merchant, row.date) }
        }
        return latest.map { ($0.value.name, $0.key) }.sorted { $0.0 < $1.0 }
    }

    private static func categoryCandidates(_ dataset: SpendingDataset) -> [(name: String, value: ResolvedFilters.CategoryMatch)] {
        var found = Set<ResolvedFilters.CategoryMatch>()
        for row in dataset.rows {
            found.insert(.init(name: CategorySpendCalculator.displayName(for: row.category), primary: row.category, detailed: nil))
            if let detailed = row.categoryDetailed, !detailed.isEmpty {
                found.insert(.init(
                    name: CategorySpendCalculator.displayName(forDetailed: detailed, in: row.category),
                    primary: row.category, detailed: detailed
                ))
            }
        }
        return found.map { ($0.name, $0) }.sorted { $0.0 == $1.0 ? ($0.1.detailed ?? "") < ($1.1.detailed ?? "") : $0.0 < $1.0 }
    }

    private static func accountCandidates(_ dataset: SpendingDataset) -> [(name: String, value: String)] {
        var names: [String: String] = [:]
        for row in dataset.rows {
            if let id = row.accountID, let name = row.accountName { names[id] = name }
        }
        return names.map { ($0.value, $0.key) }.sorted { $0.0 < $1.0 }
    }

    /// "my Chase card" -> "chase": words that describe the kind of thing, not which one.
    private static func accountQuery(_ text: String) -> String {
        let filler: Set<String> = ["my", "the", "card", "account", "cards", "accounts"]
        let words = NameMatcher.normalized(text).split(separator: " ").map(String.init)
        let kept = words.filter { !filler.contains($0) }
        return kept.isEmpty ? text : kept.joined(separator: " ")
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    // MARK: - Amounts, grouping, limit

    private static func resolveAmounts(_ raw: RawQuery, into filters: inout ResolvedFilters, clamps: inout [Clamp]) {
        filters.approximateAmount = raw.approximateAmount.map(dollars)
        var low = raw.minAmount.map(dollars)
        var high = raw.maxAmount.map(dollars)
        if let lower = low, let upper = high, lower > upper {
            swap(&low, &high)
            clamps.append(.amountRangeSwapped)
        }
        filters.minAmount = low
        filters.maxAmount = high
    }

    /// A model-read amount as dollars and cents.
    private static func dollars(_ value: Double) -> Decimal {
        Decimal((value * 100).rounded()) / 100
    }

    private static func resolveGroupBy(_ raw: RawQuery, clamps: inout [Clamp]) -> [RawQuery.Dimension] {
        var seen = Set<RawQuery.Dimension>()
        let unique = raw.groupBy.filter { seen.insert($0).inserted }
        var kept: [RawQuery.Dimension]
        var fallback: RawQuery.Dimension?
        switch raw.intent {
        case .breakdown:
            kept = unique
            fallback = .category
        case .compare:
            kept = unique.filter { !timeDimensions.contains($0) }
            fallback = .category
        case .dayPattern:
            kept = unique.filter { timeDimensions.contains($0) }
            fallback = .weekday
        case .total, .transactions, .lastPurchase, .budget, .unsupported:
            kept = []
        }
        kept = Array(kept.prefix(maximumGroups))
        if kept.count != raw.groupBy.count { clamps.append(.groupByDropped) }
        if kept.isEmpty, let fallback {
            kept = [fallback]
            clamps.append(.groupByDefaulted)
        }
        return kept
    }

    private static func resolveLimit(_ requested: Int?, clamps: inout [Clamp]) -> Int {
        guard let requested else { return defaultLimit }
        let limit = min(max(requested, 1), defaultLimit)
        if limit != requested { clamps.append(.limitChanged(from: requested, to: limit)) }
        return limit
    }
}
