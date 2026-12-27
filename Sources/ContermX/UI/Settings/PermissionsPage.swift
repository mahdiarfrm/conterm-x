import SwiftUI

/// How things stand; what isn't allowed yet is allowed in the panel, which
/// stays beside System Settings.
struct PermissionsPage: View {
    @ObservedObject private var permissions = Permissions.shared

    var body: some View {
        Form {
            Section {
                row("Full Disk Access", "Open files in protected folders, such as Mail, Safari and backups.", permissions.access?.files)
                row("Screen Recording", "Lets programs and agents take pictures of the screen.", permissions.access?.screen)
            } header: {
                Text("Programs in your terminals")
            } footer: {
                Text(permissions.isUnknown
                     ? "The server that is running is of an earlier version and can't tell what is allowed."
                     : "None of this is needed to use Conterm X. What you allow holds for every program in every session, agents too.")
            }
            Section {
                SettingButton(id: .permissions, note: "Opens the lists in System Settings, and helps to add what belongs in them.",
                              button: "Open…") { PermissionsPanel.shared.show() }
            }
        }
        .onAppear { permissions.start() }
        .onDisappear { permissions.stop() }
    }

    private func row(_ title: String, _ note: String, _ allowed: Bool?) -> some View {
        LabeledContent {
            Text(allowed.map { $0 ? "Allowed" : "Not allowed" } ?? (permissions.isUnknown ? "Can't tell" : "Checking…")).foregroundStyle(.secondary)
        } label: {
            Text(title)
            Text(note)
        }
    }
}
