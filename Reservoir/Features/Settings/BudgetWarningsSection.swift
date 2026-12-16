import SwiftUI
import UIKit

/// The Settings "Notifications" section (reservoir-nka.3): one toggle for budget warnings,
/// and, when iOS notification permission is denied, a hint with a shortcut to iOS Settings.
/// All state and the permission flow live in `BudgetWarningSettings`.
struct BudgetWarningsSection: View {
    @Environment(BudgetWarningSettings.self) private var settings
    @Environment(\.openURL) private var openURL
    /// Whether iOS lets Reservoir refresh in the background (reservoir-kqy). Read when the
    /// section is built, so a change made in iOS Settings shows the next time Settings
    /// renders; a parameter so a test can force each wording.
    private let backgroundRefreshStatus: UIBackgroundRefreshStatus

    init(backgroundRefreshStatus: UIBackgroundRefreshStatus = BudgetWarningsSection.currentBackgroundRefreshStatus) {
        self.backgroundRefreshStatus = backgroundRefreshStatus
    }

    /// The live status, or the one a UI test forces with `UITEST_BACKGROUND_REFRESH_STATUS`.
    static var currentBackgroundRefreshStatus: UIBackgroundRefreshStatus {
        UITestScenario.backgroundRefreshStatusOverride ?? UIApplication.shared.backgroundRefreshStatus
    }

    /// The footer: how often warnings are checked depends on Background App Refresh.
    static func footerText(for status: UIBackgroundRefreshStatus) -> String {
        let notes = "You'll get at most one of each warning per month. Reservoir also tells you when a bank needs you to sign in again."
        if status == .available {
            return "Reservoir checks a few times a day in the background when iOS allows, and whenever you open it. \(notes)"
        }
        return "Background App Refresh is off for Reservoir, so warnings are checked only when you open it. \(notes)"
    }

    var body: some View {
        Section {
            Toggle(isOn: toggleBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Budget warnings")
                    Text("Get a heads-up when this month gets hard to recover or goes over budget.")
                        .font(.footnote)
                        .foregroundStyle(Color("ReservoirTextSecondary"))
                }
            }
            .disabled(settings.isRequesting)
            .accessibilityIdentifier("settings.budgetWarnings.toggle")

            if settings.isAuthorizationDenied {
                Text("Notifications are off for Reservoir in iOS Settings.")
                    .font(.footnote)
                    .foregroundStyle(Color("ReservoirTextSecondary"))
                    .accessibilityIdentifier("settings.budgetWarnings.deniedHint")
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
                .accessibilityIdentifier("settings.budgetWarnings.openSettings")
            }
        } header: {
            Text("Notifications")
        } footer: {
            Text(Self.footerText(for: backgroundRefreshStatus))
                .foregroundStyle(Color("ReservoirTextSecondary"))
                .accessibilityIdentifier("settings.budgetWarnings.footer")
        }
    }

    /// Reads on while the system prompt is up, so the switch doesn't flicker back to off.
    private var toggleBinding: Binding<Bool> {
        Binding(
            get: { settings.isEnabled || settings.isRequesting },
            set: { newValue in Task { await settings.setEnabled(newValue) } }
        )
    }
}
