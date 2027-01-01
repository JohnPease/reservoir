import Foundation

/// Why the on-device model cannot be used, in terms that need no FoundationModels import.
enum ModelUnavailability: Equatable, Sendable {
    case deviceNotEligible, appleIntelligenceNotEnabled, modelNotReady, other
}

/// A failure while the model was filling the form.
enum ModelFailure: Equatable, Sendable {
    case contextTooLarge, guardrailOrRefusal, rateLimited, unsupportedLanguage, timeout, other
}

/// Words for every answer. The numbers come from `QueryResult` (and, for the budget, the
/// calculator's own sentences); the templates only arrange them, so nothing the model wrote
/// reaches the speaker.
enum AnswerTemplates {
    /// Spoken items per answer.
    static let maximumSpokenItems = 3
    static let staleSyncHours = 24
    static let cardTitle = "Ask Reservoir"

    // MARK: - Fixed lines

    static func fixed(_ text: String) -> SpendingAnswer {
        SpendingAnswer(spoken: text, card: AnswerCard(title: cardTitle))
    }

    /// The line for a refused question. `calendar` words the dates a refusal carries.
    static func rejection(_ rejection: QueryRejection, calendar: Calendar = .autoupdatingCurrent) -> SpendingAnswer {
        func day(_ date: Date) -> String { BudgetSummaryCalculator.formatted(date, "MMMM d, yyyy", calendar: calendar) }
        return switch rejection {
        case .unsupportedQuestion:
            fixed("I can only answer questions about your spending and your budget.")
        case .futurePeriod:
            fixed("I can't look ahead. Ask about today or earlier.")
        case .impossibleDate:
            fixed("I couldn't make sense of that date. Try asking another way.")
        case .nameNotFound(let kind, let text):
            switch kind {
            case .merchant: fixed("I couldn't find a merchant called \(text) in your spending.")
            case .category: fixed("I couldn't find a category called \(text) in your spending.")
            case .account: fixed("I couldn't find an account called \(text).")
            }
        case .unsupportedPeriod:
            fixed("I can't look at that stretch of time yet. Try a day, a month, a year, or since a date.")
        case .beforeData(let date):
            fixed("I only have spending from \(day(date)), so I can't answer for then.")
        case .comparisonBeforeData(let date):
            fixed("I only have spending from \(day(date)), so I can't make that comparison.")
        case .beforeWindow(let date):
            fixed("I can only look back as far as \(BudgetSummaryCalculator.formatted(date, "MMMM yyyy", calendar: calendar)).")
        case .budgetScope:
            fixed("I can only tell you about this month's overall budget.")
        case .unclearAmount:
            fixed("I'm not sure which amount you mean. Try something like \"over 50 dollars\".")
        case .exclusion:
            fixed("I can't leave things out of a total yet.")
        case .notYetSupported:
            notYetSupported
        }
    }

    static func modelUnavailable(_ reason: ModelUnavailability) -> SpendingAnswer {
        switch reason {
        case .deviceNotEligible: fixed("This iPhone can't run Apple Intelligence, so I can't answer questions yet.")
        case .appleIntelligenceNotEnabled: fixed("Turn on Apple Intelligence in Settings to ask questions.")
        case .modelNotReady: fixed("The on-device model is still getting ready. Try again in a little while.")
        case .other: fixed("The on-device model isn't available right now.")
        }
    }

    static func modelFailure(_ failure: ModelFailure) -> SpendingAnswer {
        switch failure {
        case .contextTooLarge: fixed("That question is too long. Try a shorter one.")
        case .guardrailOrRefusal: fixed("I couldn't answer that one. Try asking another way.")
        case .rateLimited: fixed("I'm getting too many questions right now. Try again in a moment.")
        case .unsupportedLanguage: fixed("I can only understand English questions for now.")
        case .timeout: timedOut
        case .other: fixed("Something went wrong. Please try again.")
        }
    }

    static let timedOut = fixed("That took too long. Please try again.")
    static let storeUnavailable = fixed("I can't read your spending right now. Open Reservoir and try again.")
    static let notYetSupported = fixed("I can't answer that kind of question yet.")

