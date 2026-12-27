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
                    if prefs.tabOrientation == .vertical {
                        GlassButton(symbol: "sidebar.left",
                                    help: prefs.autoHideSidebar ? "Keep the Sidebar Open" : "Hide the Sidebar") {
                            withAnimation(Theme.Spring.soft) { prefs.autoHideSidebar.toggle() }
                        }
                    }
                    // The agents layout has a plus of its own, for agents.
                    if prefs.tabOrientation != .agents {
                        GlassButton(symbol: "plus", help: "New Tab (⌘T)") { state.addTab() }
                    }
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
            BarActions()
            if updates.wantsAttention { UpdateButton() }
            Spacer(minLength: 0)
            if prefs.showLayoutSwitcher || prefs.tabOrientation == .agents { LayoutMenu() }
        }
    }
}

/// The vertical layout's tabs: loose ones, then each group under its name.
struct GlassSidebar: View {
    var floating = false
    @EnvironmentObject var state: AppState
    @EnvironmentObject var tabGroups: TabGroupStore

    var body: some View {
        SidebarPanel(floating: floating) {
            SessionRow()
            ScrollViewReader { scroll in
                ScrollView(showsIndicators: false) {
                    // Not lazy: that keeps a tab's old row when it joins a group.
                    VStack(spacing: Theme.ui(2)) {
                        ForEach(state.tabs.filter { tabGroups.group(id: $0.groupID) == nil }) { row($0) }
                        ForEach(tabGroups.groups) { group($0) }
                        SessionsSection()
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

/// One tab: a map of its panes, its name, and where it is.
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
        HStack(spacing: Theme.ui(9)) {
            PaneMapThumb(tree: tab.paneTree, isSelected: selected, agentPhase: tab.agentPhase)
            VStack(alignment: .leading, spacing: Theme.ui(1)) {
                PaneNamed(tab: tab, tree: tab.paneTree, brief: true)
                    .font(.system(size: Theme.ui(12.5), weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? .primary : .secondary)
                SidebarTabMeta(tree: tab.paneTree, isSelected: selected)
            }
            Spacer(minLength: 0)
            if state.isAway(tab) { AwayMark() }
            TabMark(tab: tab)
        }
        .padding(.leading, Theme.ui(10))
        .padding(.trailing, Self.end)
        .frame(height: Theme.ui(42))
        .overlay(alignment: .leading) {
            if let tint { Capsule().fill(tint).frame(width: 3, height: Theme.ui(20)).padding(.leading, 2) }
        }
        .overlay(alignment: .trailing) {
            TabEnd(tab: tab, number: number, hovering: hovering).frame(width: Self.end)
        }
        .glassFill(selected, hovering: hovering, in: RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
        .contentShape(Rectangle())
        // Selects on the press itself, and starts a drag if it travels.
        .overlay {
            ClickCatcher(onSingle: { state.select(tab.id) }, onDouble: {},
                         trailingZoneWidth: hovering ? Self.end : 0, onTrailingClick: { state.closeTab(tab) },
                         dragPayload: TabDrag.payload(for: tab.id), dragCornerRadius: Self.corner,
                         tabs: { state.tabStrip }, onDragEnd: { state.endedDrag(of: tab, at: $0, accepted: $1) })
        }
        .onHover { hovering = $0 }
        .animation(still ? nil : Theme.Spring.snappy, value: hovering)
        .modifier(TabActions(tab: tab, selected: selected))
        .transition(still ? .opacity : .scale(scale: 0.92, anchor: .leading).combined(with: .opacity))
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
        .padding(.top, Theme.ui(8))
        .accessibilityLabel("Group \(group.name), \(tabs.count) tabs")
        .accessibilityValue(group.collapsed ? "Collapsed" : "Expanded")
        .contextMenu {
            Button("Add Current Tab") { state.chosenTab.map { tabGroups.assign($0, to: group.id) } }
                .disabled(state.chosenTab?.groupID == group.id)
            Button("Rename / Color…") { state.beginRenameGroup(group.id) }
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

/// The session this window shows, and the way to the others.
private struct SessionRow: View {
    @EnvironmentObject var state: AppState
    @State private var hovering = false

    var body: some View {
        Button { state.tabOverview.open(state) } label: {
            HStack(spacing: Theme.ui(9)) {
                Image(systemName: "square.on.square")
                Text("All Tabs").lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: Theme.ui(12.5), weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.ui(10))
            .frame(height: Theme.ui(30))
            .glassFill(false, hovering: hovering, in: RoundedRectangle(cornerRadius: SidebarTab.corner, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .onHover { hovering = $0 }
        .modifier(SessionMenu())
    }
}

/// Which of the three layouts the window has.
private struct LayoutMenu: View {
    @EnvironmentObject var prefs: Preferences

    var body: some View {
        Menu {
            Picker("Layout", selection: $prefs.tabOrientation) {
                Label("Horizontal", systemImage: "rectangle.topthird.inset.filled").tag(Preferences.TabOrientation.horizontal)
                Label("Vertical", systemImage: "sidebar.left").tag(Preferences.TabOrientation.vertical)
                Label("Agents", systemImage: "sparkles").tag(Preferences.TabOrientation.agents)
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: Preferences.TabOrientation.layoutSymbol)
                .font(.system(size: Glass.bar * 0.42, weight: .medium))
                .foregroundStyle(.primary.opacity(0.75))
                .frame(width: Glass.bar, height: Glass.bar)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.press)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Layout")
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
