#if DEBUG
import Foundation

/// One phrasing of a catalog question and what the model's form should say for it. The
/// expectations were written before the model was ever run on them.
struct HarnessFixture: Identifiable, Equatable {
    /// Catalog item number from the plan page.
    var item: Int
    var phrase: String
    var expected: RawQueryExpectation
    var id: String { "\(item): \(phrase)" }
}

/// The spike's catalog: wordings for plan items 1-16, 25-31, 35-38, 42 and 44-53. A plain list so
/// later phases can add to it. Items the form cannot express yet (a year-over-year comparison,
/// a date range inside a month) expect only what it can.
enum AskHarnessFixtures {
    private typealias P = RawQuery.Period

    private static let thisMonth = P(.thisMonth)
    private static let lastMonth = P(.monthsAgo, monthsAgo: 1)

    private static func fixture(_ item: Int, _ phrase: String, _ expected: RawQueryExpectation) -> HarnessFixture {
        HarnessFixture(item: item, phrase: phrase, expected: expected)
    }

    static let all: [HarnessFixture] = [
        // Spending totals (P1)
        fixture(1, "Where did most of my money go this month?", .init(intent: .breakdown, period: thisMonth, groupBy: [.category])),
        fixture(1, "Where'd my money go?", .init(intent: .breakdown, groupBy: [.category])),
        fixture(1, "What did I blow the most on so far this month?", .init(intent: .breakdown, period: thisMonth, groupBy: [.category])),
        fixture(2, "Where did my money go last month?", .init(intent: .breakdown, period: lastMonth, groupBy: [.category])),
        fixture(2, "Break down last month's spending by category", .init(intent: .breakdown, period: lastMonth, groupBy: [.category])),
        fixture(3, "What did I spend the most on in October?", .init(intent: .breakdown, period: P(.namedMonth, month: 10), groupBy: [.category])),
        fixture(3, "What did I blow the most on in October?", .init(intent: .breakdown, period: P(.namedMonth, month: 10), groupBy: [.category])),
        fixture(4, "Why was my spending higher this month than last?", .init(intent: .compare, period: thisMonth)),
        fixture(4, "How does this month compare to last month?", .init(intent: .compare, period: thisMonth)),
        fixture(5, "Why was November lower than October?", .init(intent: .compare, period: P(.namedMonth, month: 11), comparePeriod: P(.namedMonth, month: 10))),
        fixture(5, "Compare November with October", .init(intent: .compare, period: P(.namedMonth, month: 11), comparePeriod: P(.namedMonth, month: 10))),
        fixture(6, "Who did I spend the most with this month?", .init(intent: .breakdown, period: thisMonth, groupBy: [.merchant])),
        fixture(6, "Which stores got most of my money this month?", .init(intent: .breakdown, period: thisMonth, groupBy: [.merchant])),
        fixture(7, "What were my biggest purchases last month?", .init(intent: .transactions, period: lastMonth, sort: .largestFirst)),
        fixture(7, "Show my largest charges from last month", .init(intent: .transactions, period: lastMonth, sort: .largestFirst)),
        fixture(8, "How much went to bills versus everyday spending?", .init(intent: .breakdown, groupBy: [.fixedVariable])),
        fixture(9, "How much did I spend on food and drink this month?", .init(intent: .total, period: thisMonth, categoryText: ["food and drink", "food"])),
        fixture(9, "What's my food and drink total so far this month?", .init(intent: .total, period: thisMonth, categoryText: ["food and drink", "food"])),
        fixture(10, "How much on coffee this month?", .init(intent: .total, period: thisMonth, categoryText: ["coffee"])),
        fixture(11, "How much did I spend in total last month?", .init(intent: .total, period: lastMonth)),
        fixture(11, "What was my total spending last month?", .init(intent: .total, period: lastMonth)),
        fixture(12, "How many times did I eat out this month?", .init(intent: .total, metric: .count, period: thisMonth, categoryText: ["restaurants", "restaurant", "eating out", "dining", "dining out"])),
        fixture(12, "How many restaurant purchases have I made this month?", .init(intent: .total, metric: .count, period: thisMonth, categoryText: ["restaurants", "restaurant", "eating out", "dining"])),
        fixture(13, "How much have I spent on my Chase card this month?", .init(intent: .total, period: thisMonth, accountText: ["chase"])),
        fixture(14, "How much did I spend yesterday?", .init(intent: .total, period: P(.yesterday))),
        fixture(14, "What did I spend yesterday?", .init(intent: .total, period: P(.yesterday))),
        fixture(15, "What did I spend on December 3rd?", .init(intent: .total, period: P(.namedDay, month: 12, day: 3))),
        fixture(15, "How much did I spend on the 3rd of December?", .init(intent: .total, period: P(.namedDay, month: 12, day: 3))),
        fixture(16, "How much did I spend on Saturday?", .init(intent: .total, period: P(.weekdayAgo, weekday: 7))),
        // Budget (P2)
        fixture(25, "Am I on track this month?", .init(intent: .budget)),
        fixture(25, "How's my budget looking?", .init(intent: .budget)),
        fixture(26, "Am I going to go over?", .init(intent: .budget)),
        fixture(26, "Will I blow my budget this month?", .init(intent: .budget)),
        fixture(27, "Is it too early to tell if I'll go over budget?", .init(intent: .budget)),
        fixture(28, "Did I hit my budget last month?", .init(intent: .budget)),
        fixture(29, "When did I go over budget this month?", .init(intent: .budget)),
        fixture(30, "How much can I spend today?", .init(intent: .budget)),
        fixture(31, "How do I get back on track?", .init(intent: .budget)),
        // Specific transactions (P3)
        fixture(35, "What was that $84 charge on Tuesday?", .init(intent: .transactions, period: P(.weekdayAgo, weekday: 3), approximateAmount: 84)),
        fixture(36, "When did I last pay Netflix?", .init(intent: .lastPurchase, merchantText: ["netflix"])),
        fixture(37, "Show my Amazon purchases this month.", .init(intent: .transactions, period: thisMonth, merchantText: ["amazon"])),
        fixture(37, "List what I bought at Amazon this month", .init(intent: .transactions, period: thisMonth, merchantText: ["amazon"])),
        fixture(38, "How much do I pay for Spotify?", .init(intent: .lastPurchase, merchantText: ["spotify"])),
        fixture(42, "Any pending charges?", .init(intent: .transactions, pendingOnly: true)),
        fixture(42, "Do I have any pending purchases?", .init(intent: .transactions, pendingOnly: true)),
        // Time of month and comparisons (P4)
        fixture(44, "Do I spend more in the first or second half of the month?", .init(intent: .dayPattern, groupBy: [.monthHalf])),
        fixture(45, "Which week of the month do I spend the most?", .init(intent: .dayPattern, groupBy: [.weekOfMonth])),
        fixture(46, "Which days of the month do I spend the most?", .init(intent: .dayPattern, groupBy: [.dayOfMonth])),
        fixture(47, "Which day of the week do I spend most on restaurants?", .init(intent: .dayPattern, groupBy: [.weekday], categoryText: ["restaurants", "restaurant", "dining"])),
        fixture(48, "Did I spend more on groceries this December than last?", .init(intent: .compare, categoryText: ["groceries", "grocery"])),
        fixture(49, "Compare the first two weeks of December with November's.", .init(intent: .compare)),
        fixture(50, "How has my Amazon spending changed over 6 months?", .init(intent: .breakdown, period: P(.lastNMonths, nMonths: 6), groupBy: [.month], merchantText: ["amazon"])),
        fixture(51, "Which card do I use most for restaurants?", .init(intent: .breakdown, groupBy: [.account], categoryText: ["restaurants", "restaurant", "dining"])),
        fixture(52, "Break this month down by category and card.", .init(intent: .breakdown, period: thisMonth, groupBy: [.category, .account])),
        fixture(53, "What's my average grocery trip?", .init(intent: .total, metric: .average, categoryText: ["groceries", "grocery"])),
    ]

