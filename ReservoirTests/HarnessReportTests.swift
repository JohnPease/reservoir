#if DEBUG
import FoundationModels
import XCTest
@testable import Reservoir

@available(iOS 27.0, *)
@MainActor
final class HarnessReportTests: XCTestCase {
    override func setUpWithError() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("needs the iOS 27 FoundationModels API") }
    }

    private func fixture(_ item: Int, _ expected: RawQueryExpectation) -> HarnessFixture {
        HarnessFixture(item: item, phrase: "synthetic phrase \(item)", expected: expected)
    }

    private func json(_ report: HarnessReport) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: report.jsonData()) as? [String: Any])
    }

    func test_reportEncodesRunMetadataScoreAndOutcomes() throws {
        let passing = HarnessOutcome(
            fixture: fixture(1, RawQueryExpectation(intent: .budget)),
            produced: RawQuery(intent: .budget), differences: [], seconds: 1.5, failure: nil,
            inputTokens: 100, outputTokens: 20, schemaTokens: 300, instructionTokens: 900
        )
        let missed = HarnessOutcome(
            fixture: fixture(2, RawQueryExpectation(merchantText: ["Zorblax"])),
            produced: RawQuery(intent: .total, merchantText: "Zorbla"),
            differences: [FieldDifference(field: "merchantText", expected: "Zorblax", actual: "Zorbla")],
            seconds: 2.5, failure: nil
        )
        let failed = HarnessOutcome(
            fixture: fixture(3, RawQueryExpectation(intent: .total)),
            produced: nil, differences: [], seconds: nil, failure: "no form"
        )
        let report = HarnessReport(
            outcomes: [passing, missed, failed], generatedAt: Date(timeIntervalSince1970: 0),
            appBuild: "42", osVersion: "Version 27.0"
        )
        let root = try json(report)
        XCTAssertEqual(root["set"] as? String, "catalog")
        XCTAssertEqual(root["generatedAt"] as? String, "1970-01-01T00:00:00Z")
        XCTAssertEqual(root["appBuild"] as? String, "42")
        XCTAssertEqual(root["osVersion"] as? String, "Version 27.0")
        XCTAssertEqual(root["schemaTokens"] as? Int, 300)
        XCTAssertEqual(root["instructionTokens"] as? Int, 900)
        let score = try XCTUnwrap(root["score"] as? [String: Any])
        XCTAssertEqual(score["total"] as? Int, 3)
        XCTAssertEqual(score["passed"] as? Int, 1)
        XCTAssertEqual(score["criticalTotal"] as? Int, 1)
        XCTAssertEqual(score["nameTotal"] as? Int, 1)
        XCTAssertEqual(score["namePassed"] as? Int, 0)
        XCTAssertEqual(score["maxSeconds"] as? Double, 2.5)
        XCTAssertEqual(score["medianSeconds"] as? Double, 2.0)
        let outcomes = try XCTUnwrap(root["outcomes"] as? [[String: Any]])
        XCTAssertEqual(outcomes.count, 3)
        XCTAssertEqual(outcomes[0]["phrase"] as? String, "synthetic phrase 1")
        XCTAssertEqual(outcomes[0]["critical"] as? Bool, true)
        XCTAssertEqual(outcomes[0]["inputTokens"] as? Int, 100)
        XCTAssertEqual(outcomes[0]["outputTokens"] as? Int, 20)
        XCTAssertEqual(outcomes[1]["nameItem"] as? Bool, true)
        XCTAssertEqual(outcomes[1]["passed"] as? Bool, false)
        let diffs = try XCTUnwrap(outcomes[1]["differences"] as? [[String: String]])
        XCTAssertEqual(diffs.first?["field"], "merchantText")
        XCTAssertEqual(diffs.first?["actual"], "Zorbla")
        let produced = try XCTUnwrap(outcomes[1]["produced"] as? [String: Any])
        XCTAssertEqual(produced["merchantText"] as? String, "Zorbla")
        XCTAssertEqual(produced["summary"] as? String, SpendingQueryLog.summary(RawQuery(intent: .total, merchantText: "Zorbla")))
        XCTAssertEqual(outcomes[2]["failure"] as? String, "no form")
    }

    func test_nothingFromTheAnswerOrResultReachesTheFile() throws {
        let secretAmount = "$9,876.54"
        let secretMerchant = "Quuxville Hardware"
        let answer = SpendingAnswer(
            spoken: "You spent \(secretAmount) at \(secretMerchant).",
            card: AnswerCard(
                title: "December", rows: [.init(label: secretMerchant, amountText: secretAmount)],
                totalText: secretAmount
            )
        )
        var trace = SpendingAnswerTrace.fixed(answer, failure: "none")
        trace.failure = nil
        trace.raw = RawQuery(intent: .total, merchantText: "synthetic merchant")
        trace.inputTokens = 10
        let model = AskHarnessModel(
            service: LiveSpendingAnswerService(datasetProvider: { SpendingTestSupport.dataset() }),
            now: { SpendingTestSupport.now }, calendar: SpendingTestSupport.utc, reportDirectory: nil
        )
        let outcome = model.outcome(for: fixture(1, RawQueryExpectation(intent: .total)), trace: trace)
        XCTAssertEqual(outcome.inputTokens, 10)
        let text = try XCTUnwrap(String(data: HarnessReport(
            outcomes: [outcome], generatedAt: SpendingTestSupport.now, appBuild: "1", osVersion: "x"
        ).jsonData(), encoding: .utf8))
        XCTAssertFalse(text.contains("9,876"))
        XCTAssertFalse(text.contains("Quuxville"))
        XCTAssertTrue(text.contains("synthetic merchant"))
    }

    func test_reportCarriesTheEndToEndScoreAsCountsAndFieldNamesOnly() throws {
        let secretMerchant = "Quuxville Hardware"
        let dataset = SpendingTestSupport.dataset([SpendingTestSupport.row(12, 3, 9876.54, secretMerchant)])
        let raw = RawQuery(intent: .total, merchantText: "quuxville")
        var trace = SpendingAnswerTrace.fixed(SpendingAnswer(spoken: "x", card: AnswerCard(title: "t")), failure: "none")
        trace.failure = nil
        trace.raw = raw
        trace.validation = QueryValidator.validate(raw, in: dataset)
        let model = AskHarnessModel(
            service: LiveSpendingAnswerService(datasetProvider: { dataset }),
            now: { SpendingTestSupport.now }, calendar: SpendingTestSupport.utc, reportDirectory: nil
        )
        let hit = model.outcome(for: fixture(1, RawQueryExpectation(intent: .total, merchantText: ["quuxville"])), trace: trace)
        let miss = model.outcome(for: fixture(2, RawQueryExpectation(intent: .breakdown, categoryText: ["coffee"])), trace: trace)
        XCTAssertTrue(hit.endToEndPassed)
        XCTAssertFalse(miss.endToEndPassed)
        let report = HarnessReport(
            outcomes: [hit, miss], generatedAt: SpendingTestSupport.now, appBuild: "1", osVersion: "x"
        )
        let root = try json(report)
        let end = try XCTUnwrap(root["endToEndScore"] as? [String: Any])
        XCTAssertEqual(end["total"] as? Int, 2)
        XCTAssertEqual(end["passed"] as? Int, 1)
        XCTAssertEqual(end["nameTotal"] as? Int, 2)
        XCTAssertEqual(end["namePassed"] as? Int, 1)
        let outcomes = try XCTUnwrap(root["outcomes"] as? [[String: Any]])
        XCTAssertEqual(outcomes[0]["endToEndPassed"] as? Bool, true)
        XCTAssertEqual(outcomes[1]["endToEndPassed"] as? Bool, false)
        XCTAssertEqual(outcomes[1]["endToEndFailedFields"] as? [String], ["intent", "categoryText"])
        let text = try XCTUnwrap(String(data: report.jsonData(), encoding: .utf8))
        XCTAssertFalse(text.contains("Quuxville"))
        XCTAssertFalse(text.contains("9876"))
        XCTAssertEqual((root["score"] as? [String: Any])?["passed"] as? Int, 1, "the raw score stays")
    }

    func test_reportCarriesTheRefusalKindAndAdjustmentNamesOnly() throws {
        let rows = SpendingTestSupport.sampleRows + [SpendingTestSupport.row(12, 5, 40, "Quuxville Hardware Co", category: "HOME_IMPROVEMENT", detailed: "HOME_IMPROVEMENT_HARDWARE")]
        let dataset = SpendingTestSupport.dataset(rows)
        let model = AskHarnessModel(
            service: LiveSpendingAnswerService(datasetProvider: { dataset }),
            now: { SpendingTestSupport.now }, calendar: SpendingTestSupport.utc, reportDirectory: nil
        )
        func outcome(_ raw: RawQuery) -> HarnessOutcome {
            var trace = SpendingAnswerTrace.fixed(SpendingAnswer(spoken: "x", card: AnswerCard(title: "t")), failure: "none")
            trace.failure = nil
            trace.raw = raw
            trace.validation = QueryValidator.validate(raw, in: dataset)
            return model.outcome(for: fixture(1, RawQueryExpectation(intent: .total)), trace: trace)
        }
        let answered = outcome(RawQuery(intent: .total, merchantText: "Acme Hardware"))
        let refused = outcome(RawQuery(intent: .total, merchantText: "Zzyzx Yachts"))
        XCTAssertEqual(answered.adjustments, ["periodDefaulted", "nameKindSwapped", "nameBroadened"])
        XCTAssertNil(answered.refusalKind)
        XCTAssertEqual(refused.refusalKind, .nameNotFound)
        XCTAssertEqual(refused.adjustments, [])
        let report = HarnessReport(outcomes: [answered, refused], generatedAt: Date(timeIntervalSince1970: 0), appBuild: "1", osVersion: "x")
        let encoded = try XCTUnwrap(json(report)["outcomes"] as? [[String: Any]])
        XCTAssertEqual(encoded[0]["adjustments"] as? [String], ["periodDefaulted", "nameKindSwapped", "nameBroadened"])
        XCTAssertEqual(encoded[1]["refusalKind"] as? String, "nameNotFound")
        let text = try XCTUnwrap(String(data: report.jsonData(), encoding: .utf8))
        XCTAssertFalse(text.contains("Hardware Co"), "no name found in the store")
        XCTAssertFalse(text.contains("Yachts, so"), "no note text")
        XCTAssertFalse(text.contains("2026-12"), "no date")
    }

    func test_reportNamesTheSetItCameFrom() throws {
        let held = HarnessReport(outcomes: [], set: .heldOut, generatedAt: Date(timeIntervalSince1970: 0), appBuild: "1", osVersion: "x")
        XCTAssertEqual(try json(held)["set"] as? String, "heldOut")
        let second = HarnessReport(outcomes: [], set: .heldOut2, generatedAt: Date(timeIntervalSince1970: 0), appBuild: "1", osVersion: "x")
        XCTAssertEqual(try json(second)["set"] as? String, "heldOut2")
    }

    func test_theReviewedReportNamesItsSetAndTheRefusalItExpectsWithoutAnyDate() throws {
        let dataset = SpendingTestSupport.dataset()
        let fixtures = AskHarnessFixtures.reviewed.filter { $0.endToEndRejection != nil }.prefix(3)
        XCTAssertEqual(fixtures.count, 3)
        let model = AskHarnessModel(
            service: LiveSpendingAnswerService(datasetProvider: { dataset }),
            now: { SpendingTestSupport.now }, calendar: SpendingTestSupport.utc, reportDirectory: nil
        )
        let outcomes = fixtures.map { fixture -> HarnessOutcome in
            var trace = SpendingAnswerTrace.fixed(SpendingAnswer(spoken: "x", card: AnswerCard(title: "t")), failure: "none")
            trace.failure = nil
            let raw = RawQuery(intent: fixture.expected.intent ?? .total, period: .init(.namedMonth, month: 5, year: 2026), refusal: fixture.endToEndRejection.map { _ in .beforeData(SpendingTestSupport.now) })
            trace.raw = raw
            trace.validation = QueryValidator.validate(raw, in: dataset)
            return model.outcome(for: fixture, trace: trace)
        }
        let report = HarnessReport(outcomes: outcomes, set: .reviewed, generatedAt: Date(timeIntervalSince1970: 0), appBuild: "1", osVersion: "x")
        let root = try json(report)
        XCTAssertEqual(root["set"] as? String, "reviewed")
        let encoded = try XCTUnwrap(root["outcomes"] as? [[String: Any]])
        XCTAssertEqual(encoded.compactMap { $0["expectedRejection"] as? String }, fixtures.map { $0.endToEndRejection!.rawValue })
        let text = try XCTUnwrap(String(data: report.jsonData(), encoding: .utf8))
        XCTAssertFalse(text.contains("2026-06"), "no date from the dataset")
        XCTAssertFalse(text.contains("June"), "no date from the dataset")
        XCTAssertTrue(text.contains("refusal=beforeData"), "the form's refusal is a case name")
        XCTAssertEqual(HarnessSet.reviewed.reportFileName, "ask-harness-reviewed.json")
    }

    func test_failedTraceCarriesItsTokens() {
        var trace = SpendingAnswerTrace.fixed(
            SpendingAnswer(spoken: "x", card: AnswerCard(title: "t")), failure: "modelError"
        )
        trace.schemaTokens = 7
        trace.instructionTokens = 8
        let model = AskHarnessModel(
            service: LiveSpendingAnswerService(datasetProvider: { SpendingTestSupport.dataset() }),
            reportDirectory: nil
        )
        let outcome = model.outcome(for: fixture(1, RawQueryExpectation()), trace: trace)
        XCTAssertEqual(outcome.failure, "modelError")
        XCTAssertEqual(outcome.schemaTokens, 7)
        XCTAssertEqual(outcome.instructionTokens, 8)
    }

    func test_runCatalogWritesTheReportToTheInjectedDirectory() async throws {
        guard case .available = SystemLanguageModel.default.availability else {
            throw XCTSkip("needs the on-device model to run the catalog")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = AskHarnessModel(
            service: LiveSpendingAnswerService(datasetProvider: { SpendingTestSupport.dataset() }),
            now: { SpendingTestSupport.now }, calendar: SpendingTestSupport.utc, reportDirectory: dir
        )
        await model.runCatalog(Array(AskHarnessFixtures.all.prefix(1)))
        let url = dir.appendingPathComponent("ask-harness-results.json")
        XCTAssertEqual(model.reportURL, url)
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        XCTAssertEqual((root?["outcomes"] as? [Any])?.count, 1)
    }

    func test_runHeldOutWritesItsOwnFile() async throws {
        guard case .available = SystemLanguageModel.default.availability else {
            throw XCTSkip("needs the on-device model to run the held-out set")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = AskHarnessModel(
            service: LiveSpendingAnswerService(datasetProvider: { SpendingTestSupport.dataset() }),
            now: { SpendingTestSupport.now }, calendar: SpendingTestSupport.utc, reportDirectory: dir
        )
        await model.runCatalog(Array(AskHarnessFixtures.heldOut.prefix(1)), set: .heldOut)
        XCTAssertEqual(model.reportURL, dir.appendingPathComponent("ask-harness-heldout.json"))
        XCTAssertEqual(model.runCount, 1)
    }

    func test_runReviewedWritesItsOwnFile() async throws {
        guard case .available = SystemLanguageModel.default.availability else {
            throw XCTSkip("needs the on-device model to run the reviewed set")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = AskHarnessModel(
            service: LiveSpendingAnswerService(datasetProvider: { SpendingTestSupport.dataset() }),
            now: { SpendingTestSupport.now }, calendar: SpendingTestSupport.utc, reportDirectory: dir
        )
        await model.runCatalog(Array(AskHarnessFixtures.reviewed.prefix(1)), set: .reviewed)
        XCTAssertEqual(model.reportURL, dir.appendingPathComponent("ask-harness-reviewed.json"))
        XCTAssertEqual(model.runCount, 1)
    }

    func test_unwritableDirectoryIsReportedNotFatal() async throws {
        guard case .available = SystemLanguageModel.default.availability else {
            throw XCTSkip("needs the on-device model to run the catalog")
        }
        let model = AskHarnessModel(
            service: LiveSpendingAnswerService(datasetProvider: { SpendingTestSupport.dataset() }),
            now: { SpendingTestSupport.now }, calendar: SpendingTestSupport.utc,
            reportDirectory: URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")
        )
        await model.runCatalog(Array(AskHarnessFixtures.all.prefix(1)))
        XCTAssertNil(model.reportURL)
        XCTAssertNotNil(model.reportError)
    }
}
#endif
