import SwiftUI

struct AdvancedPage: View {
    @EnvironmentObject private var prefs: Preferences
    @State private var linked = SetupAssistant.isLinkedToGhostty()

    private let path = InstanceState.configPath("config")

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    Button("Open") { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
                    Menu("More") {
                        Button("Show in Finder") {
                            NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
                        }
                        Divider()
                        Button("Link to Ghostty config") { rewrite(SetupAssistant.linkGhosttyConfig) }
                            .disabled(!SetupAssistant.ghosttyConfigExists())
                        Button("Reset to defaults") { rewrite(SetupAssistant.writeFreshConfig) }
                    }
                    .fixedSize()
                } label: {
                    SettingLabel(.config, (path as NSString).abbreviatingWithTildeInPath)
                    Text(linked ? "Includes your Ghostty config." : "Your Ghostty config is not read.")
                }
                .id(SettingsEntry.ID.config)
                SettingButton(id: .reloadConfig, note: "Read the file again and apply it to open terminals.",
                              button: "Reload") {
                    (NSApp.delegate as? AppDelegate)?.reloadConfigAndReapplyBlur()
                    prefs.refreshPaneBlurFromConfig()
                }
                SettingToggle(.useDefaultConfig, "Turn on to see whether the file causes a problem. It isn't changed, and the built-in defaults are used.")
            }
            Section {
                ConfigEditor(path: path)
            } header: {
                Text("Edit config")
            } footer: {
                Text("Uses Ghostty's syntax, such as background-blur = 20. Reload to apply what you saved.")
            }
            .id(SettingsEntry.ID.backgroundBlur)
            Section("Diagnostics") {
                SettingToggle(.diagnosticLogging, "Write internal events to a log file.")
                LabeledContent("Log file") {
                    Button("Show in Finder") { DiagnosticLog.reveal() }
                }
            }
        }
    }

    private func rewrite(_ change: () -> Void) {
        change()
        linked = SetupAssistant.isLinkedToGhostty()
        (NSApp.delegate as? AppDelegate)?.reloadConfigAndReapplyBlur()
    }
}

private struct ConfigEditor: View {
    let path: String
    @State private var text = ""
    @State private var stored = ""
    @State private var failed = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            TextEditor(text: $text)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .frame(height: 240)
                .accessibilityLabel("Config file")
            HStack {
                if failed {
                    Label("Couldn't save the file", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
                Spacer()
                Button("Save", action: save).disabled(text == stored)
            }
        }
        .task {
            // Off the main thread: the file can be large.
            let path = path
            stored = await Task.detached { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }.value
            text = stored
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                    withIntermediateDirectories: true)
            try text.write(toFile: path, atomically: true, encoding: .utf8)
            stored = text
            failed = false
        } catch {
            failed = true
        }
    }
}
