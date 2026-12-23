import SwiftUI

struct GeneralPage: View {
    @EnvironmentObject private var model: SettingsModel

    var body: some View {
        Form {
            Section("Opening and quitting") {
                SettingToggle(.rememberWindowState, "Reopen at the last position and size.")
                SettingToggle(.confirmBeforeQuit, "Ask first, and offer to bring tabs and panes back.")
            }
            Section("Menu bar") {
                SettingToggle(.menuBarItem, "The X, with your agents and windows a click away.")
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
