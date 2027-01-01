import SwiftUI
import XCTest
@testable import Reservoir

/// The mockup's made-up figures as cards and buttons, for the render and height tests.
@available(iOS 27.0, *)
enum AnswerCardSamples {
    static let byCategory = AnswerContext.Offer(followUp: .byCategory, label: "By category", accessibilityLabel: "By category")
    static let versus = AnswerContext.Offer(followUp: .versusMonthBefore, label: "vs November", accessibilityLabel: "Compare with November")
    static let biggest = AnswerContext.Offer(followUp: .biggest, label: "Biggest", accessibilityLabel: "Biggest purchases")

    /// "" without a scope, "-scoped" with a short one, "-longscope" with one that has to truncate.
    static func tag(_ scope: String?) -> String {
        guard let scope else { return "" }
        return scope.count > 40 ? "-longscope" : "-scoped"
    }

    static func actions(_ offers: [AnswerContext.Offer]) -> AnswerCardActions {
        AnswerCardActions(answerID: "sample", offers: offers)
    }

    struct Sample {
        var name: String
        var card: AnswerCard
        var actions: AnswerCardActions
    }

    static func total(scope: String? = nil) -> Sample {
        Sample(name: "total" + tag(scope), card: AnswerCard(title: "December so far", visual: .total(.init(
            title: "December so far", scope: scope, big: "$2,184", sub: "63 purchases by day 25 of 31",
            bar: .init(fill: 2184 / 2905, tick: 2371 / 2905, trackWidth: 1, leftText: "$187 less than Nov 25", rightText: "Nov $2,905")
        ))), actions: actions([byCategory, versus]))
    }

    static func breakdown(scope: String? = nil, longNames: Bool = false) -> Sample {
        let names = longNames
            ? ["Food and drink at a very long name indeed", "General merchandise and everything else", "Rent and utilities, mortgage and insurance", "Transportation"]
            : ["Food and drink", "General merchandise", "Rent and utilities", "Transportation"]
        let groups = zip(names, [612, 498, 431, 246]).map { AnswerVisual.Breakdown.Entry(name: $0, amount: Decimal($1)) }
            + [.init(name: "Entertainment", amount: 220), .init(name: "Personal care", amount: 177)]
        return Sample(name: "breakdown" + (longNames ? "-long" : "") + tag(scope), card: AnswerCard(title: "December so far", visual: .breakdown(.init(
            title: "December so far", scope: scope, totalText: "$2,184", groups: groups, everythingElse: nil, total: 2184
        ))), actions: actions([versus, biggest]))
    }

    static func comparison(scope: String? = nil, longNames: Bool = false) -> Sample {
        let names = longNames
            ? ["General merchandise and household goods", "Food and drink at restaurants and cafes", "Transportation, fuel and parking"]
            : ["General merchandise", "Food and drink", "Transportation"]
        return Sample(name: "comparison" + (longNames ? "-long" : "") + tag(scope), card: AnswerCard(title: "x", visual: .comparison(.init(
            title: "December 1\u{2013}25 vs November 1\u{2013}25", scope: scope, headline: "$187 less", percent: "down 8%",
            current: .init(name: "December", amountText: "$2,184", fraction: 2184 / 2371),
            previous: .init(name: "November", amountText: "$2,371", fraction: 1),
            movers: [
                .init(name: names[0], changeText: "\u{2212}$204", fraction: 1, isUp: false),
                .init(name: names[1], changeText: "+$72", fraction: 72 / 204, isUp: true),
                .init(name: names[2], changeText: "+$27", fraction: 27 / 204, isUp: true),
            ]
        ))), actions: actions([byCategory]))
    }

    /// Four- and five-figure changes, which need a wider amount column.
    static var comparisonLargeAmounts: Sample {
        Sample(name: "comparison-large", card: AnswerCard(title: "x", visual: .comparison(.init(
            title: "December 1\u{2013}25 vs November 1\u{2013}25", scope: nil, headline: "$11,466 more", percent: "up 84%",
            current: .init(name: "December", amountText: "$25,116", fraction: 1),
            previous: .init(name: "November", amountText: "$13,650", fraction: 13650 / 25116),
            movers: [
                .init(name: "Home improvement", changeText: "+$12,480", fraction: 1, isUp: true),
                .init(name: "General merchandise", changeText: "\u{2212}$1,204", fraction: 1204 / 12480, isUp: false),
                .init(name: "Food and drink", changeText: "+$190", fraction: 190 / 12480, isUp: true),
            ]
        ))), actions: actions([byCategory]))
    }

    static func budget(over: Bool) -> Sample {
        let visual = over
            ? AnswerVisual.Budget(
                title: "December budget, day 25 of 31", big: "$142", isOver: true, sub: "over $3,000", paceText: nil,
                bottom: "You've spent $3,142 of your $3,000 budget.", fill: 0, paceFill: nil
            )
            : AnswerVisual.Budget(
                title: "December budget, day 25 of 31", big: "$816", isOver: false, sub: "left of $3,000",
                paceText: "About $235 under pace", bottom: "At this pace you'll finish about $236 under budget.",
                fill: 816 / 3000, paceFill: 581 / 3000
            )
        return Sample(name: over ? "budget-over" : "budget", card: AnswerCard(title: "x", visual: .budget(visual)), actions: actions([byCategory]))
    }

