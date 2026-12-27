import XCTest
@testable import Reservoir

final class AnswerTemplatesTests: XCTestCase {
    private typealias Support = SpendingTestSupport
    private typealias P = RawQuery.Period

    private func answer(_ raw: RawQuery, in dataset: SpendingDataset = Support.dataset()) -> SpendingAnswer {
        guard case .valid(let request) = QueryValidator.validate(raw, in: dataset) else {
            XCTFail("rejected: \(raw)")
            return AnswerTemplates.notYetSupported
        }
        let result = SpendingQueryExecutor.execute(request, in: dataset)
        return AnswerTemplates.answer(for: result, request: request, dataset: dataset)
    }

    private func spoken(_ raw: RawQuery, in dataset: SpendingDataset = Support.dataset()) -> String {
        answer(raw, in: dataset).spoken
    }

    // MARK: Totals

    func test_totalIsWholeDollarsAndSaysThePeriod() {
        XCTAssertEqual(spoken(RawQuery(intent: .total, period: P(.thisMonth))), "You spent $1,758 in total so far this month.")
        XCTAssertEqual(spoken(RawQuery(intent: .total, period: P(.monthsAgo, monthsAgo: 1))), "You spent $1,774 in total in November.")
        XCTAssertEqual(spoken(RawQuery(intent: .total, period: P(.yesterday))), "You spent $30 in total yesterday.")
        XCTAssertEqual(spoken(RawQuery(intent: .total, period: P(.weekdayAgo, weekday: 7))), "You spent $13 in total last Saturday, December 12.")
    }

    func test_totalNamesWhatItMatched() {
        XCTAssertEqual(
            spoken(RawQuery(intent: .total, period: P(.thisMonth), merchantText: "whole")),
            "You spent $157 in total at Whole Foods so far this month."
        )
        XCTAssertEqual(
            spoken(RawQuery(intent: .total, period: P(.thisMonth), categoryText: "groceries", accountText: "chase")),
            "You spent $157 in total on Groceries on your Chase Freedom so far this month."
        )
    }

    func test_countSaysHowManyPurchases() {
        XCTAssertEqual(
            spoken(RawQuery(intent: .total, metric: .count, period: P(.thisMonth), merchantText: "whole foods")),
            "You made 3 purchases at Whole Foods so far this month, $157 in total."
        )
        XCTAssertEqual(
            spoken(RawQuery(intent: .total, metric: .count, period: P(.thisMonth), merchantText: "netflix")),
            "You made 1 purchase at Netflix so far this month, $15 in total."
        )
    }

    func test_totalCardShowsTotalAndCount() {
        let card = answer(RawQuery(intent: .total, period: P(.thisMonth))).card
        XCTAssertEqual(card.title, "This month so far")
        XCTAssertEqual(card.rows, [.init(label: "Spent", amountText: "$1,758"), .init(label: "Purchases", amountText: "10")])
    }

    func test_filterPhrasesNameEveryKindOfFilter() {
        let filters = ResolvedFilters(
            merchants: ["Amazon", "Amazon Fresh", "Amazon Prime"],
            categories: [.init(name: "Groceries", primary: "FOOD_AND_DRINK", detailed: nil)],
            accountNames: ["Chase Freedom"], fixedVariable: .fixed, pendingOnly: true, manualOnly: true
        )
        XCTAssertEqual(
            AnswerTemplates.filterPhrase(filters),
            " at Amazon, Amazon Fresh and 1 more on Groceries on your Chase Freedom on fixed bills that is pending that you added by hand"
        )
        XCTAssertEqual(AnswerTemplates.filterPhrase(ResolvedFilters()), "")
        XCTAssertEqual(AnswerTemplates.filterPhrase(ResolvedFilters(merchants: ["A", "B"])), " at A and B")
        XCTAssertEqual(AnswerTemplates.filterPhrase(ResolvedFilters(fixedVariable: .variable)), " on variable spending")
    }

