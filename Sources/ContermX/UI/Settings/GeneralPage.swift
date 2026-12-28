import SwiftUI

struct GeneralPage: View {
    @EnvironmentObject private var model: SettingsModel
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        Form {
            Section("Opening and quitting") {
                SettingToggle(.rememberWindowState, "Open them again with their tabs and panes, where they were.")
                SettingToggle(.staysInBackground, "The app stays in the Dock without windows, and you still hear from your agents.")
            }
            Section("From other apps") {
                SettingToggle(.menuBarItem, "The X, with your agents and windows a click away.")
                SettingToggle(.quickTerminal, "One terminal that slides down over any app. Its shell runs on while it is hidden.")
                QuickTerminalKeyRow()
            }
            Section("Sound") {
                SettingToggle(.soundEffects, "Tabs, panes, copying, panels and agents each have their own.")
                SettingSlider(id: .soundVolume, value: $prefs.soundVolume, range: 0.1...1, step: 0.1) {
                    "\(Int(($0 * 100).rounded()))%"
                }
                .disabled(!prefs.soundEffects)
                .onChange(of: prefs.soundVolume) { Sounds.play(.copy) }
            }
            Section("Privacy") {
                SettingButton(id: .permissions,
                              note: "What programs in your terminals may do, such as open protected folders. Conterm X needs none of it.",
                              button: "Open…") { PermissionsPanel.shared.show() }
            }
            Section("Welcome") {
                SettingToggle(.launchAnimation, "Play the intro at startup.")
                LabeledContent("Preview the animation") {
                    Button("Play") { inTerminal { $0.launchOverlayVisible = true } }
                }
                SettingButton(id: .setup, note: "The pages from the first launch: look, devices and agents.", button: "Open") {
                    inTerminal { $0.setupWizardVisible = true }
                }
            }
            if UpdateChecker.isOffered {
                Section("Updates") {
                    SettingToggle(.autoCheckUpdates, "Once a day. A new version is offered in the toolbar, never installed unasked.")
                    SettingButton(id: .checkUpdates,
                                  note: "You have version \(UpdateChecker.shared.currentVersion).",
                                  button: "Check now") {
                        UpdateChecker.shared.check()
                    }
                }
            }
            Section("Backup") {
                SettingButton(id: .backup, note: "Sessions, settings and config in one file.",
                              button: "Back up…") { BackupStore.exportWithPanel() }
                SettingButton(id: .restore, note: "Conterm X relaunches to apply it.",
                              button: "Restore…") { BackupStore.restoreWithPanel() }
            }
        }
    }

    /// Both play over a terminal window, so it comes to the front.
    private func inTerminal(_ change: (AppState) -> Void) {
        guard let terminal = model.terminal else { return }
        terminal.ownWindow?.makeKeyAndOrderFront(nil)
        change(terminal)
    }
}
