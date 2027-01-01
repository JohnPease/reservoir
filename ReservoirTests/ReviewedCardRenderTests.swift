import FoundationModels
import SwiftUI
import XCTest
@testable import Reservoir

/// The cards the review changed, drawn from real answers (not made-up figures): a year as a trend, a
/// total since a day, purchases over an amount, and "about the same". Each is kept as a picture in
/// light and dark, at standard and at the largest text, and has to stay inside Siri's 340 pt guide.
@available(iOS 27.0, *)
@MainActor
final class ReviewedCardRenderTests: XCTestCase {
    override func setUpWithError() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("needs the iOS 27 FoundationModels API") }
    }

    private typealias Spec = QuerySpec

    private func sample(_ name: String, _ spec: Spec, _ question: String, in dataset: SpendingDataset = ReviewedData.dataset()) throws -> AnswerCardSamples.Sample {
        let answer = SpokenQuestion.trace(spec, question, in: dataset).answer
        guard answer.card.visual != nil else { throw UnexpectedShape("\(question) has no card: \(answer.spoken)") }
        return AnswerCardSamples.Sample(
            name: name, card: answer.card, actions: AnswerCardSamples.actions(answer.context?.offers ?? [])
        )
    }

    private func samples() throws -> [AnswerCardSamples.Sample] {
        let same = Support.dataset([
            Support.row(10, 20, 1, "Seed"), Support.row(11, 3, Decimal(string: "400.40")!, "A"), Support.row(12, 3, Decimal(string: "400.20")!, "A"),
        ])
        return [
            try sample("reviewed-trend-this-year", Spec(intent: "breakdown", groupBy: ["month"]), "Which month this year did I spend the most?"),
            try sample("reviewed-trend-2025", Spec(intent: "breakdown", groupBy: ["month"]), "Show my spending month by month in 2025"),
            try sample("reviewed-total-since", Spec(intent: "total"), "How much have I spent since December 3rd?"),
            try sample("reviewed-total-year", Spec(intent: "total"), "How much did I spend in 2025?"),
            try sample("reviewed-purchases-over-500", Spec(intent: "transactions", period: .init(kind: "thisMonth"), minAmount: 500), "Show my purchases over $500 this month"),
            try sample("reviewed-comparison-same", Spec(intent: "compare", period: .init(kind: "thisMonth")), "Is this month more than last month?", in: same),
            try sample("reviewed-total-same", Spec(intent: "total", period: .init(kind: "thisMonth")), "How much did I spend this month?", in: same),
        ]
    }

    private typealias Support = SpendingTestSupport

    func test_theChangedCardsRenderInLightAndDarkAtStandardAndLargestText() throws {
        for sample in try samples() {
            for (size, label) in [(DynamicTypeSize.large, "standard"), (.accessibility3, "largest")] {
                for dark in [false, true] {
                    let image = CardHost.image(sample, dark: dark, size: size)
                    XCTAssertGreaterThan(image.size.height, 60, sample.name)
                    let attachment = XCTAttachment(image: image)
                    attachment.name = "\(sample.name)-\(label)-\(dark ? "dark" : "light")"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
            }
        }
    }

    func test_theChangedCardsStayInsideSirisHeightGuide() throws {
        for sample in try samples() {
            for size in [DynamicTypeSize.large, .xLarge, .xxLarge, .accessibility3] {
                XCTAssertLessThanOrEqual(CardHost.height(sample, size: size), AnswerCardView.heightGuide, "\(sample.name) at \(size)")
            }
        }
    }

    func test_theChangedCardsSayWhatTheyShow() throws {
        let all = try samples()
        func visual(_ name: String) throws -> AnswerVisual {
            let card = try XCTUnwrap(all.first { $0.name == name }).card
            return try XCTUnwrap(card.visual)
        }
        guard case .trend(let year) = try visual("reviewed-trend-2025") else { return XCTFail() }
        XCTAssertEqual(year.title, "2025")
        XCTAssertEqual(year.bars.count, 12)
        XCTAssertEqual(year.sub, "Jan 2025 to Dec 2025. $14,605 in 12 months")
        guard case .trend(let current) = try visual("reviewed-trend-this-year") else { return XCTFail() }
        XCTAssertEqual(current.title, "This year so far")
        XCTAssertEqual(current.caption, "Lighter bar: month in progress")
        guard case .total(let since) = try visual("reviewed-total-since") else { return XCTFail() }
        XCTAssertEqual(since.title, "Since December 3")
        XCTAssertEqual(since.big, "$984")
        XCTAssertNil(since.bar)
        guard case .purchases(let over) = try visual("reviewed-purchases-over-500") else { return XCTFail() }
        XCTAssertEqual(over.scope, "Over $500")
        XCTAssertEqual(over.matchedCount, 2)
        guard case .comparison(let same) = try visual("reviewed-comparison-same") else { return XCTFail() }
        XCTAssertEqual(same.headline, "About the same")
        XCTAssertNil(same.percent)
        guard case .total(let bar) = try visual("reviewed-total-same") else { return XCTFail() }
        XCTAssertEqual(bar.bar?.leftText, "About the same as Nov 15")
    }
}
