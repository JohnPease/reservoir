import XCTest
import SwiftData
@testable import Reservoir

@MainActor
final class ModelContainerFactoryTests: XCTestCase {
    private let garbage = Data("not a sqlite database".utf8)
    private var directory: URL!
    private var storeURL: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ModelContainerFactoryTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        storeURL = directory.appendingPathComponent("test.store")
        try garbage.write(to: storeURL)
        addTeardownBlock { [directory] in try? FileManager.default.removeItem(at: directory!) }
    }

    private func make(canDiscardStore: Bool) -> ModelContainerFactory.Result {
        let url = storeURL!
        return ModelContainerFactory.make(
            storeURL: url,
            canDiscardStore: { canDiscardStore },
            openStore: { schema in
                try ModelContainer(
                    for: schema, migrationPlan: ReservoirMigrationPlan.self,
                    configurations: ModelConfiguration(schema: schema, url: url)
                )
            }
        )
    }

    func testCorruptStoreIsReplacedWhenDiscardingIsAllowed() throws {
        let result = make(canDiscardStore: true)
        XCTAssertTrue(result.isPersistent)
        XCTAssertNotEqual(try Data(contentsOf: storeURL), garbage)
    }

    func testCorruptStoreIsLeftAloneWhenDiscardingIsNotAllowed() throws {
        let result = make(canDiscardStore: false)
        XCTAssertFalse(result.isPersistent)
        XCTAssertEqual(try Data(contentsOf: storeURL), garbage)
    }

    func testHealthyStoreOpensWithoutAskingToDiscard() throws {
        try FileManager.default.removeItem(at: storeURL)
        var asked = false
        let url = storeURL!
        let result = ModelContainerFactory.make(
            storeURL: url,
            canDiscardStore: { asked = true; return false },
            openStore: { schema in
                try ModelContainer(
                    for: schema, migrationPlan: ReservoirMigrationPlan.self,
                    configurations: ModelConfiguration(schema: schema, url: url)
                )
            }
        )
        XCTAssertTrue(result.isPersistent)
        XCTAssertFalse(asked)
    }
}
