import CxCore
import SwiftUI

struct MachinesPage: View {
    @ObservedObject private var net = TailnetModel.shared
    @EnvironmentObject private var prefs: Preferences
    @State private var asksSignOut = false

    var body: some View {
        Form {
            Section {
                account.id(SettingsEntry.ID.tailscaleAccount)
            } footer: {
                if let p = net.problem ?? net.node?.problem.map(TailnetModel.sentence) { Text(p).foregroundStyle(.red) }
            }
            Section {
                Toggle(isOn: Binding(get: { net.here?.on ?? false }, set: { net.setOpen($0) })) {
                    SettingLabel(.tailscale, note)
                }
                .disabled(!net.canOpen && net.here?.on != true || net.changing || CxServer.toolPath == nil)
                .id(SettingsEntry.ID.tailscale)
                Toggle(isOn: Binding(get: { net.startsAtLogin }, set: { net.setStartsAtLogin($0) })) {
                    SettingLabel(.startAtLogin, "Your sessions can be reached before Conterm X is opened.")
                }
                .disabled(net.changing || CxServer.toolPath == nil)
                .id(SettingsEntry.ID.startAtLogin)
            } footer: {
                if let p = net.here?.problem, net.canOpen { Text(TailnetModel.sentence(p)).foregroundStyle(.red) }
            }
            if net.isReachable {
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
        // What comes next here happens elsewhere, so it is asked after.
        .task(id: net.signIn) {
            guard [.approval, .connecting].contains(net.signIn) else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                net.refreshNode()
            }
        }
        .confirmationDialog("Sign out of Tailscale?", isPresented: $asksSignOut) {
            Button("Sign Out", role: .destructive) { net.signOut() }
        } message: {
            Text("Conterm X on this Mac leaves your Tailscale network. Sessions open on other machines keep running there, but you can't reach them from here until you sign in again.")
        }
    }

    // MARK: The account

    @ViewBuilder private var account: some View {
        switch net.signIn {
        case .missing:
            row(net.hasApp ? "Conterm X uses the Tailscale app on this Mac." : "Install Tailscale to reach this Mac's sessions from your other devices.") {}
        case .out:
            row(net.hasApp && net.isReachable ? "Conterm X uses the Tailscale app on this Mac. Signed in here, it works without the app."
                    : "Reach your other machines from here, and this Mac from them. There is nothing else to install.") {
                Button("Sign in with Tailscale") { net.startSignIn() }
            }
        case .starting:
            row("Getting the sign-in page…") { waiting }
        case .browser:
            row("Finish signing in in your browser.") {
                Button("Open Page Again") { net.openPageAgain() }
                waiting
            }
        case .approval:
            row("Signed in\(asWhom). An admin of your Tailscale network has to approve this Mac.") { signOut }
        case .connecting:
            row("Signed in. Connecting…") {
                ProgressView().controlSize(.small)
                signOut
            }
        case .signedIn:
            row("Signed in\(asWhom). This Mac is \(net.node?.name ?? "on your network").") { signOut }
        case .ended:
            row("Your sign-in has ended. Sign in again to reach your machines.") {
                Button("Sign in with Tailscale") { net.startSignIn() }
                signOut
            }
        }
    }

    private var asWhom: String { net.node?.account.map { " as \($0)" } ?? "" }

    @ViewBuilder private var waiting: some View {
        Button("Cancel") { net.cancelSignIn() }.disabled(net.changing)
        ProgressView().controlSize(.small).accessibilityLabel("Waiting for you to sign in")
    }

    private var signOut: some View {
        Button("Sign Out…") { asksSignOut = true }.disabled(net.changing)
    }

    private func row(_ note: String, @ViewBuilder _ controls: () -> some View) -> some View {
        LabeledContent {
            HStack(spacing: 8) { controls() }.disabled(CxServer.toolPath == nil)
        } label: {
            SettingLabel(.tailscaleAccount, note)
        }
    }

    // MARK: This Mac and the others

    private var note: String {
        guard net.canOpen else { return "Your other devices can open this Mac's sessions once Tailscale is set up." }
        guard let h = net.here, h.on, h.listening else { return "Your other devices can open this Mac's sessions, with no ssh to set up." }
        let more = h.allow.isEmpty ? "Only you can connect." : "Also let in: \(h.allow.joined(separator: ", "))."
        return "Open as \(Tailscale.scheme)\(h.name ?? "") to your own devices. \(more)"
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
