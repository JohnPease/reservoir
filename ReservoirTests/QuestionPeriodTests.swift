import XCTest
@testable import Reservoir

final class QuestionPeriodTests: XCTestCase {
    private typealias Support = SpendingTestSupport
    private typealias P = RawQuery.Period

    /// Tuesday, December 15, 2026.
    private let now = Support.now

    private func read(
        _ question: String, intent: RawQuery.Intent = .total, now: Date? = nil, calendar: Calendar = Support.utc
    ) -> QuestionPeriod.Reading {
        QuestionPeriod.read(question, intent: intent, now: now ?? self.now, calendar: calendar)
    }

    private func period(_ question: String, intent: RawQuery.Intent = .total, now: Date? = nil, file: StaticString = #filePath, line: UInt = #line) -> P? {
        guard case .period(let period, _) = read(question, intent: intent, now: now) else {
            XCTFail("expected a period for \(question): \(read(question, intent: intent, now: now))", file: file, line: line)
            return nil
        }
        return period
    }

    private func refusal(_ question: String, intent: RawQuery.Intent = .total) -> QueryRejection? {
        if case .refusal(let rejection) = read(question, intent: intent) { return rejection }
        return nil
    }

    // MARK: A month, a day or a year with a year

    func test_aMonthWithAYear() {
        for question in ["How much did I spend in October 2025?", "in October of 2025", "Oct 2025 spending", "What did I spend during October, 2025"] {
            XCTAssertEqual(period(question), P(.namedMonth, month: 10, year: 2025), question)
        }
        XCTAssertEqual(period("How much did I spend October last year?"), P(.namedMonth, month: 10, year: 2025))
        XCTAssertEqual(period("in October of last year"), P(.namedMonth, month: 10, year: 2025))
        XCTAssertEqual(period("in October this year"), P(.namedMonth, month: 10, year: 2026))
        XCTAssertEqual(period("How much did I spend in March 2025?"), P(.namedMonth, month: 3, year: 2025))
        XCTAssertEqual(period("spending in may 2025"), P(.namedMonth, month: 5, year: 2025), "a year after it makes may a month")
    }

    func test_lastMonthNameIsTheMostRecentOneThatIsOver() {
        XCTAssertEqual(period("How much did I spend last October?"), P(.namedMonth, month: 10, year: 2026))
        XCTAssertEqual(period("How much did I spend last December?"), P(.namedMonth, month: 12, year: 2025), "December is not over yet")
        XCTAssertEqual(period("last January"), P(.namedMonth, month: 1, year: 2026))
        let january = Support.date(2027, 1, 10)
        XCTAssertEqual(period("last December", now: january), P(.namedMonth, month: 12, year: 2026))
        XCTAssertEqual(period("last January", now: january), P(.namedMonth, month: 1, year: 2026), "January is the current month, so last year's")
    }

    func test_aDayWithAYear() {
        for question in ["December 3rd, 2025", "the 3rd of December 2025", "12/3/2025", "12/3/25", "December 3rd last year", "on Dec 3 2025"] {
            XCTAssertEqual(period("What did I spend on \(question)?"), P(.namedDay, month: 12, day: 3, year: 2025), question)
        }
        XCTAssertEqual(period("on Dec 3 this year"), P(.namedDay, month: 12, day: 3, year: 2026))
    }

    func test_aWholeYear() {
        for question in ["in 2025", "for 2025", "during 2025", "2025 spending", "What was my 2025 total"] {
            XCTAssertEqual(period("How much did I spend \(question)?"), P(.wholeYear, year: 2025), question)
        }
        for question in ["this year", "so far this year", "year to date"] {
            XCTAssertEqual(period("How much have I spent \(question)?"), P(.wholeYear, year: 2026), question)
        }
        XCTAssertEqual(period("How much did I spend last year?"), P(.wholeYear, year: 2025))
        XCTAssertEqual(period("What did I spend last year?", now: Support.date(2027, 1, 10)), P(.wholeYear, year: 2026))
    }

    func test_aYearIsNeverMoney() {
        for question in [
            "purchases over 2025", "How much did I spend over $2025?", "a $2025 charge", "2025 dollars at Target", "charges above 2025",
            "more than 2025 at Target", "How many 2025 dollar purchases", "under 2025",
        ] {
            XCTAssertEqual(read(question), .none, question)
        }
    }

