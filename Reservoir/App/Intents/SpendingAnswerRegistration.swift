import AppIntents
import Foundation

/// Hands the intent the live answerer, built on the app's own `AppDataStack` (the same instance
/// the scene uses, so a recovered store is picked up). Called once from `ReservoirApp.init`.
@available(iOS 27.0, *)
@MainActor
enum SpendingAnswerRegistration {
    /// The answerer reading `stack`'s store; a degraded (in-memory) store answers with the fixed
    /// "can't read your spending" line rather than an empty history.
    static func makeAnswerer(stack: AppDataStack) -> LiveSpendingAnswerService {
        LiveSpendingAnswerService(datasetProvider: { [stack] in
            guard !stack.isStoreDegraded else { return nil }
            return SpendingDataset.live(
                from: stack.container.mainContext,
                isAccountBackfillComplete: stack.services.importService?.isAccountBackfillComplete ?? true
            )
        })
    }

    static func register(stack: AppDataStack, in manager: AppDependencyManager = .shared) {
        let holder = SpendingAnswererHolder(makeAnswerer(stack: stack))
        manager.add(dependency: holder)
        manager.add(dependency: AnswerSnippetStore())
    }
}