    // MARK: - Answers

    static func answer(for result: QueryResult, request: QueryRequest, dataset: SpendingDataset) -> SpendingAnswer {
        let phrase = PeriodPhrase(calendar: dataset.calendar, now: dataset.now)
        let body: SpendingAnswer
        switch result {
        case .notYetSupported:
            return notYetSupported
        case .empty:
            body = SpendingAnswer(
                spoken: "I didn't find any spending\(filterPhrase(request.filters)) \(phrase.inline(request.period)).",
                card: AnswerCard(title: phrase.title(request.period))
            )
        case .total(let total):
            body = totalAnswer(total, request, phrase)
        case .breakdown(let breakdown):
            body = breakdownAnswer(breakdown, request, phrase)
        case .monthlyTrend(let trend):
            body = monthlyTrendAnswer(trend, request, phrase)
        case .comparison(let comparison):
            body = comparisonAnswer(comparison, request, phrase)
        case .transactions(let transactions):
            body = transactionsAnswer(transactions, request, phrase, calendar: dataset.calendar)
        case .budget(let facts):
            body = budgetAnswer(facts)
        }
        var spoken = body.spoken
        if let note = clampNote(request.clamps, calendar: dataset.calendar) { spoken += " " + note }
        if let note = staleSyncNote(dataset) { spoken += " " + note }
        var card = body.card
        card.visual = AnswerVisualBuilder.visual(for: result, request: request, dataset: dataset)
        return SpendingAnswer(
            spoken: spoken, card: card, context: AnswerFollowUps.context(for: result, request: request, dataset: dataset)
        )
    }

    private static func totalAnswer(_ total: TotalResult, _ request: QueryRequest, _ phrase: PeriodPhrase) -> SpendingAnswer {
        let filter = filterPhrase(request.filters)
        let period = phrase.inline(request.period)
        let spoken: String
        if total.metric == .count {
            let purchases = total.count == 1 ? "1 purchase" : "\(total.count) purchases"
            spoken = "You made \(purchases)\(filter) \(period), \(whole(total.amount)) in total."
        } else {
            spoken = "You spent \(whole(total.amount)) in total\(filter) \(period)."
        }
        return SpendingAnswer(spoken: spoken, card: AnswerCard(
            title: phrase.title(request.period),
            rows: [
                .init(label: "Spent", amountText: whole(total.amount)),
                .init(label: total.count == 1 ? "Purchase" : "Purchases", amountText: "\(total.count)"),
            ]
        ))
    }

    private static func breakdownAnswer(_ breakdown: BreakdownResult, _ request: QueryRequest, _ phrase: PeriodPhrase) -> SpendingAnswer {
        let filter = filterPhrase(request.filters)
        let period = phrase.inline(request.period)
        let spokenGroups = breakdown.groups.prefix(maximumSpokenItems)
            .map { "\($0.name) at \(whole($0.amount))" }
        let items = list(spokenGroups)
        let lead: String
        switch breakdown.dimension {
        case .merchant: lead = "You spent the most\(filter) \(period) with"
        case .fixedVariable: lead = "Your spending\(filter) \(period) split into"
        default: lead = "Your biggest spending categories\(filter) \(period) were"
        }
        let single = breakdown.groups.count == 1 && breakdown.everythingElse == nil
        let spoken = single
            ? "All of your spending\(filter) \(period) was \(items), \(whole(breakdown.total)) in total."
            : "\(lead) \(items), \(whole(breakdown.total)) in total."
        var rows = breakdown.groups.map { AnswerCard.Row(label: $0.name, amountText: whole($0.amount)) }
        if let rest = breakdown.everythingElse { rows.append(.init(label: rest.name, amountText: whole(rest.amount))) }
        return SpendingAnswer(spoken: spoken, card: AnswerCard(
            title: phrase.title(request.period), rows: rows, totalText: "\(whole(breakdown.total)) in total"
        ))
    }

