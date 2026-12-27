import SwiftUI

/// What wants the user, opened from the bell: agents with a question, in any
/// session on any machine, then those at work, then what happened before.
/// Opening it marks everything read.
struct NotificationsOverlay: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var notifications: NotificationStore
    @ObservedObject private var needs = NeedsYou.shared

    var body: some View {
        VStack(spacing: 0) {
            header
            list
        }
        .frame(width: Theme.ui(400))
        .glassPanel()
        .onAppear {
            // Seeing the panel = read.
            DispatchQueue.main.async { notifications.markAllRead() }
        }
    }

    private var summary: String {
        let parts = [needs.waiting.isEmpty ? nil : "\(needs.waiting.count) waiting", needs.working.isEmpty ? nil : "\(needs.working.count) working"]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Needs You").font(Drop.title(15))
                if !summary.isEmpty { Text(summary).font(Drop.display(11, .regular)).foregroundStyle(.secondary) }
            }
            Spacer()
            AddAgentMenu()
            DropIconButton(symbol: "xmark", help: "Close (esc)") { state.notificationsOpen = false }
        }
        .padding(.leading, Drop.inset)
        .padding(.trailing, 12)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var list: some View {
        if notifications.items.isEmpty, needs.waiting.isEmpty, needs.working.isEmpty {
            DropStatement(symbol: "bell", title: "Nothing needs you", message: "Agents that wait for an answer are listed here, from every session and machine.")
        } else {
            DropScroll(maxHeight: 560) {
                VStack(alignment: .leading, spacing: 0) {
                    if !needs.waiting.isEmpty {
                        VStack(spacing: 8) {
                            ForEach(needs.waiting) { a in AskerCard(agent: a) { state.notificationsOpen = false } }
                        }
                        .padding(.horizontal, 4)
                    }
                    if !needs.working.isEmpty {
                        caption("Working")
                        ForEach(needs.working) { a in
                            Button { go(to: a.place) } label: { busy(a) }.buttonStyle(.press).help("Go to it")
                        }
                    }
                    if !notifications.items.isEmpty {
                        HStack {
                            caption("Earlier")
                            Spacer()
                            Button("Clear") { notifications.clearAll() }.buttonStyle(.drop).padding(.top, 8)
                        }
                        ForEach(notifications.items) { n in
                            if let pane = n.pane {
                                Button { go(to: pane) } label: { row(n) }.buttonStyle(.press).help("Go to it")
                            } else { row(n) }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(Drop.display(11, .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func busy(_ a: NeedsYou.Agent) -> some View {
        HStack(spacing: 10) {
            AgentMark(tool: a.tool, size: 16).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(a.about).font(Drop.display(13, .medium))
                AgentPlace(agent: a).font(Drop.display(11, .regular))
            }
            .lineLimit(1)
            Spacer(minLength: 6)
            DotSphere(size: 18)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func go(to pane: PanePlace) {
        state.notificationsOpen = false
        (NSApp.delegate as? AppDelegate)?.show(pane, instead: state)
    }

    private func row(_ n: AppNotification) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Group {
                if n.tool == .generic {
                    Image(systemName: "bell")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                } else {
                    AgentMark(tool: n.tool, size: 16)
                }
            }
            .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(n.title)
                    .font(Drop.display(13, .medium))
                    .lineLimit(1)
                if !n.message.isEmpty {
                    Text(n.message)
                        .font(Drop.display(12, .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if let place = n.place {
                    Text(place)
                        .font(Drop.display(11, .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 6)
            Text(relative(n.date))
                .font(Drop.display(11, .regular))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func relative(_ d: Date) -> String {
        let s = Int(Date().timeIntervalSince(d))
        if s < 5   { return "now" }
        if s < 60  { return "\(s)s" }
        if s < 3600 { return "\(s/60)m" }
        if s < 86400 { return "\(s/3600)h" }
        return "\(s/86400)d"
    }
}