    func test_theRollingYearIsLeftToTheMonthRangeRule() {
        for question in ["the past year", "in the last year", "over the past year", "How much have I spent the last year?"] {
            XCTAssertEqual(read(question), .none, question)
        }
        XCTAssertEqual(QuestionGrounding.lastNMonths("the past year"), 12)
        XCTAssertEqual(QuestionGrounding.lastNMonths("in the last year"), 12)
        XCTAssertEqual(QuestionGrounding.lastNMonths("the last 2 years"), 24)
        XCTAssertEqual(QuestionGrounding.lastNMonths("past two years"), 24)
        XCTAssertEqual(QuestionGrounding.lastNMonths("last 12 months"), 12)
        XCTAssertNil(QuestionGrounding.lastNMonths("last year"), "that is the calendar year just gone")
        XCTAssertNil(QuestionGrounding.lastNMonths("3 years ago"))
    }

    // MARK: Since

    func test_sinceADay() {
        XCTAssertEqual(period("How much since December 3rd?"), P(.sinceDay, month: 12, day: 3))
        XCTAssertEqual(period("How much since 12/3?"), P(.sinceDay, month: 12, day: 3))
        XCTAssertEqual(period("since the 3rd of December 2025"), P(.sinceDay, month: 12, day: 3, year: 2025))
        XCTAssertEqual(period("since December 3rd, 2025"), P(.sinceDay, month: 12, day: 3, year: 2025))
        XCTAssertEqual(period("since October"), P(.sinceDay, month: 10, day: 1))
        XCTAssertEqual(period("since October 2025"), P(.sinceDay, month: 10, day: 1, year: 2025))
        XCTAssertEqual(period("since last month"), P(.sinceDay, month: 11, day: 1, year: 2026))
        XCTAssertEqual(period("since last month", now: Support.date(2027, 1, 10)), P(.sinceDay, month: 12, day: 1, year: 2026))
        XCTAssertEqual(period("since Saturday"), P(.sinceWeekday, weekday: 7))
        XCTAssertEqual(period("since last Saturday"), P(.sinceWeekday, weekday: 7))
    }

    func test_sinceAnythingElseCannotBeRead() {
        for question in ["since my birthday", "since payday", "since yesterday", "since last week", "since 2025", "since I got paid", "since last year", "since"] {
            XCTAssertEqual(refusal("How much have I spent \(question)"), .unsupportedPeriod, question)
        }
        // "Since the 1st" and the like are the month so far, set here whatever the model wrote.
        for question in ["since the 1st", "since the first", "since the start of the month", "since this month", "since the beginning of the month"] {
            XCTAssertEqual(read("How much have I spent \(question)"), .period(P(.sinceMonthStart), compare: nil), question)
        }
    }

    func test_theWeekOfADay() {
        XCTAssertEqual(period("How much did I spend the week of December 7th?"), P(.weekOfDay, month: 12, day: 7))
        XCTAssertEqual(period("in the week of Dec 7 2025"), P(.weekOfDay, month: 12, day: 7, year: 2025))
        XCTAssertEqual(period("the week of 12/7"), P(.weekOfDay, month: 12, day: 7))
        XCTAssertEqual(period("the week of the 7th of December"), P(.weekOfDay, month: 12, day: 7))
    }

    // MARK: Comparisons

    func test_twoMonthsSharingOneTrailingYearBothGetIt() {
        guard case .period(let first, let second) = read("Compare October and November 2025", intent: .compare) else { return XCTFail() }
        XCTAssertEqual(first, P(.namedMonth, month: 10, year: 2025))
        XCTAssertEqual(second, P(.namedMonth, month: 11, year: 2025))
        guard case .period(let own, let ownSecond) = read("October 2024 versus November 2025", intent: .compare) else { return XCTFail() }
        XCTAssertEqual(own, P(.namedMonth, month: 10, year: 2024))
        XCTAssertEqual(ownSecond, P(.namedMonth, month: 11, year: 2025))
        XCTAssertEqual(read("Compare October with November", intent: .compare), .none, "no year, so the older rules decide")
    }

