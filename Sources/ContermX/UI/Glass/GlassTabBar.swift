import CxCore
import SwiftUI

/// The top row in the horizontal layout: the session, a bubble per tab, and
/// the window's few actions.
struct GlassTabBar: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var prefs: Preferences
    @EnvironmentObject var tabGroups: TabGroupStore
    @ObservedObject private var updates = UpdateChecker.shared
    /// What each tab wants, as its name changes.
    @State private var wanted: [UUID: CGFloat] = [:]

    /// Bubbles are centred on the traffic lights.
    private static let lightsCentre: CGFloat = 25
    static var topInset: CGFloat { max(4, lightsCentre - Glass.bar / 2) }

    var body: some View {
        GlassGroup {
            HStack(spacing: Glass.gap) {
                AllTabsButton().glassBubble()
                SessionBubble().modifier(FadesForCrossing(model: state.crossing))
                // What is left between the two ends, measured, so tabs never
                // push the window wider.
                GeometryReader { p in
                    HStack(spacing: Glass.gap) {
                        tabs(room: p.size.width - Glass.bar - Glass.gap)
                        GlassButton(symbol: "plus", help: "New Tab (⌘T), or right-click to choose what is in it") { state.newTab() }
                            .contextMenu { NewTabChoices(state: state) }
                            .glassBubble()
                    }
                }
                .modifier(FadesForCrossing(model: state.crossing))
                if updates.wantsAttention { UpdateButton().glassBubble() }
                HStack(spacing: 0) {
                    if prefs.showLayoutSwitcher { LayoutButton() }
                    BarActions()
                }
                .glassBubble()
            }
        }
        .modifier(BesideLights())
        .padding(.trailing, Glass.gap)
        .frame(height: Glass.bar)
        .padding(.top, Self.topInset)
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
        let widths = TabWidths.fit(ideal: all.map { wanted[$0.id] ?? TabBubble.idealWidth($0) }, room: room - names, gap: Glass.gap,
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
            .environment(\.wantWidth) { wanted[$0] = $1 }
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
    static var most: CGFloat { Theme.ui(300) }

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

private extension EnvironmentValues {
    /// Where a tab says how wide it wants to be. As a preference, what changed
    /// after a window had gone to another session didn't always reach the bar.
    @Entry var wantWidth: @MainActor (UUID, CGFloat) -> Void = { _, _ in }
}

/// Tells the bar how wide the tab wants to be. A pane that changes its folder or
/// topic draws its own tab again but not the bar, which would keep the old width.
private struct WantedWidth: View {
    @ObservedObject var tab: Tab
    @ObservedObject var tree: PaneTree

    var body: some View {
        if let pane = TabName.lead(tree) { Of(tab: tab, pane: pane) } else { Color.clear }
    }

    private struct Of: View {
        @ObservedObject var tab: Tab
        @ObservedObject var pane: Pane
        @Environment(\.wantWidth) private var want
        var body: some View {
            Color.clear.onChange(of: TabBubble.idealWidth(tab), initial: true) { want(tab.id, $1) }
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
    @ObservedObject private var cutOff = CutOffPanes.shared
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.controlActiveState) private var active
    @State private var hovering = false

    /// Something turns in it, which needs its room.
    private var turns: Bool { tab.agentPhase == .working || cutOff.contains(tab) }
    private var selected: Bool { state.selectedID == tab.id }
    private var number: Int { (state.keeper.tabs.firstIndex { $0.id == tab.id } ?? 0) + 1 }
    private var isAway: Bool { state.isAway(tab) }
    /// The window of a tab has a way to close itself, which ends nothing. An X
    /// beside it that closes the tab would be taken for that.
    private var closes: Bool { state.home == nil }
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
        return ceil((text as NSString).size(withAttributes: [.font: font]).width) + side + trailing
            + Theme.ui(tab.agentTool != nil ? 34 : TabName.lead(tab.paneTree)?.awayMachine != nil ? 37 : 12)
    }

    var body: some View {
        HStack(spacing: Theme.ui(7)) {
            if isAway, !narrow || tab.agentTool == nil { AwayMark() }
            if !(narrow && turns) { TabMark(tab: tab, asks: false) }
            if narrow, isAway, tab.agentTool == nil {
                EmptyView()
            } else if narrow, cutOff.contains(tab) {
                LinkMark()
            } else if narrow, tab.agentPhase == .working {
                DotSphere(size: Theme.ui(18))
            } else if narrow, tab.agentTool == nil {
                // Several may be on machines of one kind.
                HStack(spacing: Theme.ui(1)) {
                    TabMachine(tree: tab.paneTree) { EmptyView() }
                    Text("\(number)").monospacedDigit()
                }
            } else if !narrow {
                if tab.agentTool == nil { TabMachine(tree: tab.paneTree) { EmptyView() } }
                PaneNamed(tab: tab, tree: tab.paneTree)
                Spacer(minLength: 0)
            }
        }
        .font(.system(size: Theme.ui(12.5), weight: selected ? .semibold : .medium))
        .foregroundStyle(selected ? .primary : .secondary)
        .opacity(isAway && !selected ? 0.7 : 1)
        .padding(.leading, narrow ? 0 : Self.side)
        .padding(.trailing, narrow ? 0 : tight && !hovering && !turns ? Self.side : Self.trailing)
        .frame(width: width, height: Glass.bar)
        .overlay(alignment: .trailing) {
            if !narrow, hovering || !tight || turns {
                TabEnd(tab: tab, number: number, hovering: hovering && closes).frame(width: Self.trailing).padding(.trailing, Theme.ui(3))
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
        .background { WantedWidth(tab: tab, tree: tab.paneTree) }
        .modifier(Landing(landed: state.landed == tab.id, shape: Capsule()))
        .modifier(TabNews(tab.paneTree))
        .contentShape(Capsule())
        // Selects on the press itself, and starts a drag if it travels.
        .overlay {
            ClickCatcher(onSingle: { state.select(tab.id) }, onDouble: {},
                         trailingZoneWidth: hovering && !narrow && closes ? Self.trailing : 0,
                         onTrailingClick: { state.leave(tab: tab) },
                         dragPayload: TabDrag.payload(for: tab.id), dragCornerRadius: Glass.bar / 2,
                         tabs: { state.keeper.tabStrip }, onDragEnd: { state.endedDrag(of: tab, at: $0, accepted: $1) })
        }
        .onHover { hovering = $0 }
        .animation(still ? nil : Theme.Spring.snappy, value: hovering)
        .modifier(TabActions(tab: tab, selected: selected))
        .transition(still ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
    }
}

/// A tab that comes back from its own window gives a little as it arrives, and
/// has a rim for a moment.
struct Landing<S: InsettableShape>: ViewModifier {
    let landed: Bool
    let shape: S
    /// Not where it would be cut off at the sides.
    var grows = true
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        content
            .overlay { shape.strokeBorder(.primary.opacity(landed ? 0.55 : 0), lineWidth: 1.5).allowsHitTesting(false) }
            .scaleEffect(landed && grows && !still ? 1.05 : 1)
            .animation(landed ? .spring(response: 0.2, dampingFraction: 0.6) : .easeOut(duration: 0.35), value: landed)
    }
}

/// A tab's end: that its machine is being reached again, the agent at work in it
/// or else its shortcut at rest, and the way to close it under the pointer.
struct TabEnd: View {
    @ObservedObject var tab: Tab
    let number: Int
    let hovering: Bool
    @ObservedObject private var command = CommandKey.shared
    @ObservedObject private var cutOff = CutOffPanes.shared
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            if hovering {
                Image(systemName: "xmark").font(.system(size: Theme.ui(9.5), weight: .bold)).foregroundStyle(.secondary)
                    .transition(swap)
            } else if cutOff.contains(tab) {
                LinkMark().transition(swap)
            } else if tab.agentPhase == .working {
                DotSphere(size: Theme.ui(18)).transition(swap)
            } else if number <= 9, command.isHeld {
                Text("⌘\(number)").font(.system(size: Theme.ui(10.5), weight: .medium)).foregroundStyle(.secondary)
                    .transition(.opacity)
            }
        }
        .animation(Theme.Spring.snappy, value: hovering)
        .animation(Theme.Spring.snappy, value: tab.agentPhase)
        .animation(Theme.Spring.snappy, value: cutOff.contains(tab))
        .animation(.easeOut(duration: 0.15), value: command.isHeld)
    }

    private var swap: AnyTransition { still ? .opacity : .scale(scale: 0.3).combined(with: .opacity) }
}

/// What can be done with a tab besides selecting it, by menu and VoiceOver.
struct TabActions: ViewModifier {
    @ObservedObject var tab: Tab
    let selected: Bool
    /// What a press does, where that is more than going to the tab.
    var press: (() -> Void)?
    @EnvironmentObject var state: AppState

    func body(content: Content) -> some View {
        let name = TabName(tab).full
        content
            .contextMenu {
                Button("Rename…") { state.beginRename(tab) }
                if state.home != nil || state.isAway(tab) {
                    if state.home == nil { Button("Go to Window") { state.reveal(tab) } }
                    Button("Bring Back") { (NSApp.delegate as? AppDelegate)?.bringBack(tab, to: state.keeper) }
                } else {
                    Button("Move to New Window") { (NSApp.delegate as? AppDelegate)?.moveOut(tab, of: state) }.disabled(!state.canMoveOut(tab))
                }
                Button("Copy Tab Link") { (NSApp.delegate as? AppDelegate)?.copyLink(to: state, tab: tab) }
                Button("Close Tab") { state.leave(tab: tab) }
                Divider()
                TabGroupMenu(tab: tab)
            }
            .help(name)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name + (CutOffPanes.shared.contains(tab) ? ", not connected" : tab.agentPhase == .attention ? ", an agent needs you" : "") + (state.isAway(tab) ? ", in its own window" : ""))
            .modifier(SaysNews(tabs: [tab]))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { press.map { $0() } ?? state.select(tab.id) }
            .accessibilityAction(named: "Close") { state.leave(tab: tab) }
    }
}

/// What a tab is called: its own name if it was given one, else what the agent
/// in it was asked for, wherever the keyboard is, else the folder it is in. What
/// was last done there is the detail, which tells two in one folder apart.
@MainActor
struct TabName {
    let main: String
    let place: String?
    let detail: String
    let full: String

    /// `pane`: one of its panes, when not the active one. `own`: by the name it
    /// was given, if any.
    init(_ tab: Tab, pane: Pane? = nil, own: Bool = true) {
        let pane = pane ?? Self.lead(tab.paneTree), n = tab.paneTree.root.leaves().count
        let host = pane?.awayHost
        // A split that has just opened hasn't said yet where it is.
        let cwd = pane?.cwd ?? (host == nil && pane?.type == nil ? tab.paneTree.root.leaves().first { $0.awayHost == nil && $0.cwd != nil }?.cwd : nil)
        let path = cwd.map { ($0 as NSString).abbreviatingWithTildeInPath }
        // Its machine is in the tooltip; the name is for what it is about. Only
        // where the folder over there isn't known, or is the one that a shell
        // begins in, does the machine say more.
        let folder = path.map { $0 == "~" ? $0 : ($0 as NSString).lastPathComponent }
        let place = host != nil && (pane?.cwdIsRemote != true || folder == "~") ? host : folder
        self.place = place
        let named = own && tab.customTitle && !tab.title.isEmpty
        // An open agent's chat says more than the folder it is in.
        let topic = pane?.agent.phase == .idle ? nil : pane?.agentTopic
        let called = named ? tab.title : topic
        // In a shell on another machine nothing is known of that.
        let panes = [pane].compactMap { $0 } + tab.paneTree.root.leaves().filter { $0 !== pane && $0.awayHost == nil }
        let did = host == nil && pane?.type == nil ? panes.lazy.compactMap(\.did).first : nil
        // Another block is no terminal by its number: it says what it shows.
        let shows = pane?.type.map { type in pane?.blockTitle ?? pane?.programTitle ?? place ?? BlockModel.name(of: type) } ?? pane?.blockTitle
        let main = called ?? shows ?? place ?? did ?? pane?.programTitle ?? tab.title
        self.main = main
        detail = called != nil ? place ?? "" : did != nil && did != main ? did ?? "" : n > 1 ? "\(n) panes" : ""
        full = [called ?? shows ?? did, host, path].compactMap { $0 }.joined(separator: " · ")
    }

    /// The pane that a tab is about: the one with an agent that waits, or with
    /// any that has been asked for something, else the active one.
    static func lead(_ tree: PaneTree) -> Pane? {
        let agents = tree.root.leaves().filter { $0.agent.phase != .idle && $0.agentTopic != nil }
        return agents.first { $0.agent.phase == .attention } ?? agents.first { $0 === tree.activePane } ?? agents.first ?? tree.activePane
    }
}

/// The name, following the active pane as it moves about.
struct PaneNamed: View {
    @ObservedObject var tab: Tab
    @ObservedObject var tree: PaneTree
    /// The name only, for a row that says the rest below it.
    var brief = false

    var body: some View {
        if let pane = TabName.lead(tree) { Label(tab: tab, pane: pane, brief: brief) } else { Text(tab.title) }
    }

    private struct Label: View {
        @ObservedObject var tab: Tab
        @ObservedObject var pane: Pane
        let brief: Bool
        @Environment(\.accessibilityReduceMotion) private var still

        var body: some View {
            let n = TabName(tab)
            // The detail is there whole or not at all: a cut-off letter of it says nothing.
            ViewThatFits(in: .horizontal) {
                if !brief, !n.detail.isEmpty {
                    HStack(spacing: Theme.ui(5)) {
                        main(n)
                        Text(n.detail).fontWeight(.regular).foregroundStyle(.secondary)
                    }
                }
                main(n)
            }
            .lineLimit(1)
            .animation(still ? nil : Theme.Spring.snappy, value: n.main)
        }

        private func main(_ n: TabName) -> some View {
            Text(n.main).contentTransition(.numericText(countsDown: pane.wentUp))
        }
    }
}

/// The agent open in the tab, with an orange dot while it needs you, except in
/// the bar, where the bell counts them. One at work shows at the tab's end.
struct TabMark: View {
    @ObservedObject var tab: Tab
    var asks = true
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.controlActiveState) private var active
    @EnvironmentObject var prefs: Preferences

    var body: some View {
        if let tool = tab.agentTool {
            AgentMark(tool: tool, size: Theme.ui(15))
                .overlay(alignment: .bottomTrailing) {
                    if asks, tab.agentPhase == .attention {
                        dot.frame(width: Theme.ui(8), height: Theme.ui(8)).offset(x: Theme.ui(3), y: Theme.ui(2))
                    }
                }
                .transition(.scale(scale: 0.4).combined(with: .opacity))
        }
    }

    @ViewBuilder private var dot: some View {
        if prefs.blinkOnAttention, !still, active == .key {
            AttentionPulse(layers: [.init(shape: .circle, color: Glass.attentionColor, opacity: 0.45...1)], period: 1.8)
        } else { Circle().fill(Glass.attention) }
    }
}

