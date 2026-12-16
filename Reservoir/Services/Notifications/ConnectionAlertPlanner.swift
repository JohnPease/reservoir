import Foundation

/// Pure decision logic for bank connection alerts (reservoir-kqy): which broken connections
/// to announce now, and what the "already handled" record becomes. No I/O;
/// `ConnectionAlertNotifier` applies it.
enum ConnectionAlertPlanner {
    static let threadIdentifier = "connection-alerts"
    static let title = "Bank connection needs attention"

    struct Decision: Equatable {
        /// Broken connections to post a notification for.
        var toNotify: [LinkedItem]
        /// The new record: exactly the currently broken item IDs. A connection that recovers
        /// drops out, so a later break is announced again.
        var record: Set<String>
    }

    /// `brokenItems` are the linked items with `needsAttention`. A break is announced at most
    /// once: only when it is not in `notifiedIDs`, delivery is allowed (`deliver`, false in the
    /// foreground, where the Settings badge already shows it) and notification permission
    /// allows. The record is updated either way, so a break seen without delivery is never
    /// announced later.
    static func decide(
        brokenItems: [LinkedItem],
        notifiedIDs: Set<String>,
        authorization: NotificationAuthorization,
        deliver: Bool
    ) -> Decision {
        let canDeliver = deliver && authorization.allowsDelivery
        return Decision(
            toNotify: canDeliver ? brokenItems.filter { !notifiedIDs.contains($0.itemID) } : [],
            record: Set(brokenItems.map(\.itemID))
        )
    }

    static func content(for item: LinkedItem) -> NotificationContent {
        NotificationContent(
            title: title,
            body: "\(item.institutionName) needs you to sign in again. Tap to reconnect.",
            identifier: "connection-\(item.itemID)",
            threadIdentifier: threadIdentifier,
            deepLink: AppDeepLink.settingsURL
        )
    }
}