    func test_aMonthAgainstTheSameMonthAYearBefore() {
        for question in ["Did I spend more this December than last?", "December this year versus last year", "this December vs last December"] {
            guard case .period(let period, let compare) = read(question, intent: .compare) else { return XCTFail(question) }
            XCTAssertEqual(period, P(.namedMonth, month: 12, year: 2026), question)
            XCTAssertEqual(compare, P(.namedMonth, month: 12, year: 2025), question)
        }
        guard case .period(let period, let compare) = read("Compare this December with November", intent: .compare) else { return XCTFail() }
        XCTAssertEqual(period, P(.namedMonth, month: 12, year: 2026), "this December, and November with the year left to the resolver")
        XCTAssertEqual(compare, P(.namedMonth, month: 11))
    }

    func test_thisYearAgainstLastYear() {
        guard case .period(let period, let compare) = read("Compare this year to last year", intent: .compare) else { return XCTFail() }
        XCTAssertEqual(period, P(.wholeYear, year: 2026))
        XCTAssertEqual(compare, P(.wholeYear, year: 2025))
    }

    // MARK: Refusals

    func test_aStretchOfTimeThatCannotBeReadIsRefused() {
        let questions = [
            "before March", "after October", "until Friday", "till December 3rd", "through November", "by Friday", "before 2025", "after 2024",
            "between October and December", "between Tuesday and Thursday", "from October to December", "from Monday through Friday",
            "October to December", "Monday to Friday", "between 2023 and 2025", "from 2023 to 2025",
            "last quarter", "in Q3", "the first quarter", "this summer", "in the fall", "last winter", "during the spring", "over the summer",
            "this weekend", "on weekends", "at Christmas", "around Thanksgiving", "on Black Friday", "over New Year's", "for Halloween", "at Easter",
            "3 weeks ago", "2 days ago", "a year ago", "a couple of days ago", "two years ago", "the day before yesterday", "this time last year",
            "this time last month", "the first two weeks of December", "the first half of March", "the last week of November", "the end of December",
            "the beginning of January", "early December", "late November", "mid-December", "the start of March", "first 3 days of March",
        ]
        for question in questions {
            XCTAssertEqual(refusal("How much did I spend \(question)?"), .unsupportedPeriod, question)
        }
    }

    func test_aFuturePeriodIsRefusedAsFuture() {
        for question in ["tomorrow", "next week", "next month", "next year"] {
            XCTAssertEqual(refusal("How much will I spend \(question)?"), .futurePeriod, question)
        }
    }

    func test_severalPeriodsInOneQuestionAreRefusedUnlessItIsAComparison() {
        XCTAssertEqual(refusal("What did I spend in March and April 2025?"), .unsupportedPeriod)
        XCTAssertEqual(refusal("How much in October and November?"), .unsupportedPeriod)
        XCTAssertEqual(refusal("How much on December 3rd and December 5th?"), .unsupportedPeriod)
        XCTAssertEqual(refusal("How much in 2024 and 2025?"), .unsupportedPeriod)
        XCTAssertNil(refusal("Compare March and April 2025", intent: .compare))
        XCTAssertNil(refusal("Was November lower than October?", intent: .compare))
        XCTAssertNil(refusal("Compare October to November", intent: .compare))
        XCTAssertNil(refusal("from October to November did I spend more", intent: .compare))
        XCTAssertNil(refusal("Compare between October and November", intent: .compare))
    }

    func test_aPartOfAMonthIsAFineQuestionForADayPattern() {
        XCTAssertNil(refusal("Do I spend more in the first half of December?", intent: .dayPattern))
        XCTAssertNil(refusal("Do I spend more in the first or second half of the month?", intent: .dayPattern))
        XCTAssertNil(refusal("Do I spend more in the first or second half of the month?"), "no month is named, so it is a day pattern")
        XCTAssertNil(refusal("Is it heavier early or late in the month?"))
        XCTAssertNil(refusal("Is it heavier at the start or end of the month?"))
    }