    /// Spending month by month: the first and last complete months, the month in progress, the highest
    /// month and the total. With fewer than two complete months, the months there are, plainly.
    private static func monthlyTrendAnswer(_ trend: MonthlyTrend, _ request: QueryRequest, _ phrase: PeriodPhrase) -> SpendingAnswer {
        let filter = filterPhrase(request.filters)
        func name(_ month: MonthlyTrend.Month) -> String { phrase.monthName(month.start) }
        let inProgress = trend.months.last(where: \.isInProgress)
        let spoken: String
        if let first = trend.firstComplete, let last = trend.lastComplete {
            let from = BudgetSummaryCalculator.wholeDollars(first.amount)
            let to = BudgetSummaryCalculator.wholeDollars(last.amount)
            var text: String
            if from == to {
                text = "Your spending\(filter) was \(whole(first.amount)) in both \(name(first)) and \(name(last))"
            } else {
                text = "Your spending\(filter) went \(to > from ? "up" : "down") from \(whole(first.amount)) in \(name(first)) "
                    + "to \(whole(last.amount)) in \(name(last))"
            }
            if let inProgress {
                text += ", and is \(whole(inProgress.amount)) so far in \(name(inProgress))."
            } else {
                text += "."
            }
            if trend.months.count >= 3, let highest = trend.highest {
                if highest.start == inProgress?.start {
                    text += " \(name(highest)) is already the highest month."
                } else if highest.start == first.start || highest.start == last.start {
                    text += " \(name(highest)) was the highest month."
                } else {
                    text += " The highest month was \(name(highest)) at \(whole(highest.amount))."
                }
            }
            spoken = text + " That's \(whole(trend.total)) in total \(phrase.inline(request.period))."
        } else {
            let items = trend.months.enumerated().map { index, month in
                "\(whole(month.amount))\(index == 0 ? filter : "") \(month.isInProgress ? "so far in" : "in") \(name(month))"
            }
            spoken = trend.months.count == 1
                ? "You spent \(items[0])."
                : "You spent \(list(items)), \(whole(trend.total)) in total."
        }
        let rows = trend.months.map { month in
            AnswerCard.Row(
                label: month.isInProgress ? "\(name(month)) so far" : name(month), amountText: whole(month.amount)
            )
        }
        return SpendingAnswer(spoken: spoken, card: AnswerCard(
            title: phrase.title(request.period), rows: rows, totalText: "\(whole(trend.total)) in total",
            rowLimit: PeriodResolver.windowMonths
        ))
    }

    private static func comparisonAnswer(_ comparison: PeriodComparison, _ request: QueryRequest, _ phrase: PeriodPhrase) -> SpendingAnswer {
        let filter = filterPhrase(request.filters)
        let other = request.comparePeriod.map(phrase.comparisonName) ?? "the month before"
        let otherName = comparison.comparesPartialMonth && request.comparePeriod?.isSameDaysSlice != true
            ? "the same days of \(other)" : other
        let versus: String
        if let difference = WholeDifference.between(comparison.total, comparison.previousTotal) {
            versus = "\(whole(difference.amount)) \(difference.isUp ? "more" : "less") than \(otherName)"
        } else {
            versus = "about the same as \(otherName)"
        }
        var spoken = "\(phrase.leading(request.period)) you spent \(whole(comparison.total)) in total\(filter), \(versus)"
        let changes = comparison.changes
        let movers = changes.prefix(maximumSpokenItems).map { mover, difference -> String in
            let driver = mover.topMerchant.map { " (mostly \($0))" } ?? ""
            return "\(mover.name) \(difference.isUp ? "up" : "down") \(whole(difference.amount))\(driver)"
        }
        if !movers.isEmpty { spoken += ", with \(list(movers))" }
        spoken += "."
        let rows = changes.map { mover, difference in
            AnswerCard.Row(label: mover.name, amountText: "\(whole(mover.amount)) (\(difference.isUp ? "+" : "-")\(whole(difference.amount)))")
        }
        return SpendingAnswer(spoken: spoken, card: AnswerCard(
            title: "\(phrase.title(request.period)) vs \(otherName)", rows: rows,
            totalText: "\(whole(comparison.total)) vs \(whole(comparison.previousTotal))"
        ))
    }

