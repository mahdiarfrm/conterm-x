import CxCore
import SwiftUI

struct MachinesPage: View {
    @ObservedObject private var net = TailnetModel.shared

    var body: some View {
        Form {
            Section {
                TailscaleAccountRow().id(SettingsEntry.ID.tailscaleAccount)
            } footer: { TailscaleAccountProblem() }
            Section {
                TailscaleOpenRow().id(SettingsEntry.ID.tailscale)
                AddPhoneRow().id(SettingsEntry.ID.addPhone)
                Toggle(isOn: Binding(get: { net.startsAtLogin }, set: { net.setStartsAtLogin($0) })) {
                    SettingLabel(.startAtLogin, "Your sessions can be reached before Conterm X is opened.")
                }
                .disabled(net.changing || CxServer.toolPath == nil)
                .id(SettingsEntry.ID.startAtLogin)
            } footer: { TailscaleOpenProblem() }
            if net.isReachable {
                Section {
                    if net.machines.isEmpty {
                        Text("No other Mac or Linux machine is on your Tailscale network.").foregroundStyle(.secondary)
                    }
                    ForEach(net.machines) { m in
                        LabeledContent {
                            if m.state == .ready {
                                Button("Connect") {
                                    SettingsModel.shared.close()
                                    let app = NSApp.delegate as? AppDelegate
                                    app?.connect(to: m.host, instead: app?.frontTerminal?.state)
                                }
                            }
                        } label: {
                            Text(m.name)
                            Text(says(m))
                        }
                    }
                } header: {
                    Label { Text("Your machines") } icon: { TailscaleMark(size: 11) }.labelStyle(MarkBeside())
                }
            }
        }
        .keepsTailscaleCurrent()
    }

    private func says(_ m: TailnetModel.Machine) -> String {
        let os = m.os == "macOS" ? "Mac" : m.os.capitalized
        return switch m.state {
        case .ready: "\(os), ready"
        case .closed: "\(os), online. Turn on “Open to my devices” there to open sessions on it."
        case .offline: "\(os), offline"
        }
    }
}
