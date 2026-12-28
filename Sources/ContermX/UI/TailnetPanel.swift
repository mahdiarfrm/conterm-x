import CxCore
import SwiftUI

extension TailnetModel.Link {
    var title: String {
        switch self {
        case .none: "Not set up"
        case .connected: "Connected"
        case .connecting: "Connecting…"
        case .off: "Tailscale is off"
        case .signedOut: "Tailscale is signed out"
        case .approval: "Waiting for approval"
        case .ended: "Your sign-in has ended"
        }
    }
    /// Nothing changes until the user does something.
    var needsUser: Bool { [.off, .signedOut, .approval, .ended].contains(self) }
}

/// Whether this Mac is on its Tailscale network, at all times: the mark at full
/// strength, or pale with a dot when something is to be done. Not there for who
/// has no Tailscale.
struct TailnetButton: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var net = TailnetModel.shared
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        if net.link != .none {
            Button {
                withAnimation(Theme.Spring.snappy) { state.tailnetOpen.toggle() }
                NSApp.keyWindow?.makeFirstResponder(nil)
            } label: { face }
                .buttonStyle(.pressIcon)
                .onHover { hovering = $0 }
                .help(help)
                .accessibilityLabel(help)
                .animation(still ? nil : Theme.Spring.snappy, value: net.link)
        }
    }

    private var help: String { net.link.needsUser ? net.link.title : "Tailscale: \(net.link.title)" }

    private var face: some View {
        ConnectingMark(size: Glass.bar * 0.4, link: net.link)
            .foregroundStyle(Color.primary.opacity(hovering ? 1 : 0.75))
            .frame(width: Glass.bar - 4, height: Glass.bar - 4)
            .overlay(alignment: .topTrailing) {
                if net.link.needsUser {
                    Circle().fill(Glass.attention).frame(width: Glass.bar * 0.22, height: Glass.bar * 0.22)
                        .padding(Glass.bar * 0.08)
                        .transition(still ? .opacity : .scale.combined(with: .opacity))
                }
            }
            .glassFill(state.tailnetOpen, hovering: hovering)
            .padding(2)
            .contentShape(Capsule())
    }
}

/// The mark, with its strong dots coming one by one while it connects. Without
/// a network that can take hours, so it rests after some seconds.
private struct ConnectingMark: View {
    let size: CGFloat
    let link: TailnetModel.Link
    @State private var strong = 0
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TailscaleMark(size: size, strong: link == .connected ? 4 : link == .connecting ? strong : 0)
            .task(id: link) {
                strong = 0
                guard link == .connecting, !still else { return }
                for step in 0..<60 {
                    guard (try? await Task.sleep(for: .milliseconds(220))) != nil else { return }
                    strong = (step + 1) % 5
                }
                strong = 0
            }
    }
}

/// How this Mac stands on the network, what to do about it, and the machines
/// there are.
struct TailnetPanel: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var net = TailnetModel.shared
    @ObservedObject private var icons = MachineIcons.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                TailscaleMark(size: 13)
                Text("Tailscale").font(Drop.title(15))
                Spacer()
                DropIconButton(symbol: "gearshape", help: "Settings") { close(); SettingsModel.shared.show(.machines) }
                DropIconButton(symbol: "xmark", help: "Close (esc)", action: close)
            }
            .frame(height: 28)
            .padding(.leading, Drop.inset)
            .padding(.trailing, 12)
            .padding(.vertical, 12)
            standing.padding(.horizontal, Drop.inset).padding(.bottom, 14)
            if net.link == .connected { machines }
        }
        .frame(width: Theme.ui(360))
        .glassPanel()
        .keepsTailscaleCurrent()
    }

    private func close() { state.tailnetOpen = false }

    private var standing: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle().fill(net.link == .connected ? Drop.good : net.link.needsUser ? Glass.attention : Color.secondary)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(net.isTurningOn ? "Turning on…" : net.link.title).font(Drop.display(13))
                }
                if let message { Text(message).font(Drop.display(11.5, .regular)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                if let p = net.problem { Text(p).font(Drop.display(11.5, .regular)).foregroundStyle(Drop.bad).fixedSize(horizontal: false, vertical: true) }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            fix
        }
    }

    private var message: String? {
        switch net.link {
        case .connected:
            if let h = net.here, h.on, h.listening, let name = h.name { return "Your devices reach this Mac as \(Tailscale.scheme)\(name)." }
            return "This Mac isn't open to your other devices."
        case .connecting:
            if case .browser = net.signIn { return "Finish signing in in your browser." }
            return net.node?.problem.map(TailnetModel.sentence)
        case .off, .signedOut, .ended: return "Until it is back you can't reach your other machines, and they can't reach this Mac."
        case .approval: return "An admin of your Tailscale network has to approve this Mac."
        case .none: return "Sign in to reach your other machines from here."
        }
    }

    @ViewBuilder private var fix: some View {
        switch net.link {
        case .connected, .approval: EmptyView()
        case .connecting:
            if case .browser = net.signIn { DropButton(title: "Open Page Again") { net.openPageAgain() } }
        case .off:
            if net.isTurningOn { DotMark(label: "Turning on") } else { DropButton(title: "Turn On", prominent: true) { net.turnOn() } }
        case .signedOut where TailnetModel.hasMacApp: DropButton(title: "Open Tailscale", prominent: true) { net.openApp() }
        case .signedOut, .none: DropButton(title: "Sign In", prominent: true) { net.startSignIn() }.disabled(net.changing)
        case .ended: DropButton(title: "Sign In Again", prominent: true) { net.startSignIn() }.disabled(net.changing)
        }
    }

    @ViewBuilder private var machines: some View {
        if net.machines.isEmpty {
            Text("No other Mac or Linux machine is on your network.").font(Drop.display(11.5, .regular)).foregroundStyle(.secondary)
                .padding(.horizontal, Drop.inset).padding(.bottom, 18)
        } else {
            DropScroll(maxHeight: 320) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(net.machines.filter { $0.state != .offline } + net.machines.filter { $0.state == .offline }) { m in
                        if m.state == .ready {
                            DropRow(action: { close(); (NSApp.delegate as? AppDelegate)?.connect(to: m.host, instead: state) }) { row(m) }
                                .help("Go to its sessions")
                        } else { DropRow { row(m) } }
                    }
                    if net.machines.contains(where: { $0.state == .offline }) {
                        Text("A machine is offline when it is shut down, asleep or without a network, or when Tailscale is off there.")
                            .font(Drop.display(11, .regular)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 10).padding(.top, 8)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
            }
        }
    }

    private func row(_ m: TailnetModel.Machine) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icons.symbol(m.host)).font(.system(size: Theme.ui(14), weight: .medium)).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(m.name).font(Drop.display(13, .medium)).lineLimit(1)
                Text(m.says).font(Drop.display(11, .regular)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            if m.state == .ready { Image(systemName: "chevron.right").font(.system(size: Theme.ui(10), weight: .semibold)).foregroundStyle(.secondary) }
        }
        .opacity(m.state == .offline ? 0.6 : 1)
        .accessibilityElement(children: .combine)
    }
}
