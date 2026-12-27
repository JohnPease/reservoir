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
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().resolvingSymlinksInPath()
    }

    /// What a scan found: the Swift files containing a term, as paths relative to the base, and how
    /// many Swift files it looked at (a scan that looked at none proves nothing).
    private struct Scan {
        var found: [String]
        var scanned: Int
    }

    /// Swift files under `root` whose text contains any of `terms`, as paths relative to `base`. Both
    /// are resolved through symlinks first (`/tmp` is `/private/tmp`), or the prefix would not strip.
    private func scan(_ terms: [String], under root: URL, relativeTo base: URL? = nil) throws -> Scan {
        let resolvedRoot = root.resolvingSymlinksInPath()
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: resolvedRoot, includingPropertiesForKeys: nil))
        let basePath = (base ?? root).resolvingSymlinksInPath().path + "/"
        var found: [String] = []
        var scanned = 0
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            scanned += 1
            let text = try String(contentsOf: url, encoding: .utf8)
            guard terms.contains(where: text.contains) else { continue }
            let path = url.resolvingSymlinksInPath().path
            XCTAssertTrue(path.hasPrefix(basePath), "\(path) is not under \(basePath)")
            found.append(path.hasPrefix(basePath) ? String(path.dropFirst(basePath.count)) : path)
        }
        return Scan(found: found.sorted(), scanned: scanned)
    }

    private func appDirectories() throws -> [String] {
        let directories = try FileManager.default.contentsOfDirectory(atPath: repositoryRoot.path)
            .filter { $0 == "Reservoir" || $0.hasPrefix("ReservoirWidget") }
        XCTAssertTrue(directories.contains("Reservoir"), "the scan must find the app sources from \(#filePath)")
        return directories
    }

    func test_appAndWidgetSourcesNeverReferenceTheCloudModel() throws {
        var scanned = 0
        for directory in try appDirectories() {
            let result = try scan(Self.cloudModel, under: repositoryRoot.appendingPathComponent(directory), relativeTo: repositoryRoot)
            scanned += result.scanned
            XCTAssertEqual(result.found, [], "\(directory) must not use the cloud model")
        }
        XCTAssertGreaterThan(scanned, 100, "the scan looked at no source files, so it proved nothing")
    }

    func test_toolIntentsAppearOnlyInTheOneAllowedFile() throws {
        var offenders: [String] = []
        var scanned = 0
        for directory in try appDirectories() {
            let result = try scan(Self.toolIntents, under: repositoryRoot.appendingPathComponent(directory), relativeTo: repositoryRoot)
            offenders += result.found
            scanned += result.scanned
        }
        XCTAssertGreaterThan(scanned, 100, "the scan looked at no source files, so it proved nothing")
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
        let cloud = try scan(Self.cloudModel, under: directory)
        XCTAssertEqual(cloud.found, ["Bad.swift"])
        XCTAssertEqual(cloud.scanned, 4)
        XCTAssertEqual(try scan(Self.toolIntents, under: directory).found, ["AlsoBad.swift", "MacroBad.swift"])
    }

    func test_aScanThroughASymlinkStillGivesRelativePaths() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("OnDeviceOnlyGuard-\(UUID().uuidString)")
        let real = directory.appendingPathComponent("real")
        try FileManager.default.createDirectory(at: real.appendingPathComponent("Nested"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        try "let model = PrivateCloudComputeLanguageModel()".write(to: real.appendingPathComponent("Nested/Bad.swift"), atomically: true, encoding: .utf8)
        let link = directory.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        XCTAssertEqual(try scan(Self.cloudModel, under: link).found, ["Nested/Bad.swift"], "not the whole resolved path")
        XCTAssertEqual(try scan(Self.cloudModel, under: link, relativeTo: link).found, ["Nested/Bad.swift"])
        XCTAssertEqual(try scan(Self.cloudModel, under: real.appendingPathComponent("Nested"), relativeTo: link).found, ["Nested/Bad.swift"])
    }

    func test_aScanOfNothingIsCaughtByTheCount() throws {
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("OnDeviceOnlyGuard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: empty) }
        XCTAssertEqual(try scan(Self.cloudModel, under: empty).scanned, 0, "the real tests fail when this is what they get")
    }
}
