import SwiftUI

/// The static card Siri shows under a spoken answer. No tap-through yet. Presentation only: the
/// text is all prepared by `AnswerTemplates`.
@available(iOS 27.0, *)
struct AnswerCardView: View {
    let card: AnswerCard

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(card.title)
                .font(.headline)
                .foregroundStyle(Color("ReservoirTextPrimary"))
            ForEach(Array(card.rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline) {
                    Text(row.label)
                        .foregroundStyle(Color("ReservoirTextPrimary"))
                        .lineLimit(1)
                    if row.isPending {
                        Text("Pending")
                            .font(.caption2)
                            .foregroundStyle(Color("ReservoirTextSecondary"))
                    }
                    Spacer(minLength: 8)
                    Text(row.amountText)
                        .monospacedDigit()
                        .foregroundStyle(Color("ReservoirTextPrimary"))
                }
                .font(.subheadline)
            }
            if card.moreCount > 0 {
                Text("+\(card.moreCount) more")
                    .font(.footnote)
                    .foregroundStyle(Color("ReservoirTextSecondary"))
            }
            if let total = card.totalText {
                Text(total)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color("ReservoirAccent"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }
}
