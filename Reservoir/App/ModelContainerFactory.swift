import SwiftData
import UIKit

/// Builds the app's `ModelContainer`, including the corrupt-store recovery that used to live
/// in `ReservoirApp`.
enum ModelContainerFactory {
    struct Result {
        let container: ModelContainer
        /// False only when the real store could not be opened and `container` is the
        /// in-memory fallback: whatever is written to it is gone when the process ends.
        let isPersistent: Bool
    }

    /// Whether it is safe to delete the on-disk store and start fresh. Never when the app was
    /// launched in the background (a background refresh, reservoir-kqy): the device may be
    /// locked, so an unreadable store may only mean protected data is not available yet.
    /// Also false when the state can't be read, so the store is never deleted when unsure.
    @MainActor
    static func liveCanDiscardStore() -> Bool {
        UIApplication.shared.applicationState != .background && UIApplication.shared.isProtectedDataAvailable
    }

    /// A corrupted on-disk store must not permanently lock the user out of a
    /// single-device, no-backend app. If the default store fails to load and
    /// `canDiscardStore()` allows it, try once more against a fresh store file before
    /// falling back to an in-memory container (data loss, but the app stays usable).
    /// Without that permission it goes straight to the fallback and leaves the file alone.
    @MainActor
    static func make(
        storeURL: URL = ModelConfiguration().url,
        canDiscardStore: @MainActor () -> Bool = ModelContainerFactory.liveCanDiscardStore,
        openStore: (Schema) throws -> ModelContainer = { schema in
            try ModelContainer(for: schema, migrationPlan: ReservoirMigrationPlan.self)
        }
    ) -> Result {
        let schema = Schema(versionedSchema: SchemaV12.self)

        #if DEBUG
        if let scenario = UITestScenario.current {
            let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            guard let container = try? ModelContainer(for: schema, configurations: [configuration]) else {
                fatalError("Failed to create in-memory ModelContainer for UI test scenario \(scenario).")
            }
            scenario.seed(into: ModelContext(container))
            // In memory by design, not a degraded store.
            return Result(container: container, isPersistent: true)
        }
        #endif

        if let container = try? openStore(schema) {
            return Result(container: container, isPersistent: true)
        }

        if canDiscardStore() {
            if FileManager.default.fileExists(atPath: storeURL.path) {
                try? FileManager.default.removeItem(at: storeURL)
            }
            if let container = try? openStore(schema) {
                return Result(container: container, isPersistent: true)
            }
        }

        let fallbackConfiguration = ModelConfiguration(isStoredInMemoryOnly: true)
        guard let inMemoryContainer = try? ModelContainer(for: schema, configurations: fallbackConfiguration) else {
            fatalError("Failed to create even an in-memory ModelContainer — SwiftData itself is broken.")
        }
        return Result(container: inMemoryContainer, isPersistent: false)
    }
}
