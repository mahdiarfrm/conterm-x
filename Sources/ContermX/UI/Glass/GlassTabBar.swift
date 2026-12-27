import CxCore
import SwiftUI

/// The top row in the horizontal layout: the session, a bubble per tab, and
/// the window's few actions.
struct GlassTabBar: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var prefs: Preferences
    @EnvironmentObject var tabGroups: TabGroupStore
    @ObservedObject private var updates = UpdateChecker.shared
    @State private var fullScreen = false

    /// Bubbles are centred on the traffic lights.
    private static let lightsCentre: CGFloat = 25
    static var topInset: CGFloat { max(4, lightsCentre - Glass.bar / 2) }

    var body: some View {
        GlassGroup {
            HStack(spacing: Glass.gap) {
                SessionBubble()
                // What is left between the two ends, measured, so tabs never
                // push the window wider.
                GeometryReader { p in
                    HStack(spacing: Glass.gap) {
                        tabs(room: p.size.width - Glass.bar - Glass.gap)
                        GlassButton(symbol: "plus", help: "New Tab (⌘T)") { state.addTab() }
                            .glassBubble()
                    }
                }
                if updates.wantsAttention { UpdateButton().glassBubble() }
                if prefs.showLayoutSwitcher { LayoutSwitcher().glassBubble() }
                BarActions().glassBubble()
            }
        }
        .padding(.leading, fullScreen ? Glass.gap : 94)
        .padding(.trailing, Glass.gap)
        .frame(height: Glass.bar)
        .padding(.top, Self.topInset)
        // The window may have been there before what it shows now.
        .onAppear { fullScreen = state.ownWindow?.styleMask.contains(.fullScreen) == true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { if isOurs($0) { fullScreen = true } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { if isOurs($0) { fullScreen = false } }
    }

    private func isOurs(_ n: Notification) -> Bool {
        (NSApp.delegate as? AppDelegate)?.windows.first { $0.state === state }?.window === n.object as? NSWindow
    }

    // MARK: Tabs

    /// Loose tabs, then each group behind its name.
    private var ordered: [(group: TabGroup?, tabs: [Tab])] {
        [(nil, state.tabs.filter { tabGroups.group(id: $0.groupID) == nil })]
            + tabGroups.groups.map { g in (g, state.tabs.filter { $0.groupID == g.id }) }.filter { !$0.1.isEmpty }
    }

    private func tabs(room: CGFloat) -> some View {
        let rows = ordered
        let all = rows.flatMap(\.tabs)
        let names = rows.compactMap(\.group).reduce(0) { $0 + GroupBubble.width($1.name) + Glass.gap }
        let widths = TabWidths.fit(ideal: all.map { TabBubble.idealWidth($0) }, room: room - names, gap: Glass.gap,
                                   style: prefs.tabNumbersOnly ? .numbers : prefs.fitTabsToTitles ? .titles : .equal)
        let width = Dictionary(uniqueKeysWithValues: zip(all.map(\.id), widths))
        let total = widths.reduce(names) { $0 + $1 + Glass.gap } - Glass.gap
        return ScrollViewReader { scroll in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Glass.gap) {
                    ForEach(rows, id: \.group?.id) { row in
                        if let g = row.group { GroupBubble(group: g, tabs: row.tabs) { drop($0, into: g) } }
                        ForEach(row.tabs) { tab in
                            TabBubble(tab: tab, width: width[tab.id] ?? TabWidths.least,
                                      tint: row.group.map { TabGroup.color(forKey: $0.colorKey) })
                                .modifier(TabDropTarget(accent: .primary.opacity(0.5), corner: Glass.bar / 2) { id in
                                    withAnimation(Theme.Spring.snappy) { state.place(id, on: tab, in: tabGroups) }
                                })
                                .id(tab.id)
                        }
                    }
                }
            }
            .scrollDisabled(total <= room)
            .scrollClipDisabled(total <= room)
            .onChange(of: state.selectedID) { _, id in
                if let id { withAnimation(Theme.Spring.snappy) { scroll.scrollTo(id) } }
            }
        }
        // No wider than the tabs, so the + sits right after the last one.
        .frame(width: max(0, min(total, room)))
        .background(WindowDragBlocker())
        .animation(Theme.Spring.snappy, value: state.tabs.map(\.id))
        .animation(Theme.Spring.snappy, value: state.tabs.map(\.groupID))
        .animation(Theme.Spring.snappy, value: state.selectedID)
    }

    private func drop(_ id: UUID, into group: TabGroup) {
        guard let tab = state.tabs.first(where: { $0.id == id }) else { return }
        withAnimation(Theme.Spring.snappy) { tabGroups.assign(tab, to: group.id) }
    }
}

