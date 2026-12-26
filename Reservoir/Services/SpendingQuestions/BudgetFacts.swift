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

    /// The month droplet's figures as the Today hero prints them; nil unless active.
    var droplet: Droplet?

    /// What the answer card draws, copied from `BudgetInsights` and its `MonthDropletCalculator.Month`
    /// so the card cannot disagree with Today. Nothing is recomputed.
    struct Droplet: Equatable, Sendable {
        var monthName: String
        var dayOfMonth: Int
        var daysInMonth: Int
        /// What is left, floored at zero unless over (then the negative overage).
        var displayAmount: Decimal
        var isOver: Bool
        /// "of $3,000 · $200 carried in".
        var subtext: String
        var fill: Double
        var paceFill: Double
        var showsPace: Bool
        var windowBudget: Decimal
        /// Positive when under pace.
        var paceDelta: Decimal
        /// Counted spend so far this month.
        var spent: Decimal
    }

    static let notSet = BudgetFacts(isSet: false, isActive: false)

    init(
        isSet: Bool, isActive: Bool, statusSentence: String? = nil,
        projectionText: String? = nil, spentTowardBudget: Decimal? = nil, droplet: Droplet? = nil
    ) {
        self.droplet = droplet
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
            spentTowardBudget: insights?.spent,
            droplet: insights.map { insights in
                let month = insights.month
                return Droplet(
                    monthName: month.monthName, dayOfMonth: insights.dayOfMonth, daysInMonth: insights.daysInMonth,
                    displayAmount: month.displayAmount, isOver: month.isOver, subtext: month.subtext,
                    fill: month.fill, paceFill: month.paceFill, showsPace: month.showsPace,
                    windowBudget: month.windowBudget, paceDelta: insights.paceDelta, spent: month.spent
                )
            }
        )
    }
}
