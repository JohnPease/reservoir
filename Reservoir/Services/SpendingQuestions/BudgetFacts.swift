import Foundation

/// The budget figures a spoken answer may use, taken from the same calculator Today and Plans
/// read (`BudgetSummaryCalculator.cardModelAndRecoveryInsights`). The sentences are kept exactly
/// as the calculator wrote them; nothing here rewords or recomputes them.
struct BudgetFacts: Equatable, Sendable {
    /// A budget exists.
    var isSet: Bool
    /// The budget card is active: not syncing, accounts chosen and the budget has started.
    var isActive: Bool
    /// Today's progress sentence ("Day 12 of 31. You've spent ..."); nil unless active.
    var statusSentence: String?
    /// The month-end projection sentence; nil unless active, and nil early in the month when the
    /// calculator hides it.
    var projectionText: String?
    /// Counted spend so far this month against the budget; nil unless active.
    var spentTowardBudget: Decimal?

    static let notSet = BudgetFacts(isSet: false, isActive: false)

    init(
        isSet: Bool, isActive: Bool, statusSentence: String? = nil,
        projectionText: String? = nil, spentTowardBudget: Decimal? = nil
    ) {
        self.isSet = isSet
        self.isActive = isActive
        self.statusSentence = statusSentence
        self.projectionText = projectionText
        self.spentTowardBudget = spentTowardBudget
    }

    /// Facts for `budgetExists` and the calculator's `insights` (nil when the card is not active).
    init(budgetExists: Bool, insights: BudgetSummaryCalculator.BudgetInsights?) {
        self.init(
            isSet: budgetExists,
            isActive: insights != nil,
            statusSentence: insights?.sentence.text,
            projectionText: insights?.projection?.text,
            spentTowardBudget: insights?.spent
        )
    }
}
