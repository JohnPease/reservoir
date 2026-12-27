import SwiftUI
import XCTest
@testable import Reservoir

/// Draws every card in light and dark at 3x and keeps the pictures as attachments, so the cards can be
/// compared with the mockup by eye. Also checks each draws something of the right size.
@available(iOS 27.0, *)
@MainActor
final class AnswerCardRenderTests: XCTestCase {
    func test_everyCardRendersInLightAndDark() throws {
        for sample in AnswerCardSamples.all {
            for dark in [false, true] {
                let image = CardHost.image(sample, dark: dark)
                XCTAssertGreaterThan(image.size.height, 60, sample.name)
                let attachment = XCTAttachment(image: image)
                attachment.name = "\(sample.name)-\(dark ? "dark" : "light")"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    func test_largerTextRendersToo() throws {
        for sample in [AnswerCardSamples.breakdown(scope: "Chase Freedom"), AnswerCardSamples.purchases(),
                       AnswerCardSamples.comparison(), AnswerCardSamples.comparisonLargeAmounts,
                       AnswerCardSamples.trend([150, 80, 0, 410, 310, 220], scope: "Amazon", tag: "6"),
                       AnswerCardSamples.trend([1820, 1904, 2010, 1788, 2105, 2230, 2011, 1950, 2380, 2290, 2905, 2184], tag: "12")] {
            let image = CardHost.image(sample, dark: false, size: .xLarge)
            XCTAssertGreaterThan(image.size.height, 60, sample.name)
            XCTAssertLessThanOrEqual(CardHost.height(sample, size: .xLarge), AnswerCardView.heightGuide, sample.name)
            let attachment = XCTAttachment(image: image)
            attachment.name = "\(sample.name)-xlarge"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func test_everyCardWithItsButtonsFitsInSirisHeightGuide() {
        for sample in AnswerCardSamples.all {
            for size in [DynamicTypeSize.large, .xLarge, .xxLarge, .accessibility3] {
                let height = CardHost.height(sample, size: size)
                XCTAssertLessThanOrEqual(height, AnswerCardView.heightGuide, "\(sample.name) at \(size)")
            }
        }
    }
}