/// Whose news it is.
private struct NewsMark: View {
    let word: News.Word
    let size: CGFloat

    var body: some View {
        AgentMark(tool: word.tool, size: size)
            .overlay(alignment: .bottomTrailing) {
                Circle().fill(.primary).frame(width: size * 0.4, height: size * 0.4).offset(x: size * 0.24, y: size * 0.12)
            }
            .accessibilityHidden(true)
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
        .help("Edit Group")
        .contextMenu {
            Button("Edit Group…") { state.beginRenameGroup(group.id) }
            Button("Ungroup Tabs") { for t in tabs { tabGroups.assign(t, to: nil) } }
        }
        .modifier(TabDropTarget(accent: .primary.opacity(0.5), corner: Glass.bar / 2, onTab: onDrop))
    }
}

/// Where the window is. A title and not a bubble: it is what the tabs are in,
/// and not one of them.
private struct SessionBubble: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var detached = DetachedSessions.shared

    var body: some View {
        if state.host != nil || detached.hasElsewhereToGo || state.sessionLabel != nil { PlaceTitle() }
    }
}

/// The machine the window is on, and the way to another.
struct PlaceTitle: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var detached = DetachedSessions.shared
    @ObservedObject private var net = TailnetModel.shared
    @ObservedObject private var icons = MachineIcons.shared
    @ObservedObject private var news = News.shared
    @ObservedObject private var remote = RemoteHosts.shared
    @State private var hovering = false

    private var isSilent: Bool { state.host.map { remote.silent.contains($0) } ?? false }
    private var name: String { state.host.map(CxRemote.display) ?? "This Mac" }
    /// What an unnamed one goes by changes with what is done in it, and with
    /// that the width of this and the place of every tab.
    private var session: String? {
        let number = detached.session(of: state)?.number
        return state.sessionLabel.map { l in number.map { "\($0) · \(l)" } ?? l } ?? number.map { "Session \($0)" }
    }

    var body: some View {
        // In a session that has no tab here: this is the way to it.
        let word = news.elsewhere(than: state), said = word.map { [$0.title, $0.whereabouts].compactMap { $0 }.joined(separator: ", ") }
        Button { state.switcher.toggle(state) } label: {
            HStack(spacing: Theme.ui(6)) {
                Image(systemName: icons.symbol(state.host)).font(.system(size: Theme.ui(14), weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.system(size: Theme.ui(session == nil && !isSilent ? 13 : 12), weight: .bold))
                    if let label = isSilent ? "Reconnecting…" : session {
                        Text(label).font(.system(size: Theme.ui(10), weight: .medium)).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                .contentTransition(.interpolate)
                // In as much room as the mark takes: the tabs beside it mustn't
                // move when there is news.
                ZStack(alignment: .leading) {
                    if isSilent { LinkMark(size: 14).transition(.scale(scale: 0.4).combined(with: .opacity)) }
                    else if let word { NewsMark(word: word, size: Theme.ui(14)).transition(.scale(scale: 0.4).combined(with: .opacity)) }
                    else { Image(systemName: "chevron.down").font(.system(size: Theme.ui(8.5), weight: .bold)).foregroundStyle(.secondary).opacity(hovering ? 1 : 0.6) }
                }
                .frame(width: Theme.ui(14), alignment: .leading)
            }
            .animation(Theme.Spring.snappy, value: word?.id)
            .animation(Theme.Spring.snappy, value: isSilent)
            .frame(maxWidth: Theme.ui(190))
            .padding(.leading, Theme.ui(4))
            .padding(.trailing, Theme.ui(7))
            .frame(height: Glass.bar)
            .contentShape(Rectangle())
            .background { Color.clear.modifier(NewsGlow(word: word)).padding(.leading, Theme.ui(-7)).padding(.trailing, Theme.ui(-3)) }
        }
        .buttonStyle(.press)
        .fixedSize()
        .onHover { hovering = $0 }
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { state.switcher.origin = $0 }
        .signalSpot(.switcher)
        .contextMenu {
            SessionMenuItems()
            Divider()
            MachineIconMenu(host: state.host)
        }
        .help(isSilent ? "\(name) doesn't answer. Trying to reach it again" : said ?? "On \(name). Go to another session or machine")
        .accessibilityLabel(["Machine: \(name)", isSilent ? "not connected" : nil, said].compactMap { $0 }.joined(separator: ". "))
        .keepsTailscaleCurrent()
    }
}

/// What can be done with the window's session, wherever its name stands.
struct SessionMenuItems: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Button("All Sessions…") { state.openSessions() }
        Button("Rename Session…") { state.beginRenameSession() }
        Button("Session Timeline…") { state.openSessionPanel(.timeline) }
        Button("Share Session…") { state.openSessionPanel(.sharing) }
        Button("Copy to Another Machine…") { state.openSessionPanel(.copies) }
        Button("Copy Session Link") { (NSApp.delegate as? AppDelegate)?.copyLink(to: state) }
        Divider()
        Button("End Session…", role: .destructive) { state.askToEndSession() }
    }
}

