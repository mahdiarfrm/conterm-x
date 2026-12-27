import CxCore
import SwiftUI

struct MachinesPage: View {
    @ObservedObject private var net = TailnetModel.shared
    @ObservedObject private var auto = AutoConnect.shared
    @ObservedObject private var icons = MachineIcons.shared

    var body: some View {
        Form {
            Section {
                TailscaleAccountRow().id(SettingsEntry.ID.tailscaleAccount)
            } footer: { TailscaleAccountProblem() }
            Section {
                AutoConnectRow().id(SettingsEntry.ID.connectMachines)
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
                            if auto.isOn, m.isOwn, !auto.hidden.contains(m.host) {
                                Button("Hide") { RemoteHosts.shared.forget(m.host) }
                            }
                            if m.state == .ready {
                                Button("Connect") {
                                    SettingsModel.shared.close()
                                    let app = NSApp.delegate as? AppDelegate
                                    app?.connect(to: m.host, instead: app?.frontTerminal?.state)
                                }
                            }
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(m.name)
                                    Text(says(m)).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: icons.symbol(m.host)).foregroundStyle(.primary)
                            }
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
        if auto.isOn, auto.hidden.contains(m.host) { return "\(os), hidden. Connect to have it back." }
        return switch m.state {
        case .ready: "\(os), ready"
        case .closed: "\(os), online. Turn on “Open to my devices” there to open sessions on it."
        case .offline: "\(os), offline"
        }
    }
}