    private static func transactionsAnswer(
        _ result: TransactionsResult, _ request: QueryRequest, _ phrase: PeriodPhrase, calendar: Calendar
    ) -> SpendingAnswer {
        let filter = filterPhrase(request.filters)
        let period = phrase.inline(request.period)
        func day(_ date: Date) -> String { BudgetSummaryCalculator.monthDay(date, calendar: calendar) }
        let items = list(result.lines.prefix(maximumSpokenItems).map {
            "\(exact($0.amount)) at \(merchantName($0.merchant)) on \(day($0.date))" + ($0.isPending ? " (pending)" : "")
        })
        var spoken: String
        if result.matchedCount == 1 {
            spoken = "You made one purchase\(filter) \(period): \(items)."
        } else {
            let adjective: String
            switch request.sort {
            case .largestFirst: adjective = "biggest"
            case .newestFirst: adjective = "latest"
            case .oldestFirst: adjective = "earliest"
            }
            spoken = "Your \(adjective) purchases\(filter) \(period) were \(items)"
            spoken += result.matchedCount > maximumSpokenItems
                ? ", out of \(result.matchedCount) purchases, \(whole(result.matchedTotal)) in total." : "."
        }
        let rows = result.lines.map {
            AnswerCard.Row(label: "\(merchantName($0.merchant)) · \(day($0.date))", amountText: exact($0.amount), isPending: $0.isPending)
        }
        return SpendingAnswer(spoken: spoken, card: AnswerCard(
            title: phrase.title(request.period), rows: rows, totalText: "\(whole(result.matchedTotal)) in total",
            moreCount: max(0, result.matchedCount - rows.count)
        ))
    }

    /// The calculator's own sentences, unchanged.
    private static func budgetAnswer(_ facts: BudgetFacts) -> SpendingAnswer {
        let title = "Budget so far this month"
        guard facts.isSet else { return SpendingAnswer(spoken: "You haven't set a budget yet.", card: AnswerCard(title: cardTitle)) }
        guard facts.isActive, let status = facts.statusSentence else {
            return SpendingAnswer(
                spoken: "Your budget isn't ready yet. It's still syncing account data, or it hasn't started.",
                card: AnswerCard(title: cardTitle)
            )
        }
        let spoken = [status, facts.projectionText].compactMap { $0 }.joined(separator: " ")
        let rows = facts.spentTowardBudget.map { [AnswerCard.Row(label: "Spent toward your budget", amountText: whole($0))] } ?? []
        return SpendingAnswer(spoken: spoken, card: AnswerCard(title: title, rows: rows))
    }

    // MARK: - Pieces

    /// " at Whole Foods", " on Food and drink", " on your Chase Freedom", " on your 2 Chase accounts", " over $500",
    /// " of about $84": what the answer was narrowed to, from the names that matched and the amounts.
    static func filterPhrase(_ filters: ResolvedFilters) -> String {
        var parts: [String] = []
        if !filters.merchants.isEmpty { parts.append("at " + namedList(filters.merchants)) }
        if !filters.categories.isEmpty { parts.append("on " + namedList(filters.categories.map(\.name))) }
        if let bank = filters.accountInstitution, filters.accountNames.count > 1 {
            parts.append("on your \(filters.accountNames.count) \(bank) accounts")
        } else if !filters.accountNames.isEmpty {
            parts.append("on your " + namedList(filters.accountNames))
        }
        if let kind = filters.fixedVariable { parts.append(kind == .fixed ? "on fixed bills" : "on variable spending") }
        if filters.pendingOnly { parts.append("that is pending") }
        if filters.manualOnly { parts.append("that you added by hand") }
        parts += amountPhrases(filters).map { $0.hasPrefix("about") ? "of " + $0 : $0 }
        return parts.isEmpty ? "" : " " + parts.joined(separator: " ")
    }

    /// The amount filters as words: "over $500", "under $50", "between $50 and $100", "about $84". The
    /// one source for the spoken answer and the card's scope line, which capitalises them.
    static func amountPhrases(_ filters: ResolvedFilters) -> [String] {
        var phrases: [String] = []
        switch (filters.minAmount, filters.maxAmount) {
        case let (low?, high?): phrases.append("between \(amountText(low)) and \(amountText(high))")
        case let (low?, nil): phrases.append("over \(amountText(low))")
        case let (nil, high?): phrases.append("under \(amountText(high))")
        case (nil, nil): break
        }
        if let about = filters.approximateAmount { phrases.append("about \(amountText(about))") }
        return phrases
    }

