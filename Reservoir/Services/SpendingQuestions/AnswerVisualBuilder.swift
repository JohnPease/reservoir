import Foundation

/// Makes the `AnswerVisual` for a result: the figures and phrases a card draws, from the same
/// `QueryResult` the spoken answer is built from. Pure; the arithmetic is here or in the calculators
/// it calls, never in a view. Nothing here changes what is spoken.
enum AnswerVisualBuilder {
    /// nil for a result with no card of its own (nothing found, unsupported, a budget that is not
    /// active), which keeps the plain text card.
    static func visual(for result: QueryResult, request: QueryRequest, dataset: SpendingDataset) -> AnswerVisual? {
        let phrase = PeriodPhrase(calendar: dataset.calendar, now: dataset.now)
        let scope = scope(request.filters)
        switch result {
        case .total(let total):
            return .total(totalCard(total, request, dataset, phrase, scope))
        case .breakdown(let breakdown):
            return .breakdown(AnswerVisual.Breakdown(
                title: phrase.cardTitle(request.period), scope: scope, totalText: AnswerTemplates.whole(breakdown.total),
                groups: breakdown.groups.map { .init(name: $0.name, amount: $0.amount) },
                everythingElse: breakdown.everythingElse?.amount, total: breakdown.total
            ))
        case .monthlyTrend(let trend):
            return .trend(trendCard(trend, request, dataset, phrase, scope))
        case .comparison(let comparison):
            return .comparison(comparisonCard(comparison, request, dataset, phrase, scope))
        case .transactions(let transactions):
            return .purchases(purchasesCard(transactions, request, dataset, phrase, scope))
        case .budget(let facts):
            return facts.droplet.map { .budget(budgetCard($0, facts)) }
        case .empty, .notYetSupported:
            return nil
        }
    }

    // MARK: - Scope