    func test_ordinaryQuestionsAreNotRefused() {
        let questions = [
            "How much did I spend by category?", "Show my purchases by merchant", "Which month did I spend the most?",
            "How much on groceries before the month ended?", "How much did I spend through my Chase card?", "Did my spending fall last month?",
            "How much at Spring Garden?", "What did I buy from Monday?", "What did I spend on the 3rd?", "How much over the last 6 months?",
            "What was my total spending last month versus the month before?", "How much did I spend in the past year?", "spending after rent",
            "How much did I spend yesterday?", "How much on Tuesday?", "How much on December 3rd?", "How much in October?", "How much last Friday?",
            "How much have I spent in the last 7 days?", "How much 6 months ago?", "How much in the last 3 weeks?", "What is my biggest purchase this week?",
            "How many times did I eat out in the last month?", "Which day of the week do I spend most?",
            "How's my average grocery trip?", "What did I spend on May 5th?",
            "How much fell off my card last week?", "How much did I spend at a summer camp?", "How much at Winter Park?",
            "How much did I spend the day before?", "How much between $50 and $100?", "How much from $20 to $40?",
        ]
        for question in questions {
            let reading = read(question, intent: question.contains("Which day") ? .dayPattern : .total)
            if case .refusal(let rejection) = reading { XCTFail("\(question) was refused: \(rejection)") }
        }
        XCTAssertEqual(read("Did I spend more in November than October?", intent: .compare), .none)
    }

    func test_whatTheModelAlreadyGetsRightIsLeftAlone() {
        for question in ["How much did I spend in October?", "What did I spend yesterday?", "last month", "this month", "on Tuesday", "last week"] {
            XCTAssertEqual(read(question), .none, question)
        }
    }

    // MARK: Budget

    func test_aBudgetQuestionNamesOnlyThisMonthOrToday() {
        func other(_ question: String, now: Date? = nil) -> Bool {
            QuestionPeriod.namesOtherThanThisMonth(question, now: now ?? self.now, calendar: Support.utc)
        }
        for question in [
            "How's my budget looking?", "Am I going to go over?", "How much can I spend today?", "How much more can I spend this month?",
            "Am I on track this month?", "Will I blow my budget this month?", "Am I under budget so far?", "How much budget do I have left?",
            "How do I get back on track?", "Is it too early to tell if I'll go over budget?", "How's my December budget?", "Is my monthly budget okay?",
            "What's left in my budget?", "When did I go over budget this month?",
        ] {
            XCTAssertFalse(other(question), question)
        }
        for question in [
            "Did I hit my budget last month?", "Did I stay within my budget last month?", "Did I go over budget last month?",
            "How was my budget in November?", "How's my budget this year?", "Did I go over in 2025?", "How's my budget since October?",
            "Am I on track this week?", "What was my budget yesterday?", "Will I go over next month?", "How was my budget on Tuesday?",
            "How's my budget over the past 3 months?", "How was my budget on December 3rd?",
        ] {
            XCTAssertTrue(other(question), question)
        }
        XCTAssertFalse(other("How's my January budget?", now: Support.date(2027, 1, 10)))
        XCTAssertTrue(other("How's my December budget?", now: Support.date(2027, 1, 10)))
    }

    // MARK: Round two: parts of a period, recurring days, times of day, the start of a period

    func test_sinceTheStartOfAPeriod() {
        let year = P(.wholeYear, year: 2026)
        for question in ["since the beginning of the year", "since the start of the year", "since the first of the year", "since the 1st of this year", "since the start of this year"] {
            XCTAssertEqual(read("How much \(question)"), .period(year, compare: nil), question)
        }
        XCTAssertEqual(read("since the start of last year"), .period(P(.sinceDay, month: 1, day: 1, year: 2025), compare: nil))
        for question in ["since the start of last month", "since the beginning of last month", "since the first of last month"] {
            XCTAssertEqual(read("How much \(question)"), .period(P(.sinceDay, month: 11, day: 1, year: 2026), compare: nil), question)
        }
        XCTAssertEqual(read("since the start of last month", now: Support.date(2027, 1, 10)), .period(P(.sinceDay, month: 12, day: 1, year: 2026), compare: nil))
        for question in ["since the start of the week", "since the start of this week"] {
            XCTAssertEqual(read("How much \(question)"), .period(P(.thisWeek), compare: nil), question)
        }
        for question in ["since the start of October", "since the beginning of October", "since the 1st of October", "since the first of October"] {
            XCTAssertEqual(read("How much \(question)"), .period(P(.sinceDay, month: 10, day: 1), compare: nil), question)
        }
        XCTAssertEqual(read("since the start of October 2025"), .period(P(.sinceDay, month: 10, day: 1, year: 2025), compare: nil))
        XCTAssertEqual(read("since the start of last week"), .refusal(.unsupportedPeriod))
        XCTAssertEqual(read("since the start of the semester"), .refusal(.unsupportedPeriod))
    }

