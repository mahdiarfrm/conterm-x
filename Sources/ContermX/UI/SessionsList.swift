import CxCore
import SwiftUI

/// Every session by the machine that keeps it, behind a button of the tab bar.
/// Choosing one turns this window to it.
struct SessionsButton: View {
    /// How many run that no window here shows.
    let others: Int
    @EnvironmentObject private var state: AppState
    @ObservedObject private var detached = DetachedSessions.shared

    var body: some View {
        GlassButton(symbol: "macwindow.on.rectangle", help: "Sessions and Machines", count: others,
                    tint: detached.running.contains { $0.agent?.phase == .attention } ? .orange : nil) { state.otherSessionsOpen.toggle() }
            .popover(isPresented: $state.otherSessionsOpen, arrowEdge: .bottom) {
                ScrollView {
                    VStack(spacing: Theme.ui(2)) { MachineSections(done: { state.otherSessionsOpen = false }) }
                        .padding(Theme.ui(8))
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(width: Theme.ui(300))
                .frame(maxHeight: 440)
                .onAppear { DetachedSessions.shared.refresh() }
                .keepsTailscaleCurrent()
            }
    }
}

/// The same under the tabs of the vertical layout.
struct SessionsSection: View {
    @ObservedObject private var detached = DetachedSessions.shared

    var body: some View {
        if detached.hasElsewhereToGo { MachineSections().padding(.top, Theme.ui(8)).transition(.opacity) }
    }
}

extension DetachedSessions {
    /// More than the one session that a window shows anyway.
    var hasElsewhereToGo: Bool { machines.count > 1 || !rows.isEmpty || (machines.first?.sessions.count ?? 0) > 1 }
}

private struct MachineSections: View {
    var done: () -> Void = {}
    @EnvironmentObject private var state: AppState
    @ObservedObject private var detached = DetachedSessions.shared
    @ObservedObject private var net = TailnetModel.shared

    /// On the network and open to this one, and not used yet.
    private var unused: [String] {
        net.machines.filter { $0.state == .ready }.map(\.host).filter { h in !detached.machines.contains { $0.host == h } }
    }

    var body: some View {
        ForEach(detached.machines) { m in
            MachineHeader(host: m.host, error: m.error, done: done)
            // What an unreachable one last had can't be opened now.
            if m.error == nil { ForEach(m.sessions) { SessionListRow(session: $0, done: done).transition(.opacity) } }
        }
        ForEach(unused, id: \.self) { MachineHeader(host: $0, error: nil, isNew: true, done: done) }
    }
}

private struct MachineHeader: View {
    let host: String?
    let error: String?
    var isNew = false
    let done: () -> Void
    @EnvironmentObject private var state: AppState

    var body: some View {
        HStack(spacing: Theme.ui(6)) {
            Text(host.map(CxRemote.display) ?? "This Mac").lineLimit(1)
                .foregroundStyle(state.host == host ? .primary : .secondary)
            if error != nil {
                Text("Can't be reached").foregroundStyle(.tertiary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if isNew {
                Button("Connect", action: connect).buttonStyle(.press).foregroundStyle(.secondary)
            } else if error != nil {
                Button("Try Again") { host.map(RemoteHosts.shared.refresh) }.buttonStyle(.press).foregroundStyle(.secondary)
            } else {
                Button { done(); newSession() } label: {
                    Image(systemName: "plus").frame(width: Theme.ui(22), height: Theme.ui(22)).contentShape(Rectangle())
                }
                .buttonStyle(.press).foregroundStyle(.secondary)
                .help("New Session on \(host.map(CxRemote.display) ?? "This Mac")")
                .accessibilityLabel("New session on \(host.map(CxRemote.display) ?? "this Mac")")
            }
        }
        .font(.system(size: Theme.ui(11), weight: .semibold))
        .padding(.horizontal, Theme.ui(10))
        .frame(height: Theme.ui(28))
        .help(error ?? "")
        .accessibilityAddTraits(.isHeader)
        .contextMenu {
            if let host, !isNew {
                Button("Try Again") { RemoteHosts.shared.refresh(host) }
                Button("Forget This Machine") { RemoteHosts.shared.forget(host) }
            }
        }
    }

    private func connect() {
        done()
        host.map { (NSApp.delegate as? AppDelegate)?.connect(to: $0, instead: state) }
    }
    private func newSession() {
        guard let app = NSApp.delegate as? AppDelegate else { return }
        if let host { app.openNewSession(on: host, instead: state) } else { app.openNewWindow(instead: app.controller(of: state)) }
    }
}

private struct SessionListRow: View {
    let session: Cx.SessionInfo
    let done: () -> Void
    @EnvironmentObject private var state: AppState
    @State private var hovering = false

    private var isCurrent: Bool { state.sessionID.uuidString == session.id && state.host == session.host }
    private var isInAWindow: Bool {
        (NSApp.delegate as? AppDelegate)?.windows.contains { $0.state.sessionID.uuidString == session.id && $0.state.host == session.host } == true
    }

    var body: some View {
        Button { open(instead: true) } label: {
            HStack(spacing: Theme.ui(9)) {
                Group {
                    if let agent = session.agent { AgentMark(tool: AgentTool(rawValue: agent.tool) ?? .generic, size: Theme.ui(15)) }
                    else { Image(systemName: "terminal").font(.system(size: Theme.ui(12), weight: .medium)) }
                }
                .frame(width: Theme.ui(18))
                VStack(alignment: .leading, spacing: Theme.ui(1)) {
                    Text(session.name).font(.system(size: Theme.ui(12.5), weight: .medium)).foregroundStyle(.primary)
                    Text(detail).font(.system(size: Theme.ui(11))).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                switch session.agent?.phase {
                case .attention: Circle().fill(.orange).frame(width: Theme.ui(8), height: Theme.ui(8)).transition(.scale)
                case .working: DotSphere(size: Theme.ui(18)).transition(.opacity)
                default: EmptyView()
                }
                if isCurrent { Image(systemName: "checkmark").font(.system(size: Theme.ui(11), weight: .semibold)) }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.ui(10))
            .frame(height: Theme.ui(42))
            .glassFill(isCurrent, hovering: hovering, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .contextMenu {
            Button("Open Here") { open(instead: true) }.disabled(isInAWindow)
            Button("Open in New Window") { open(instead: false) }.disabled(isInAWindow)
            Divider()
            Button("End Session…", role: .destructive) { done(); DetachedSessions.confirmEnd(session) }.disabled(isInAWindow)
        }
    }

    private func open(instead: Bool) {
        done()
        guard !isCurrent else { return }
        // One that has a window comes to the front instead.
        (NSApp.delegate as? AppDelegate)?.openSession(session, instead: instead ? state : nil)
    }

    private var detail: String {
        var here = session
        // It is under its machine's name.
        here.host = nil
        let place = isCurrent ? nil : isInAWindow ? "in another window"
            : session.host != nil && session.open ? "open there" : (session.attached ?? 0) > 0 ? "in use elsewhere" : nil
        return [DetachedSessions.summary(here), place].compactMap { $0 }.joined(separator: " · ")
    }
}