/// How wide each tab is.
enum TabWidths {
    enum Style { case equal, titles, numbers }
    /// Room for a mark and a number.
    static var least: CGFloat { Theme.ui(46) }
    static var most: CGFloat { Theme.ui(230) }

    /// Equal shares, or each to its title with only the longest cut back.
    /// When even the least doesn't fit the row scrolls.
    static func fit(ideal: [CGFloat], room: CGFloat, gap: CGFloat, style: Style) -> [CGFloat] {
        guard !ideal.isEmpty else { return [] }
        let free = room - gap * CGFloat(ideal.count - 1)
        switch style {
        case .numbers: return ideal.map { _ in least }
        case .equal:
            let share = (free / CGFloat(ideal.count)).rounded(.down)
            return ideal.map { _ in min(max(share, least), most) }
        case .titles:
            let want = ideal.map { min(max($0, least), most) }
            guard want.reduce(0, +) > free else { return want }
            // Fill from the shortest up; whoever is longer shares the rest.
            var left = free, cap = most
            for (i, w) in want.sorted().enumerated() {
                cap = left / CGFloat(want.count - i)
                if w > cap { break }
                left -= w
            }
            return want.map { max(min($0, cap.rounded(.down)), least) }
        }
    }
}

/// One tab.
struct TabBubble: View {
    @ObservedObject var tab: Tab
    let width: CGFloat
    var tint: Color?
    @EnvironmentObject var state: AppState
    @EnvironmentObject var tabGroups: TabGroupStore
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.controlActiveState) private var active
    @State private var hovering = false

    private var selected: Bool { state.selectedID == tab.id }
    private var number: Int { (state.tabs.firstIndex { $0.id == tab.id } ?? 0) + 1 }
    private var narrow: Bool { width < Theme.ui(58) }
    /// Too tight to spend on the shortcut: the name gets the room, and the X
    /// lies over its end under the pointer.
    private var tight: Bool { width < Theme.ui(120) }
    private static var side: CGFloat { Theme.ui(12) }
    private static var trailing: CGFloat { Theme.ui(26) }

    static func idealWidth(_ tab: Tab) -> CGFloat {
        let n = TabName(tab)
        let font = NSFont.systemFont(ofSize: Theme.ui(12.5), weight: .semibold)
        let text = [n.main, n.detail].filter { !$0.isEmpty }.joined(separator: " ")
        return ceil((text as NSString).size(withAttributes: [.font: font]).width) + side + trailing + Theme.ui(24)
    }

    var body: some View {
        HStack(spacing: Theme.ui(7)) {
            if !(narrow && tab.agentPhase == .working) { TabMark(tab: tab) }
            if narrow, tab.agentPhase == .working {
                DotSphere(size: Theme.ui(18))
            } else if narrow, tab.agentTool == nil {
                Text("\(number)").monospacedDigit()
            } else if !narrow {
                PaneNamed(tab: tab, tree: tab.paneTree)
                Spacer(minLength: 0)
            }
        }
        .font(.system(size: Theme.ui(12.5), weight: selected ? .semibold : .medium))
        .foregroundStyle(selected ? .primary : .secondary)
        .padding(.leading, narrow ? 0 : Self.side)
        .padding(.trailing, narrow ? 0 : tight && !hovering && tab.agentPhase != .working ? Self.side : Self.trailing)
        .frame(width: width, height: Glass.bar)
        .overlay(alignment: .trailing) {
            if !narrow, hovering || !tight || tab.agentPhase == .working {
                TabEnd(tab: tab, number: number, hovering: hovering).frame(width: Self.trailing).padding(.trailing, Theme.ui(3))
            }
        }
        // Glass loses its tint in a window behind others; the fill keeps the
        // selection readable there.
        .glassFill(selected && active == .inactive, hovering: hovering && !selected)
        .glassBubble(selected ? .selected : tint.map { .tinted($0.opacity(0.5)) } ?? .plain)
        .overlay(alignment: .bottom) {
            // A selected tab keeps its group's colour as a line.
            if selected, let tint { Capsule().fill(tint).frame(width: Theme.ui(16), height: 2).padding(.bottom, 3) }
        }
        .contentShape(Capsule())
        // Selects on the press itself, and starts a drag if it travels.
        .overlay {
            ClickCatcher(onSingle: { state.select(tab.id) }, onDouble: {},
                         trailingZoneWidth: hovering && !narrow ? Self.trailing : 0,
                         onTrailingClick: { state.closeTab(tab) },
                         dragPayload: TabDrag.payload(for: tab.id), dragCornerRadius: Glass.bar / 2)
        }
        .onHover { hovering = $0 }
        .animation(still ? nil : Theme.Spring.snappy, value: hovering)
        .modifier(TabActions(tab: tab, selected: selected))
        .transition(still ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
    }
}