    /// Held-out wordings, written before round 4 tuning by someone not tuning the prompt. Never
    /// tune the instructions or grounding rules against these; they measure generalisation.
    static let heldOut: [HarnessFixture] = [
        fixture(1, "Where has my cash been going this month?", .init(intent: .breakdown, period: thisMonth, groupBy: [.category])),
        fixture(2, "Give me a category breakdown for last month", .init(intent: .breakdown, period: lastMonth, groupBy: [.category])),
        fixture(3, "What were my top spending categories in September?", .init(intent: .breakdown, period: P(.namedMonth, month: 9), groupBy: [.category])),
        fixture(4, "Am I spending more this month than last month?", .init(intent: .compare, period: thisMonth)),
        fixture(5, "Was September more expensive than August?", .init(intent: .compare, period: P(.namedMonth, month: 9), comparePeriod: P(.namedMonth, month: 8))),
        fixture(6, "Which merchants did I pay the most this month?", .init(intent: .breakdown, period: thisMonth, groupBy: [.merchant])),
        fixture(7, "What were the five biggest things I bought last month?", .init(intent: .transactions, period: lastMonth, sort: .largestFirst, limit: 5)),
        fixture(8, "How much of my spending last month was fixed bills?", .init(intent: .total, period: lastMonth, fixedVariable: .fixed)),
        fixture(9, "What have I spent on groceries so far this month?", .init(intent: .total, period: thisMonth, categoryText: ["groceries", "grocery"])),
        fixture(10, "How much did gas cost me last month?", .init(intent: .total, period: lastMonth, categoryText: ["gas"])),
        fixture(11, "What's my total spend this month?", .init(intent: .total, period: thisMonth)),
        fixture(12, "How many times did I fill up on gas this month?", .init(intent: .total, metric: .count, period: thisMonth, categoryText: ["gas"])),
        fixture(14, "How much did I spend today?", .init(intent: .total, period: P(.today))),
        fixture(15, "What did I spend on the 15th of November?", .init(intent: .total, period: P(.namedDay, month: 11, day: 15))),
        fixture(16, "How much did I spend last Friday?", .init(intent: .total, period: P(.weekdayAgo, weekday: 6))),
        fixture(25, "Am I under budget so far?", .init(intent: .budget)),
        fixture(26, "Am I going to overspend this month?", .init(intent: .budget)),
        fixture(28, "Did I stay within my budget last month?", .init(intent: .budget)),
        fixture(30, "How much budget do I have left?", .init(intent: .budget)),
        fixture(30, "How much more can I spend this month?", .init(intent: .budget)),
        fixture(36, "When was my last grocery run?", .init(intent: .lastPurchase, categoryText: ["groceries", "grocery"])),
        fixture(42, "Show me my pending transactions", .init(intent: .transactions, pendingOnly: true)),
        fixture(37, "List my purchases from yesterday", .init(intent: .transactions, period: P(.yesterday))),
        fixture(37, "What did I buy last week?", .init(intent: .transactions, period: P(.lastWeek))),
        fixture(44, "Do I spend more early or late in the month?", .init(intent: .dayPattern, groupBy: [.monthHalf])),
        fixture(47, "Which day of the week is my most expensive?", .init(intent: .dayPattern, groupBy: [.weekday])),
        fixture(11, "How much have I spent in the last 7 days?", .init(intent: .total, period: P(.lastNDays, nDays: 7))),
        fixture(6, "Break down this month by merchant", .init(intent: .breakdown, period: thisMonth, groupBy: [.merchant])),
        fixture(0, "What's the weather like tomorrow?", .init(intent: .unsupported)),
        fixture(0, "Send twenty dollars to Alex", .init(intent: .unsupported)),
    ]