    static func purchases(scope: String? = nil, longNames: Bool = false) -> Sample {
        var lines: [AnswerVisual.Purchases.Line] = [
            .init(merchant: "Harbor Power & Light", dateText: "Dec 3", amountText: "$186.40", isPending: false),
            .init(merchant: "Northside Market", dateText: "Dec 19", amountText: "$142.18", isPending: false),
            .init(merchant: "Juniper Outfitters", dateText: "Dec 12", amountText: "$128.00", isPending: false),
            .init(merchant: "Fable Bistro", dateText: "Dec 24", amountText: "$96.75", isPending: true),
            .init(merchant: "Corner Fuel", dateText: "Dec 22", amountText: "$58.32", isPending: false),
        ]
        if longNames {
            lines = lines.map { var line = $0; line.merchant += " and Sons Hardware, Lumber and Garden Supply"; return line }
        }
        return Sample(name: "purchases" + (longNames ? "-long" : "") + tag(scope), card: AnswerCard(title: "x", visual: .purchases(.init(
            title: "Biggest purchases, December so far", scope: scope, lines: lines, matchedCount: 63, matchedTotal: 2184
        ))), actions: actions([byCategory]))
    }

    /// `amounts` oldest first; the last bar is the month in progress. `soFarFrom` marks earlier bars as partial too.
    static func trend(
        _ amounts: [Decimal], scope: String? = nil, headline: String = "Up $160", sub: String = "July to November. $1,170 in 6 months",
        partialFirst: Bool = false, tag: String
    ) -> Sample {
        let names = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        let largest = amounts.max() ?? 1
        let bars = amounts.enumerated().map { index, amount -> AnswerVisual.Trend.Bar in
            let month = names[(12 - amounts.count % 12 + index) % 12]
            let isLast = index == amounts.count - 1
            return .init(
                label: String(month.prefix(3)), name: isLast ? month + " so far" : month,
                amountText: AnswerTemplates.whole(amount), fraction: AnswerVisual.fraction(amount, of: largest),
                isSoFar: isLast || (partialFirst && index == 0), isHighest: amount == largest
            )
        }
        return Sample(name: "trend-" + tag + AnswerCardSamples.tag(scope), card: AnswerCard(title: "x", visual: .trend(.init(
            title: "Last \(amounts.count) months", scope: scope, headline: headline, sub: sub, bars: bars
        ))), actions: actions(scope == nil ? [byCategory, biggest] : [biggest]))
    }

    static var nothingFound: Sample {
        Sample(name: "nothing-found", card: AnswerCard(title: "December so far"), actions: actions([]))
    }

    static var plainRows: Sample {
        Sample(name: "plain", card: AnswerCard(
            title: "This month so far", rows: [.init(label: "Spent toward your budget", amountText: "$2,184")]
        ), actions: actions([]))
    }

    static var all: [Sample] {
        let longScope = "Harbor Power and Light, Northside Market and 3 more, Fixed spending, Pending, Added by hand, $20 to $50"
        return [total(), total(scope: "Whole Foods"), total(scope: longScope), breakdown(), breakdown(scope: "Chase Freedom, Pending"),
                breakdown(scope: longScope, longNames: true), breakdown(longNames: true),
                comparison(), comparison(scope: "Food and drink, Chase Freedom"), comparison(scope: longScope, longNames: true),
                comparisonLargeAmounts,
                budget(over: false), budget(over: true),
                purchases(), purchases(scope: "2 Chase accounts, Over $50"), purchases(scope: longScope, longNames: true),
                trend([150, 80, 0, 410, 310, 220], scope: "Amazon", tag: "6"),
                trend([1820, 1904, 2010, 1788, 2105, 2230, 2011, 1950, 2380, 2290, 2905, 2184], headline: "Up $1,085", sub: "January to November. $25,577 in 12 months", tag: "12"),
                trend((0..<24).map { Decimal(1500 + (($0 * 7919) % 900)) }, headline: "Up $518", sub: "January 2025 to November. $48,144 in 24 months", tag: "24"),
                trend([90, 220], headline: "$310", sub: "in total", partialFirst: true, tag: "2"),
                nothingFound, plainRows]
    }
}

/// Hosts a card at the width Siri gives it and measures or draws it.
@available(iOS 27.0, *)
@MainActor
enum CardHost {
    static let width: CGFloat = 357

    static func controller(_ sample: AnswerCardSamples.Sample, size: DynamicTypeSize, withButtons: Bool = true) -> UIHostingController<AnyView> {
        let view = AnyView(
            AnswerCardView(card: sample.card, actions: withButtons ? sample.actions : nil)
                .environment(\.dynamicTypeSize, size)
        )
        return UIHostingController(rootView: view)
    }

    static func height(_ sample: AnswerCardSamples.Sample, size: DynamicTypeSize, withButtons: Bool = true) -> CGFloat {
        let host = controller(sample, size: size, withButtons: withButtons)
        return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    static func image(_ sample: AnswerCardSamples.Sample, dark: Bool, size: DynamicTypeSize = .large) -> UIImage {
        let host = controller(sample, size: size)
        let height = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let margin: CGFloat = 16
        let frame = CGRect(x: 0, y: 0, width: width + margin * 2, height: height + margin * 2)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: frame)
        window.frame = frame
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        let root = UIViewController()
        root.view.backgroundColor = UIColor(named: "ReservoirBackground")
        window.rootViewController = root
        root.addChild(host)
        root.view.addSubview(host.view)
        host.didMove(toParent: root)
        host.safeAreaRegions = []
        host.view.frame = CGRect(x: margin, y: margin, width: width, height: height)
        host.view.layer.cornerRadius = 26
        host.view.clipsToBounds = true
        window.isHidden = false
        window.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        return UIGraphicsImageRenderer(size: frame.size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }
}