/// A tab's end: the agent at work in it or else its shortcut at rest, and the
/// way to close it under the pointer.
struct TabEnd: View {
    @ObservedObject var tab: Tab
    let number: Int
    let hovering: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            if hovering {
                Image(systemName: "xmark").font(.system(size: Theme.ui(9.5), weight: .bold)).foregroundStyle(.secondary)
                    .transition(swap)
            } else if tab.agentPhase == .working {
                DotSphere(size: Theme.ui(18)).transition(swap)
            } else if number <= 9 {
                Text("⌘\(number)").font(.system(size: Theme.ui(10.5), weight: .medium)).foregroundStyle(.tertiary)
                    .transition(.opacity)
            }
        }
        .animation(Theme.Spring.snappy, value: hovering)
        .animation(Theme.Spring.snappy, value: tab.agentPhase)
    }

    private var swap: AnyTransition { still ? .opacity : .scale(scale: 0.3).combined(with: .opacity) }
}

/// What can be done with a tab besides selecting it, by menu and VoiceOver.
struct TabActions: ViewModifier {
    @ObservedObject var tab: Tab
    let selected: Bool
    @EnvironmentObject var state: AppState

    func body(content: Content) -> some View {
        let name = TabName(tab).full
        content
            .contextMenu {
                Button("Rename…") { state.beginRename(tab) }
                Button("Copy Tab Link") { (NSApp.delegate as? AppDelegate)?.copyLink(to: state, tab: tab) }
                Button("Close Tab") { state.closeTab(tab) }
                Divider()
                TabGroupMenu(tab: tab)
            }
            .help(name)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name + (tab.agentPhase == .attention ? ", an agent needs you" : ""))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { state.select(tab.id) }
            .accessibilityAction(named: "Close") { state.closeTab(tab) }
    }
}

/// What a tab is called: its own name if it was given one, else where it is.
@MainActor
struct TabName {
    let main: String
    let detail: String
    let full: String

