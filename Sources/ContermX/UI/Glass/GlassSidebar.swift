import SwiftUI

/// The sidebar's one pane of glass: the traffic lights and two buttons at the
/// top, whatever the layout lists in the middle, the window's actions at the
/// bottom. Everything on it is marked with fills.
struct SidebarPanel<Content: View>: View {
    /// Over the terminal, revealed from the edge, rather than beside it.
    var floating = false
    @ViewBuilder let content: Content
    @EnvironmentObject var state: AppState
    @EnvironmentObject var prefs: Preferences
    @ObservedObject private var updates = UpdateChecker.shared

    static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Glass.windowCorner - 4, style: .continuous) }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Spacer()
                    GlassButton(symbol: "sidebar.left",
                                help: prefs.autoHideSidebar ? "Keep the Sidebar Open" : "Hide the Sidebar") {
                        withAnimation(Theme.Spring.soft) { prefs.autoHideSidebar.toggle() }
                    }
                    GlassButton(symbol: "plus", help: "New Tab (⌘T), or right-click to choose what is in it") { state.newTab() }
                        .contextMenu { NewTabChoices(state: state) }
                }
                // On the line of the traffic lights.
                .frame(height: 2 * (WindowChrome.trafficLightCenterY - Glass.gap))
                VStack(spacing: 0) { content }.frame(maxHeight: .infinity, alignment: .top)
                actions
            }
            .padding(.horizontal, Glass.gap)
            .padding(.bottom, Glass.gap - 2)
            .background { if !floating { Color.clear.glassBubble(in: Self.shape) } }
            .padding([.leading, .top, .bottom], floating ? 0 : Glass.gap)
            .frame(width: prefs.sidebarWidth)
            SidebarResizeHandle(width: $prefs.sidebarWidth)
        }
        .frame(maxHeight: .infinity)
    }

    private var actions: some View {
        HStack(spacing: 0) {
            if prefs.showLayoutSwitcher { LayoutButton() }
            AllTabsButton()
            Spacer(minLength: 0)
            if updates.wantsAttention { UpdateButton() }
            BarActions(inSidebar: true)
        }
    }
}

/// What a new tab can have in it.
struct NewTabChoices: View {
    let state: AppState

    var body: some View {
        Button("Terminal", systemImage: "terminal") { state.newTab(Pane.terminal) }
        ForEach(BlockModel.choices(on: state.host), id: \.self) { type in
            Button(BlockModel.name(of: type), systemImage: BlockModel.symbol(of: type)) { state.newTab(type) }
        }
    }
}

/// The vertical layout: who waits for an answer, then one tree of machines,
/// their sessions, and under the session of this window its tabs.
struct GlassSidebar: View {
    var floating = false
    @EnvironmentObject var state: AppState
    @ObservedObject private var detached = DetachedSessions.shared

    var body: some View {
        SidebarPanel(floating: floating) {
            ScrollViewReader { scroll in
                ScrollView(showsIndicators: false) {
                    // Not lazy: that keeps a tab's old row when it joins a group.
                    VStack(spacing: Theme.ui(2)) {
                        SidebarAskers()
                        if detached.hasElsewhereToGo { MachineSections() } else { SidebarTabs() }
                    }
                    .padding(.vertical, Theme.ui(4))
                }
                .onChange(of: state.selectedID) { _, id in
                    if let id { withAnimation(Theme.Spring.snappy) { scroll.scrollTo(id) } }
                }
            }
            .animation(Theme.Spring.snappy, value: state.tabs.map(\.id))
            .animation(Theme.Spring.snappy, value: state.tabs.map(\.groupID))
        }
    }
}

