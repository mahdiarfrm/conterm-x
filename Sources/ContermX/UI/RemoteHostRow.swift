import CxCore
import SwiftUI

/// A machine that couldn't be asked for its sessions.
struct RemoteHostRow: View {
    let host: String
    let error: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "network.slash")
                .font(.system(size: 11, weight: .medium))
            Text("Can't reach \(CxRemote.display(host))")
                .font(.system(size: 11, weight: .medium, design: .rounded))
            Text(error)
                .font(.system(size: 11, design: .rounded))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
        }
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .help(error)
        .contextMenu {
            Button("Try Again") { RemoteHosts.shared.refresh(host) }
            Button("Forget This Machine") { RemoteHosts.shared.forget(host) }
        }
    }
}

extension CommandPalette {
    @ViewBuilder var unreachableHosts: some View {
        ForEach(detached.unreachable.filter { query.isEmpty || $0.host.localizedCaseInsensitiveContains(query) }, id: \.host) {
            RemoteHostRow(host: $0.host, error: $0.error)
        }
    }

    func startSession(on host: String) {
        use(host)
        (NSApp.delegate as? AppDelegate)?.openNewSession(on: host, instead: state)
    }

    /// To what is going on there, or a new session if nothing is.
    func goTo(_ host: String) {
        use(host)
        (NSApp.delegate as? AppDelegate)?.connect(to: host, instead: state)
    }

    private func use(_ host: String) {
        if CxRemote.tailnetName(host) == nil { SSHRecents.push(host) }
        state.togglePalette()
    }
}
