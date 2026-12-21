import SwiftUI

/// The dashed line across a drop with its label to the right (the month's pace, the tank's base).
/// A little wider than the drop; decorative, since the figures beside it say the same in text.
/// `y` is measured from the top of the drop. Shared by `DropletGaugeView` and `SlicedDropView`.
struct DropMarker: View {
    let dropSize: CGSize
    let y: CGFloat
    let label: String

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle()
                .stroke(Color("ReservoirTextPrimary"), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                .frame(width: dropSize.width + 12, height: 1)
                .offset(x: -6, y: y)
            Text(label)
                .font(.caption2)
                .foregroundStyle(Color("ReservoirTextSecondary"))
                .fixedSize()
                .offset(x: dropSize.width + 8, y: y - 7)
        }
        .frame(width: dropSize.width, height: dropSize.height, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}
