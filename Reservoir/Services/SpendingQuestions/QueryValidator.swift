import Foundation

/// Checks what the model filled in and turns it into a `QueryRequest` Swift can run: concrete
/// date ranges, real merchant/category/account names, limits inside their bounds. Anything it
/// changes is recorded in `QueryRequest.clamps` so the answer can say so; anything it cannot make
/// sense of is rejected with a reason.
enum QueryValidator {
    static let defaultLimit = 10
    static let maximumGroups = 2

    static let timeDimensions: Set<RawQuery.Dimension> = [.day, .weekday, .dayOfMonth, .weekOfMonth, .monthHalf, .month]

    static func validate(_ raw: RawQuery, in dataset: SpendingDataset) -> QueryValidation {
        if let refusal = raw.refusal { return .rejected(refusal) }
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
            if let comparePeriod, let rejection = comparisonRejection(period, comparePeriod, in: dataset) { return .rejected(rejection) }
        }

        var filters = ResolvedFilters()
        if raw.intent == .budget {
            if namesSomethingInTheData(raw, dataset) { return .rejected(.budgetScope) }
        } else if let rejection = resolveNames(raw, dataset: dataset, into: &filters, clamps: &clamps)
                    ?? resolveOtherNames(raw, dataset: dataset, into: &filters, clamps: &clamps) {
            return .rejected(rejection)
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

    /// The period, kept inside the 24-month window and the data. One that ends before the window, or
    /// before the first transaction, is refused (it would otherwise read as "nothing spent"); one
    /// that starts before either is cut and noted.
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
            guard raw.intent != .budget else { return .success(period) }
            if let windowStart = windowStart(dataset) {
                if period.end <= windowStart { return .failure(.beforeWindow(windowStart)) }
                if period.start < windowStart {
                    period.start = windowStart
                    clamps.append(.startedAtWindow(windowStart))
                }
            }
            if let earliest = dataset.earliestDate {
                let firstDay = dataset.calendar.startOfDay(for: earliest)
                // A last purchase with no period looks as far back as it must.
                if raw.period != nil || raw.intent != .lastPurchase, period.end <= earliest { return .failure(.beforeData(firstDay)) }
                if period.start < firstDay { clamps.append(.startedAtEarliestData(firstDay)) }
            }
            return .success(period)
        }
    }

    /// The first day of the 24-month window: the current month and the 23 before it.
    private static func windowStart(_ dataset: SpendingDataset) -> Date? { windowStart(now: dataset.now, calendar: dataset.calendar) }

    /// The window's first day for `now`; the harness cuts an expected period to it the same way.
    static func windowStart(now: Date, calendar: Calendar) -> Date? {
        guard let monthStart = calendar.dateInterval(of: .month, for: now)?.start else { return nil }
        return calendar.date(byAdding: .month, value: -(PeriodResolver.windowMonths - 1), to: monthStart)
    }

    /// Why two periods cannot be compared: one is beyond the window, or the data does not reach back
    /// to the first day of the earlier one (so a missing history is never read as no spending).
    private static func comparisonRejection(
        _ period: ResolvedPeriod, _ other: ResolvedPeriod, in dataset: SpendingDataset
    ) -> QueryRejection? {
        if let windowStart = windowStart(dataset), other.end <= windowStart { return .beforeWindow(windowStart) }
        if let firstDay = dataset.startsAfter(min(period.start, other.start)) { return .comparisonBeforeData(firstDay) }
        return nil
    }

    // MARK: - Names

    /// Fills the merchant, category and account filters; the rejection if a name matches nothing.
    /// A name that matches nothing as its own kind but matches another kind is used as that kind
    /// (merchant to category or account, category or account to merchant), unless that field is
    /// already set; `Clamp.nameKindSwapped` records it.
    private static func resolveNames(
        _ raw: RawQuery, dataset: SpendingDataset, into filters: inout ResolvedFilters, clamps: inout [Clamp]
    ) -> QueryRejection? {
        let merchants = merchantCandidates(dataset)
        let categories = categoryCandidates(dataset)
        let known = dataset.knownAccounts
        let accounts = accountCandidates(known)
        let merchantText = nonEmpty(raw.merchantText)
        let categoryText = nonEmpty(raw.categoryText)
        let accountText = nonEmpty(raw.accountText)
        func matchMerchants(_ text: String) -> NameMatcher.Matches<String>? { NameMatcher.match(text, in: merchants) }
        func matchAccounts(_ text: String) -> NameMatcher.Matches<String>? { Self.matchAccounts(text, in: accounts) }

        var merchantFound = merchantText.flatMap(matchMerchants)
        /// The text the merchants were found for, which can be a category or account word the model misplaced.
        var merchantFoundFor = merchantFound == nil ? nil : merchantText
        var categoryFound = categoryText.flatMap { matchCategories($0, in: categories) }
        var accountFound = accountText.flatMap(matchAccounts)
        /// The texts the categories and accounts were found for, which can be a word the model put in another field.
        var categoryFoundFor = categoryFound == nil ? nil : categoryText
        var accountFoundFor = accountFound == nil ? nil : accountText
        var movedOut: Set<QueryRejection.NameKind> = []

        // A word that is a category's own name, found only loosely as a merchant ("food" inside "Whole Foods"),
        // is the category.
        if let text = merchantText, categoryText == nil, let merchant = merchantFound, merchant.kind != .exact,
           let category = matchCategories(text, in: categories), category.kind < merchant.kind {
            categoryFound = category
            categoryFoundFor = text
            merchantFound = nil
            merchantFoundFor = nil
            movedOut.insert(.merchant)
        }
        if let text = merchantText, merchantFound == nil {
            if categoryText == nil, let found = matchCategories(text, in: categories) {
                categoryFound = found
                categoryFoundFor = text
                movedOut.insert(.merchant)
            } else if accountText == nil, let found = matchAccounts(text) {
                accountFound = found
                accountFoundFor = text
                movedOut.insert(.merchant)
            }
        }
        if let text = categoryText, categoryFound == nil, merchantText == nil, let found = matchMerchants(text) {
            merchantFound = found
            merchantFoundFor = text
            movedOut.insert(.category)
        }
        if let text = accountText, accountFound == nil, merchantText == nil, let found = matchMerchants(text) {
            merchantFound = found
            merchantFoundFor = text
            movedOut.insert(.account)
        }

        if let text = merchantText, merchantFound == nil, !movedOut.contains(.merchant) { return .nameNotFound(.merchant, text: text) }
        if let text = categoryText, categoryFound == nil, !movedOut.contains(.category) { return .nameNotFound(.category, text: text) }
        if let text = accountText, accountFound == nil, !movedOut.contains(.account) { return .nameNotFound(.account, text: text) }
        if !movedOut.isEmpty { clamps.append(.nameKindSwapped) }

        if let found = merchantFound {
            filters.merchants = found.matches.map(\.name)
            filters.merchantMatch = found.kind
            if let asked = merchantFoundFor, let note = broadening(of: asked, by: found) { clamps.append(note) }
        }
        if let found = categoryFound {
            filters.categories = found.matches.map(\.value)
            filters.categoryMatch = found.kind
            if let asked = categoryFoundFor, let note = broadening(of: asked, by: found) { clamps.append(note) }
        }
        if let found = accountFound {
            if let asked = accountFoundFor, let note = accountBroadening(of: asked, by: found, accounts) { clamps.append(note) }
            filters.accountIDs = found.matches.map(\.value)
            let matched = found.matches.compactMap { match in known.first { $0.id == match.value } }
            filters.accountNames = matched.map(accountLabel)
            let banks = Set(matched.map { $0.institutionName ?? "" })
            if matched.count > 1, banks.count == 1, let bank = banks.first, !bank.isEmpty { filters.accountInstitution = bank }
            filters.accountMatch = found.kind
        }
        return nil
    }

    /// Words that only say what kind of thing a name is, so a name left with just these is not a name that was missed
    /// ("coffee shops" is the Coffee category, "my Chase card" the Chase account). Kept small and in one place.
    private static let kindOfThingWords: Set<String> = [
        "shop", "shops", "store", "stores", "station", "stations", "place", "places", "spending", "purchase", "purchases",
        "bill", "bills", "payment", "payments", "my", "the", "card", "cards", "account", "accounts", "ending", "in",
    ]

    /// A note when a name was found only because the asked text contains it ("Uber Eats" asked, the merchant "Uber"
    /// found; "Ace Hardware" asked, the category Hardware): the answer is for what was found, and says so. Not when what
    /// was found says every word that was asked, give or take a plural, or the rest only describes the kind of thing
    /// ("coffee shops").
    private static func broadening(of asked: String, spoken: String? = nil, names: [String], kind: NameMatcher.Kind) -> Clamp? {
        guard kind == .contains else { return nil }
        let used = names.filter { NameMatcher.isBroader(asked, than: $0) }
        guard !used.isEmpty else { return nil }
        let said = NameMatcher.normalized(used.joined(separator: " ")).split(separator: " ").map(String.init)
        let wanted = NameMatcher.normalized(asked).split(separator: " ").map(String.init).filter { !["and", "or"].contains($0) }
        let covered = wanted.allSatisfy { word in
            kindOfThingWords.contains(word) || said.contains { [$0, $0 + "s", $0 + "es"].contains(word) }
        }
        return covered ? nil : .nameBroadened(asked: spoken ?? asked, used: AnswerTemplates.namedList(used))
    }

    private static func broadening(of asked: String, by found: NameMatcher.Matches<String>) -> Clamp? {
        broadening(of: asked, names: found.matches.map(\.name), kind: found.kind)
    }

    /// Each part of a list ("gas and groceries") matched on its own, so each is compared on its own.
    private static func broadening(of asked: String, by found: NameMatcher.Matches<ResolvedFilters.CategoryMatch>) -> Clamp? {
        let names = found.matches.map(\.value.name), parts = categoryParts(asked)
        guard parts.count > 1 else { return broadening(of: asked, names: names, kind: found.kind) }
        return parts.lazy.compactMap { broadening(of: $0, names: names, kind: .contains) }.first
    }

    /// The accounts are matched on the text without "my", "card" and the like, so that is what is compared.
    private static func accountBroadening(of asked: String, by found: NameMatcher.Matches<String>, _ accounts: [(name: String, value: String)]) -> Clamp? {
        let names = found.matches.flatMap { match in accounts.filter { $0.value == match.value }.map(\.name) }
        let contained = names.filter { NameMatcher.isBroader(accountQuery(asked), than: $0) }
        return broadening(of: accountQuery(asked), spoken: asked, names: contained, kind: found.kind)
    }

    /// The other names the question states ("Whole Foods" in "groceries at Whole Foods", "Uber" in "Starbucks
    /// and Uber"): each is looked up and added to the filters. A name with a preposition of its own is tried as a
    /// merchant, then a category, then an account, and narrows. A joined name is tried first as the kind the names it
    /// joins already are, and adds to them; if it turns out another kind the two filters would overlap instead of
    /// adding up, which answers a different question, so that is not yet supported (and so are two names of one kind
    /// in a comparison). One that matches nothing is refused by name, as an account after "with my" or "on my".
    private static func resolveOtherNames(
        _ raw: RawQuery, dataset: SpendingDataset, into filters: inout ResolvedFilters, clamps: inout [Clamp]
    ) -> QueryRejection? {
        guard !raw.otherNames.isEmpty else { return nil }
        let merchants = merchantCandidates(dataset)
        let categories = categoryCandidates(dataset)
        let known = dataset.knownAccounts
        let accounts = accountCandidates(known)
        var used: [QueryRejection.NameKind] = []
        if !filters.merchants.isEmpty { used.append(.merchant) }
        if !filters.categories.isEmpty { used.append(.category) }
        if !filters.accountIDs.isEmpty { used.append(.account) }

        func addMerchants(_ found: NameMatcher.Matches<String>, asked name: String) {
            for match in found.matches where !filters.merchants.contains(match.name) { filters.merchants.append(match.name) }
            filters.merchantMatch = max(filters.merchantMatch ?? found.kind, found.kind)
            if let note = broadening(of: name, by: found) { clamps.append(note) }
        }
        func addCategories(_ found: NameMatcher.Matches<ResolvedFilters.CategoryMatch>, asked name: String) {
            if let note = broadening(of: name, by: found) { clamps.append(note) }
            for match in found.matches where !filters.categories.contains(match.value) { filters.categories.append(match.value) }
            filters.categoryMatch = max(filters.categoryMatch ?? found.kind, found.kind)
        }
        func addAccounts(_ found: NameMatcher.Matches<String>, asked name: String) {
            if let note = accountBroadening(of: name, by: found, accounts) { clamps.append(note) }
            for match in found.matches where !filters.accountIDs.contains(match.value) { filters.accountIDs.append(match.value) }
            let matched = filters.accountIDs.compactMap { id in known.first { $0.id == id } }
            filters.accountNames = matched.map(accountLabel)
            let banks = Set(matched.map { $0.institutionName ?? "" })
            filters.accountInstitution = matched.count > 1 && banks.count == 1 && banks.first?.isEmpty == false ? banks.first : nil
            filters.accountMatch = max(filters.accountMatch ?? found.kind, found.kind)
        }

        for other in raw.otherNames {
            guard let name = nonEmpty(other.text) else { continue }
            let joinedKinds = used
            var order: [QueryRejection.NameKind] = [.merchant, .category, .account]
            if other.isJoined { order = joinedKinds + order.filter { !joinedKinds.contains($0) } }
            var kind: QueryRejection.NameKind?
            for candidate in order where kind == nil {
                switch candidate {
                case .merchant:
                    if let found = NameMatcher.match(name, in: merchants) { addMerchants(found, asked: name); kind = .merchant }
                case .category:
                    if let found = matchCategories(name, in: categories) { addCategories(found, asked: name); kind = .category }
                case .account:
                    if let found = matchAccounts(name, in: accounts) { addAccounts(found, asked: name); kind = .account }
                }
            }
            guard let kind else { return .nameNotFound(other.afterMy ? .account : .merchant, text: name) }
            if other.isJoined, !joinedKinds.isEmpty, !joinedKinds.contains(kind) { return .notYetSupported }
            if raw.intent == .compare, joinedKinds.contains(kind) { return .notYetSupported }
            if !used.contains(kind) { used.append(kind) }
        }
        return nil
    }

    /// Matches by any name of the account; each account once, whichever names matched.
    private static func matchAccounts(
        _ text: String, in accounts: [(name: String, value: String)]
    ) -> NameMatcher.Matches<String>? {
        guard let found = NameMatcher.match(accountQuery(text), in: accounts) else { return nil }
        var seen = Set<String>()
        let once = found.matches.filter { seen.insert($0.value).inserted }
        return NameMatcher.Matches(matches: once, kind: found.kind)
    }

    /// Whether a budget question names a store, category or account in the data. There is only this
    /// month's overall budget, so such a name cannot be answered; one that matches nothing ("my
    /// monthly budget") is ignored.
    private static func namesSomethingInTheData(_ raw: RawQuery, _ dataset: SpendingDataset) -> Bool {
        let merchants = merchantCandidates(dataset)
        let categories = categoryCandidates(dataset)
        let accounts = accountCandidates(dataset.knownAccounts)
        let texts = [raw.merchantText, raw.categoryText, raw.accountText].compactMap(nonEmpty)
        return texts.contains { text in
            let kinds: [NameMatcher.Kind?] = [
                NameMatcher.match(text, in: merchants)?.kind, matchCategories(text, in: categories)?.kind,
                matchAccounts(text, in: accounts)?.kind,
            ]
            return kinds.contains { $0 != nil && $0 != .fuzzy }
        }
    }

    /// "gas and groceries", "food, drink" and "gas & groceries" as their parts.
    private static func categoryParts(_ text: String) -> [String] {
        text.replacingOccurrences(of: "&", with: ",").replacingOccurrences(of: "/", with: ",")
            .replacingOccurrences(of: " and ", with: ",", options: .caseInsensitive)
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The categories a spoken name means. Unless the whole text is a category's exact name, "food,
    /// drink" or "gas and groceries" is split into parts that must each match, and the filter is
    /// their union; if a part matches nothing there is no match (a whole-text "contains"
    /// match would otherwise swallow all but one of the parts).
    private static func matchCategories(
        _ text: String, in candidates: [(name: String, value: ResolvedFilters.CategoryMatch)]
    ) -> NameMatcher.Matches<ResolvedFilters.CategoryMatch>? {
        let whole = NameMatcher.match(text, in: candidates, useSynonyms: true)
        if whole?.kind == .exact { return whole }
        let parts = categoryParts(text)
        guard parts.count > 1 else { return whole }
        var all: [NameMatcher.Match<ResolvedFilters.CategoryMatch>] = []
        var weakest = NameMatcher.Kind.exact
        for part in parts {
            guard let found = NameMatcher.match(part, in: candidates, useSynonyms: true) else { return nil }
            all.append(contentsOf: found.matches)
            weakest = max(weakest, found.kind)
        }
        var seen = Set<NameMatcher.Match<ResolvedFilters.CategoryMatch>>()
        return NameMatcher.Matches(matches: all.filter { seen.insert($0).inserted }, kind: weakest)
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

    /// Every way an account can be named, each pointing at its id: its name, official name, bank,
    /// "bank name", "bank" with the last four digits, and the digits alone.
    private static func accountCandidates(_ accounts: [SpendingDataset.Account]) -> [(name: String, value: String)] {
        var found: [(name: String, value: String)] = []
        for account in accounts {
            var names = [account.name, account.officialName, account.institutionName].compactMap { $0 }
            if let bank = account.institutionName {
                if !account.name.lowercased().hasPrefix(bank.lowercased()) { names.append("\(bank) \(account.name)") }
                if let mask = account.mask { names.append("\(bank) \(mask)") }
            }
            if let mask = account.mask { names.append(mask) }
            found.append(contentsOf: names.filter { !$0.isEmpty }.map { ($0, account.id) })
        }
        return found
    }

    /// What to call an account aloud: bank, name and last digits ("Chase Sapphire ending 1234").
    static func accountLabel(_ account: SpendingDataset.Account) -> String {
        var label = account.name
        if let bank = account.institutionName, !bank.isEmpty, !account.name.lowercased().hasPrefix(bank.lowercased()) {
            label = "\(bank) \(account.name)"
        }
        if let mask = account.mask, !mask.isEmpty { label += " ending \(mask)" }
        return label
    }

    /// "my Chase card" -> "chase": words that describe the kind of thing, not which one.
    private static func accountQuery(_ text: String) -> String {
        let filler: Set<String> = ["my", "the", "card", "account", "cards", "accounts", "ending", "in"]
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
