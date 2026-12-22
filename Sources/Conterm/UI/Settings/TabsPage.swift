import SwiftUI

struct TabsPage: View {
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        Form {
            Section {
                Picker(selection: $prefs.tabOrientation) {
                    ForEach(Preferences.TabOrientation.allCases) { Text($0.label).tag($0) }
                } label: {
                    SettingLabel(.tabLayout)
                }
                .pickerStyle(.segmented)
                .id(SettingsEntry.ID.tabLayout)
            }
            Section("Horizontal layout") {
                SettingToggle(.tabNumbersOnly, "Each tab shows its status and number.")
                SettingToggle(.fitTabsToTitles, "Tabs are only as wide as their titles.")
                    .disabled(prefs.tabNumbersOnly)
            }
            Section {
                SettingToggle(.autoHideSidebar, "Move the pointer to the left edge to show it.")
                SettingToggle(.showLayoutSwitcher, "Layout buttons in the toolbar.")
                SettingToggle(.showToolbarCollapse, "A chevron that tucks the toolbar away.")
                AccentRow(id: .accent, accent: $prefs.actionAccent)
                AccentRow(id: .newTabAccent, accent: $prefs.newTabAccent)
            } header: {
                Text("Vertical layout")
            } footer: {
                Text("These have no effect in the horizontal layout.")
            }
        }
    }
}

/// A row of colour dots, like the accent colours in System Settings.
private struct AccentRow: View {
    let id: SettingsEntry.ID
    @Binding var accent: Preferences.ActionAccent

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                ForEach(Preferences.ActionAccent.allCases) { choice in
                    Button { accent = choice } label: {
                        Circle()
                            .fill(choice.fill ?? Color.secondary.opacity(0.6))
                            .strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5)
                            .overlay {
                                if accent == choice { Circle().fill(.white).frame(width: 6, height: 6) }
                            }
                            .frame(width: 16, height: 16)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(name(choice))
                    .accessibilityLabel(name(choice))
                    .accessibilityAddTraits(accent == choice ? .isSelected : [])
                }
            }
        } label: {
            SettingLabel(id)
        }
        .id(id)
    }

    private func name(_ choice: Preferences.ActionAccent) -> String {
        choice == .mono ? "No color" : choice.label
    }
}
