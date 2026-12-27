import SwiftUI

/// Notification center, opened from the bell: agent events, newest first.
/// Opening it marks everything read.
struct NotificationsOverlay: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var notifications: NotificationStore

    var body: some View {
        VStack(spacing: 0) {
            header
            list
        }
        .frame(width: Theme.ui(380))
        .glassPanel()
        .onAppear {
            // Seeing the panel = read.
            DispatchQueue.main.async { notifications.markAllRead() }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Notifications")
                .font(Drop.title(15))
            Spacer()
            if !notifications.items.isEmpty {
                Button("Clear") { notifications.clearAll() }
                    .buttonStyle(.drop)
            }
            DropIconButton(symbol: "xmark", help: "Close (esc)") { state.notificationsOpen = false }
        }
        .frame(height: 28)
        .padding(.leading, Drop.inset)
        .padding(.trailing, 12)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var list: some View {
        if notifications.items.isEmpty {
            DropStatement(symbol: "bell", title: "No notifications")
        } else {
            DropScroll(maxHeight: 400) {
                VStack(spacing: 0) {
                    ForEach(notifications.items) { n in
                        if let pane = n.pane {
                            Button { go(to: pane) } label: { row(n) }.buttonStyle(.press).help("Go to it")
                        } else { row(n) }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
        }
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