struct SessionMenu: ViewModifier {
    @EnvironmentObject var state: AppState

    func body(content: Content) -> some View {
        content
            .help("Show All Tabs (⇧⌘\\)")
            .accessibilityLabel(state.sessionBarName.map { "All tabs of \($0)" } ?? "All tabs")
            .contextMenu {
                SessionMenuItems()
                Button("Close Window") { (NSApp.delegate as? AppDelegate)?.closeWindow(nil) }
            }
    }
}

extension AppState {
    /// The session's name, and the machine it is on when that isn't this one.
    var sessionBarName: String? {
        let parts = [sessionLabel, host.map(CxRemote.display)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Always asks: unlike a session in a list, this one is being used. Its
    /// shells ending is what closes the window.
    func askToEndSession() {
        let panes = tabs.flatMap { $0.paneTree.root.leaves() }, name = sessionLabel ?? selectedTab.map { TabName($0).full } ?? "this session"
        let own = Dictionary((CxServer.panes() ?? []).map { ($0.id, $0.unsaved ?? 0) }) { a, _ in a }
        let unsaved = panes.reduce(0) { n, p in
            let host = self.host(of: p), id = p.id.uuidString
            return n + ((host == nil ? own[id] : DetachedSessions.shared.pane(id, on: host)?.unsaved) ?? 0)
        }
        DropAlert(topic: "Sessions", title: "End “\(name)”?",
                  message: "\(tabs.count == 1 ? "Its tab closes" : "Its \(tabs.count) tabs close"), and anything running in \(tabs.count == 1 ? "it" : "them") stops."
                      + (Running.sentence(unsaved: unsaved).map { " " + $0 } ?? ""),
                  tone: .bad, buttons: ["End Session", "Cancel"]).ask { [self] answer in
            guard answer == 0 else { return }
            let id = sessionID.uuidString, own = panes.filter { self.host(of: $0) == host }.map(\.id.uuidString)
            if let host { RemoteHosts.shared.end(id, panes: own, on: host) } else { CxServer.end(id, panes: own) }
            for pane in panes { if let far = self.host(of: pane), far != host { RemoteHosts.shared.kill(pane.id, on: far) } }
            SessionStore.forgetSent(id)
            DetachedSessions.shared.refreshSoon()
        }
    }

    func openSessions() {
        if !switcher.isOpen { switcher.toggle(self) }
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
        if updates.phase == .available {
            GlassButton(symbol: "arrow.down.circle.fill", help: "Update Conterm X", tint: .accentColor) { updates.promptInstall() }
        } else {
            DotMotion(.stack, size: Glass.bar * 0.5)
                .frame(width: Glass.bar, height: Glass.bar)
                .help("Updating…")
                .accessibilityElement()
                .accessibilityLabel("Updating")
        }
    }
}

/// Goes to the other layout, which it shows.
struct LayoutButton: View {
    @EnvironmentObject var prefs: Preferences

    var body: some View {
        let other: Preferences.TabOrientation = prefs.tabOrientation == .horizontal ? .vertical : .horizontal
        GlassButton(symbol: other.symbol, help: other.title) {
            withAnimation(Theme.Spring.soft) { prefs.tabOrientation = other }
        }
    }
}

/// Apart from the other buttons: it shows the tabs, and they open something
/// over them.
struct AllTabsButton: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        GlassButton(symbol: "square.on.square", help: "Show All Tabs (⇧⌘\\)") { state.tabOverview.open(state) }
            .modifier(SessionMenu())
    }
}

/// The network, who needs you and the palette: the same in every layout.
struct BarActions: View {
    var inSidebar = false
    @EnvironmentObject var state: AppState
    @ObservedObject private var needs = NeedsYou.shared

    var body: some View {
        HStack(spacing: 0) {
            TransfersButton()
            TailnetButton()
            GlassButton(symbol: "bell", help: "Needs You", count: min(needs.waiting.count, 99)) {
                withAnimation(Theme.Spring.snappy) { state.notificationsOpen.toggle() }
                NSApp.keyWindow?.makeFirstResponder(nil)
            }
            .signalSpot(.bell(sidebar: inSidebar))
            GlassButton(symbol: "command", help: "Commands (⌘K)") {
                state.togglePalette()
                NSApp.keyWindow?.makeFirstResponder(nil)
            }
        }
    }
}