    /// `pane`: one of its panes, when not the active one.
    init(_ tab: Tab, pane: Pane? = nil) {
        let pane = pane ?? tab.paneTree.activePane, n = tab.paneTree.root.leaves().count
        let host = pane?.awayHost
        let path = pane?.cwd.map { ($0 as NSString).abbreviatingWithTildeInPath }
        let place = host ?? path.map { $0 == "~" ? $0 : ($0 as NSString).lastPathComponent }
        let named = tab.customTitle && !tab.title.isEmpty
        // An open agent's chat says more than the folder it is in.
        let topic = pane?.agent.phase == .idle ? nil : pane?.agentTopic
        let called = named ? tab.title : topic
        main = called ?? place ?? tab.title
        detail = called != nil ? place ?? "" : n > 1 ? "\(n) panes" : ""
        full = [called, host, path].compactMap { $0 }.joined(separator: " · ")
    }
}

/// The name, following the active pane as it moves about.
struct PaneNamed: View {
    @ObservedObject var tab: Tab
    @ObservedObject var tree: PaneTree
    /// The name only, for a row that says the rest below it.
    var brief = false

    var body: some View {
        if let pane = tree.activePane { Label(tab: tab, pane: pane, brief: brief) } else { Text(tab.title) }
    }

    private struct Label: View {
        @ObservedObject var tab: Tab
        @ObservedObject var pane: Pane
        let brief: Bool
        @Environment(\.accessibilityReduceMotion) private var still

        var body: some View {
            let n = TabName(tab)
            HStack(spacing: Theme.ui(5)) {
                Text(n.main).layoutPriority(1).contentTransition(.numericText(countsDown: pane.wentUp))
                if !brief, !n.detail.isEmpty { Text(n.detail).fontWeight(.regular).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            .animation(still ? nil : Theme.Spring.snappy, value: n.main)
        }
    }
}

/// The agent open in the tab, with an orange dot while it needs you. One at
/// work shows at the tab's end.
struct TabMark: View {
    @ObservedObject var tab: Tab
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.controlActiveState) private var active
    @EnvironmentObject var prefs: Preferences

    var body: some View {
        if let tool = tab.agentTool {
            AgentMark(tool: tool, size: Theme.ui(15))
                .overlay(alignment: .bottomTrailing) {
                    if tab.agentPhase == .attention {
                        dot.frame(width: Theme.ui(8), height: Theme.ui(8)).offset(x: Theme.ui(3), y: Theme.ui(2))
                    }
                }
                .transition(.scale(scale: 0.4).combined(with: .opacity))
        }
    }

    @ViewBuilder private var dot: some View {
        if prefs.blinkOnAttention, !still, active == .key {
            AttentionPulse(layers: [.init(shape: .circle, color: .systemOrange, opacity: 0.45...1)], period: 1.8)
        } else { Circle().fill(.orange) }
    }
}

/// A group's name, ahead of its tabs.
private struct GroupBubble: View {
    let group: TabGroup
    let tabs: [Tab]
    let onDrop: @MainActor (UUID) -> Void
    @EnvironmentObject var state: AppState
    @EnvironmentObject var tabGroups: TabGroupStore

    private static var font: NSFont { .systemFont(ofSize: Theme.ui(12), weight: .semibold) }
    static func width(_ name: String) -> CGFloat {
        min(ceil((name as NSString).size(withAttributes: [.font: font]).width), Theme.ui(120)) + Theme.ui(24)
    }

    var body: some View {
        Button { state.beginRenameGroup(group.id) } label: {
            Text(group.name)
                .font(Font(Self.font))
                .lineLimit(1)
                .padding(.horizontal, Theme.ui(12))
                .frame(width: Self.width(group.name), height: Glass.bar)
                .contentShape(Capsule())
        }
        .buttonStyle(.press)
        .glassBubble(.tinted(TabGroup.color(forKey: group.colorKey)))
        .help("Rename or recolour the group")
        .contextMenu {
            Button("Rename / Color…") { state.beginRenameGroup(group.id) }
            Button("Ungroup Tabs") { for t in tabs { tabGroups.assign(t, to: nil) } }
        }
        .modifier(TabDropTarget(accent: .primary.opacity(0.5), corner: Glass.bar / 2, onTab: onDrop))
    }
}

/// All tabs, and beside it where the window is. The place is a title and not a
/// bubble: it is what the tabs are in, and not one of them.
private struct SessionBubble: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var detached = DetachedSessions.shared