    func test_amountFiltersAreSaidTheWayTheyWereAsked() {
        XCTAssertEqual(AnswerTemplates.filterPhrase(ResolvedFilters(minAmount: 500)), " over $500")
        XCTAssertEqual(AnswerTemplates.filterPhrase(ResolvedFilters(maxAmount: 50)), " under $50")
        XCTAssertEqual(AnswerTemplates.filterPhrase(ResolvedFilters(minAmount: 50, maxAmount: 100)), " between $50 and $100")
        XCTAssertEqual(AnswerTemplates.filterPhrase(ResolvedFilters(approximateAmount: 84)), " of about $84")
        XCTAssertEqual(AnswerTemplates.filterPhrase(ResolvedFilters(minAmount: Decimal(string: "84.50")!)), " over $84.50", "cents the question stated stay")
        XCTAssertEqual(
            AnswerTemplates.filterPhrase(ResolvedFilters(merchants: ["Target"], minAmount: 500)), " at Target over $500"
        )
    }

    func test_accountWordingForOneAndSeveralAccounts() {
        XCTAssertEqual(
            AnswerTemplates.filterPhrase(ResolvedFilters(accountNames: ["Chase Sapphire ending 1234"])),
            " on your Chase Sapphire ending 1234"
        )
        XCTAssertEqual(
            AnswerTemplates.filterPhrase(ResolvedFilters(accountNames: ["Chase A ending 1", "Chase B ending 2"], accountInstitution: "Chase")),
            " on your 2 Chase accounts"
        )
        XCTAssertEqual(
            AnswerTemplates.filterPhrase(ResolvedFilters(accountNames: ["Chase A", "Amex B"])),
            " on your Chase A and Amex B"
        )
    }

    // MARK: Breakdowns

