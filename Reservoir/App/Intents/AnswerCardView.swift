import SwiftUI

/// The buttons under a card: follow-ups that swap the card in place, and "Open" last. Everything a
/// button needs is an answer id and a follow-up kind; the figures stay in the app.
@available(iOS 27.0, *)
struct AnswerCardActions: Equatable, Sendable {
    var answerID: String
    var offers: [AnswerContext.Offer]
}

/// What Siri shows under a spoken answer: a drawn card for answers that have one (`card.visual`), the
/// plain text card for the rest, and the buttons when `actions` is given. Presentation only: every
/// figure and phrase is prepared by `AnswerTemplates` and `AnswerVisualBuilder`.
///
/// Text is capped at `.xLarge` so a card with its buttons stays inside Siri's 340 pt guide; above
/// `.large` the lists show fewer rows.
@available(iOS 27.0, *)
struct AnswerCardView: View {
    let card: AnswerCard
    var actions: AnswerCardActions?

    /// The card's height guide in a Siri snippet.
    static let heightGuide: CGFloat = 340

    var body: some View {
        AnswerCardLayout(card: card, actions: actions)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

@available(iOS 27.0, *)
private struct AnswerCardLayout: View {
    let card: AnswerCard
    let actions: AnswerCardActions?

    @Environment(\.dynamicTypeSize) private var typeSize

    private var isCompact: Bool { typeSize > .large }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            content
            if let actions {
                AnswerCardButtons(actions: actions)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 18)
        .padding(.horizontal, 20)
        .background(Color("ReservoirSurface"))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("answerCard")
    }

    @ViewBuilder private var content: some View {
        switch card.visual {
        case .total(let total): TotalCardBody(total: total)
        case .breakdown(let breakdown): BreakdownCardBody(breakdown: breakdown, isCompact: isCompact)
        case .comparison(let comparison): ComparisonCardBody(comparison: comparison, isCompact: isCompact)
        case .budget(let budget): BudgetCardBody(budget: budget)
        case .purchases(let purchases): PurchasesCardBody(purchases: purchases, isCompact: isCompact)
        case .trend(let trend): TrendCardBody(trend: trend, isCompact: isCompact)
        case nil: PlainCardBody(card: card)
        }
    }
}

/// The text layout for answers without a drawing, in the same type and spacing as the drawn cards.
@available(iOS 27.0, *)
private struct PlainCardBody: View {
    let card: AnswerCard

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(card.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color("ReservoirTextSecondary"))
            ForEach(Array(card.rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.label)
                        .lineLimit(1)
                    if row.isPending { PendingTag() }
                    Spacer(minLength: 8)
                    Text(row.amountText)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .font(.callout)
                .foregroundStyle(Color("ReservoirTextPrimary"))
                .accessibilityElement(children: .combine)
            }
            if card.moreCount > 0 {
                Text("+\(card.moreCount) more")
                    .font(.subheadline)
                    .foregroundStyle(Color("ReservoirTextSecondary"))
            }
            if let total = card.totalText {
                Text(total)
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color("ReservoirAccent"))
            }
        }
    }
}

/// The "Pending" tag on a purchase row.
@available(iOS 27.0, *)
struct PendingTag: View {
    var body: some View {
        Text("Pending")
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color("ReservoirTextPrimary"))
            .padding(.horizontal, 7)
            .padding(.vertical, 1)
            .background(Color("ReservoirButtonTint"), in: RoundedRectangle(cornerRadius: 8))
    }
}
