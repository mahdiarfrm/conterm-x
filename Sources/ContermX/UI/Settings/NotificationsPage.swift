import SwiftUI

struct NotificationsPage: View {
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        Form {
            Section("Commands") {
                SettingToggle(.commandAlerts,
                              "Show how failed and long commands ended, and notify you when one ends while you're away. Needs shell integration.")
            }
            Section("Agents") {
                SettingToggle(.blinkOnAttention, "The pane's border turns amber while its agent waits for you.")
                SettingToggle(.dockBadge, "How many agents wait for you, in any session.")
            }
            Section("While you were away") {
                SettingToggle(.briefingEnabled, "Finished agents, failed runs, alerts and unreviewed changes.")
                SettingStepper(id: .briefingAfterHours, value: $prefs.briefingAfterHours, range: 1...24) {
                    $0 == 1 ? "1 hour" : "\(Int($0)) hours"
                }
                .disabled(!prefs.briefingEnabled)
            }
        }
    }
}
