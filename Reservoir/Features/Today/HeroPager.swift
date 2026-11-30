import SwiftUI

/// The two pages of the Today budget hero (reservoir-kjk): today's limit and the whole month.
enum HeroPage: Hashable, CaseIterable {
    case today
    case month

    var title: String { self == .today ? "Today" : "This month" }

    var dotIdentifier: String { self == .today ? "today.heroPager.today" : "today.heroPager.month" }
}

/// A two-page horizontal pager with tappable page dots under it, shared by the droplet hero and the
/// sliced tank. The page lives in the caller (`TodayView`) so it survives a fold, an unfold or a
/// rotation; it is never persisted, so Today opens on the daily page every launch. Only the visible
/// page is exposed to VoiceOver; the dots switch pages for anyone who cannot swipe.
struct HeroPager<TodayPage: View, MonthPage: View>: View {
    @Binding var page: HeroPage
    @ViewBuilder let today: () -> TodayPage
    @ViewBuilder let month: () -> MonthPage

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 4) {
            ScrollView(.horizontal) {
                PagerLayout(current: page == .today ? 0 : 1) {
                    today()
                        .containerRelativeFrame(.horizontal)
                        .id(HeroPage.today)
                        .accessibilityHidden(page != .today)
                    month()
                        .containerRelativeFrame(.horizontal)
                        .id(HeroPage.month)
                        .accessibilityHidden(page != .month)
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: Binding<HeroPage?>(get: { page }, set: { if let new = $0 { page = new } }))
            dots
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.heroPager")
    }

    private var dots: some View {
        HStack(spacing: 0) {
            ForEach(HeroPage.allCases, id: \.self) { candidate in
                Button {
                    withAnimation(reduceMotion ? nil : .default) { page = candidate }
                } label: {
                    Circle()
                        .fill(page == candidate ? Color("ReservoirTextPrimary") : Color("ReservoirTextSecondary").opacity(0.4))
                        .frame(width: 8, height: 8)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(candidate.title)
                .accessibilityAddTraits(page == candidate ? .isSelected : [])
                .accessibilityIdentifier(candidate.dotIdentifier)
            }
        }
    }
}

/// Lays the pages side by side from the top, as tall as the page showing. A long month page (a row
/// per day in the tank) then leaves no dead space under the short daily one, and the daily page is
/// never pushed around by the month page's height.
private struct PagerLayout: Layout {
    var current: Int

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        guard sizes.indices.contains(current) else { return .zero }
        return CGSize(width: sizes.reduce(0) { $0 + $1.width }, height: sizes[current].height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width
        }
    }
}
