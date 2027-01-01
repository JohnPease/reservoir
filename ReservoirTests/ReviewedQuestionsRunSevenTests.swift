import FoundationModels
import XCTest
@testable import Reservoir

/// Fixes from harness run 7 (January 1, 2027): "this December" in January, a year cut by the 24-month window, and a
/// name found only inside a category's or an account's name.
@available(iOS 27.0, *)
final class ReviewedQuestionsRunSevenTests: XCTestCase {
    private typealias Spec = QuerySpec
    private typealias Period = QuerySpec.PeriodSpec
    private typealias Support = SpendingTestSupport

    override func setUpWithError() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("needs the iOS 27 FoundationModels API") }
    }

    private let newYearsDay = ReviewedData.dataset(now: (2027, 1, 1))
    private let christmasWeek = ReviewedData.dataset(now: (2026, 12, 25))
    private let notYet = "I can't answer that kind of question yet."

    private func spoken(_ spec: Spec, _ question: String, in dataset: SpendingDataset) -> String {
        SpokenQuestion.spoken(spec, question, in: dataset)
    }

    private func raw(_ spec: Spec, _ question: String, in dataset: SpendingDataset) -> RawQuery? {
        SpokenQuestion.trace(spec, question, in: dataset).raw
    }

    private func month(_ month: Int, _ year: Int?) -> RawQuery.Period { RawQuery.Period(.namedMonth, month: month, year: year) }

    // MARK: 1. "This December" in January

    func test_thisDecemberInJanuaryIsTheDecemberJustGone() {
        let compare = Spec(intent: "compare", period: Period(kind: "thisMonth"), categoryText: "groceries")
        for question in ["Did I spend more on groceries this December than last?", "Did I spend more on groceries this December than last December?"] {
            let form = raw(compare, question, in: newYearsDay)
            XCTAssertEqual(form?.period, month(12, 2026), question)
            XCTAssertEqual(form?.comparePeriod, month(12, 2025), question)
            XCTAssertNil(form?.refusal, question)
            XCTAssertEqual(spoken(compare, question, in: newYearsDay), notYet, "not a future period, and never compared with November: \(question)")
        }
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: Period(kind: "thisMonth")), "How much did I spend this December?", in: newYearsDay),
            "You spent $1,984 in total in December 2026."
        )
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: Period(kind: "namedMonth", month: 10)), "How much did I spend this October?", in: newYearsDay),
            "You spent $1,210 in total in October 2026."
        )
        XCTAssertEqual(
            spoken(Spec(intent: "total"), "How much did I spend last December?", in: newYearsDay), "You spent $1,984 in total in December 2026."
        )
    }

    func test_decemberThisYearInJanuaryStillMeansThisYearsAndIsRefused() {
        for form in [Spec(intent: "total", period: Period(kind: "thisMonth")), Spec(intent: "total")] {
            XCTAssertEqual(spoken(form, "How much did I spend in December this year?", in: newYearsDay), "I can't look ahead. Ask about today or earlier.")
        }
        XCTAssertEqual(
            raw(Spec(intent: "compare", period: Period(kind: "thisMonth")), "Did I spend more in December this year than last year?", in: newYearsDay)?.period,
            month(12, 2027)
        )
    }

    func test_thisDecemberComparedWithNovemberInJanuary() {
        let form = raw(Spec(intent: "compare", period: Period(kind: "thisMonth")), "Compare this December with November", in: newYearsDay)
        XCTAssertEqual(form?.period, month(12, 2026))
        let trace = SpokenQuestion.trace(Spec(intent: "compare", period: Period(kind: "thisMonth")), "Compare this December with November", in: newYearsDay)
        guard case .valid(let request) = trace.validation else { return XCTFail("\(String(describing: trace.validation))") }
        XCTAssertEqual(request.period.start, Support.utc.date(from: DateComponents(year: 2026, month: 12, day: 1)))
        XCTAssertEqual(request.comparePeriod?.start, Support.utc.date(from: DateComponents(year: 2026, month: 11, day: 1)), "November 2026")
    }

    func test_nothingMovedOnDecember25() {
        let compare = Spec(intent: "compare", period: Period(kind: "thisMonth"), categoryText: "groceries")
        for question in ["Did I spend more on groceries this December than last?", "Did I spend more on groceries this December than last December?"] {
            let form = raw(compare, question, in: christmasWeek)
            XCTAssertEqual(form?.period, month(12, 2026), question)
            XCTAssertEqual(form?.comparePeriod, month(12, 2025), question)
        }
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: Period(kind: "thisMonth")), "How much did I spend this December?", in: christmasWeek),
            "You spent $1,984 in total so far this month."
        )
        XCTAssertEqual(raw(Spec(intent: "total"), "How much did I spend in October this year?", in: christmasWeek)?.period, month(10, 2026))
        XCTAssertEqual(raw(Spec(intent: "total"), "How much did I spend last October?", in: christmasWeek)?.period, month(10, 2026))
        XCTAssertEqual(raw(Spec(intent: "total"), "How much did I spend last December?", in: christmasWeek)?.period, month(12, 2025))
        XCTAssertEqual(raw(Spec(intent: "total"), "How much did I spend this October?", in: christmasWeek)?.period, month(10, 2026))
        XCTAssertEqual(raw(Spec(intent: "total"), "How much did I spend this January?", in: christmasWeek)?.period, month(1, 2026))
    }

    func test_thisAndLastOfTheSameMonthAreAYearApartInEveryMonth() {
        for now in [(2027, 1, 1), (2026, 12, 25), (2026, 3, 20)] {
            let data = ReviewedData.dataset(now: now)
            let month = now.1
            let form = raw(Spec(intent: "compare"), "Did I spend more this December than last December?", in: data)
            let first = form?.period?.year
            XCTAssertEqual(form?.comparePeriod?.year, first.map { $0 - 1 }, "\(now)")
            XCTAssertEqual(first, 12 <= month ? now.0 : now.0 - 1, "\(now)")
        }
    }

    // MARK: 2. A year cut by the window

    func test_aYearCutByTheWindowSaysWhereItStarts() {
        // On January 1, 2027 the window starts on February 1, 2025.
        XCTAssertEqual(
            spoken(Spec(intent: "total"), "What did I spend in 2025?", in: newYearsDay),
            "You spent $13,404 in total in 2025. This counts from February 2025, as far back as I can look."
        )
        // A month of 2025 inside the window has no note; so does 2025 when the window still holds all of it.
        XCTAssertEqual(spoken(Spec(intent: "total"), "What did I spend in March 2025?", in: newYearsDay), "You spent $1,203 in total in March 2025.")
        XCTAssertEqual(spoken(Spec(intent: "total"), "What did I spend in 2025?", in: christmasWeek), "You spent $14,605 in total in 2025.")
        // A range asked for by its length still says it was kept to 24 months.
        XCTAssertTrue(spoken(Spec(intent: "total"), "How much did I spend in the last 36 months?", in: newYearsDay).hasSuffix("I can only look back 24 months."))
        // The true start of the data wins over the window.
        let late = SpendingDataset(
            rows: [Support.row(3, 10, 100, "Late Co", year: 2025), Support.row(12, 3, 50, "Late Co", year: 2026)], accounts: [], budget: nil,
            now: ReviewedData.dataset(now: (2027, 1, 1)).now, calendar: Support.utc
        )
        XCTAssertEqual(
            spoken(Spec(intent: "total"), "What did I spend in 2025?", in: late), "You spent $100 in total in 2025. Your data starts on Mar 10."
        )
    }

    // MARK: 3. A name found only inside a category's or an account's name

    private var hardware: SpendingDataset {
        let rows = SpendingTestSupport.sampleRows + [
            Support.row(12, 5, 40, "Lowes", category: "HOME_IMPROVEMENT", detailed: "HOME_IMPROVEMENT_HARDWARE"),
            Support.row(12, 6, 60, "Tony's Trattoria", detailed: "FOOD_AND_DRINK_RESTAURANT"),
        ]
        return Support.dataset(rows, accounts: [SpendingDataset.Account(id: "acct1", name: "Freedom", institutionName: "Chase")])
    }

    func test_aStoreWithACategorysWordInItSaysItWasNotFound() {
        let month = Period(kind: "thisMonth")
        for form in [Spec(intent: "total", period: month, merchantText: "Ace Hardware"), Spec(intent: "total", period: month, categoryText: "Ace Hardware"),
                     Spec(intent: "total", period: month)] {
            XCTAssertEqual(
                spoken(form, "How much did I spend at Ace Hardware this month?", in: hardware),
                "You spent $40 in total on Hardware so far this month. I didn't find Ace Hardware, so this is for Hardware."
            )
        }
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: month, categoryText: "Italian restaurants"), "How much did I spend on Italian restaurants this month?", in: hardware),
            "You spent $73 in total on Restaurant so far this month. I didn't find Italian restaurants, so this is for Restaurant."
        )
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: month), "How much did I spend at Zzyzx Yachts this month?", in: hardware),
            "I couldn't find a merchant called Zzyzx Yachts in your spending."
        )
    }

    func test_aNameThatOnlyDescribesTheKindOfThingGetsNoNote() {
        let month = Period(kind: "thisMonth")
        for (question, category) in [("How much did I spend on coffee shops this month?", "coffee shops"), ("How much did I spend on my hardware spending this month?", "hardware spending")] {
            let sentence = spoken(Spec(intent: "total", period: month, categoryText: category), question, in: hardware)
            XCTAssertFalse(sentence.contains("I didn't find"), "\(question): \(sentence)")
            XCTAssertTrue(sentence.hasPrefix("You spent"), sentence)
        }
        let list = spoken(Spec(intent: "total", period: month, categoryText: "gas and groceries"), "How much did I spend on gas and groceries this month?", in: hardware)
        XCTAssertTrue(list.hasPrefix("You spent $198 in total on "), list)
        XCTAssertFalse(list.contains("I didn't find"), list)
        let chase = spoken(Spec(intent: "total", period: month, accountText: "my Chase card"), "How much did I spend on my Chase card this month?", in: hardware)
        XCTAssertFalse(chase.contains("I didn't find"), chase)
        XCTAssertTrue(chase.contains("your Chase Freedom"), chase)
    }

    func test_anAccountFoundOnlyInsideTheAskedNameSaysSo() {
        let sentence = spoken(
            Spec(intent: "total", period: Period(kind: "thisMonth"), accountText: "Chase Sapphire Reserve"),
            "How much did I spend on my Chase Sapphire Reserve this month?", in: hardware
        )
        XCTAssertTrue(sentence.contains("I didn't find Chase Sapphire Reserve, so this is for Chase"), sentence)
    }

    func test_theNoteAlsoAppliesToAnOtherName() {
        let raw = RawQuery(intent: .total, merchantText: "Starbucks", otherNames: [RawQuery.OtherName("Ace Hardware")])
        guard case .valid(let request) = QueryValidator.validate(raw, in: hardware) else { return XCTFail() }
        XCTAssertTrue(request.clamps.contains(.nameBroadened(asked: "Ace Hardware", used: "Hardware")), "\(request.clamps)")
        let list = RawQuery(intent: .total, categoryText: "gas and groceries")
        guard case .valid(let plain) = QueryValidator.validate(list, in: hardware) else { return XCTFail() }
        XCTAssertFalse(plain.clamps.contains { if case .nameBroadened = $0 { true } else { false } })
    }

    func test_aNameWrittenAsOneWordWithTheFoundNameInItSaysItWasNotFound() {
        let month = Period(kind: "thisMonth")
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: month, merchantText: "HardwareWorld"), "How much did I spend at HardwareWorld this month?", in: hardware),
            "You spent $40 in total on Hardware so far this month. I didn't find HardwareWorld, so this is for Hardware."
        )
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: month, merchantText: "UberEats"), "How much did I spend at UberEats this month?", in: ReviewedData.dataset()),
            "You spent $18 in total at Uber so far this month. I didn't find UberEats, so this is for Uber."
        )
        let plural = spoken(Spec(intent: "total", period: month, categoryText: "restaurants"), "How much did I spend on restaurants this month?", in: hardware)
        XCTAssertFalse(plural.contains("I didn't find"), plural)
    }

    func test_aListSaysWhichOfItsPartsWasNotFound() {
        let raw = RawQuery(intent: .total, categoryText: "Ace Hardware and groceries")
        guard case .valid(let request) = QueryValidator.validate(raw, in: hardware) else { return XCTFail("refused") }
        XCTAssertTrue(request.clamps.contains(.nameBroadened(asked: "Ace Hardware", used: "Hardware")), "\(request.clamps)")
    }

    func test_aMerchantStillSaysItToo() {
        XCTAssertEqual(
            spoken(Spec(intent: "total", period: Period(kind: "thisMonth"), merchantText: "Uber Eats"), "How much did I spend at Uber Eats this month?", in: ReviewedData.dataset()),
            "You spent $18 in total at Uber so far this month. I didn't find Uber Eats, so this is for Uber."
        )
    }
}
