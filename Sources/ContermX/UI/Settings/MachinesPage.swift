import CxCore
import SwiftUI

struct MachinesPage: View {
    @ObservedObject private var net = TailnetModel.shared
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { net.here?.on ?? false }, set: { net.setOpen($0) })) {
                    SettingLabel(.tailscale, note)
                }
                .disabled(!net.isInstalled || net.changing || CxServer.toolPath == nil)
                .id(SettingsEntry.ID.tailscale)
                Toggle(isOn: Binding(get: { net.startsAtLogin }, set: { net.setStartsAtLogin($0) })) {
                    SettingLabel(.startAtLogin, "Your sessions can be reached before Conterm X is opened.")
                }
                .disabled(net.changing || CxServer.toolPath == nil)
                .id(SettingsEntry.ID.startAtLogin)
            } footer: {
                if let p = net.problem ?? net.here?.problem { Text(p).foregroundStyle(.red) }
            }
            if net.isInstalled {
                Section("Your machines") {
                    if net.machines.isEmpty {
                        Text("No other Mac or Linux machine is on your Tailscale network.").foregroundStyle(.secondary)
                    }
                    ForEach(net.machines) { m in
                        LabeledContent {
                            if m.state == .ready {
                                Button("New Session") {
                                    SettingsModel.shared.close()
                                    (NSApp.delegate as? AppDelegate)?.openNewSession(on: m.host)
                                }
                            }
                        } label: {
                            Text(m.name)
                            Text(says(m))
                        }
                    }
                }
            }
        }
        .onAppear { net.refresh() }
    }

    private var note: String {
        guard net.isInstalled else { return "Install Tailscale to reach this Mac's sessions from your other devices." }
        guard let h = net.here, h.on, h.listening else { return "Your other devices can open this Mac's sessions, with no ssh to set up." }
        let more = h.allow.isEmpty ? "Only you can connect." : "Also let in: \(h.allow.joined(separator: ", "))."
        return "Open as \(Tailscale.scheme)\(h.name ?? "") to your own devices. \(more)"
    }

    private func says(_ m: TailnetModel.Machine) -> String {
        let os = m.os == "macOS" ? "Mac" : m.os.capitalized
        return switch m.state {
        case .ready: "\(os), ready"
        case .closed: "\(os), online. Turn this setting on there to open sessions on it."
        case .offline: "\(os), offline"
        }
    }
}
