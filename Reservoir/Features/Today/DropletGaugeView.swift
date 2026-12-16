import SwiftUI

/// The big droplet itself (reservoir-wrx, extracted for reservoir-kjk): the amount printed inside
/// the drop with the water rising behind it. Shared by the daily hero and the month hero so the two
/// pages draw identically. `markerFill` draws a dashed marker (the month's pace line) across the
/// drop; the marker is decorative, the sentence under the hero states the same figure.
struct DropletGaugeView: View {
    /// Water height, 0...1; already floored when over.
    let displayFill: Double
    let isOver: Bool
    /// The unfloored fill, which decides whether the number sits on the water or on the track.
    let fill: Double
    /// Shown as its absolute value; `caption` says whether it is left or over.
    let amount: Decimal
    let caption: String
    var markerFill: Double?
    var markerLabel = "pace"
    let amountIdentifier: String

    @Environment(\.colorScheme) private var colorScheme

    static let dropSize = CGSize(width: 170, height: 220)

    private var waterColor: Color { Color(isOver ? "ReservoirDropletDeficit" : "ReservoirDropletHealthy") }

    /// The number sits on the water once it is more than a third full; otherwise it sits on the
    /// empty track. Light mode water is dark teal and dark mode water is light, so the text flips.
    private var numberColor: Color {
        if isOver { return Color("ReservoirDeficit") }
        guard fill > 0.4 else { return Color("ReservoirTextPrimary") }
        return colorScheme == .dark ? Color("ReservoirBackground") : .white
    }

    var body: some View {
        ZStack {
            DropletShape().fill(Color("ReservoirDropletTrack"))
            TiltingWater { water in
                let lineY = Self.dropSize.height * (1 - CGFloat(displayFill))
                ZStack {
                    // A paler wave behind the main one gives the surface some depth.
                    DropletShape().fill(waterColor.opacity(0.55))
                        .mask { WaterSurfaceShape(level: lineY - 5, water: water, phaseOffset: 2.1) }
                    DropletShape().fill(waterColor)
                        .mask { WaterSurfaceShape(level: lineY, water: water) }
                    SplashView(
                        water: water,
                        pivot: CGPoint(x: Self.dropSize.width / 2, y: lineY),
                        scale: 1,
                        color: waterColor
                    )
                    .frame(width: Self.dropSize.width, height: Self.dropSize.height)
                    .clipShape(DropletShape())
                }
            }
            VStack(spacing: 0) {
                Text(abs(amount), format: .currency(code: "USD"))
                    .font(.system(size: 34, weight: .bold))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .accessibilityIdentifier(amountIdentifier)
                Text(caption)
                    .font(.caption)
            }
            .foregroundStyle(numberColor)
            .padding(.horizontal, 28)
            .offset(y: 38)
            if let markerFill {
                marker(fill: markerFill)
            }
        }
        .frame(width: Self.dropSize.width, height: Self.dropSize.height)
    }

    /// Dashed like the tank's base line, a little wider than the drop, with its label to the right.
    private func marker(fill: Double) -> some View {
        let size = Self.dropSize
        let y = size.height * (1 - CGFloat(fill))
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .stroke(Color("ReservoirTextPrimary"), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                .frame(width: size.width + 12, height: 1)
                .offset(x: -6, y: y)
            Text(markerLabel)
                .font(.caption2)
                .foregroundStyle(Color("ReservoirTextSecondary"))
                .fixedSize()
                .offset(x: size.width + 8, y: y - 7)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}
