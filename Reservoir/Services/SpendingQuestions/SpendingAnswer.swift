import Foundation

/// What Siri says and shows.
struct SpendingAnswer: Equatable, Sendable {
    /// One to three sentences.
    var spoken: String
    var card: AnswerCard
    /// What the card's buttons need; nil for a fixed line, which offers only "Open" (to Today).
    var context: AnswerContext?
}

/// The static card under a spoken answer.
struct AnswerCard: Equatable, Sendable {
    struct Row: Equatable, Sendable {
        var label: String
        var amountText: String
        /// Set for a pending charge, shown as a "Pending" tag.
        var isPending = false
    }

    /// The resolved period, or "Ask Reservoir" for fixed lines.
    var title: String
    /// At most `AnswerCard.maximumRows` (a month-by-month answer asks for more: one row per month).
    var rows: [Row]
    var totalText: String?
    /// Matches beyond `rows`, shown as "+N more".
    var moreCount: Int
    /// The drawn version of the answer; nil keeps the plain text layout (fixed lines, nothing found).
    var visual: AnswerVisual?

    static let maximumRows = 10

    init(title: String, rows: [Row] = [], totalText: String? = nil, moreCount: Int = 0, visual: AnswerVisual? = nil, rowLimit: Int = maximumRows) {
        self.title = title
        self.rows = Array(rows.prefix(rowLimit))
        self.totalText = totalText
        self.moreCount = moreCount
        self.visual = visual
    }
}
