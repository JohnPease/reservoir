import XCTest

/// Ask Reservoir must stay on the phone. These scan the source tree, so a later change that reaches
/// for Apple's cloud model or an LLM-driven tool intent fails the build instead of shipping.
final class OnDeviceOnlyGuardTests: XCTestCase {
    private static let forbidden = ["PrivateCloudComputeLanguageModel", "@AppIntent(.tool)", "ToolIntent"]

    /// The repository root, found from this file's own path: `<root>/ReservoirTests/<file>`.
    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Swift files under `root` whose text contains any of `terms`.
    private func filesContaining(_ terms: [String], under root: URL) throws -> [String] {
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var found: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            if terms.contains(where: text.contains) { found.append(url.lastPathComponent) }
        }
        return found.sorted()
    }

    func test_appAndWidgetSourcesNeverReferenceTheCloudModelOrToolIntents() throws {
        let root = repositoryRoot
        let directories = try FileManager.default.contentsOfDirectory(atPath: root.path)
            .filter { $0 == "Reservoir" || $0.hasPrefix("ReservoirWidget") }
        XCTAssertTrue(directories.contains("Reservoir"), "the scan must find the app sources from \(#filePath)")
        for directory in directories {
            let offenders = try filesContaining(Self.forbidden, under: root.appendingPathComponent(directory))
            XCTAssertEqual(offenders, [], "\(directory) must not use the cloud model or tool intents")
        }
    }

    func test_theScanFindsAForbiddenReference() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("OnDeviceOnlyGuard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        try "let model = PrivateCloudComputeLanguageModel()".write(to: directory.appendingPathComponent("Bad.swift"), atomically: true, encoding: .utf8)
        try "struct Fine {}".write(to: directory.appendingPathComponent("Good.swift"), atomically: true, encoding: .utf8)
        try "struct X: ToolIntent {}".write(to: directory.appendingPathComponent("AlsoBad.swift"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try filesContaining(Self.forbidden, under: directory), ["AlsoBad.swift", "Bad.swift"])
    }
}
