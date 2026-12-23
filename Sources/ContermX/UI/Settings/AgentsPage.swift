import CxCore
import SwiftUI

struct AgentsPage: View {
    // Read from disk when the page appears, not in an initializer, which
    // runs again on every redraw.
    @State private var claude = false
    @State private var codex = false
    @State private var codexAwaitsTrust = false
    @State private var openCode = false
    @State private var gemini = false
    @State private var skill = false

    var body: some View {
        Form {
            Section {
                row(.claude, "Adds hooks to ~/.claude/settings.json.", claude) {
                    $0 ? ClaudeIntegration.install() : ClaudeIntegration.uninstall()
                }
                row(.codex, "Adds hooks to ~/.codex/hooks.json.", codex) {
                    $0 ? CodexIntegration.install() : CodexIntegration.uninstall()
                }
                if codexAwaitsTrust {
                    Label("Type /hooks in Codex and trust the Conterm X entries. Until then Codex ignores them.",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                row(.opencode, "Installs an opencode plugin.", openCode) {
                    $0 ? OpenCodeIntegration.install() : OpenCodeIntegration.uninstall()
                }
                row(.gemini, "Adds hooks to ~/.gemini/settings.json.", gemini) {
                    $0 ? GeminiIntegration.install() : GeminiIntegration.uninstall()
                }
            } header: {
                Text("Show status in panes")
            } footer: {
                Text("Shows whether an agent is working, ready or waiting for you, and returns to its conversation after a restart. Your own hooks and plugins are kept.")
            }
            Section("Tools") {
                SettingToggle(.agentToolBubbles,
                              "Show terraform, kubectl, docker, ssh and git calls beside the agent. Click one for its output.")
                row(.cxSkill, "Teaches Claude Code and Codex to open splits, run commands and read output.", skill) { on in
                    if on {
                        do { try CxSkill.install(home: InstanceState.userHome) } catch { clog("conterm: \(error)") }
                    } else {
                        CxSkill.remove(home: InstanceState.userHome)
                    }
                }
            }
        }
        .onAppear(perform: refresh)
    }

    /// The switch shows what is on disk after the change, not what was asked.
    private func row(_ id: SettingsEntry.ID, _ note: String, _ on: Bool,
                     set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: { set($0); refresh() })) { SettingLabel(id, note) }
            .id(id)
    }

    private func refresh() {
        claude = ClaudeIntegration.isInstalled
        codex = CodexIntegration.isInstalled
        codexAwaitsTrust = CodexIntegration.awaitsTrust
        openCode = OpenCodeIntegration.isInstalled
        gemini = GeminiIntegration.isInstalled
        skill = CxSkill.isInstalled(home: InstanceState.userHome)
    }
}