    func test_aPartOfAPeriodIsRefusedButAChoiceBetweenPartsIsNot() {
        for question in [
            "in the first week of last month", "in the first two weeks of this month", "in the first half of last month", "in the first half of this month",
            "in the last week of the month", "in the last 10 days of last month", "at the start of last month", "at the beginning of this month",
            "in the middle of last month", "at the end of the month", "at the end of the year", "at the end of last year", "at the start of the week",
            "early this month", "late last month", "mid last month", "early this year", "in the first six months of the year", "in the first half of the year",
            "in the second half of last year", "in the first half of the month",
        ] {
            XCTAssertEqual(refusal("How much did I spend \(question)?"), .unsupportedPeriod, question)
        }
        for question in [
            "Which half of the month do I spend more in?", "Do I spend more in the first or second half of the month?",
            "Is it heavier at the start or end of the month?", "Which week of the month costs most?", "Which days of the month do I spend the most?",
        ] {
            XCTAssertNil(refusal(question, intent: .dayPattern), question)
            XCTAssertNil(refusal(question), question)
        }
        // "The first half of last month" is not a day pattern, whatever the model said.
        XCTAssertEqual(refusal("How much did I spend in the first half of last month?", intent: .dayPattern), nil, "the model's day pattern is its own")
        XCTAssertFalse(QuestionGrounding.impliesDayPattern("How much did I spend in the first half of last month?"))
        XCTAssertTrue(QuestionGrounding.impliesDayPattern("Which half of the month do I spend more in?"))
        XCTAssertFalse(QuestionGrounding.impliesDayPattern("How much did I spend in the first half of the month?"))
    }

    func test_aRecurringDayOrATimeOfDayIsRefused() {
        for question in [
            "on Thursdays", "on weekdays", "on a Friday", "every Friday", "each Friday", "on any Monday", "in the morning", "in the mornings", "in the afternoon",
            "in the afternoons", "in the evening", "in the evenings", "at night", "this morning", "tonight", "overnight",
        ] {
            XCTAssertEqual(refusal("What did I spend \(question)?"), .unsupportedPeriod, question)
        }
        for question in ["on Friday", "last Friday", "on Friday's total", "on the 5th", "on a typical day"] {
            XCTAssertNil(refusal("What did I spend \(question)?"), question)
        }
        XCTAssertNil(refusal("Do I spend more on weekdays or weekends?", intent: .dayPattern))
        XCTAssertNil(refusal("Do I spend more on weekdays or weekends?"))
    }

    func test_twoRelativePeriodsAreRefusedUnlessItIsAComparison() {
        for question in ["last month and this month", "today and yesterday", "this week and last week", "this year and last month"] {
            XCTAssertEqual(refusal("How much did I spend \(question)?"), .unsupportedPeriod, question)
        }
        XCTAssertNil(refusal("How much did I spend last month and this month?", intent: .compare))
        XCTAssertEqual(read("How does this month compare to last month?"), .comparesWithBefore(P(.thisMonth)))
        XCTAssertEqual(read("Is today more than yesterday?"), .comparesWithBefore(P(.today)))
        XCTAssertEqual(read("Did I spend more last month than this month?"), .refusal(.unsupportedPeriod), "the other way round is not read as a comparison with the month before")
        for question in ["How much did I spend this month?", "How much since last month?", "How much did I spend yesterday?", "this month so far, compared to last"] {
            if case .refusal = read(question) { XCTFail(question) }
        }
    }

    func test_forTheYear() {
        for question in ["for the year", "for the year so far", "so far in the year", "the year so far"] {
            XCTAssertEqual(read("How much \(question)?"), .period(P(.wholeYear, year: 2026), compare: nil), question)
        }
        XCTAssertEqual(QuestionGrounding.lastNMonths("in the last year"), 12)
        XCTAssertEqual(QuestionGrounding.lastNMonths("over the past year"), 12)
        XCTAssertEqual(QuestionGrounding.lastNMonths("for the last year"), 12)
        XCTAssertEqual(QuestionGrounding.lastNDays("the last few days"), 3)
        XCTAssertEqual(QuestionGrounding.lastNDays("the past few days"), 3)
        XCTAssertEqual(QuestionGrounding.lastNDays("the last couple of days"), 2)
        XCTAssertEqual(QuestionGrounding.lastNDays("the past couple of weeks"), 14)
        XCTAssertEqual(QuestionGrounding.lastNDays("the last few weeks"), 21)
        XCTAssertNil(QuestionGrounding.lastNDays("the last few months"))
        XCTAssertNil(QuestionGrounding.lastNDays("the last couple of times"))
    }

