import Foundation

/// What Siri says and shows.
struct SpendingAnswer: Equatable, Sendable {
    /// One to three sentences.
    var spoken: String
    var card: AnswerCard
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
    /// At most `AnswerCard.maximumRows`.
    var rows: [Row]
    var totalText: String?
    /// Matches beyond `rows`, shown as "+N more".
    var moreCount: Int

    static let maximumRows = 10

    init(title: String, rows: [Row] = [], totalText: String? = nil, moreCount: Int = 0) {
        self.title = title
        self.rows = Array(rows.prefix(Self.maximumRows))
        self.totalText = totalText
        self.moreCount = moreCount
    }
}
