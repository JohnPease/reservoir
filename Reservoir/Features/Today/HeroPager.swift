import SwiftUI

/// The two pages of the Today budget hero (reservoir-kjk): today's limit and the whole month.
enum HeroPage: Hashable, CaseIterable {
    case today
    case month

    var title: String { self == .today ? "Today" : "This month" }

    var index: Int { self == .today ? 0 : 1 }
}

/// A two-page horizontal pager with the system page control under it, shared by the droplet hero and the
/// sliced tank. The page lives in the caller (`TodayView`) so it survives a fold, an unfold or a
/// rotation; it is never persisted, so Today opens on the daily page every launch. Only the visible
/// page is exposed to VoiceOver; the page control (a real `UIPageControl`, so its spacing, tap behaviour and VoiceOver adjustment
/// are the system's) switches pages for anyone who cannot swipe.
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
                        .environment(\.waterIsActive, page == .today)
                        .id(HeroPage.today)
                        .accessibilityHidden(page != .today)
                    month()
                        .containerRelativeFrame(.horizontal)
                        .environment(\.waterIsActive, page == .month)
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
        PageDots(page: Binding(get: { page }, set: { new in withAnimation(reduceMotion ? nil : .default) { page = new } }))
            .fixedSize()
            .accessibilityIdentifier("today.heroPager.dots")
    }
}

/// The system page control for `HeroPage`.
private struct PageDots: UIViewRepresentable {
    @Binding var page: HeroPage

    func makeUIView(context: Context) -> UIPageControl {
        let control = UIPageControl()
        control.numberOfPages = HeroPage.allCases.count
        control.pageIndicatorTintColor = UIColor(named: "ReservoirTextSecondary")?.withAlphaComponent(0.4)
        control.currentPageIndicatorTintColor = UIColor(named: "ReservoirTextPrimary")
        control.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        control.accessibilityLabel = "Page"
        return control
    }

    func updateUIView(_ control: UIPageControl, context: Context) {
        context.coordinator.page = $page
        control.currentPage = page.index
    }

    func makeCoordinator() -> Coordinator { Coordinator(page: $page) }

    final class Coordinator: NSObject {
        var page: Binding<HeroPage>
        init(page: Binding<HeroPage>) { self.page = page }

        @objc func changed(_ control: UIPageControl) {
            page.wrappedValue = HeroPage.allCases[control.currentPage]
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
