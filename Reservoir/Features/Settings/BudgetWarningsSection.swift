import SwiftUI
import UIKit

/// The Settings "Notifications" section (reservoir-nka.3): one toggle for budget warnings,
/// and, when iOS notification permission is denied, a hint with a shortcut to iOS Settings.
/// All state and the permission flow live in `BudgetWarningSettings`.
struct BudgetWarningsSection: View {
    @Environment(BudgetWarningSettings.self) private var settings
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    /// Whether iOS lets Reservoir refresh in the background (reservoir-kqy). Kept current
    /// while Settings is showing, since it is changed in iOS Settings and the user comes
    /// straight back here.
    @State private var backgroundRefreshStatus: UIBackgroundRefreshStatus
    /// Low Power Mode pauses background refresh. Kept current while Settings is showing, since
    /// it is usually switched from Control Center without leaving the app.
    @State private var isLowPowerMode: Bool

    init(
        backgroundRefreshStatus: UIBackgroundRefreshStatus = BudgetWarningsSection.currentBackgroundRefreshStatus,
        isLowPowerMode: Bool = BudgetWarningsSection.currentLowPowerMode
    ) {
        _backgroundRefreshStatus = State(initialValue: backgroundRefreshStatus)
        _isLowPowerMode = State(initialValue: isLowPowerMode)
    }

    /// The live status, or the one a UI test forces with `UITEST_BACKGROUND_REFRESH_STATUS`.
    static var currentBackgroundRefreshStatus: UIBackgroundRefreshStatus {
        UITestScenario.backgroundRefreshStatusOverride ?? UIApplication.shared.backgroundRefreshStatus
    }

    /// The live setting, or the one a UI test forces with `UITEST_LOW_POWER_MODE`.
    static var currentLowPowerMode: Bool {
        UITestScenario.lowPowerModeOverride ?? ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    /// The footer: how often warnings are checked depends on Background App Refresh and Low
    /// Power Mode. A force-quit can't be detected, so the normal wording mentions it.
    static func footerText(for status: UIBackgroundRefreshStatus, isLowPowerMode: Bool) -> String {
        let notes = "You'll get at most one of each warning per month. Reservoir also tells you when a bank needs you to sign in again."
        guard status == .available else {
            return "Background App Refresh is off for Reservoir, so warnings are checked only when you open it. \(notes)"
        }
        if isLowPowerMode {
            return "Low Power Mode is on, so background checks are paused and warnings are checked only when you open Reservoir. \(notes)"
        }
        return "Reservoir checks a few times a day in the background when iOS allows, and whenever you open it. "
            + "Background checks pause in Low Power Mode and after you swipe Reservoir away in the app switcher. \(notes)"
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
            Text(Self.footerText(for: backgroundRefreshStatus, isLowPowerMode: isLowPowerMode))
                .foregroundStyle(Color("ReservoirTextSecondary"))
                .accessibilityIdentifier("settings.budgetWarnings.footer")
        }
        .onReceive(
            NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)
        ) { _ in
            isLowPowerMode = Self.currentLowPowerMode
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.backgroundRefreshStatusDidChangeNotification)) { _ in
            backgroundRefreshStatus = Self.currentBackgroundRefreshStatus
        }
        // Backstop for a change made while the app was suspended.
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            backgroundRefreshStatus = Self.currentBackgroundRefreshStatus
            isLowPowerMode = Self.currentLowPowerMode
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
