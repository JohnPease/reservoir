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
                       AnswerCardSamples.comparison(), AnswerCardSamples.comparisonLargeAmounts] {
            let attachment = XCTAttachment(image: CardHost.image(sample, dark: false, size: .xLarge))
            attachment.name = "\(sample.name)-xlarge"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func test_everyCardWithItsButtonsFitsInSirisHeightGuide() {
        for sample in AnswerCardSamples.all {
            for size in [DynamicTypeSize.large, .xLarge, .xxLarge, .accessibility3] {
                let height = CardHost.height(sample, size: size)
                print("HEIGHT \(sample.name) \(size): \(Int(height.rounded(.up)))")
                XCTAssertLessThanOrEqual(height, AnswerCardView.heightGuide, "\(sample.name) at \(size)")
            }
        }
    }
}
