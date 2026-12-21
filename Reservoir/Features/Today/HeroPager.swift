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
///
/// The pager is as tall as the two pages blended by how far the swipe has gone (`PagerLayout.height`),
/// so it grows or shrinks with the finger instead of jumping when `page` flips halfway. That
/// progress (0 today, 1 month) is also handed to the caller through `progress`, so a view under
/// the pager can crossfade with the swipe.
struct HeroPager<TodayPage: View, MonthPage: View>: View {
    @Binding var page: HeroPage
    var progress: Binding<Double>?
    @ViewBuilder let today: () -> TodayPage
    @ViewBuilder let month: () -> MonthPage

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var swipeProgress = 0.0

    var body: some View {
        VStack(spacing: 4) {
            ScrollView(.horizontal) {
                PagerLayout(progress: swipeProgress) {
                    today()
                        .containerRelativeFrame(.horizontal)
                        .environment(\.waterIsActive, page == .today)
                        .id(HeroPage.today)
                        .accessibilityHidden(page != .today)
                    month()
                        .containerRelativeFrame(.horizontal)
                        .environment(\.waterIsActive, page == .month)
                        // Inside `.id`: wrapped outside it, the scroll position stops following the swipe.
                        .modifier(SwipeProgressReader(space: Self.scrollSpace) { newValue in
                            swipeProgress = newValue
                            progress?.wrappedValue = newValue
                        })
                        .id(HeroPage.month)
                        .accessibilityHidden(page != .month)
                }
                .scrollTargetLayout()
            }
            .coordinateSpace(name: Self.scrollSpace)
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: Binding<HeroPage?>(get: { page }, set: { if let new = $0 { page = new } }))
            dots
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.heroPager")
    }

    private static var scrollSpace: String { "heroPager.scroll" }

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

/// Reports how far the page it is on has come into view, from its offset in the scroll view's space.
/// Its own non-generic type so the geometry closures don't capture `HeroPager`'s page types.
private struct SwipeProgressReader: ViewModifier {
    let space: String
    let onChange: (Double) -> Void

    func body(content: Content) -> some View {
        content.onGeometryChange(for: Double.self) { proxy in
            PagerLayout.progress(minX: proxy.frame(in: .named(space)).minX, pageWidth: proxy.size.width)
        } action: { onChange($0) }
    }
}

/// Lays the pages side by side from the top, as tall as the pages blended by the swipe's progress.
/// A long month page (a row per day in the tank) then leaves no dead space under the short daily
/// one, the daily page is never pushed around by the month page's height, and the height eases
/// between the two while the finger is down.
struct PagerLayout: Layout {
    /// 0 is the today page, 1 the month page.
    var progress: Double

    /// How far the month page has come in: 0 while it sits one page to the right, 1 once it is in view.
    static func progress(minX: CGFloat, pageWidth: CGFloat) -> Double {
        guard pageWidth > 0 else { return 0 }
        return min(max(1 - Double(minX / pageWidth), 0), 1)
    }

    /// The pager's height between the two pages' heights; `progress` outside 0...1 is clamped.
    static func height(today: CGFloat, month: CGFloat, progress: Double) -> CGFloat {
        let t = CGFloat(min(max(progress, 0), 1))
        return today + (month - today) * t
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        guard sizes.count == 2 else { return .zero }
        return CGSize(
            width: sizes.reduce(0) { $0 + $1.width },
            height: Self.height(today: sizes[0].height, month: sizes[1].height, progress: progress)
        )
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