    /// An amount the question stated, as stated: "$500", "$84.50".
    private static func amountText(_ amount: Decimal) -> String {
        amount == BudgetSummaryCalculator.wholeDollars(amount) ? whole(amount) : exact(amount)
    }

    /// At most two names, then a count of the rest.
    static func namedList(_ names: [String]) -> String {
        let unique = names.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if unique.count <= 2 { return list(unique) }
        return "\(unique[0]), \(unique[1]) and \(unique.count - 2) more"
    }

    /// One sentence about the most telling adjustment, if any. A name that was widened comes first:
    /// it changes who the answer is about.
    static func clampNote(_ clamps: [Clamp], calendar: Calendar) -> String? {
        for clamp in clamps {
            if case .nameBroadened(let asked, let used) = clamp { return "I didn't find \(asked), so this is for \(used)." }
        }
        for clamp in clamps {
            switch clamp {
            case .startedAtEarliestData(let date):
                return "Your data starts on \(BudgetSummaryCalculator.monthDay(date, calendar: calendar))."
            case .startedAtWindow(let date):
                // Where the data really starts is the truer start, even when the window starts earlier.
                if clamps.contains(where: { if case .startedAtEarliestData = $0 { true } else { false } }) { continue }
                return "This counts from \(BudgetSummaryCalculator.formatted(date, "MMMM yyyy", calendar: calendar)), as far back as I can look."
            case .limitedTo24Months:
                return "I can only look back 24 months."
            case .periodDefaulted:
                return "I assumed you meant this month."
            case .numberLimited:
                return "I kept that within the range I can look at."
            case .amountRangeSwapped, .limitChanged, .groupByDropped, .groupByDefaulted, .nameKindSwapped, .nameBroadened:
                continue
            }
        }
        return nil
    }

    /// "Last synced Dec 20." once the data is more than a day old.
    static func staleSyncNote(_ dataset: SpendingDataset) -> String? {
        guard let lastSync = dataset.lastSync,
              dataset.now.timeIntervalSince(lastSync) > TimeInterval(staleSyncHours * 3600)
        else { return nil }
        return "Last synced \(BudgetSummaryCalculator.monthDay(lastSync, calendar: dataset.calendar))."
    }

    /// "a, b and c".
    static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: ""
        case 1: items[0]
        default: items.dropLast().joined(separator: ", ") + " and " + items[items.count - 1]
        }
    }

    static func merchantName(_ name: String) -> String { name.isEmpty ? "an unnamed merchant" : name }

    static func whole(_ amount: Decimal) -> String { BudgetSummaryCalculator.whole(amount) }

    /// "$82.15": cents kept, for a single charge.
    static func exact(_ amount: Decimal) -> String {
        amount.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
    }

}

/// How much more or less one figure is than another, as the two whole-dollar figures shown say it: the
/// difference of the rounded figures, so "$99 more" is what a listener gets from "$1,758" and "$1,659".
/// nil when the rounded figures are equal, which is "about the same", never "$0 more".
struct WholeDifference: Equatable, Sendable {
    /// Whole dollars, above zero.
    var amount: Decimal
    var isUp: Bool

    static func between(_ current: Decimal, _ previous: Decimal) -> WholeDifference? {
        let change = BudgetSummaryCalculator.wholeDollars(current) - BudgetSummaryCalculator.wholeDollars(previous)
        return change == 0 ? nil : WholeDifference(amount: abs(change), isUp: change > 0)
    }
}

extension PeriodComparison {
    /// The movers whose whole-dollar change is not zero, each with that change, biggest first.
    var changes: [(mover: Mover, difference: WholeDifference)] {
        movers.compactMap { mover in
            WholeDifference.between(mover.amount, mover.previousAmount).map { (mover, $0) }
        }
    }
}
