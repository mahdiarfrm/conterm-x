import CxCore
import SwiftUI

/// What the server keeps running that no window shows: a closed window's
/// shells, or a session started from a phone or with `cx new`.
struct OtherSessionsButton: View {
    let sessions: [Cx.SessionInfo]
    @EnvironmentObject private var state: AppState

    var body: some View {
        GlassButton(symbol: "macwindow.on.rectangle", help: "Other Sessions", count: sessions.count,
                    tint: sessions.contains { $0.agent?.phase == .attention } ? .orange : nil) { state.otherSessionsOpen.toggle() }
            .popover(isPresented: $state.otherSessionsOpen, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Running Without a Window")
                        .font(.system(size: Theme.ui(11), weight: .semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, Theme.ui(10)).padding(.top, Theme.ui(4)).padding(.bottom, Theme.ui(2))
                    ScrollView {
                        VStack(spacing: 2) { ForEach(sessions) { s in OtherSessionRow(session: s) { state.otherSessionsOpen = false } } }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: 360)
                }
                .padding(Theme.ui(8))
                .frame(width: Theme.ui(300))
            }
    }
}

/// The same under the tabs of the vertical layout.
struct OtherSessionsSection: View {
    @ObservedObject private var detached = DetachedSessions.shared

    var body: some View {
        if !detached.running.isEmpty {
            Text("Other Sessions")
                .font(.system(size: Theme.ui(11), weight: .semibold)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.ui(10)).frame(height: Theme.ui(26)).padding(.top, Theme.ui(8))
                .accessibilityAddTraits(.isHeader)
                .transition(.opacity)
            ForEach(detached.running) { OtherSessionRow(session: $0).transition(.opacity) }
        }
    }
}

private struct OtherSessionRow: View {
    let session: Cx.SessionInfo
    var opened: () -> Void = {}
    @State private var hovering = false

    var body: some View {
        Button {
            opened()
            (NSApp.delegate as? AppDelegate)?.openSession(session)
        } label: {
            HStack(spacing: Theme.ui(9)) {
                Group {
                    if let agent = session.agent { AgentMark(tool: AgentTool(rawValue: agent.tool) ?? .generic, size: Theme.ui(15)) }
                    else { Image(systemName: session.host == nil ? "terminal" : "network").font(.system(size: Theme.ui(12), weight: .medium)) }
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
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.ui(10))
            .frame(height: Theme.ui(42))
            .glassFill(false, hovering: hovering, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .onHover { hovering = $0 }
        .help("Open in a new window")
        .contextMenu {
            Button("Open in New Window") { opened(); (NSApp.delegate as? AppDelegate)?.openSession(session) }
            Divider()
            Button("End Session…", role: .destructive) { opened(); DetachedSessions.confirmEnd(session) }
        }
    }

    private var detail: String {
        [DetachedSessions.summary(session), (session.attached ?? 0) > 0 ? "in use elsewhere" : nil].compactMap { $0 }.joined(separator: " · ")
    }
}