    var body: some View {
        GlassButton(symbol: "square.on.square", help: "Show All Tabs (⇧⌘\\)") {
            state.tabOverview.open(state)
        }
        .glassBubble()
        .modifier(SessionMenu())
        if state.host != nil || detached.machines.count > 1 || state.sessionLabel != nil { PlaceTitle() }
    }
}

/// The machine the window is on, and the way to another.
struct PlaceTitle: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var detached = DetachedSessions.shared
    @ObservedObject private var net = TailnetModel.shared
    @ObservedObject private var icons = MachineIcons.shared
    @State private var hovering = false

    private var name: String { state.host.map(CxRemote.display) ?? "This Mac" }
    /// On the network and open to this one, and not used yet.
    private var unused: [String] {
        net.machines.filter { $0.state == .ready }.map(\.host).filter { h in !detached.machines.contains { $0.host == h } }
    }

    var body: some View {
        Menu {
            MachineChoices(here: state.host, known: detached.machines.map(\.host), others: unused, go: go)
            Divider()
            Button("All Tabs and Sessions") { state.tabOverview.open(state) }
            Button("Rename Session…") { state.beginRenameSession() }
            MachineIconMenu(host: state.host)
        } label: {
            HStack(spacing: Theme.ui(6)) {
                Image(systemName: icons.symbol(state.host)).font(.system(size: Theme.ui(14), weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.system(size: Theme.ui(state.sessionLabel == nil ? 13 : 12), weight: .bold))
                    if let label = state.sessionLabel {
                        Text(label).font(.system(size: Theme.ui(10), weight: .medium)).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                .contentTransition(.interpolate)
                Image(systemName: "chevron.down").font(.system(size: Theme.ui(8.5), weight: .bold))
                    .foregroundStyle(.secondary).opacity(hovering ? 1 : 0.6)
            }
            .frame(maxWidth: Theme.ui(190))
            .padding(.horizontal, Theme.ui(4))
            .padding(.trailing, Theme.ui(8))
            .frame(height: Glass.bar)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .help("On \(name). Choose another machine")
        .accessibilityLabel("Machine: \(name)")
        .keepsTailscaleCurrent()
    }

    private func go(to host: String?) {
        guard host != state.host else { return }
        (NSApp.delegate as? AppDelegate)?.connect(to: host, instead: state)
    }
}

/// The machines in a menu, each with its icon, and a mark at the one shown.
struct MachineChoices: View {
    let here: String?
    let known: [String?]
    let others: [String]
    let go: (String?) -> Void

    var body: some View {
        Section("Go to") {
            ForEach(known, id: \.self) { host in
                Toggle(isOn: .init(get: { host == here }, set: { _ in go(host) })) { MachineName(host: host) }
            }
            ForEach(others, id: \.self) { host in Button { go(host) } label: { MachineName(host: host) } }
        }
        // The toolbar's own style leaves the icons out.
        .labelStyle(.titleAndIcon)
    }
}

struct SessionMenu: ViewModifier {
    @EnvironmentObject var state: AppState

    func body(content: Content) -> some View {
        content
            .help("Show All Tabs (⇧⌘\\)")
            .accessibilityLabel(state.sessionBarName.map { "All tabs of \($0)" } ?? "All tabs")
            .contextMenu {
                Button("All Sessions…") { state.openSessions() }
                Button("Rename Session…") { state.beginRenameSession() }
                Button("Session Timeline…") { state.openSessionPanel(.timeline) }
                Button("Share Session…") { state.openSessionPanel(.sharing) }
                Button("Copy to Another Machine…") { state.openSessionPanel(.copies) }
                Button("Copy Session Link") { (NSApp.delegate as? AppDelegate)?.copyLink(to: state) }
                Button("Detach Session") { (NSApp.delegate as? AppDelegate)?.detachSession(nil) }
            }
    }
}

extension AppState {
    /// The session's name, and the machine it is on when that isn't this one.
    var sessionBarName: String? {
        let parts = [sessionLabel, host.map(CxRemote.display)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    func openSessions() {
        withAnimation(Theme.Spring.soft) {
            paletteMode = .sessions
            paletteOpen = true
        }
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    /// A tab dropped on another takes its place, and joins its group or
    /// leaves its own.
    func place(_ id: UUID, on target: Tab, in groups: TabGroupStore) {
        guard id != target.id, let tab = tabs.first(where: { $0.id == id }) else { return }
        if tab.groupID != target.groupID { groups.assign(tab, to: target.groupID) }
        moveTab(id, to: target.id)
    }
}

/// There is a new version, or one is being fetched.
struct UpdateButton: View {
    @ObservedObject private var updates = UpdateChecker.shared

    var body: some View {
        let ready = updates.phase == .available
        GlassButton(symbol: ready ? "arrow.down.circle.fill" : "arrow.triangle.2.circlepath",
                    help: ready ? "Update Conterm X" : "Updating…", tint: ready ? .accentColor : nil) {
            if ready { updates.promptInstall() }
        }
    }
}

/// The layout in use; pressed, it opens into all three.
struct LayoutSwitcher: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var prefs: Preferences
    @State private var leaving: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Preferences.TabOrientation.allCases) { mode in
                let current = mode == prefs.tabOrientation
                if state.layoutsOpen || current {
                    GlassButton(symbol: state.layoutsOpen ? mode.symbol : Preferences.TabOrientation.layoutSymbol, help: state.layoutsOpen ? mode.title : "Layout",
                                tint: state.layoutsOpen ? (current ? .primary : .secondary) : nil) {
                        let picked = state.layoutsOpen
                        withAnimation(Theme.Spring.soft) {
                            state.layoutsOpen = !picked
                            if picked { prefs.tabOrientation = mode }
                        }
                    }
                    .background { if state.layoutsOpen, current { Capsule().fill(.primary.opacity(0.12)).padding(3) } }
                    .accessibilityAddTraits(state.layoutsOpen && current ? .isSelected : [])
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
        }
        .onHover { inside in
            leaving?.cancel()
            guard !inside, state.layoutsOpen else { return }
            leaving = Task {
                guard (try? await Task.sleep(for: .seconds(1.2))) != nil else { return }
                withAnimation(Theme.Spring.soft) { state.layoutsOpen = false }
            }
        }
    }
}

/// Agents, notifications and the palette, in one bubble.
struct BarActions: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var notifications: NotificationStore
    @ObservedObject private var agents = AgentCenter.shared

    var body: some View {
        HStack(spacing: 0) {
            if agents.runningCount > 0 {
                GlassButton(symbol: "sparkles", help: "Agents", count: agents.runningCount) {
                    if state.agentCenterOpen { state.toggleAgentCenter(); return }
                    state.openAgentCenter(tab: .live)
                    NSApp.keyWindow?.makeFirstResponder(nil)
                }
            }
            GlassButton(symbol: "bell", help: "Notifications",
                        count: min(notifications.unreadCount, 99)) {
                withAnimation(Theme.Spring.snappy) { state.notificationsOpen.toggle() }
                NSApp.keyWindow?.makeFirstResponder(nil)
            }
            GlassButton(symbol: "command", help: "Commands (⌘K)") {
                state.togglePalette()
                NSApp.keyWindow?.makeFirstResponder(nil)
            }
        }
        .animation(Theme.Spring.snappy, value: agents.runningCount > 0)
    }
}
