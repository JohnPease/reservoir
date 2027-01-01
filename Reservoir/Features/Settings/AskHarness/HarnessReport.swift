#if DEBUG
import Foundation

/// The catalog results as a JSON file, for pulling off the phone.
///
/// PRIVACY: this must never contain anything derived from the user's store: no answer text, amounts,
/// `QueryResult`, validation matches or resolved names, clamps or dataset dates. It holds only the
/// model's form output for the (synthetic) fixture phrase, scoring, timings and token counts. It is
/// built from `HarnessOutcome`, which carries none of the store-derived data, to keep that true. The
/// refusal a fixture expects is a case name (`QueryRejection.Kind`), never a name or a date.
/// The phrase lists the harness can run: the tuned catalog, two held-out lists that nothing is
/// tuned against, and the questions the code review found answered wrongly (`reviewed`, its own
/// score, not part of the go/no-go numbers).
enum HarnessSet: String, Encodable {
    case catalog, heldOut, heldOut2, reviewed

    var fixtures: [HarnessFixture] {
        switch self {
        case .catalog: AskHarnessFixtures.all
        case .heldOut: AskHarnessFixtures.heldOut
        case .heldOut2: AskHarnessFixtures.heldOut2
        case .reviewed: AskHarnessFixtures.reviewed
        }
    }

    var reportFileName: String {
        switch self {
        case .catalog: "ask-harness-results.json"
        case .heldOut: "ask-harness-heldout.json"
        case .heldOut2: "ask-harness-heldout2.json"
        case .reviewed: "ask-harness-reviewed.json"
        }
    }
}

struct HarnessReport: Encodable {
    struct Score: Encodable {
        var total: Int
        var passed: Int
        var specAccuracy: Double?
        var criticalTotal: Int
        var criticalPassed: Int
        var criticalAccuracy: Double?
        var nameTotal: Int
        var namePassed: Int
        var nameAccuracy: Double?
        var medianSeconds: Double?
        var maxSeconds: Double?

        init(_ score: HarnessScore) {
            total = score.total
            passed = score.passed
            specAccuracy = score.specAccuracy
            criticalTotal = score.criticalTotal
            criticalPassed = score.criticalPassed
            criticalAccuracy = score.criticalAccuracy
            nameTotal = score.nameTotal
            namePassed = score.namePassed
            nameAccuracy = score.nameAccuracy
            medianSeconds = score.medianSeconds
            maxSeconds = score.maxSeconds
        }
    }

    struct Difference: Encodable {
        var field: String
        var expected: String
        var actual: String
    }

    struct Produced: Encodable {
        var summary: String
        var merchantText: String?
        var categoryText: String?
        var accountText: String?
    }

    struct Outcome: Encodable {
        var id: String
        var phrase: String
        var critical: Bool
        var nameItem: Bool
        var passed: Bool
        /// Whether the validated request matched; with the names of the fields that did not.
        var endToEndPassed: Bool
        var endToEndFailedFields: [String]
        /// The refusal the fixture expects, as a case name; nil when it expects an answer.
        var expectedRejection: String?
        /// The refusal the validator gave, as a case name, and the case names of the adjustments it
        /// made to the request. Never a name, an amount or a date.
        var refusalKind: String?
        var adjustments: [String]
        var failure: String?
        var seconds: Double?
        var inputTokens: Int?
        var outputTokens: Int?
        var differences: [Difference]
        var produced: Produced?
    }

    /// Which phrase list was run.
    var set: HarnessSet
    var generatedAt: String
    var appBuild: String
    var osVersion: String
    var schemaTokens: Int?
    var instructionTokens: Int?
    var score: Score
    /// The same score taken after the validator, from pass/fail and field names only.
    var endToEndScore: Score
    var outcomes: [Outcome]

    init(outcomes source: [HarnessOutcome], set: HarnessSet = .catalog, generatedAt: Date, appBuild: String, osVersion: String) {
        self.set = set
        self.generatedAt = ISO8601DateFormatter().string(from: generatedAt)
        self.appBuild = appBuild
        self.osVersion = osVersion
        schemaTokens = source.lazy.compactMap(\.schemaTokens).first
        instructionTokens = source.lazy.compactMap(\.instructionTokens).first
        self.score = Score(HarnessScoring.score(source))
        endToEndScore = Score(HarnessScoring.score(source, endToEnd: true))
        outcomes = source.map { outcome in
            let expected = outcome.fixture.expected
            return Outcome(
                id: outcome.fixture.id, phrase: outcome.fixture.phrase,
                critical: HarnessScoring.isCritical(expected),
                nameItem: expected.merchantText != nil || expected.categoryText != nil || expected.accountText != nil,
                passed: outcome.passed, endToEndPassed: outcome.endToEndPassed,
                endToEndFailedFields: outcome.endToEndDifferences ?? [],
                expectedRejection: outcome.fixture.endToEndRejection?.rawValue,
                refusalKind: outcome.refusalKind?.rawValue, adjustments: outcome.adjustments, failure: outcome.failure, seconds: outcome.seconds,
                inputTokens: outcome.inputTokens, outputTokens: outcome.outputTokens,
                differences: outcome.differences.map { Difference(field: $0.field, expected: $0.expected, actual: $0.actual) },
                produced: outcome.produced.map {
                    Produced(
                        summary: SpendingQueryLog.summary($0), merchantText: $0.merchantText,
                        categoryText: $0.categoryText, accountText: $0.accountText
                    )
                }
            )
        }
    }

    func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
#endif
