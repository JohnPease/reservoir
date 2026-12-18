import Observation
import SwiftData

/// The app's `ModelContainer` and the `AppServices` built on it, kept together so both can be
/// replaced when a degraded store is recovered.
///
/// At launch the store is opened without ever discarding it: launch can't tell a background
/// refresh on a locked device from a tap on the icon (see
/// `ModelContainerFactory.liveCanDiscardStore`). If it failed to open, the app runs on the
/// in-memory fallback until it becomes active, when `recoverStoreIfNeeded` opens it again
/// and, if it is still unreadable while the device is unlocked, replaces it with a fresh one.
/// That also covers a process started for a background refresh and later opened by the user.
@MainActor
@Observable
final class AppDataStack {
    typealias MakeContainer = @MainActor (_ canDiscardStore: @MainActor () -> Bool) -> ModelContainerFactory.Result
    typealias MakeServices = @MainActor (_ container: ModelContainer, _ isStoreDegraded: Bool) -> AppServices

    private(set) var container: ModelContainer
    private(set) var services: AppServices
    private(set) var isStoreDegraded: Bool

    @ObservationIgnored private let makeContainer: MakeContainer
    @ObservationIgnored private let makeServices: MakeServices
    @ObservationIgnored private let canDiscardStore: @MainActor () -> Bool

    /// `beforeServices` runs after the store is open and before the services are built (the
    /// UI-test resets and seeds, which the import service reads when it is created).
    init(
        makeContainer: @escaping MakeContainer = { ModelContainerFactory.make(canDiscardStore: $0) },
        makeServices: @escaping MakeServices = { AppServices(modelContainer: $0, isStoreDegraded: $1) },
        canDiscardStore: @escaping @MainActor () -> Bool = ModelContainerFactory.liveCanDiscardStore,
        beforeServices: () -> Void = {}
    ) {
        self.makeContainer = makeContainer
        self.makeServices = makeServices
        self.canDiscardStore = canDiscardStore
        let result = makeContainer { false }
        beforeServices()
        container = result.container
        isStoreDegraded = !result.isPersistent
        services = makeServices(result.container, !result.isPersistent)
    }

    /// Call when the app becomes active. Does nothing unless the store is degraded.
    func recoverStoreIfNeeded() {
        guard isStoreDegraded else { return }
        let result = makeContainer(canDiscardStore)
        guard result.isPersistent else { return }
        container = result.container
        isStoreDegraded = false
        services = makeServices(result.container, false)
    }

    /// The scene's background task; reads `services` when it runs, so a recovered stack is used.
    func runBackgroundRefresh() async {
        await services.backgroundRefreshRunner.run()
    }
}
