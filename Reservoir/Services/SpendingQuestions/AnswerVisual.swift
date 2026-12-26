import Foundation

/// What a visual answer card draws, with every figure and phrase already worked out so the view only
/// lays it out. One case per card; `AnswerVisualBuilder` makes them, and none holds anything the
/// spoken answer does not. Bar lengths are 0...1.
enum AnswerVisual: Equatable, Sendable {
    case total(Total)
    case breakdown(Breakdown)
    case comparison(Comparison)
    case budget(Budget)
    case purchases(Purchases)

    /// How many rows a card keeps: the regular count at standard text sizes, fewer in `compact`
    /// (larger text), and one fewer again when a scope line takes a row's room, so a card with its
    /// buttons stays inside Siri's 340 pt guide either way.
    static func rowLimit(regular: Int, compact: Int, isCompact: Bool, hasScope: Bool) -> Int {
        max(1, (isCompact ? compact : regular) - (hasScope ? 1 : 0))
    }

    /// A bar length from an amount against a scale, clamped to 0...1; nothing for a zero scale or a
    /// negative amount.
    static func fraction(_ amount: Decimal, of scale: Decimal) -> Double {
        guard scale > 0, amount > 0 else { return 0 }
        return min(max(NSDecimalNumber(decimal: amount / scale).doubleValue, 0), 1)
    }

    // MARK: Total

    struct Total: Equatable, Sendable {
        var title: String
        var scope: String?
        var big: String
        var sub: String
        var bar: Bar?
    }

    /// This month against the month before, on one scale: the track is the month before.
    struct Bar: Equatable, Sendable {
        /// This amount, 0...1 of the scale.
        var fill: Double
        /// Where the month before stood on the same day (in progress), or ended (a completed month
        /// that grew past it); nil when there is nothing to mark.
        var tick: Double?
        /// The month before's whole total, 0...1 of the scale.
        var trackWidth: Double
        var leftText: String
        var rightText: String
    }

    // MARK: Breakdown

    struct Breakdown: Equatable, Sendable {
        struct Entry: Equatable, Sendable {
            var name: String
            var amount: Decimal
        }

        struct Row: Equatable, Sendable {
            var name: String
            var amountText: String
            /// "28%", "<1%", or empty when the share means nothing.
            var share: String
            var fraction: Double
            var isRest: Bool
        }

        var title: String
        var scope: String?
        var totalText: String
        /// Every group, largest first.
        var groups: [Entry]
        /// Everything past the listed groups, summed, when there were more than the answer lists.
        var everythingElse: Decimal?
        var total: Decimal

        /// Up to `limit` rows: every group by name when they fit, else the top `limit - 1` and
        /// "Everything else" for the rest, so the rows always add up to the total.
        func rows(limit: Int) -> [Row] {
            let limit = max(limit, 2)
            var shown = groups
            var rest: Decimal?
            if groups.count > limit || everythingElse != nil {
                shown = Array(groups.prefix(limit - 1))
                rest = groups.dropFirst(limit - 1).reduce(0) { $0 + $1.amount } + (everythingElse ?? 0)
            }
            let entries = shown.map { ($0.name, $0.amount, false) } + (rest.map { [("Everything else", $0, true)] } ?? [])
            let scale = entries.map(\.1).max() ?? 0
            return entries.map { name, amount, isRest in
                Row(
                    name: name, amountText: AnswerTemplates.whole(amount), share: AnswerVisual.share(amount, of: total),
                    fraction: AnswerVisual.fraction(amount, of: scale), isRest: isRest
                )
            }
        }
    }

    /// "28%", "<1%" for a positive amount that rounds to nothing, empty for a negative amount or a
    /// total that is not positive.
    static func share(_ amount: Decimal, of total: Decimal) -> String {
        guard total > 0, amount > 0 else { return "" }
        var value = amount / total * 100
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 0, .plain)
        return rounded == 0 ? "<1%" : "\(NSDecimalNumber(decimal: rounded).intValue)%"
    }

    // MARK: Comparison

    struct Comparison: Equatable, Sendable {
        struct Month: Equatable, Sendable {
            var name: String
            var amountText: String
            var fraction: Double
        }

        struct Mover: Equatable, Sendable {
            var name: String
            /// "−$204" or "+$72" (a true minus sign).
            var changeText: String
            var fraction: Double
            var isUp: Bool
        }

        var title: String
        var scope: String?
        /// "$187 less", "$187 more" or "The same".
        var headline: String
        /// "down 8%" or "up 8%"; nil when the month before was nothing or the change rounds to 0%.
        var percent: String?
        var current: Month
        var previous: Month
        /// Biggest change first, up to `maximumMovers`; none when the question names a merchant or
        /// one category.
        var movers: [Mover]

        static let maximumMovers = 3

        func movers(limit: Int) -> [Mover] { Array(movers.prefix(limit)) }
    }

    // MARK: Budget

    struct Budget: Equatable, Sendable {
        var title: String
        /// The droplet's figure: what is left, or what is over.
        var big: String
        var isOver: Bool
        /// "left of $3,000 · $200 carried in" or "over $3,000".
        var sub: String
        /// "About $235 under pace"; nil when over.
        var paceText: String?
        /// The projection, or the over-budget sentence.
        var bottom: String?
        var fill: Double
        /// Where the dashed pace line sits (0...1 of the drop's height); nil to hide it.
        var paceFill: Double?

        /// One sentence for VoiceOver.
        var spokenSummary: String {
            [title, big + " " + sub, paceText, bottom].compactMap { $0 }.joined(separator: ". ")
        }
    }

    // MARK: Purchases

    struct Purchases: Equatable, Sendable {
        struct Line: Equatable, Sendable {
            var merchant: String
            var dateText: String
            var amountText: String
            var isPending: Bool
        }

        var title: String
        var scope: String?
        /// Up to `maximumLines`, in the requested order.
        var lines: [Line]
        var matchedCount: Int
        var matchedTotal: Decimal

        static let maximumLines = 5

        func lines(limit: Int) -> [Line] { Array(lines.prefix(limit)) }

        /// "58 more, $2,184 in total" when more matched than the `limit` lines shown; "$2,184 in total"
        /// when all are shown and there is more than one; nil for a single purchase.
        func footer(limit: Int) -> String? {
            let shown = min(lines.count, limit)
            let total = AnswerTemplates.whole(matchedTotal)
            if matchedCount > shown { return "\(matchedCount - shown) more, \(total) in total" }
            return matchedCount > 1 ? "\(total) in total" : nil
        }
    }
}