    func test_aBudgetMayLookUpToTheEndOfTheMonth() {
        func other(_ question: String) -> Bool { QuestionPeriod.namesOtherThanThisMonth(question, now: now, calendar: Support.utc) }
        for question in [
            "How much can I spend until the end of the month?", "How much budget is left before the end of the month?", "Will my budget last the month?",
            "How much is left through the end of this month?", "How much can I spend by the end of the month?", "Will it last until the month is over?",
            "How much can I spend till the end of this month?",
        ] { XCTAssertFalse(other(question), question) }
        for question in [
            "Did I hit my budget last month?", "How much budget is left before December 10?", "Did I go over budget last Tuesday?", "How's my budget in October?",
            "How much can I spend until Friday?", "Did I stay on budget last year?", "How much can I spend through next month?", "Did I do well last October?",
            "Am I on track this week?", "How's my budget since October?",
        ] { XCTAssertTrue(other(question), question) }
    }

    // MARK: Round three: the month before last, ever, a relative period the form left out

    func test_theMonthBeforeLast() {
        XCTAssertEqual(read("How much did I spend the month before last?"), .period(P(.monthsAgo, monthsAgo: 2), compare: nil))
        XCTAssertEqual(refusal("How much did I spend the week before last?"), .unsupportedPeriod)
        XCTAssertEqual(refusal("How much did I spend the year before last?"), .unsupportedPeriod)
        guard case .period(let period, let compare) = read("Did I spend more last month than the month before last?", intent: .compare) else { return XCTFail() }
        XCTAssertEqual(period, P(.monthsAgo, monthsAgo: 1))
        XCTAssertEqual(compare, P(.monthsAgo, monthsAgo: 2))
        XCTAssertEqual(refusal("How did the month before last compare?", intent: .compare), .unsupportedPeriod)
        XCTAssertEqual(read("How much did I spend the month before?"), .none)
    }

    func test_everAndAllTime() {
        let all = QuestionPeriod.Reading.period(P(.lastNMonths, nMonths: 24), compare: nil)
        for question in ["How much have I spent ever?", "How much have I spent all time?", "How much have I spent of all time?", "What did I spend in my whole history?", "What's my biggest purchase ever?"] {
            for intent in [RawQuery.Intent.total, .breakdown, .transactions] { XCTAssertEqual(read(question, intent: intent), all, "\(question) \(intent)") }
        }
        XCTAssertEqual(read("What's the most I ever spent in October?", intent: .transactions), .none, "a stated period stays")
        XCTAssertEqual(read("Did I ever spend more than last month?"), .none)
        for question in ["How much did I spend whatever the day?", "How much did I spend every day?", "How much at Forever 21?", "How much at Clever Co?"] {
            XCTAssertEqual(read(question), .none, question)
        }
        XCTAssertEqual(read("When did I ever pay Netflix?", intent: .lastPurchase), .none, "a last purchase looks as far back as it must")
        XCTAssertEqual(read("How much have I ever spent?", intent: .budget), .none)
    }

    func test_aFormThatLeftThePeriodOutStillHasTheOneTheQuestionStates() {
        func stated(_ question: String) -> P? { QuestionPeriod.statedRelativePeriod(question, now: now, calendar: Support.utc) }
        XCTAssertEqual(stated("What did I spend last month?"), P(.monthsAgo, monthsAgo: 1))
        XCTAssertEqual(stated("What did I spend this month?"), P(.thisMonth))
        XCTAssertEqual(stated("What did I spend yesterday?"), P(.yesterday))
        XCTAssertEqual(stated("What did I spend today?"), P(.today))
        XCTAssertEqual(stated("What did I spend this week?"), P(.thisWeek))
        XCTAssertEqual(stated("What did I spend last week?"), P(.lastWeek))
        XCTAssertNil(stated("What did I spend?"))
        XCTAssertNil(stated("What did I spend last month and this month?"), "two say nothing")
        XCTAssertNil(stated("What did I spend last year?"))
    }
}