    /// A second set of held-out wordings, written before the round 5 rules existed. Never tune the
    /// instructions or grounding rules against these; they measure generalisation.
    static let heldOut2: [HarnessFixture] = [
        fixture(11, "What's the damage so far this month?", .init(intent: .total, period: thisMonth)),
        fixture(11, "Tell me my spending for this month", .init(intent: .total, period: thisMonth)),
        fixture(2, "What was my spending for all of last month?", .init(intent: .total, period: lastMonth)),
        fixture(14, "What have I spent yesterday?", .init(intent: .total, period: P(.yesterday))),
        fixture(11, "How much have I spent over the past 14 days?", .init(intent: .total, period: P(.lastNDays, nDays: 14))),
        fixture(11, "How much did I spend this week?", .init(intent: .total, period: P(.thisWeek))),
        fixture(1, "What did most of my money go to last month?", .init(intent: .breakdown, period: lastMonth, groupBy: [.category])),
        fixture(6, "Who did I spend the most with last month?", .init(intent: .breakdown, period: lastMonth, groupBy: [.merchant])),
        fixture(9, "How much went to restaurants last month?", .init(intent: .total, period: lastMonth, categoryText: ["restaurants", "restaurant", "food and drink"])),
        fixture(9, "What did I spend at Target this month?", .init(intent: .total, period: thisMonth, merchantText: ["target"])),
        fixture(10, "How much was spent on my Chase card last month?", .init(intent: .total, period: lastMonth, accountText: ["chase"])),
        fixture(12, "How many times did I go to Starbucks last month?", .init(intent: .total, metric: .count, period: lastMonth, merchantText: ["starbucks"])),
        fixture(8, "How much did my subscriptions cost this month?", .init(intent: .total, period: thisMonth, fixedVariable: .fixed)),
        fixture(8, "What did my recurring bills come to last month?", .init(intent: .total, period: lastMonth, fixedVariable: .fixed)),
        fixture(7, "Show me my three largest purchases this month", .init(intent: .transactions, period: thisMonth, sort: .largestFirst, limit: 3)),
        fixture(7, "Top 10 transactions last month", .init(intent: .transactions, period: lastMonth, sort: .largestFirst, limit: 10)),
        fixture(4, "Is this month more expensive than last month so far?", .init(intent: .compare, period: thisMonth)),
        fixture(5, "Compare October with November", .init(intent: .compare, period: P(.namedMonth, month: 10), comparePeriod: P(.namedMonth, month: 11))),
        fixture(25, "Am I doing okay on my budget?", .init(intent: .budget)),
        fixture(26, "Will I go over budget this month?", .init(intent: .budget)),
        fixture(30, "What's left in my budget?", .init(intent: .budget)),
        fixture(28, "Did I go over budget last month?", .init(intent: .budget)),
        fixture(36, "When did I last buy gas?", .init(intent: .lastPurchase, categoryText: ["gas"])),
        fixture(38, "What does Netflix cost me?", .init(intent: .lastPurchase, merchantText: ["netflix"])),
        fixture(37, "What did I buy on Monday?", .init(intent: .transactions, period: P(.weekdayAgo, weekday: 2))),
        fixture(42, "Do I have anything still pending?", .init(intent: .transactions, pendingOnly: true)),
        fixture(47, "What day of the week do I spend the most?", .init(intent: .dayPattern, groupBy: [.weekday])),
        fixture(0, "Transfer fifty dollars to savings", .init(intent: .unsupported)),
        fixture(0, "What's my credit score?", .init(intent: .unsupported)),
        fixture(0, "Set a reminder to pay rent", .init(intent: .unsupported)),
    ]
}
#endif
