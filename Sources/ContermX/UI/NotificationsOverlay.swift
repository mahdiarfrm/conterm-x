import SwiftUI

/// What the bell lists: what came since it was last opened, the newest first,
/// then who still waits, and what was before.
struct BellList {
    enum Entry: Identifiable, Equatable {
        case agent(NeedsYou.Agent), note(AppNotification)
        var id: UUID { switch self { case .agent(let a): a.id; case .note(let n): n.id } }
        var date: Date { switch self { case .agent(let a): a.since; case .note(let n): n.date } }
    }
    let new: [Entry], waiting: [NeedsYou.Agent], earlier: [AppNotification]

    init(_ items: [AppNotification], waiting: [NeedsYou.Agent], since looked: Date) {
        // Who waits still is there with the question itself.
        let asking = Set(waiting.map(\.id))
        let notes = items.filter { n in !(n.asks && n.pane.map { asking.contains($0.pane) } == true) }.sorted { $0.date > $1.date }
        new = (waiting.filter { $0.since > looked }.map(Entry.agent) + notes.filter { $0.date > looked }.map(Entry.note)).sorted { $0.date > $1.date }
        self.waiting = waiting.filter { $0.since <= looked }
        earlier = notes.filter { $0.date <= looked }
    }
}

/// Opened from the bell: agents with a question, in any session on any machine,
/// what else has happened, and who is at work. Closing it marks all as read.
struct NotificationsOverlay: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var notifications: NotificationStore
    @ObservedObject private var needs = NeedsYou.shared
    @Environment(\.colorScheme) private var scheme
    @State private var showsAll = false
    private static let most = 5

    var body: some View {
        VStack(spacing: 0) {
            header
            list
        }
        .frame(width: Theme.ui(400))
        .glassPanel()
        // Not as it opens: what is new keeps its place while it is read.
        .onDisappear { notifications.hasRead() }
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
            let list = BellList(notifications.items, waiting: needs.waiting, since: notifications.looked)
            DropScroll(maxHeight: 560) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(list.new) { e in
                        switch e {
                        case .agent(let a): card(a)
                        case .note(let n): entry(n, isNew: true)
                        }
                    }
                    if !list.waiting.isEmpty {
                        if !list.new.isEmpty { caption("Still Waiting") }
                        ForEach(list.waiting) { card($0) }
                    }
                    if !list.earlier.isEmpty {
                        HStack {
                            caption("Earlier")
                            Spacer()
                            Button("Clear") { notifications.clearEarlier() }.buttonStyle(.drop).padding(.top, 8)
                        }
                        ForEach(list.earlier.prefix(showsAll ? .max : Self.most)) { entry($0, isNew: false) }
                        if !showsAll, list.earlier.count > Self.most {
                            Button("\(list.earlier.count - Self.most) more") { showsAll = true }
                                .buttonStyle(.press).font(Drop.display(12, .medium)).foregroundStyle(.secondary)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                        }
                    }
                    if !needs.working.isEmpty {
                        caption("Working")
                        ForEach(needs.working) { a in
                            Button { go(to: a.place) } label: { busy(a) }.buttonStyle(.press).help("Go to it")
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
                .animation(Theme.Spring.snappy, value: list.new.map(\.id))
            }
            .modifier(HoldsStill(ids: list.new.map(\.id) + list.waiting.map(\.id)))
        }
    }

    private func card(_ a: NeedsYou.Agent) -> some View {
        AskerCard(agent: a) { state.notificationsOpen = false }.padding(.horizontal, 4).padding(.bottom, 8)
    }

    @ViewBuilder private func entry(_ n: AppNotification, isNew: Bool) -> some View {
        if let pane = n.pane {
            Button { go(to: pane) } label: { row(n, isNew) }.buttonStyle(.press).help("Go to it")
        } else { row(n, isNew) }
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

    private func row(_ n: AppNotification, _ isNew: Bool) -> some View {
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
            if isNew { Circle().fill(Color.primary).frame(width: 6, height: 6).padding(.top, 5).accessibilityLabel("New") }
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