/// Agents that wait somewhere else than in the tab on show, where the question
/// is on the screen already.
private struct SidebarAskers: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var needs = NeedsYou.shared
    private static let most = 3

    var body: some View {
        let here = Set(state.selectedTab?.paneTree.root.leaves().map(\.id) ?? [])
        let waiting = needs.waiting.filter { !here.contains($0.id) }
        if !waiting.isEmpty {
            VStack(spacing: Theme.ui(6)) {
                ForEach(waiting.prefix(Self.most)) { AskerCard(agent: $0).signalSpot(.question($0.id)).transition(.opacity) }
                if waiting.count > Self.most {
                    Button("\(waiting.count - Self.most) more") { state.notificationsOpen = true }
                        .buttonStyle(.press).font(.system(size: Theme.ui(11), weight: .semibold)).foregroundStyle(.secondary)
                        .frame(height: Theme.ui(24))
                }
            }
            .padding(.bottom, Theme.ui(10))
            .modifier(HoldsStill(ids: waiting.map(\.id)))
        }
    }
}

/// The window's tabs: loose ones, then each group under its name.
struct SidebarTabs: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var tabGroups: TabGroupStore

    var body: some View {
        VStack(spacing: Theme.ui(2)) {
            ForEach(state.tabs.filter { tabGroups.group(id: $0.groupID) == nil }) { row($0) }
            ForEach(tabGroups.groups) { group($0) }
        }
    }

    private func row(_ tab: Tab, tint: Color? = nil) -> some View {
        SidebarTab(tab: tab, tint: tint)
            .modifier(TabDropTarget(accent: .primary.opacity(0.5), corner: SidebarTab.corner) { id in
                withAnimation(Theme.Spring.snappy) { state.place(id, on: tab, in: tabGroups) }
            })
    }

    @ViewBuilder
    private func group(_ g: TabGroup) -> some View {
        let tabs = state.tabs.filter { $0.groupID == g.id }
        if !tabs.isEmpty {
            GroupHeader(group: g, tabs: tabs)
            if !g.collapsed {
                ForEach(tabs) { row($0, tint: TabGroup.color(forKey: g.colorKey)) }
            }
        }
    }
}

/// One tab: its agent or what it shows, its name, and what the name leaves out.
private struct SidebarTab: View {
    @ObservedObject var tab: Tab
    var tint: Color?
    @EnvironmentObject var state: AppState
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var hovering = false

    static let corner: CGFloat = 10
    private static var end: CGFloat { Theme.ui(30) }
    private var selected: Bool { state.selectedID == tab.id }
    private var number: Int { (state.tabs.firstIndex { $0.id == tab.id } ?? 0) + 1 }

