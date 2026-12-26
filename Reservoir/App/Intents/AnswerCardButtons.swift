import AppIntents
import SwiftUI

/// One row of 44 pt capsules sharing the width: follow-ups on the tint, "Open" last in the accent
/// colour. Each button runs an intent that carries only the answer id (and, for a follow-up, its kind).
@available(iOS 27.0, *)
struct AnswerCardButtons: View {
    let actions: AnswerCardActions

    var body: some View {
        ButtonRow(spacing: 8) {
            ForEach(actions.offers, id: \.followUp) { offer in
                Button(intent: ShowFollowUpIntent(answerID: actions.answerID, followUp: offer.followUp.rawValue)) {
                    label(offer.label, foreground: "ReservoirTextPrimary", background: "ReservoirButtonTint")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(offer.accessibilityLabel)
                .accessibilityIdentifier("answerCard.\(offer.followUp.rawValue)")
            }
            Button(intent: OpenReservoirScreenIntent(answerID: actions.answerID)) {
                label("Open", foreground: "ReservoirOnAccent", background: "ReservoirAccent")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open in Reservoir")
            .accessibilityIdentifier("answerCard.open")
        }
    }

    private func label(_ text: String, foreground: String, background: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(Color(foreground))
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Color(background), in: Capsule())
            .contentShape(Capsule())
    }
}

/// Lays buttons out like a flex row of `1 1 auto`: each starts at the width its label wants, and any
/// spare width is shared equally, so a long label is not squeezed to match a short one. When they do
/// not all fit, each gives up width in proportion to what it wanted.
@available(iOS 27.0, *)
private struct ButtonRow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideals = subviews.map { $0.sizeThatFits(.unspecified) }
        let width = proposal.width ?? (ideals.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(subviews.count - 1, 0)))
        let height = ideals.map(\.height).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let ideals = subviews.map { $0.sizeThatFits(.unspecified).width }
        let gaps = spacing * CGFloat(subviews.count - 1)
        let wanted = ideals.reduce(0, +)
        let spare = bounds.width - gaps - wanted
        let widths: [CGFloat] = spare >= 0
            ? ideals.map { $0 + spare / CGFloat(ideals.count) }
            : ideals.map { $0 * (bounds.width - gaps) / max(wanted, 1) }
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths) {
            subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading, proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }
}
