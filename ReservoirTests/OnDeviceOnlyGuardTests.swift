import XCTest

/// Ask Reservoir's own work stays on the phone. These scan the source tree, so a later change that
/// reaches for Apple's cloud model fails the build instead of shipping.
///
/// JP allowed one exception on 2026-12-25: Siri's assistant may pass a one-sentence question to
/// Ask Reservoir as a tool, so Siri sees the question and the answer and Apple may process them on
/// its servers. Tool intents are therefore allowed in `AskReservoirTool.swift` and forbidden in
/// every other file, the widgets included. The cloud model is forbidden everywhere.
final class OnDeviceOnlyGuardTests: XCTestCase {
    private static let cloudModel = ["PrivateCloudComputeLanguageModel"]
    private static let toolIntents = ["@AppIntent(.tool)", "ToolIntent"]
    /// The one file allowed to use tool intents, as a path from the repository root.
    private static let toolIntentFile = "Reservoir/App/Intents/AskReservoirTool.swift"

    /// The repository root, found from this file's own path: `<root>/ReservoirTests/<file>`.
    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Swift files under `root` whose text contains any of `terms`, as paths relative to `base`.
    private func filesContaining(_ terms: [String], under root: URL, relativeTo base: URL? = nil) throws -> [String] {
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        let basePath = (base ?? root).path + "/"
        var found: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            if terms.contains(where: text.contains) { found.append(url.path.replacingOccurrences(of: basePath, with: "")) }
        }
        return found.sorted()
    }

    private func appDirectories() throws -> [String] {
        let directories = try FileManager.default.contentsOfDirectory(atPath: repositoryRoot.path)
            .filter { $0 == "Reservoir" || $0.hasPrefix("ReservoirWidget") }
        XCTAssertTrue(directories.contains("Reservoir"), "the scan must find the app sources from \(#filePath)")
        return directories
    }

    func test_appAndWidgetSourcesNeverReferenceTheCloudModel() throws {
        for directory in try appDirectories() {
            let offenders = try filesContaining(Self.cloudModel, under: repositoryRoot.appendingPathComponent(directory), relativeTo: repositoryRoot)
            XCTAssertEqual(offenders, [], "\(directory) must not use the cloud model")
        }
    }

    func test_toolIntentsAppearOnlyInTheOneAllowedFile() throws {
        var offenders: [String] = []
        for directory in try appDirectories() {
            offenders += try filesContaining(Self.toolIntents, under: repositoryRoot.appendingPathComponent(directory), relativeTo: repositoryRoot)
        }
        XCTAssertEqual(offenders, [Self.toolIntentFile], "tool intents are allowed only in \(Self.toolIntentFile)")
    }

    func test_theScanFindsAForbiddenReference() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("OnDeviceOnlyGuard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        try "let model = PrivateCloudComputeLanguageModel()".write(to: directory.appendingPathComponent("Bad.swift"), atomically: true, encoding: .utf8)
        try "struct Fine {}".write(to: directory.appendingPathComponent("Good.swift"), atomically: true, encoding: .utf8)
        try "struct X: ToolIntent {}".write(to: directory.appendingPathComponent("AlsoBad.swift"), atomically: true, encoding: .utf8)
        try "@AppIntent(.tool) struct Y {}".write(to: directory.appendingPathComponent("MacroBad.swift"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try filesContaining(Self.cloudModel, under: directory), ["Bad.swift"])
        XCTAssertEqual(try filesContaining(Self.toolIntents, under: directory), ["AlsoBad.swift", "MacroBad.swift"])
    }
}