    var body: some View {
        HStack(spacing: SidebarRow.gap) {
            Group {
                if tab.agentTool != nil { TabMark(tab: tab) } else { TabSymbol(tree: tab.paneTree) }
            }
            .frame(width: SidebarRow.icon)
            PaneNamed(tab: tab, tree: tab.paneTree)
                .font(.system(size: Theme.ui(12.5), weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? .primary : .secondary)
            Spacer(minLength: 0)
            if state.isAway(tab) { AwayMark() }
        }
        .padding(.leading, SidebarRow.inset)
        .padding(.trailing, Self.end)
        .frame(height: SidebarRow.height)
        .overlay(alignment: .leading) {
            if let tint { Capsule().fill(tint).frame(width: 3, height: Theme.ui(20)).padding(.leading, 2) }
        }
        .overlay(alignment: .trailing) {
            TabEnd(tab: tab, number: number, hovering: hovering).frame(width: Self.end)
        }
        .glassFill(selected, hovering: hovering, in: RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
        .modifier(Landing(landed: state.landed == tab.id, shape: RoundedRectangle(cornerRadius: Self.corner, style: .continuous), grows: false))
        .modifier(TabNews(tab.paneTree, corner: Self.corner))
        .contentShape(Rectangle())
        // Selects on the press itself, and starts a drag if it travels.
        .overlay {
            ClickCatcher(onSingle: { state.select(tab.id) }, onDouble: {},
                         trailingZoneWidth: hovering ? Self.end : 0, onTrailingClick: { state.leave(tab: tab) },
                         dragPayload: TabDrag.payload(for: tab.id), dragCornerRadius: Self.corner,
                         tabs: { state.tabStrip }, onDragEnd: { state.endedDrag(of: tab, at: $0, accepted: $1) })
        }
        .onHover { hovering = $0 }
        .animation(still ? nil : Theme.Spring.snappy, value: hovering)
        .modifier(TabActions(tab: tab, selected: selected))
        .transition(still ? .opacity : .scale(scale: 0.92, anchor: .leading).combined(with: .opacity))
    }
}

/// The measures all rows of the sidebar share, so that marks stand under marks
/// and names under names.
enum SidebarRow {
    static var inset: CGFloat { Theme.ui(10) }
    static var icon: CGFloat { Theme.ui(18) }
    static var gap: CGFloat { Theme.ui(8) }
    static var height: CGFloat { Theme.ui(32) }
    static var tall: CGFloat { Theme.ui(44) }
}

/// What a tab without an agent shows.
private struct TabSymbol: View {
    @ObservedObject var tree: PaneTree

    var body: some View {
        TabMachine(tree: tree) {
            Image(systemName: tree.activePane.map { $0.blockSymbol ?? ($0.type == nil ? "terminal" : "square.dashed") } ?? "terminal")
                .font(.system(size: Theme.ui(11.5), weight: .medium)).foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }
}

/// A group's name over its tabs. A click folds it.
private struct GroupHeader: View {
    let group: TabGroup
    let tabs: [Tab]
    @EnvironmentObject var state: AppState
    @EnvironmentObject var tabGroups: TabGroupStore
    @State private var hovering = false

    var body: some View {
        Button {
            withAnimation(Theme.Spring.soft) { tabGroups.toggleCollapsed(group.id) }
        } label: {
            HStack(spacing: Theme.ui(6)) {
                Circle().fill(TabGroup.color(forKey: group.colorKey)).frame(width: Theme.ui(7), height: Theme.ui(7))
                Text(group.name).lineLimit(1)
                Spacer(minLength: 0)
                if group.collapsed { Text("\(tabs.count)").monospacedDigit() }
                Image(systemName: "chevron.right")
                    .font(.system(size: Theme.ui(9), weight: .bold))
                    .rotationEffect(.degrees(group.collapsed ? 0 : 90))
                    .opacity(hovering || group.collapsed ? 1 : 0)
            }
            .font(.system(size: Theme.ui(11), weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.ui(10))
            .frame(height: Theme.ui(26))
            .glassFill(false, hovering: hovering, in: RoundedRectangle(cornerRadius: SidebarTab.corner, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .onHover { hovering = $0 }
        .modifier(FoldedNews(tabs: group.collapsed ? tabs : [], corner: SidebarTab.corner))
        .padding(.top, Theme.ui(8))
        .accessibilityLabel("Group \(group.name), \(tabs.count) tabs")
        .modifier(SaysNews(tabs: group.collapsed ? tabs : [], state: group.collapsed ? "Collapsed" : "Expanded"))
        .contextMenu {
            Button("Add Current Tab") { state.chosenTab.map { tabGroups.assign($0, to: group.id) } }
                .disabled(state.chosenTab?.groupID == group.id)
            Button("Edit Group…") { state.beginRenameGroup(group.id) }
            Button("Ungroup Tabs") {
                withAnimation(Theme.Spring.soft) { for t in tabs { tabGroups.assign(t, to: nil) } }
            }
        }
        .modifier(TabDropTarget(accent: TabGroup.color(forKey: group.colorKey), corner: 8) { id in
            guard let tab = state.tabs.first(where: { $0.id == id }) else { return }
            withAnimation(Theme.Spring.soft) { tabGroups.assign(tab, to: group.id) }
        })
    }
}

/// Holds the traffic lights while the sidebar is away.
struct HiddenSidebarLights: View {
    @EnvironmentObject var prefs: Preferences

    var body: some View {
        // Fixed sizes: the lights don't follow the interface scale.
        GlassButton(symbol: "sidebar.left", help: "Keep the Sidebar Open", size: 28) {
            withAnimation(Theme.Spring.soft) { prefs.autoHideSidebar = false }
        }
        .padding(.leading, 66)
        .padding(.trailing, 2)
        .frame(height: 32)
        .glassBubble()
        .fixedSize()
        .padding(.leading, 6)
        .padding(.top, WindowChrome.trafficLightCenterY - 16)
    }
}
