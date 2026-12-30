import CxCore
import SwiftUI

extension DetachedSessions {
    /// More than the one session that a window shows anyway.
    var hasElsewhereToGo: Bool { machines.count > 1 || !running.isEmpty || (machines.first?.sessions.filter(\.isRunning).count ?? 0) > 1 }
}

/// Every session by the machine that keeps it. Choosing one turns this window
/// to it; the one it shows has its tabs under it.
struct MachineSections: View {
    var done: () -> Void = {}
    @EnvironmentObject private var state: AppState
    @ObservedObject private var detached = DetachedSessions.shared
    @ObservedObject private var net = TailnetModel.shared

    /// On the network and open to this one, and not used yet.
    private var unused: [String] {
        net.machines.filter { $0.state == .ready }.map(\.host).filter { h in !detached.machines.contains { $0.host == h } }
    }

    private func isHere(_ s: Cx.SessionInfo) -> Bool { s.id == state.sessionID.uuidString && s.host == state.host }

    var body: some View {
        // A session that was just begun isn't on its server's list yet.
        if !detached.machines.contains(where: { $0.error == nil && $0.sessions.contains(where: isHere) }) { CurrentSession(done: done) }
        ForEach(detached.machines) { m in
            MachineHeader(host: m.host, error: m.error, done: done)
            // What an unreachable one last had can't be opened now.
            if m.error == nil { ForEach(DetachedSessions.listed(m.sessions, showing: state.sessionID.uuidString)) { s in
                if isHere(s) { CurrentSession(done: done) } else { SessionListRow(session: s, done: done).transition(.opacity) }
            } }
        }
        ForEach(unused, id: \.self) { MachineHeader(host: $0, error: nil, isNew: true, done: done) }
    }
}

/// The session this window shows: its name with what can be done with it, and
/// its tabs along a line that ties them to it.
private struct CurrentSession: View {
    let done: () -> Void
    @EnvironmentObject private var state: AppState
    @ObservedObject private var detached = DetachedSessions.shared

    var body: some View {
        VStack(spacing: Theme.ui(2)) {
            HStack(spacing: SidebarRow.gap) {
                Image(systemName: "macwindow").font(.system(size: Theme.ui(11.5), weight: .medium)).frame(width: SidebarRow.icon)
                SessionNumber(number: detached.session(of: state)?.number, size: Theme.ui(15))
                Text(state.sessionLabel ?? "This Window").font(.system(size: Theme.ui(12.5), weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Menu { SessionMenuItems() } label: {
                    Image(systemName: "ellipsis").font(.system(size: Theme.ui(11), weight: .semibold))
                        .frame(width: Theme.ui(22), height: Theme.ui(22)).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.press).menuIndicator(.hidden).fixedSize()
                .help("Timeline, sharing and more of this session")
                .accessibilityLabel("This session")
            }
            .padding(.horizontal, SidebarRow.inset)
            .frame(height: SidebarRow.height)
            .contextMenu { SessionMenuItems() }
            SidebarTabs()
                .padding(.leading, SidebarRow.inset + SidebarRow.icon / 2)
                .overlay(alignment: .leading) {
                    Capsule().fill(Theme.ink(0.14, strong: 0.5)).frame(width: 1.5)
                        .padding(.leading, SidebarRow.inset + SidebarRow.icon / 2 - 1).padding(.vertical, Theme.ui(3))
                }
        }
    }
}

private struct MachineHeader: View {
    let host: String?
    let error: String?
    var isNew = false
    let done: () -> Void
    @EnvironmentObject private var state: AppState
    @ObservedObject private var icons = MachineIcons.shared

    var body: some View {
        HStack(spacing: SidebarRow.gap) {
            Image(systemName: icons.symbol(host)).frame(width: SidebarRow.icon)
            Text(MachineName.text(host)).lineLimit(1)
                .foregroundStyle(state.host == host ? .primary : .secondary)
            if error != nil {
                Text("Can't be reached").foregroundStyle(.secondary).lineLimit(1)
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
        .padding(.horizontal, SidebarRow.inset)
        .frame(height: Theme.ui(28))
        .help(error ?? "")
        .accessibilityAddTraits(.isHeader)
        .contextMenu {
            MachineIconMenu(host: host)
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
    @ObservedObject private var news = News.shared
    @State private var hovering = false

    private var isCurrent: Bool { state.sessionID.uuidString == session.id && state.host == session.host }
    private var isInAWindow: Bool { (NSApp.delegate as? AppDelegate)?.shows(session) == true }

    private var word: News.Word? { news.word(of: session.panes) }

    var body: some View {
        Button { open(instead: true) } label: {
            HStack(spacing: SidebarRow.gap) {
                Group {
                    if let agent = session.agent { AgentMark(tool: AgentTool(rawValue: agent.tool) ?? .generic, size: Theme.ui(15)) }
                    else { Image(systemName: "terminal").font(.system(size: Theme.ui(12), weight: .medium)) }
                }
                .frame(width: SidebarRow.icon)
                VStack(alignment: .leading, spacing: Theme.ui(1)) {
                    HStack(spacing: Theme.ui(5)) {
                        SessionNumber(number: session.number, size: Theme.ui(15))
                        Text(session.name).font(.system(size: Theme.ui(12.5), weight: .medium))
                    }
                    .foregroundStyle(.primary)
                    Text(detail).font(.system(size: Theme.ui(11))).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                switch session.agent?.phase {
                case .attention: Circle().fill(Glass.attention).frame(width: Theme.ui(8), height: Theme.ui(8)).transition(.scale)
                case .working: DotSphere(size: Theme.ui(18)).transition(.opacity)
                default: EmptyView()
                }
                if isCurrent { Image(systemName: "checkmark").font(.system(size: Theme.ui(11), weight: .semibold)) }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, SidebarRow.inset)
            .frame(height: SidebarRow.tall)
            .glassFill(isCurrent, hovering: hovering, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
            .modifier(NewsGlow(word: word.flatMap { w in w.place.map { news.arriving.contains($0.pane) } == true ? nil : w }, corner: 10))
        }
        .buttonStyle(.press)
        .signalSpot(.session(session.id))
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
        let place = isCurrent ? nil : DetachedSessions.whereabouts(session)
        return [word?.title ?? DetachedSessions.summary(here), place].compactMap { $0 }.joined(separator: " · ")
    }
}
