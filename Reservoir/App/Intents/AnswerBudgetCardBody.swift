import SwiftUI

/// The budget card: the Today droplet, about 84 x 108, with a still water line and the pace marker,
/// beside what is left (or over), then the app's own projection sentence. No motion.
@available(iOS 27.0, *)
struct BudgetCardBody: View {
    let budget: AnswerVisual.Budget
    @ScaledMetric(relativeTo: .largeTitle) private var bigSize = 42.0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(budget.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color("ReservoirTextSecondary"))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            HStack(alignment: .center, spacing: 14) {
                StillDroplet(fill: budget.fill, paceFill: budget.paceFill)
                VStack(alignment: .leading, spacing: 2) {
                    Text(budget.big)
                        .font(.system(size: bigSize, weight: .bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(Color(budget.isOver ? "ReservoirDeficit" : "ReservoirTextPrimary"))
                    Text(budget.sub)
                        .font(.callout)
                        .foregroundStyle(Color("ReservoirTextSecondary"))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    if let pace = budget.paceText {
                        Text(pace)
                            .font(.callout)
                            .foregroundStyle(Color("ReservoirTextSecondary"))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                // The text shrinks for width only, not to fit the droplet's height.
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let bottom = budget.bottom {
                Text(bottom)
                    .font(.callout)
                    .foregroundStyle(Color("ReservoirTextSecondary"))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(budget.spokenSummary)
    }
}

/// The droplet at card size: the track, calm water at `fill` (0...1 of the height) and a dashed
/// pace line, with "pace" beside it. Decorative; the figures beside it say the same in words.
@available(iOS 27.0, *)
private struct StillDroplet: View {
    let fill: Double
    let paceFill: Double?

    static let size = CGSize(width: 84, height: 108)
    private static let margin: CGFloat = 8

    var body: some View {
        let size = Self.size
        ZStack(alignment: .topLeading) {
            DropletShape().fill(Color("ReservoirDropletTrack"))
                .frame(width: size.width, height: size.height)
                .offset(x: Self.margin)
            if fill > 0 {
                let line = size.height * (1 - CGFloat(min(fill, 1)))
                DropletShape().fill(Color("ReservoirDropletHealthy"))
                    .mask {
                        WaterSurfaceShape(level: line, water: WaterState(angle: .zero, ripple: 0, phase: 0))
                            .frame(width: size.width, height: size.height)
                    }
                    .frame(width: size.width, height: size.height)
                    .offset(x: Self.margin)
            }
            if let paceFill {
                let y = size.height * (1 - CGFloat(paceFill))
                Rectangle()
                    .stroke(Color("ReservoirTextPrimary"), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .frame(width: size.width + 12, height: 1)
                    .offset(x: 2, y: y)
                Text("pace")
                    .font(.caption2)
                    .foregroundStyle(Color("ReservoirTextSecondary"))
                    .fixedSize()
                    .offset(x: Self.margin + size.width + 8, y: y - 7)
            }
        }
        .frame(width: size.width + Self.margin + 40, height: size.height, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}
