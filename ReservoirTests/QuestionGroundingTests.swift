import XCTest
@testable import Reservoir

final class QuestionGroundingTests: XCTestCase {
    private typealias G = QuestionGrounding
    private let utc = SpendingTestSupport.utc

    private func day(_ question: String) -> String {
        G.explicitDay(in: question, calendar: utc).map { "\($0.month)/\($0.day)" } ?? "nil"
    }

    func test_fixedVariableWords() {
        for text in ["my bills", "Fixed costs", "recurring charges", "Subscriptions?", "everyday spending", "variable stuff",
                     "discretionary", "day-to-day spend", "Day to day"] {
            XCTAssertTrue(G.mentionsFixedVariable(text), text)
        }
        for text in ["How much yesterday?", "billboard", "Am I on track?", "fix it"] {
            XCTAssertFalse(G.mentionsFixedVariable(text), text)
        }
    }

    func test_numbersPendingAndManualWords() {
        XCTAssertTrue(G.mentionsNumber("over $50"))
        XCTAssertFalse(G.mentionsNumber("over fifty"))
        XCTAssertTrue(G.mentionsPending("any Pending charges"))
        XCTAssertFalse(G.mentionsPending("charges"))
        for text in ["manual entries", "added by hand", "things I added myself", "cash purchases"] {
            XCTAssertTrue(G.mentionsManual(text), text)
        }
        XCTAssertFalse(G.mentionsManual("handbag purchases"))
    }

    func test_explicitDatesGiveMonthAndDay() {
        XCTAssertEqual(day("What did I spend on December 3rd?"), "12/3")
        XCTAssertEqual(day("How much on the 3rd of December?"), "12/3")
        XCTAssertEqual(day("spending on 12/3"), "12/3")
        XCTAssertEqual(day("on Apr 9, 2026"), "4/9")
        XCTAssertEqual(day("the 9th of April please"), "4/9")
        XCTAssertEqual(day("spent on March 14"), "3/14")
    }

    func test_nothingButAMonthAndDayIsADate() {
        for text in ["last month", "How much on Tuesday?", "in December", "3 coffees", "yesterday", "December 2026",
                     "this week", "over the last 30 days", "at 5pm tomorrow"] {
            XCTAssertEqual(day(text), "nil", text)
        }
    }

    func test_dayPatternDimensionFromWords() {
        XCTAssertEqual(G.dayPatternDimension("first or second half"), .monthHalf)
        XCTAssertEqual(G.dayPatternDimension("which week of the month"), .weekOfMonth)
        XCTAssertEqual(G.dayPatternDimension("which days of the month"), .dayOfMonth)
        XCTAssertEqual(G.dayPatternDimension("day of the week"), .weekday)
        XCTAssertEqual(G.dayPatternDimension("something else"), .weekday)
    }

    func test_monthAndDayFromTextRejectsAmbiguousOrOutOfRange() {
        XCTAssertNil(G.monthAndDay(inText: "13/40"))
        XCTAssertNil(G.monthAndDay(inText: "May 3 and 4"))
        XCTAssertNil(G.monthAndDay(inText: "3rd"))
        XCTAssertEqual(G.monthAndDay(inText: "may 5th")?.month, 5)
    }
}