    /// What the answer is limited to, for a line under the title: "Whole Foods, Pending". nil with no
    /// filters.
    static func scope(_ filters: ResolvedFilters) -> String? {
        var parts: [String] = []
        if !filters.merchants.isEmpty { parts.append(AnswerTemplates.namedList(filters.merchants)) }
        if !filters.categories.isEmpty { parts.append(AnswerTemplates.namedList(filters.categories.map(\.name))) }
        if let bank = filters.accountInstitution, filters.accountNames.count > 1 {
            parts.append("\(filters.accountNames.count) \(bank) accounts")
        } else if !filters.accountNames.isEmpty {
            parts.append(AnswerTemplates.namedList(filters.accountNames))
        }
        if let kind = filters.fixedVariable { parts.append(kind == .fixed ? "Fixed spending" : "Variable spending") }
        if filters.pendingOnly { parts.append("Pending") }
        if filters.manualOnly { parts.append("Added by hand") }
        if let amount = filters.approximateAmount { parts.append("About " + AnswerTemplates.whole(amount)) }
        switch (filters.minAmount, filters.maxAmount) {
        case let (low?, high?): parts.append("\(AnswerTemplates.whole(low)) to \(AnswerTemplates.whole(high))")
        case let (low?, nil): parts.append("Over " + AnswerTemplates.whole(low))
        case let (nil, high?): parts.append("Under " + AnswerTemplates.whole(high))
        case (nil, nil): break
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    // MARK: - Total

    private static func totalCard(
        _ total: TotalResult, _ request: QueryRequest, _ dataset: SpendingDataset, _ phrase: PeriodPhrase, _ scope: String?
    ) -> AnswerVisual.Total {
        let calendar = dataset.calendar
        let title = phrase.cardTitle(request.period)
        let money = AnswerTemplates.whole(total.amount)
        if total.metric == .count {
            return .init(
                title: title, scope: scope, big: "\(total.count)",
                sub: (total.count == 1 ? "purchase" : "purchases") + ", \(money) in total", bar: nil
            )
        }
        let wholeMonth = SpendingQueryExecutor.isWholeMonth(request.period, calendar)
        let purchases = total.count == 1 ? "1 purchase" : "\(total.count) purchases"
        var sub = purchases
        if wholeMonth, request.period.isInProgress {
            let daysInMonth = calendar.range(of: .day, in: .month, for: request.period.start)?.count ?? 0
            sub += " by day \(calendar.component(.day, from: dataset.now)) of \(daysInMonth)"
        }
        return .init(title: title, scope: scope, big: money, sub: sub, bar: bar(total, request, dataset, phrase))
    }

    /// The bar against the month before; nil unless that month is fully in the data and had spending.
    private static func bar(
        _ total: TotalResult, _ request: QueryRequest, _ dataset: SpendingDataset, _ phrase: PeriodPhrase
    ) -> AnswerVisual.Bar? {
        guard let prior = SpendingQueryExecutor.priorMonth(of: request.period, filters: request.filters, in: dataset),
              prior.total > 0
        else { return nil }
        let inProgress = request.period.isInProgress
        let compared = inProgress ? prior.toDate : prior.total
        let scale = max(total.amount, prior.total)
        let difference = total.amount - compared
        let against = inProgress
            ? BudgetSummaryCalculator.monthDay(prior.lastComparedDay, calendar: dataset.calendar)
            : phrase.monthName(prior.start)
        let left: String
        if BudgetSummaryCalculator.wholeDollars(abs(difference)) == 0 {
            left = "Same as " + against
        } else {
            left = "\(AnswerTemplates.whole(abs(difference))) \(difference < 0 ? "less" : "more") than " + against
        }
        let trackWidth = AnswerVisual.fraction(prior.total, of: scale)
        let tick: Double? = inProgress
            ? AnswerVisual.fraction(prior.toDate, of: scale)
            : (total.amount > prior.total ? trackWidth : nil)
        let abbreviation = BudgetSummaryCalculator.formatted(prior.start, "MMM", calendar: dataset.calendar)
        return .init(
            fill: AnswerVisual.fraction(total.amount, of: scale), tick: tick, trackWidth: trackWidth,
            leftText: left, rightText: "\(abbreviation) \(AnswerTemplates.whole(prior.total))"
        )
    }

    // MARK: - Trend

    private static func trendCard(
        _ trend: MonthlyTrend, _ request: QueryRequest, _ dataset: SpendingDataset, _ phrase: PeriodPhrase, _ scope: String?
    ) -> AnswerVisual.Trend {
        let calendar = dataset.calendar
        let headline: String
        let sub: String
        if let first = trend.firstComplete, let last = trend.lastComplete {
            // From the rounded months, so the headline agrees with the two figures the answer speaks.
            let difference = BudgetSummaryCalculator.wholeDollars(last.amount) - BudgetSummaryCalculator.wholeDollars(first.amount)
            headline = difference == 0 ? "No change" : "\(difference > 0 ? "Up" : "Down") \(AnswerTemplates.whole(abs(difference)))"
            sub = "\(phrase.monthName(first.start)) to \(phrase.monthName(last.start)). \(AnswerTemplates.whole(trend.total)) in \(trend.months.count) months"
        } else {
            headline = AnswerTemplates.whole(trend.total)
            sub = "in total"
        }
        let highest = trend.highest
        let largest = trend.months.map(\.amount).max() ?? 0
        let bars = trend.months.map { month in
            AnswerVisual.Trend.Bar(
                label: BudgetSummaryCalculator.formatted(month.start, "MMM", calendar: calendar),
                name: month.isInProgress ? phrase.monthName(month.start) + " so far"
                    : (month.isComplete ? phrase.monthName(month.start) : phrase.monthName(month.start) + ", part of the month"),
                amountText: AnswerTemplates.whole(month.amount),
                fraction: AnswerVisual.fraction(month.amount, of: largest),
                isSoFar: !month.isComplete,
                isHighest: month.start == highest?.start
            )
        }
        return .init(title: phrase.cardTitle(request.period), scope: scope, headline: headline, sub: sub, bars: bars)
    }

    // MARK: - Comparison

    private static func comparisonCard(
        _ comparison: PeriodComparison, _ request: QueryRequest, _ dataset: SpendingDataset, _ phrase: PeriodPhrase, _ scope: String?
    ) -> AnswerVisual.Comparison {
        let calendar = dataset.calendar
        let prior = PeriodResolver.previousEquivalent(of: request.period, now: dataset.now, calendar: calendar)
        let priorStart = prior?.start ?? request.comparePeriod?.start ?? request.period.start
        let difference = comparison.total - comparison.previousTotal
        let isSame = BudgetSummaryCalculator.wholeDollars(abs(difference)) == 0
        let headline = isSame ? "The same" : "\(AnswerTemplates.whole(abs(difference))) \(difference < 0 ? "less" : "more")"

        var percent: String?
        if !isSame, comparison.previousTotal > 0 {
            var value = abs(difference) / comparison.previousTotal * 100
            var rounded = Decimal()
            NSDecimalRound(&rounded, &value, 0, .plain)
            if rounded != 0 { percent = "\(difference < 0 ? "down" : "up") \(NSDecimalNumber(decimal: rounded).intValue)%" }
        }

        let scale = max(comparison.total, comparison.previousTotal)
        var movers: [AnswerVisual.Comparison.Mover] = []
        if request.filters.merchants.isEmpty, request.filters.categories.count != 1 {
            let top = Array(comparison.movers.prefix(AnswerVisual.Comparison.maximumMovers))
            let largest = top.map { abs($0.change) }.max() ?? 0
            movers = top.map {
                .init(
                    name: $0.name,
                    changeText: ($0.change > 0 ? "+" : "\u{2212}") + AnswerTemplates.whole(abs($0.change)),
                    fraction: AnswerVisual.fraction(abs($0.change), of: largest), isUp: $0.change > 0
                )
            }
        }
        return .init(
            title: comparisonTitle(request.period, priorStart: priorStart, priorEnd: prior?.end, dataset, phrase),
            scope: scope, headline: headline, percent: percent,
            current: .init(
                name: phrase.monthName(request.period.start), amountText: AnswerTemplates.whole(comparison.total),
                fraction: AnswerVisual.fraction(comparison.total, of: scale)
            ),
            previous: .init(
                name: phrase.monthName(priorStart), amountText: AnswerTemplates.whole(comparison.previousTotal),
                fraction: AnswerVisual.fraction(comparison.previousTotal, of: scale)
            ),
            movers: movers
        )
    }

    /// "December 1–25 vs November 1–25" while the month runs ("December 1 vs November 1" on its first
    /// day), "November vs October" once it is over. The second range stops at the last day compared.
    private static func comparisonTitle(
        _ period: ResolvedPeriod, priorStart: Date, priorEnd: Date?, _ dataset: SpendingDataset, _ phrase: PeriodPhrase
    ) -> String {
        let calendar = dataset.calendar
        guard period.isInProgress else {
            return "\(phrase.monthName(period.start)) vs \(phrase.monthName(priorStart))"
        }
        func range(_ start: Date, lastDay: Int) -> String {
            let name = phrase.monthName(start, includingYear: false)
            let days = lastDay <= 1 ? "1" : "1\u{2013}\(lastDay)"
            return "\(name) \(days)" + (phrase.isInCurrentYear(start) ? "" : ", " + BudgetSummaryCalculator.formatted(start, "yyyy", calendar: calendar))
        }
        let today = calendar.component(.day, from: dataset.now)
        let priorLast = priorEnd.flatMap { calendar.date(byAdding: .day, value: -1, to: $0) }
            .map { calendar.component(.day, from: $0) } ?? today
        return "\(range(period.start, lastDay: today)) vs \(range(priorStart, lastDay: priorLast))"
    }

    // MARK: - Budget

    private static func budgetCard(_ droplet: BudgetFacts.Droplet, _ facts: BudgetFacts) -> AnswerVisual.Budget {
        let title = "\(droplet.monthName) budget, day \(droplet.dayOfMonth) of \(droplet.daysInMonth)"
        if droplet.isOver {
            let subtext = droplet.subtext.hasPrefix("of ") ? String(droplet.subtext.dropFirst(3)) : droplet.subtext
            return .init(
                title: title, big: AnswerTemplates.whole(-droplet.displayAmount), isOver: true, sub: "over " + subtext,
                paceText: nil,
                bottom: "You've spent \(AnswerTemplates.whole(droplet.spent)) of your \(AnswerTemplates.whole(droplet.windowBudget)) budget.",
                fill: droplet.fill, paceFill: nil
            )
        }
        let pace: String
        if abs(droplet.paceDelta) < BudgetSummaryCalculator.rightOnTolerance {
            pace = "Right on pace"
        } else if droplet.paceDelta > 0 {
            pace = "About \(AnswerTemplates.whole(droplet.paceDelta)) under pace"
        } else {
            pace = "About \(AnswerTemplates.whole(-droplet.paceDelta)) over pace"
        }
        return .init(
            title: title, big: AnswerTemplates.whole(droplet.displayAmount), isOver: false, sub: "left " + droplet.subtext,
            paceText: pace, bottom: facts.projectionText, fill: droplet.fill, paceFill: droplet.showsPace ? droplet.paceFill : nil
        )
    }

    // MARK: - Purchases

    private static func purchasesCard(
        _ result: TransactionsResult, _ request: QueryRequest, _ dataset: SpendingDataset, _ phrase: PeriodPhrase, _ scope: String?
    ) -> AnswerVisual.Purchases {
        let calendar = dataset.calendar
        let when = purchasesPeriod(request.period, phrase)
        let title: String
        if result.matchedCount == 1 {
            title = "Purchase, " + when
        } else {
            let adjective: String
            switch request.sort {
            case .largestFirst: adjective = "Biggest"
            case .newestFirst: adjective = "Latest"
            case .oldestFirst: adjective = "Earliest"
            }
            title = "\(adjective) purchases, " + when
        }
        let lines = result.lines.prefix(AnswerVisual.Purchases.maximumLines).map {
            AnswerVisual.Purchases.Line(
                merchant: AnswerTemplates.merchantName($0.merchant),
                dateText: BudgetSummaryCalculator.monthDay($0.date, calendar: calendar),
                amountText: AnswerTemplates.exact($0.amount), isPending: $0.isPending
            )
        }
        return .init(title: title, scope: scope, lines: Array(lines), matchedCount: result.matchedCount, matchedTotal: result.matchedTotal)
    }

    /// The period after a comma in a title: "December so far", "yesterday", "last week".
    private static func purchasesPeriod(_ period: ResolvedPeriod, _ phrase: PeriodPhrase) -> String {
        let title = phrase.cardTitle(period)
        switch period.kind {
        case .today, .yesterday, .weekdayAgo, .thisWeek, .lastWeek, .lastNDays, .lastNMonths:
            return title.prefix(1).lowercased() + title.dropFirst()
        case .thisMonth, .sinceMonthStart, .monthsAgo, .namedMonth, .namedDay:
            return title
        }
    }
}
