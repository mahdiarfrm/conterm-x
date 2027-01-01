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
                if codexAwaitsTrust, codex { trustNote }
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
                              "Small bubbles beside the agent for commands, files and searches. Click one for its output. Turn off if they are in the way.")
                row(.cxSkill, "Claude Code and Codex know from the start how to open splits, run commands and read output, and which of your machines are there. Just ask. Adds a skill and a hook to their settings.", skill) { on in
                    if on {
                        do { try CxSkill.install(home: InstanceState.userHome) } catch { clog("conterm: \(error)") }
                    } else {
                        CxSkill.remove(home: InstanceState.userHome)
                    }
                }
                if codexAwaitsTrust, skill, !codex { trustNote }
            }
        }
        .onAppear(perform: refresh)
    }

    private var trustNote: some View {
        Label("Type /hooks in Codex and trust the Conterm X entries. Until then Codex ignores them.",
              systemImage: "exclamationmark.triangle")
            .foregroundStyle(.orange)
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