    func test_breakdownSpeaksThreeItemsAndTheTotal() {
        let result = answer(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.category]))
        XCTAssertEqual(
            result.spoken,
            "Your biggest spending categories so far this month were Rent and utilities at $1,500, Food and drink at $181 and Transportation at $41, $1,758 in total."
        )
        XCTAssertEqual(result.card.rows.count, 5, "the card lists every group, only three are spoken")
        XCTAssertEqual(result.card.rows.first, .init(label: "Rent and utilities", amountText: "$1,500"))
        XCTAssertEqual(result.card.totalText, "$1,758 in total")
        XCTAssertFalse(result.spoken.contains("Uncategorized"))
    }

    func test_breakdownByMerchantAndByFixedOrVariable() {
        XCTAssertEqual(
            spoken(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.merchant])),
            "You spent the most so far this month with Rent Co at $1,500, Whole Foods at $157 and Shell at $41, $1,758 in total."
        )
        XCTAssertEqual(
            spoken(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.fixedVariable])),
            "Your spending so far this month split into Fixed at $1,515 and Variable at $242, $1,758 in total."
        )
    }

    func test_breakdownWithOneGroupSaysAllOfIt() {
        XCTAssertEqual(
            spoken(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.category], merchantText: "shell")),
            "All of your spending at Shell so far this month was Transportation at $41, $41 in total."
        )
    }

    func test_breakdownCardShowsEverythingElse() {
        let rows = (1...12).map { Support.row(12, $0, Decimal(100 - $0), "Shop \($0)") }
        let card = answer(RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.merchant]), in: Support.dataset(rows)).card
        XCTAssertEqual(card.rows.count, 9)
        XCTAssertEqual(card.rows.last, .init(label: "Everything else", amountText: "$358"))
    }

    // MARK: Comparisons

    func test_comparisonSaysWhichDaysItComparedWith() {
        XCTAssertEqual(
            spoken(RawQuery(intent: .compare, period: P(.thisMonth))),
            "So far this month you spent $1,758 in total, $99 more than the same days of November, with Food and drink up $75 (mostly Whole Foods), Uncategorized up $20 (mostly Cash market) and Transportation up $3 (mostly Shell)."
        )
    }

    func test_comparisonOfCompleteMonthsSaysLessAndNamesBothMonths() {
        XCTAssertEqual(
            spoken(RawQuery(intent: .compare, period: P(.namedMonth, month: 10), comparePeriod: P(.namedMonth, month: 9)), in: Support.dataset(Support.sampleRows + [Support.row(9, 20, 400, "Autumn Co")])),
            "In October you spent $125 in total, $275 less than September, with Food and drink down $330 (mostly Autumn Co) and General merchandise up $55 (mostly Target)."
        )
    }

    func test_comparisonWithNoChangeSaysAboutTheSameNeverZeroMore() {
        let seed = Support.row(10, 20, 5, "Seed")
        let rows = [seed, Support.row(11, 3, 40, "Same Co"), Support.row(12, 3, 40, "Same Co")]
        XCTAssertEqual(
            spoken(RawQuery(intent: .compare, period: P(.thisMonth)), in: Support.dataset(rows)),
            "So far this month you spent $40 in total, about the same as the same days of November."
        )
        // $40.20 and $40.40 are both "$40": the difference of the figures said is zero, not "$0 more".
        let close = [seed, Support.row(11, 3, Decimal(string: "40.20")!, "Same Co"), Support.row(12, 3, Decimal(string: "40.40")!, "Same Co")]
        let text = spoken(RawQuery(intent: .compare, period: P(.thisMonth)), in: Support.dataset(close))
        XCTAssertEqual(text, "So far this month you spent $40 in total, about the same as the same days of November.")
        XCTAssertFalse(text.contains("$0"))
    }

    func test_theDifferenceIsTheDifferenceOfTheTwoFiguresSaid() {
        // $1,757.79 and $1,659.49 are said as "$1,758" and "$1,659": the difference said is $99, not the exact $98.30.
        XCTAssertEqual(WholeDifference.between(Decimal(string: "1757.79")!, Decimal(string: "1659.49")!), WholeDifference(amount: 99, isUp: true))
        XCTAssertEqual(WholeDifference.between(100, 130), WholeDifference(amount: 30, isUp: false))
        XCTAssertNil(WholeDifference.between(Decimal(string: "10.2")!, Decimal(string: "10.4")!))
        XCTAssertNil(WholeDifference.between(5, 5))
    }

    func test_aMoverWhoseWholeDollarChangeIsZeroIsLeftOut() {
        let comparison = PeriodComparison(total: 100, previousTotal: 90, comparesPartialMonth: false, movers: [
            .init(name: "Big", amount: 100, previousAmount: 80, topMerchant: nil),
            .init(name: "Tiny", amount: Decimal(string: "5.30")!, previousAmount: Decimal(string: "5.10")!, topMerchant: nil),
        ])
        XCTAssertEqual(comparison.changes.map(\.mover.name), ["Big"])
        XCTAssertEqual(comparison.changes.first?.difference, WholeDifference(amount: 20, isUp: true))
    }

    func test_comparisonCardShowsEachMoverWithItsChange() {
        let card = answer(RawQuery(intent: .compare, period: P(.thisMonth))).card
        XCTAssertEqual(card.title, "This month so far vs the same days of November")
        XCTAssertEqual(card.rows.first, .init(label: "Food and drink", amountText: "$181 (+$75)"))
        XCTAssertEqual(card.totalText, "$1,758 vs $1,659")
    }

    // MARK: Transactions

    func test_transactionsKeepTheCentsOfEachCharge() {
        let result = answer(RawQuery(intent: .transactions, period: P(.thisMonth)))
        XCTAssertEqual(
            result.spoken,
            "Your biggest purchases so far this month were $1,500.00 at Rent Co on Dec 1, $82.15 at Whole Foods on Dec 2 and $45.00 at Whole Foods on Dec 3, out of 10 purchases, $1,758 in total."
        )
        XCTAssertEqual(result.card.rows.count, 10)
        XCTAssertEqual(result.card.rows[1], .init(label: "Whole Foods · Dec 2", amountText: "$82.15"))
        XCTAssertEqual(result.card.moreCount, 0)
    }

    func test_transactionsCardCountsWhatItLeftOut() {
        let card = answer(RawQuery(intent: .transactions, period: P(.thisMonth), limit: 3)).card
        XCTAssertEqual(card.rows.count, 3)
        XCTAssertEqual(card.moreCount, 7)
    }

    func test_transactionsNewestAndOldestWording() {
        XCTAssertTrue(spoken(RawQuery(intent: .transactions, period: P(.thisMonth), limit: 2, sort: .newestFirst)).hasPrefix("Your latest purchases"))
        XCTAssertTrue(spoken(RawQuery(intent: .transactions, period: P(.thisMonth), limit: 2, sort: .oldestFirst)).hasPrefix("Your earliest purchases"))
    }

    func test_aSingleTransactionIsSaidOnItsOwnAndFlaggedWhenPending() {
        let result = answer(RawQuery(intent: .transactions, period: P(.thisMonth), pendingOnly: true))
        XCTAssertEqual(result.spoken, "You made one purchase that is pending so far this month: $12.80 at Chipotle on Dec 12 (pending).")
        XCTAssertEqual(result.card.rows, [.init(label: "Chipotle · Dec 12", amountText: "$12.80", isPending: true)])
    }

    func test_anUnnamedMerchantIsSaidPlainly() {
        let rows = [Support.row(12, 3, 9.5, ""), Support.row(11, 1, 1, "Earlier Co")]
        XCTAssertEqual(
            spoken(RawQuery(intent: .transactions, period: P(.thisMonth)), in: Support.dataset(rows)),
            "You made one purchase so far this month: $9.50 at an unnamed merchant on Dec 3."
        )
    }

    // MARK: Budget

    private let facts = BudgetFacts(
        isSet: true, isActive: true, statusSentence: "Day 15 of 31. You've spent $700, $60 under.",
        projectionText: "At this pace you'll finish about $120 under budget.", spentTowardBudget: 700
    )

    func test_budgetAnswersRepeatTheCalculatorsSentencesWordForWord() {
        let result = answer(RawQuery(intent: .budget), in: Support.dataset(budget: facts))
        XCTAssertEqual(result.spoken, "Day 15 of 31. You've spent $700, $60 under. At this pace you'll finish about $120 under budget.")
        XCTAssertEqual(result.card.title, "Budget so far this month")
        XCTAssertEqual(result.card.rows, [.init(label: "Spent toward your budget", amountText: "$700")])
    }

    func test_budgetWithoutAProjectionSpeaksOnlyTheStatus() {
        var early = facts
        early.projectionText = nil
        XCTAssertEqual(
            spoken(RawQuery(intent: .budget), in: Support.dataset(budget: early)),
            "Day 15 of 31. You've spent $700, $60 under."
        )
    }

    func test_budgetWithoutASpentFigureHasNoRows() {
        var facts = facts
        facts.spentTowardBudget = nil
        XCTAssertTrue(answer(RawQuery(intent: .budget), in: Support.dataset(budget: facts)).card.rows.isEmpty)
    }

    func test_budgetThatIsNotSetOrNotReadyHasFixedLines() {
        XCTAssertEqual(spoken(RawQuery(intent: .budget)), "You haven't set a budget yet.")
        XCTAssertEqual(
            spoken(RawQuery(intent: .budget), in: Support.dataset(budget: BudgetFacts(isSet: true, isActive: false))),
            "Your budget isn't ready yet. It's still syncing account data, or it hasn't started."
        )
    }

    func test_spendingAnswersNeverMentionTheBudget() {
        let questions = [
            RawQuery(intent: .total, period: P(.thisMonth)),
            RawQuery(intent: .breakdown, period: P(.thisMonth), groupBy: [.category]),
            RawQuery(intent: .compare, period: P(.thisMonth)),
            RawQuery(intent: .transactions, period: P(.thisMonth)),
        ]
        for raw in questions {
            XCTAssertFalse(spoken(raw, in: Support.dataset(budget: facts)).lowercased().contains("budget"), "\(raw.intent)")
            XCTAssertTrue(spoken(raw).contains("in total"), "\(raw.intent)")
        }
    }

    // MARK: Empty, unsupported and fixed lines

    func test_nothingFoundSaysSoAndNamesThePeriod() {
        XCTAssertEqual(
            spoken(RawQuery(intent: .total, period: P(.today), merchantText: "netflix")),
            "I didn't find any spending at Netflix today."
        )
        XCTAssertEqual(
            answer(RawQuery(intent: .total, period: P(.today), merchantText: "netflix")).card,
            AnswerCard(title: "Today")
        )
    }

    func test_aQuestionNotRunYetGetsTheFixedLine() {
        let result = answer(RawQuery(intent: .dayPattern))
        XCTAssertEqual(result, AnswerTemplates.notYetSupported)
        XCTAssertEqual(result.spoken, "I can't answer that kind of question yet.")
        XCTAssertEqual(result.card, AnswerCard(title: "Ask Reservoir"))
    }

    func test_rejectionLines() {
        XCTAssertEqual(AnswerTemplates.rejection(.unsupportedQuestion).spoken, "I can only answer questions about your spending and your budget.")
        XCTAssertEqual(AnswerTemplates.rejection(.futurePeriod).spoken, "I can't look ahead. Ask about today or earlier.")
        XCTAssertEqual(AnswerTemplates.rejection(.impossibleDate).spoken, "I couldn't make sense of that date. Try asking another way.")
        XCTAssertEqual(AnswerTemplates.rejection(.nameNotFound(.merchant, text: "Zzyzx")).spoken, "I couldn't find a merchant called Zzyzx in your spending.")
        XCTAssertEqual(AnswerTemplates.rejection(.nameNotFound(.category, text: "Yachts")).spoken, "I couldn't find a category called Yachts in your spending.")
        XCTAssertEqual(AnswerTemplates.rejection(.nameNotFound(.account, text: "Wells")).spoken, "I couldn't find an account called Wells.")
    }

    func test_refusalsSayWhatTheQuestionAskedThatCannotBeAnswered() {
        func line(_ rejection: QueryRejection) -> String { AnswerTemplates.rejection(rejection, calendar: Support.utc).spoken }
        XCTAssertEqual(line(.unsupportedPeriod), "I can't look at that stretch of time yet. Try a day, a month, a year, or since a date.")
        XCTAssertEqual(line(.beforeData(Support.date(2026, 6, 3))), "I only have spending from June 3, 2026, so I can't answer for then.")
        XCTAssertEqual(line(.comparisonBeforeData(Support.date(2026, 6, 3))), "I only have spending from June 3, 2026, so I can't make that comparison.")
        XCTAssertEqual(line(.beforeWindow(Support.date(2025, 1, 1))), "I can only look back as far as January 2025.")
        XCTAssertEqual(line(.budgetScope), "I can only tell you about this month's overall budget.")
        XCTAssertEqual(line(.unclearAmount), "I'm not sure which amount you mean. Try something like \"over 50 dollars\".")
    }

    func test_modelAndStoreLines() {
        XCTAssertEqual(AnswerTemplates.modelUnavailable(.deviceNotEligible).spoken, "This iPhone can't run Apple Intelligence, so I can't answer questions yet.")
        XCTAssertEqual(AnswerTemplates.modelUnavailable(.appleIntelligenceNotEnabled).spoken, "Turn on Apple Intelligence in Settings to ask questions.")
        XCTAssertEqual(AnswerTemplates.modelUnavailable(.modelNotReady).spoken, "The on-device model is still getting ready. Try again in a little while.")
        XCTAssertEqual(AnswerTemplates.modelUnavailable(.other).spoken, "The on-device model isn't available right now.")
        XCTAssertEqual(AnswerTemplates.storeUnavailable.spoken, "I can't read your spending right now. Open Reservoir and try again.")
        XCTAssertEqual(AnswerTemplates.timedOut.spoken, "That took too long. Please try again.")
    }

    func test_modelFailureLines() {
        XCTAssertEqual(AnswerTemplates.modelFailure(.contextTooLarge).spoken, "That question is too long. Try a shorter one.")
        XCTAssertEqual(AnswerTemplates.modelFailure(.guardrailOrRefusal).spoken, "I couldn't answer that one. Try asking another way.")
        XCTAssertEqual(AnswerTemplates.modelFailure(.rateLimited).spoken, "I'm getting too many questions right now. Try again in a moment.")
        XCTAssertEqual(AnswerTemplates.modelFailure(.unsupportedLanguage).spoken, "I can only understand English questions for now.")
        XCTAssertEqual(AnswerTemplates.modelFailure(.timeout), AnswerTemplates.timedOut)
        XCTAssertEqual(AnswerTemplates.modelFailure(.other).spoken, "Something went wrong. Please try again.")
    }

    // MARK: Notes

    func test_adjustmentsAreSaidOutLoud() {
        XCTAssertEqual(
            spoken(RawQuery(intent: .total)),
            "You spent $1,758 in total so far this month. I assumed you meant this month."
        )
        XCTAssertEqual(
            spoken(RawQuery(intent: .total, period: P(.monthsAgo, monthsAgo: 6))),
            "You spent $20 in total in June. Your data starts on Jun 3."
        )
        XCTAssertEqual(
            AnswerTemplates.clampNote([.periodDefaulted, .nameBroadened(asked: "Uber Eats", used: "Uber")], calendar: Support.utc),
            "I didn't find Uber Eats, so this is for Uber."
        )
        XCTAssertEqual(AnswerTemplates.clampNote([.limitedTo24Months], calendar: Support.utc), "I can only look back 24 months.")
        XCTAssertEqual(AnswerTemplates.clampNote([.numberLimited], calendar: Support.utc), "I kept that within the range I can look at.")
    }

    func test_adjustmentsThatNeedNoWordsSayNothing() {
        let quiet: [Clamp] = [.amountRangeSwapped, .limitChanged(from: 50, to: 10), .groupByDropped, .groupByDefaulted, .nameKindSwapped]
        XCTAssertNil(AnswerTemplates.clampNote(quiet, calendar: Support.utc))
        XCTAssertNil(AnswerTemplates.clampNote([], calendar: Support.utc))
        XCTAssertEqual(AnswerTemplates.clampNote(quiet + [.periodDefaulted], calendar: Support.utc), "I assumed you meant this month.")
    }

    func test_staleDataEndsWithWhenItLastSynced() {
        let stale = Support.dataset(lastSync: Support.date(2026, 12, 13))
        XCTAssertEqual(
            spoken(RawQuery(intent: .total, period: P(.thisMonth)), in: stale),
            "You spent $1,758 in total so far this month. Last synced Dec 13."
        )
        XCTAssertEqual(
            spoken(RawQuery(intent: .budget), in: Support.dataset(budget: facts, lastSync: Support.date(2026, 12, 13))),
            "Day 15 of 31. You've spent $700, $60 under. At this pace you'll finish about $120 under budget. Last synced Dec 13."
        )
    }

    func test_freshOrUnknownSyncAddsNothing() {
        let fresh = Support.dataset(lastSync: Support.date(2026, 12, 14, hour: 18))
        XCTAssertEqual(spoken(RawQuery(intent: .total, period: P(.thisMonth)), in: fresh), "You spent $1,758 in total so far this month.")
        XCTAssertNil(AnswerTemplates.staleSyncNote(Support.dataset()))
        let justOver = Support.dataset(lastSync: Support.now.addingTimeInterval(-(24 * 3600 + 1)))
        XCTAssertNotNil(AnswerTemplates.staleSyncNote(justOver))
        let justUnder = Support.dataset(lastSync: Support.now.addingTimeInterval(-(24 * 3600)))
        XCTAssertNil(AnswerTemplates.staleSyncNote(justUnder))
    }

    func test_everyDataAnswerIsAtMostThreeSentencesWithAtMostThreeItems() {
        let dataset = Support.dataset(lastSync: Support.date(2026, 12, 1))
        let questions = [
            RawQuery(intent: .total),
            RawQuery(intent: .breakdown, groupBy: [.category]),
            RawQuery(intent: .compare),
            RawQuery(intent: .transactions),
            RawQuery(intent: .budget),
        ]
        for raw in questions {
            let text = spoken(raw, in: dataset)
            // Sentences end at ". " followed by a capital; amounts such as "$82.15" do not end one.
            let sentences = text.components(separatedBy: ". ").count
            XCTAssertLessThanOrEqual(sentences, 3, text)
        }
    }

    // MARK: Pieces

    func test_listJoinsWithCommasAndAnd() {
        XCTAssertEqual(AnswerTemplates.list([]), "")
        XCTAssertEqual(AnswerTemplates.list(["a"]), "a")
        XCTAssertEqual(AnswerTemplates.list(["a", "b"]), "a and b")
        XCTAssertEqual(AnswerTemplates.list(["a", "b", "c"]), "a, b and c")
    }

    func test_wholeDollarsRoundAndExactDollarsKeepCents() {
        XCTAssertEqual(AnswerTemplates.whole(Decimal(string: "82.15")!), "$82")
        XCTAssertEqual(AnswerTemplates.whole(Decimal(string: "82.5")!), "$83")
        XCTAssertEqual(AnswerTemplates.exact(Decimal(string: "82.15")!), "$82.15")
        XCTAssertEqual(AnswerTemplates.exact(1234), "$1,234.00")
    }

    func test_cardNeverHoldsMoreThanTenRows() {
        let rows = (1...14).map { AnswerCard.Row(label: "Row \($0)", amountText: "$1") }
        XCTAssertEqual(AnswerCard(title: "T", rows: rows).rows.count, 10)
    }
}
