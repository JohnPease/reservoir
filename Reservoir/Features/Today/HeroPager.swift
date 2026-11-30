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
    /// Each page's own height. The pager is as tall as the page showing, so a long month page
    /// (a row per day in the tank) leaves no dead space under the short daily one.
    @State private var heights: [HeroPage: CGFloat] = [:]

    var body: some View {
        VStack(spacing: 4) {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 0) {
                    today()
                        .containerRelativeFrame(.horizontal)
                        .measuredHeight(for: .today)
                        .id(HeroPage.today)
                        .accessibilityHidden(page != .today)
                    month()
                        .containerRelativeFrame(.horizontal)
                        .measuredHeight(for: .month)
                        .id(HeroPage.month)
                        .accessibilityHidden(page != .month)
                }
                .scrollTargetLayout()
            }
            .frame(height: heights[page])
            .onPreferenceChange(HeroPageHeightKey.self) { heights = $0 }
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
                        .frame(width: 44, height: 44)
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

private struct HeroPageHeightKey: PreferenceKey {
    static let defaultValue: [HeroPage: CGFloat] = [:]
    static func reduce(value: inout [HeroPage: CGFloat], nextValue: () -> [HeroPage: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

private extension View {
    func measuredHeight(for page: HeroPage) -> some View {
        // Ideal height, so a page is never squeezed by the frame this measurement sets.
        fixedSize(horizontal: false, vertical: true).background(GeometryReader { proxy in
            Color.clear.preference(key: HeroPageHeightKey.self, value: [page: proxy.size.height])
        })
    }
}
