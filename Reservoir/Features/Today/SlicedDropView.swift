import SwiftUI

/// The sliced droplet (reservoir-wrx, extracted for reservoir-kjk): the whole drop is `scale`, the
/// water is `level`, and above the water each slice is a faint band at the height it took. An
/// optional dashed marker (the daily base, or the month's pace) crosses the drop with its label to
/// the right. Decorative: the figures beside it say the same in text. Shared by `TodayTankView`
/// and `MonthTankView`.
struct SlicedDropView: View {
    struct Marker: Equatable {
        var level: Decimal
        var label: String
    }

    /// What a full drop stands for, in dollars.
    let scale: Decimal
    /// The water, in dollars; at or below zero draws no water.
    let level: Decimal
    let slices: [DayStepsCalculator.Slice]
    let isOver: Bool
    var marker: Marker?

    private static let dropSize = CGSize(width: 84, height: 116)

    private var waterColor: Color { Color(isOver ? "ReservoirDropletDeficit" : "ReservoirDropletHealthy") }

    var body: some View {
        let size = Self.dropSize
        let waterHeight = size.height * DayStepsCalculator.fill(level: level, limit: scale)
        return ZStack(alignment: .topLeading) {
            DropletShape().fill(Color("ReservoirDropletTrack"))
                .frame(width: size.width, height: size.height)
            TiltingWater { water in
                ZStack(alignment: .topLeading) {
                    WaterSurfaceShape(level: size.height - waterHeight - 4, water: water, phaseOffset: 2.1)
                        .fill(waterColor.opacity(0.55))
                    WaterSurfaceShape(level: size.height - waterHeight, water: water)
                        .fill(waterColor)
                    SplashView(
                        water: water,
                        pivot: CGPoint(x: size.width / 2, y: size.height - waterHeight),
                        scale: size.width / 170,
                        color: waterColor
                    )
                    .frame(width: size.width, height: size.height)
                    // The purchase bands are oversized sideways and turn with the water about the
                    // middle of its line.
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(slices.enumerated()), id: \.offset) { index, slice in
                            let top = size.height * (1 - DayStepsCalculator.fill(level: slice.upper, limit: scale))
                            let bottom = size.height * (1 - DayStepsCalculator.fill(level: slice.lower, limit: scale))
                            Rectangle().fill(waterColor.opacity(index.isMultiple(of: 2) ? 0.16 : 0.26))
                                .frame(width: size.width * 3, height: bottom - top)
                                .offset(x: -size.width, y: top)
                        }
                    }
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .rotationEffect(water.angle, anchor: UnitPoint(x: 0.5, y: 1 - waterHeight / size.height))
                }
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .clipShape(DropletShape())
            }
            if let marker {
                let markerY = size.height * (1 - DayStepsCalculator.fill(level: marker.level, limit: scale))
                Rectangle()
                    .stroke(Color("ReservoirTextPrimary"), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .frame(width: size.width + 12, height: 1)
                    .offset(x: -6, y: markerY)
                Text(marker.label)
                    .font(.caption2)
                    .foregroundStyle(Color("ReservoirTextSecondary"))
                    .offset(x: size.width + 8, y: markerY - 7)
            }
        }
        .frame(width: size.width, height: size.height)
        .padding(.trailing, 28)
        .accessibilityHidden(true)
    }
}

/// The tank's list: the start row, then one row per step down with the level it leaves
/// (`"-$45 → $3,155"`). Shared by the daily and month tanks.
struct DropStepsList: View {
    let startTitle: String
    let start: Decimal
    let steps: [DayStepsCalculator.Step]
    let emptyText: String
    let identifier: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            row(startTitle, detail: CurrencyFormatting.usd(start), muted: true)
            ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                row(step.merchant, detail: "\(CurrencyFormatting.usdWithTypographicMinus(-step.amount)) → \(CurrencyFormatting.usd(step.levelAfter))")
            }
            if steps.isEmpty {
                Text(emptyText)
                    .font(.subheadline)
                    .foregroundStyle(Color("ReservoirTextSecondary"))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    private func row(_ title: String, detail: String, muted: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .foregroundStyle(Color(muted ? "ReservoirTextSecondary" : "ReservoirTextPrimary"))
            Text(detail)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Color("ReservoirTextSecondary"))
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
