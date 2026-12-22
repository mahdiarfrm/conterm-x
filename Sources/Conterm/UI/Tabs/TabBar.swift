import SwiftUI

/// The vertical layout's sidebar: tabs, groups as folders, and the actions at
/// the bottom. The horizontal layout is `GlassTabBar`.
struct TabBar: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var prefs: Preferences
    @EnvironmentObject var tabGroups: TabGroupStore
    @ObservedObject private var dropReadiness = LiquidDropReadiness.shared

    /// Auto-hide slide state (floating sidebar only; inline bars stay
    /// true). The tab list cascades in row-by-row on reveal while the
    /// pinned bottom console travels with the panel, so the dock feels
    /// stable and the list feels alive.
    var revealed: Bool = true

    /// Hosted on the floating auto-hide card (vs inline in the window).
    /// The floating card starts below the window's lights pill, so the
    /// plate's top margin matches its sides; the inline bar instead
    /// reserves the full lights band at its top.
    var floatingPanel: Bool = false

    var body: some View { vertical }

    // MARK: - Vertical

    private var vertical: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                // Floating card: the plate's top margin, matching the sides —
                // the lights pill lives above the card entirely, so this scales
                // with the rest of the card's spacing.
                //
                // Inline: clearance for the window-level lights pill, which
                // overlaps the sidebar's top. Unscaled, because what it is
                // clearing is not — the pill is welded to AppKit's window
                // buttons at a fixed size and place. Scaled, the smallest
                // interface size pulled this band under the pill's own height
                // and the two met.
                Rectangle()
                    .fill(Color.clear)
                    .frame(height: floatingPanel ? Theme.ui(14) : 48)

                // Foreground plate — the sidebar is two stacked surfaces:
                // every component lands on this raised inner sheet, and
                // the base card shows around it as a frame, lit by the
                // aurora, with the plate's drop shadow marking the gap.
                VStack(alignment: .leading, spacing: 0) {
                // Scrolls when tabs + group sections overflow the column.
                // The stats / action cluster below stays pinned. Ungrouped
                // tabs sit at the top; each tab group is a collapsible folder
                // with its rows nested under a colored tree guide.
                ScrollView(.vertical, showsIndicators: false) {
                    // Rows are borderless at rest, so a slim gap is enough
                    // — their own padding carries the rhythm.
                    VStack(alignment: .leading, spacing: Theme.ui(3)) {
                        let ungrouped = ungroupedTabs
                        ForEach(Array(ungrouped.enumerated()), id: \.element.id) { i, tab in
                            pillCell(for: tab)
                                .frame(maxWidth: .infinity)
                                // Dropping one loose tab on another forms a
                                // fresh group of the two.
                                .modifier(TabDropTarget(accent: Theme.highlight,
                                                        corner: Theme.pillCorner) {
                                    groupDropped($0, with: tab)
                                })
                                .modifier(RevealCascade(revealed: revealed, row: i))
                        }
                        ForEach(Array(tabGroups.groups.enumerated()), id: \.element.id) { i, group in
                            tabFolder(group)
                                .modifier(RevealCascade(revealed: revealed,
                                                        row: ungrouped.count + i))
                        }
                        HStack(spacing: Theme.ui(4)) {
                            VerticalNewTabRow { _ = state.addTab() }
                            NewGroupButton()
                        }
                            .padding(.top, Theme.ui(6))
                            .padding(.leading, Theme.ui(2))
                            .modifier(RevealCascade(revealed: revealed,
                                                    row: ungrouped.count + tabGroups.groups.count))
                    }
                    .backgroundPreferenceValue(TabSelectionFrameKey.self) { dropSelection($0) }
                    // Room inside the scroll view's clip for the selected
                    // tab's drop shadow; the negative padding below hands
                    // it back, so the rows keep their place on the plate.
                    .padding(.horizontal, Self.selectionBleedX)
                    .padding(.top, Self.selectionBleedTop)
                }
                .padding(.horizontal, -Self.selectionBleedX)
                .padding(.top, -Self.selectionBleedTop)
                .frame(maxHeight: .infinity, alignment: .top)
                .animation(Theme.Spring.soft, value: state.selectedID)
                .animation(Theme.Spring.soft, value: state.tabs.map(\.id))
                .animation(Theme.Spring.soft, value: state.tabs.map(\.groupID))
                .animation(Theme.Spring.soft, value: tabGroups.groups)

                // Layout switcher above the bottom action bar.
                HStack {
                    if prefs.showLayoutSwitcher { LayoutModeSwitcher() }
                    Spacer(minLength: 0)
                }
                .padding(.bottom, Theme.ui(6))
                // Bell / search / ⌘K at the bottom, in their own glass bar.
                HStack {
                    UpdateIndicatorButton()
                    HStack(spacing: Theme.ui(2)) {
                        AgentToolbarPill(bare: true)
                        NotificationBell(bare: true)
                        SearchHintButton(bare: true)
                        ShortcutHintButton(bare: true, compact: true)
                    }
                    .padding(.horizontal, Theme.ui(5))
                    .frame(height: TabBar.heavyPillHeight)
                    .modifier(ActionBarGlass())
                    .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                }
                }
                // Concentric with what sits on it: 14pt inset steps the
                // plate's 34pt corner down to ~the tab cards' 18pt.
                .padding(.horizontal, Theme.ui(14))
                .padding(.vertical, Theme.ui(14))
                // Docked, the rows land on a raised plate over the window's
                // glass. Floating, the panel is a `LiquidDrop` and the
                // rows sit directly on it — a plate would wall off the
                // refraction.
                .background { if !floatingPanel { sidebarPlate } }
            }
            // The base card's margin around the plate — the visible frame.
            // Trailing is slimmer because the resize handle's 8pt sits
            // beyond it, evening out the visual gap.
            .padding(.leading, Theme.ui(14))
            .padding(.trailing, Theme.ui(6))
            .padding(.bottom, Theme.ui(14))
            .frame(width: prefs.sidebarWidth)

            // Drag handle on the trailing edge.
            SidebarResizeHandle(width: $prefs.sidebarWidth)
        }
        .frame(maxHeight: .infinity)
    }

    /// The surface the docked sidebar's rows sit on.
    @ViewBuilder
    private var sidebarPlate: some View {
        dropPlate
    }

    /// Liquid Drop's docked panel: the same Metal drop as the sliding one,
    /// as a sheet — no panes lie under a docked sidebar, so there is
    /// nothing to refract; the body lets the window's glass through and
    /// the bevel carries the optics on light alone. Static once open. The
    /// margin is trimmed so the layer stays clear of the traffic lights
    /// and of the pane beside it. Until the pipeline is built — and
    /// without Metal — the kit's lens stands in.
    @ViewBuilder
    private var dropPlate: some View {
        if dropReadiness.ready {
            let insets = EdgeInsets(top: 6, leading: 12, bottom: 12, trailing: 12)
            LiquidDrop(open: true, cornerRadius: 34, light: prefs.lightGlass,
                       flat: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
                       sheet: true, bevel: 18, calm: true, dispersion: 0.6,
                       bleedInsets: insets, sceneDim: 0)
                .padding(.top, -insets.top)
                .padding(.leading, -insets.leading)
                .padding(.bottom, -insets.bottom)
                .padding(.trailing, -insets.trailing)
        } else {
            DropLens(shape: RoundedRectangle(cornerRadius: 34, style: .continuous),
                     light: prefs.lightGlass, bed: prefs.lightGlass ? 0.30 : 0.26)
                .shadow(color: .black.opacity(prefs.lightGlass ? 0.14 : 0.36),
                        radius: 16, x: 0, y: 6)
                .onAppear { dropReadiness.request() }
        }
    }

    /// Cascade for the auto-hide reveal: each list row fades and slides
    /// in slightly after the one above it, so the panel's content settles
    /// like a hand of cards rather than arriving as one printed sheet.
    /// Hiding is immediate — the panel itself is already sliding away,
    /// and a delayed exit would smear against it.
    private struct RevealCascade: ViewModifier {
        let revealed: Bool
        let row: Int

        func body(content: Content) -> some View {
            content
                .opacity(revealed ? 1 : 0)
                .offset(x: revealed ? 0 : -16)
                .animation(
                    revealed
                        ? Theme.Spring.soft.delay(0.05 + Double(min(row, 8)) * 0.035)
                        : .easeOut(duration: 0.10),
                    value: revealed)
        }
    }

    // MARK: - Tree / folders

    /// Tabs not in any (existing) group — rendered flat: at the top of
    /// the sidebar (above the group folders), or leading the horizontal
    /// bar (before the group trays).
    private var ungroupedTabs: [Tab] {
        state.tabs.filter { tabGroups.group(id: $0.groupID) == nil }
    }

    /// One collapsible group folder: a header that owns the group color, with
    /// its tabs nested under a colored tree guide when expanded.
    @ViewBuilder
    private func tabFolder(_ group: TabGroup) -> some View {
        let groupTabs = state.tabs.filter { $0.groupID == group.id }
        if !groupTabs.isEmpty {
            let color = TabGroup.color(forKey: group.colorKey)
            TabFolderHeader(name: group.name, color: color,
                            count: groupTabs.count, collapsed: group.collapsed) {
                withAnimation(Theme.Spring.soft) { tabGroups.toggleCollapsed(group.id) }
            }
            .contextMenu {
                Button("Add Current Tab") {
                    if let sel = state.selectedTab {
                        withAnimation(Theme.Spring.soft) { tabGroups.assign(sel, to: group.id) }
                    }
                }
                .disabled(state.selectedTab?.groupID == group.id)
                Button("Rename / Color…") { state.beginRenameGroup(group.id) }
                Button("Ungroup Tabs") {
                    withAnimation(Theme.Spring.soft) {
                        for t in groupTabs { tabGroups.assign(t, to: nil) }
                    }
                }
            }
            .modifier(TabDropTarget(accent: color, corner: 7) {
                assignDropped($0, to: group.id)
            })
            .padding(.top, Theme.ui(2))
            if !group.collapsed {
                ForEach(groupTabs) { tab in
                    HStack(spacing: Theme.ui(8)) {
                        RoundedRectangle(cornerRadius: 1, style: .continuous)
                            .fill(LinearGradient(
                                colors: [color.opacity(0.55), color.opacity(0.12)],
                                startPoint: .top, endPoint: .bottom))
                            .frame(width: Theme.ui(2))
                            .padding(.vertical, Theme.ui(3))
                        pillCell(for: tab)
                            .frame(maxWidth: .infinity)
                            .modifier(TabDropTarget(accent: color,
                                                    corner: Theme.pillCorner) {
                                assignDropped($0, to: group.id)
                            })
                    }
                    .padding(.leading, Theme.ui(7))
                }
            }
        }
    }

    /// Drag-to-group plumbing. Assign lands a dragged tab in an existing
    /// group; `groupDropped` handles a drop on a loose row — join the
    /// target's group if it has one, otherwise mint a group holding both.
    private func assignDropped(_ id: UUID, to groupID: UUID?) {
        guard let tab = state.tabs.first(where: { $0.id == id }) else { return }
        withAnimation(Theme.Spring.soft) { tabGroups.assign(tab, to: groupID) }
    }

    private func groupDropped(_ id: UUID, with target: Tab) {
        guard id != target.id,
              let dragged = state.tabs.first(where: { $0.id == id }) else { return }
        withAnimation(Theme.Spring.soft) {
            if let gid = target.groupID, tabGroups.group(id: gid) != nil {
                tabGroups.assign(dragged, to: gid)
            } else {
                let g = tabGroups.create()
                tabGroups.assign(target, to: g.id)
                tabGroups.assign(dragged, to: g.id)
            }
        }
    }

    // MARK: - One row

    private func pillCell(for tab: Tab) -> some View {
        let selected = state.selectedID == tab.id
        return TabPill(tab: tab,
                       index: (state.tabs.firstIndex { $0.id == tab.id } ?? 0) + 1,
                       isSelected: selected,
                       onSelect: { state.select(tab.id) },
                       onClose: { state.closeTab(tab) },
                       onBeginRename: { state.beginRename(tab) })
            // The selection is one shape drawn by the list, under the card
            // reported here.
            .anchorPreference(key: TabSelectionFrameKey.self, value: .bounds) { selected ? $0 : nil }
    }

    /// Liquid Drop's selection, laid under a strip of pills.
    private func dropSelection(_ anchor: Anchor<CGRect>?) -> some View {
        GeometryReader { geo in
            if let anchor {
                TabDropSelection(target: geo[anchor], tint: selectionColor,
                                 light: prefs.lightGlass,
                                 sidebar: true)
            }
        }
    }

    /// The travelling glow. Only the selected pill renders it; because
    /// it shares one matchedGeometry id, SwiftUI animates it sliding +
    /// resizing from the previously-selected pill's frame to the new
    /// one (driven by the `.animation(_, value: state.selectedID)`
    /// already wrapping the pill stacks). Pure chrome — no Metal cost.
    /// Colour of the travelling selection glow: the selected tab's
    /// group colour when it's grouped, otherwise the app accent. This
    /// is what makes the highlight read as a modern coloured glow
    /// rather than a flat white wash.
    private var selectionColor: Color {
        if let sel = state.selectedTab,
           let g = tabGroups.group(id: sel.groupID) {
            return TabGroup.color(forKey: g.colorKey)
        }
        return Theme.accent
    }

    /// Resizes the vertical-tabs sidebar by dragging its trailing edge.
    /// Implemented at the AppKit level so we can override
    /// `mouseDownCanMoveWindow` — otherwise the window's
    /// `isMovableByWindowBackground = true` setting eats the drag and
    /// drags the whole window instead of resizing.
    private struct SidebarResizeHandle: NSViewRepresentable {
        @Binding var width: Double

        func makeNSView(context: Context) -> HandleView {
            let v = HandleView()
            v.onDrag = { delta in
                let proposed = width + Double(delta)
                width = max(260, min(360, proposed))
            }
            return v
        }

        func updateNSView(_ v: HandleView, context: Context) {
            v.onDrag = { delta in
                let proposed = width + Double(delta)
                width = max(260, min(360, proposed))
            }
        }

        // The handle draws nothing — the resize cursor is the affordance.
        // A painted line can't work here: tracking areas only fire on
        // mouse moves, so when the auto-hide panel slides out from under
        // a stationary cursor the hover state (and its bright line)
        // sticks until the next mouse pass.
        final class HandleView: NSView {
            var onDrag: (CGFloat) -> Void = { _ in }
            private var trackingArea: NSTrackingArea?

            override init(frame frameRect: NSRect) {
                super.init(frame: frameRect)
                wantsLayer = true
                translatesAutoresizingMaskIntoConstraints = false
            }
            required init?(coder: NSCoder) { nil }

            /// THE fix for #1: tells AppKit "don't initiate a window
            /// drag from this region, even though the window is set
            /// as isMovableByWindowBackground." The SwiftUI gesture
            /// path was racing the window-drag path and losing.
            override var mouseDownCanMoveWindow: Bool { false }
            override var isFlipped: Bool { true }

            override var intrinsicContentSize: NSSize {
                NSSize(width: Theme.ui(8), height: NSView.noIntrinsicMetric)
            }

            override func updateTrackingAreas() {
                super.updateTrackingAreas()
                if let t = trackingArea { removeTrackingArea(t) }
                let t = NSTrackingArea(
                    rect: bounds,
                    options: [.activeInKeyWindow, .inVisibleRect,
                              .mouseEnteredAndExited, .cursorUpdate],
                    owner: self
                )
                addTrackingArea(t)
                trackingArea = t
            }

            override func mouseEntered(with event: NSEvent) {
                NSCursor.resizeLeftRight.set()
            }
            override func mouseExited(with event: NSEvent) {
                NSCursor.arrow.set()
            }
            override func cursorUpdate(with event: NSEvent) {
                NSCursor.resizeLeftRight.set()
            }

            override func mouseDown(with event: NSEvent) {}
            override func mouseDragged(with event: NSEvent) {
                onDrag(event.deltaX)
            }
            override func mouseUp(with event: NSEvent) {}
        }
    }

    /// Shared height for every pill in the top toolbar cluster so the
    /// fused Liquid Glass blob reads as one clean, uniform bar.
    static let toolbarPillHeight: CGFloat = 24

    /// Height of the red action bar and the layout switcher, which stand
    /// taller than the plain toolbar pills. Scaled at its source, like
    /// `tabBarHeight` and `pillCorner`.
    static var heavyPillHeight: CGFloat { Theme.ui(30) }

    /// How far the sidebar list's clip reaches past its rows, so the
    /// selected tab's drop shadow (radius 9, 3 down) isn't cut. Both stay
    /// inside the plate's 14pt padding; the top is shallower so rows
    /// scrolled up don't reach the plate's rounded corners.
    private static var selectionBleedX: CGFloat { Theme.ui(12) }
    private static var selectionBleedTop: CGFloat { Theme.ui(8) }

}


/// The single rounded-glass surface behind the action bar. macOS 26:
/// real Liquid Glass capsule with a dark tint (legible on any desktop)
/// + a hairline top-edge highlight. Pre-26: ultraThinMaterial capsule.
/// True inside the red action cluster; the bare toolbar buttons lift
/// their icon colors to the white family so they read on the
/// saturated fill.
private struct OnRedPillKey: EnvironmentKey {
    static let defaultValue = false
}
private extension EnvironmentValues {
    var onRedPill: Bool {
        get { self[OnRedPillKey.self] }
        set { self[OnRedPillKey.self] = newValue }
    }
}

/// Icon color for the toolbar's bare buttons: white family on the red
/// pill, theme grays on monochrome glass.
@MainActor
private func toolbarIconColor(hovering: Bool, onRed: Bool) -> Color {
    if onRed { return hovering ? .white : .white.opacity(0.88) }
    return hovering ? Theme.textPrimary : Theme.textSecondary
}

private struct ActionBarGlass: ViewModifier {
    @EnvironmentObject var prefs: Preferences
    /// The traffic-lights pill shares this chrome but stays glass —
    /// only the action cluster wears the accent.
    var redAllowed: Bool = true
    /// Opaque bed instead of a translucent lens. Used by the floating
    /// lights pill, which sits over the terminal (not the desktop), so a
    /// see-through capsule there reads as washed-out.
    var solid: Bool = false

    func body(content: Content) -> some View {
        if let accent = prefs.actionAccent.fill, redAllowed {
            // Flat, opaque accent fill — no gradient, shadow, or glass: the
            // one saturated control on an otherwise monochrome chrome; a
            // translucent or shaded accent sinks into the glass around it.
            content
                .environment(\.onRedPill, true)
                .background(
                    Capsule(style: .continuous).fill(accent)
                )
        } else {
            // Flat capsule — a solid bed, or a tinted lens on the window
            // glass sheet. Never its own glass.
            if !solid {
                content.background(ChromeLens(shape: Capsule(style: .continuous)))
            } else {
            content
                .background(Capsule(style: .continuous)
                    .fill(Theme.tabBed))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            LinearGradient(colors: chromeEdge(prefs),
                                           startPoint: .top, endPoint: .bottom),
                            lineWidth: 0.5)
                        .blendMode(.plusLighter)
                        .allowsHitTesting(false)
                )
            }
        }
    }
}

/// The "⌘K commands" pill in the corner. Mouse-clickable to open
/// the palette in addition to the keybind. Brightens on hover so it
/// reads as an interactive control.
private struct ShortcutHintButton: View {
    @EnvironmentObject var state: AppState
    @Environment(\.onRedPill) private var onRedPill
    @State private var hovering = false
    /// When inside the unified toolbar bar, the bar supplies the glass
    /// surface — the button renders bare (no own pill, no hover scale).
    var bare: Bool = false
    /// Compact = "⌘K" only (no "commands" label), for the narrow vertical
    /// sidebar bar and for the horizontal bar below its pill breakpoint.
    /// The breakpoint alone decides: both glyphs are rigid, so a squeezed
    /// toolbar truncates the tab titles rather than this label.
    var compact: Bool = false

    var body: some View {
        Button {
            state.togglePalette()
            // Drop SurfaceView's first-responder claim so the
            // palette's TextField can pull focus — same step ⌘K
            // does in the AppDelegate event monitor.
            NSApp.keyWindow?.makeFirstResponder(nil)
        } label: {
            hint(labelled: !compact)
                // Owned here rather than inherited: the pill animates
                // between its two widths wherever it is hosted.
                .animation(Theme.Spring.snappy, value: compact)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .scaleEffect(hovering ? 1.12 : 1.0)
        .animation(Theme.Spring.snappy, value: hovering)
    }

    /// One pill, one identity: the label is inserted and removed in place
    /// so the enclosing width animation carries the pill between its two
    /// sizes. Per-`Text` `.fixedSize()` keeps both glyphs rigid — a
    /// compressible Text would ellipsize instead of yielding width.
    private func hint(labelled: Bool) -> some View {
        HStack(spacing: Theme.ui(5)) {
            Text("⌘K")
                .font(.system(size: Theme.ui(11), weight: .semibold, design: .monospaced))
                .fixedSize()
            if labelled {
                Text("commands")
                    .font(.system(size: Theme.ui(11), design: .rounded))
                    .fixedSize()
                    .transition(.opacity.combined(
                        with: .scale(scale: 0.9, anchor: .leading)))
            }
        }
        .foregroundStyle(toolbarIconColor(hovering: hovering, onRed: onRedPill))
        .padding(.horizontal, Theme.ui(bare ? 6 : 11))
        .frame(height: TabBar.toolbarPillHeight)
        .glassPill(enabled: !bare)
    }
}

/// Liquid-glass capsule with a magnifying-glass icon. Same chrome as
/// the ⌘K hint pill — picks up the same hover lift and brightening so
/// the two read as a paired control. Mouse-clickable; ⌘F also works.
private struct SearchHintButton: View {
    @EnvironmentObject var state: AppState
    @Environment(\.onRedPill) private var onRedPill
    @State private var hovering = false
    var bare: Bool = false

    var body: some View {
        Button {
            state.toggleSearch()
            // Drop SurfaceView's first-responder claim so the
            // search overlay's TextField can pull focus — same step
            // ⌘F does in the AppDelegate event monitor.
            NSApp.keyWindow?.makeFirstResponder(nil)
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: Theme.ui(12.5), weight: .semibold))
                .foregroundStyle(toolbarIconColor(hovering: hovering, onRed: onRedPill))
                .padding(.horizontal, Theme.ui(bare ? 6 : 9))
                .frame(height: TabBar.toolbarPillHeight)
                .glassPill(enabled: !bare)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Search scrollback (⌘F)")
        .onHover { hovering = $0 }
        .scaleEffect(hovering ? 1.12 : 1.0)
        .animation(Theme.Spring.snappy, value: hovering)
    }
}

/// Toolbar agent pill — appears only while agents are running (the cluster
/// extends to make room), showing the stack mark + a live count. A click
/// opens the agent command center — the count is a count of what that list
/// holds — and lights the pill while it is open.
private struct AgentToolbarPill: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var center = AgentCenter.shared
    @Environment(\.onRedPill) private var onRedPill
    @State private var hovering = false
    var bare: Bool = false

    var body: some View {
        Group {
            if center.runningCount > 0 {
                Button {
                    if state.agentCenterOpen {
                        state.toggleAgentCenter()
                    } else {
                        state.openAgentCenter(tab: .live)
                        // Drop the surface's first-responder claim so the
                        // roster's reply fields can take focus.
                        NSApp.keyWindow?.makeFirstResponder(nil)
                    }
                } label: {
                    HStack(spacing: Theme.ui(4)) {
                        Image(systemName: "rectangle.stack")
                            .font(.system(size: Theme.ui(12.5), weight: .semibold))
                            .foregroundStyle(tint)
                        Text("\(center.runningCount)")
                            .font(.system(size: Theme.ui(10), weight: .bold, design: .rounded))
                            .monospacedDigit()
                            // Rigid: toolbar compression must not ellipsize the count.
                            .fixedSize()
                            .foregroundStyle(tint)
                    }
                    .padding(.horizontal, Theme.ui(bare ? 6 : 9))
                    .frame(height: TabBar.toolbarPillHeight)
                    .glassPill(enabled: !bare)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Agents (⌘⇧A)")
                .onHover { hovering = $0 }
                .scaleEffect(hovering ? 1.12 : 1.0)
                .animation(Theme.Spring.snappy, value: hovering)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(Theme.Spring.snappy, value: center.runningCount > 0)
    }

    private var tint: Color {
        state.agentCenterOpen
            ? (onRedPill ? Color.white : Theme.accent)
            : toolbarIconColor(hovering: hovering, onRed: onRedPill)
    }

}

/// Bell pill next to search. Glass capsule with an unread-count badge;
/// opens the notification-center panel.
private struct NotificationBell: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var notifications: NotificationStore
    @Environment(\.onRedPill) private var onRedPill
    @State private var hovering = false
    var bare: Bool = false

    var body: some View {
        Button {
            withAnimation(Theme.Spring.bouncy) {
                state.notificationsOpen.toggle()
            }
            NSApp.keyWindow?.makeFirstResponder(nil)
        } label: {
            // Count is INLINE inside the capsule, never an overflowing
            // top-trailing badge: nothing extends past the action bar's
            // bounds, and the pill simply widens to fit. The digit hugs
            // the bell on the same 4pt gap the agent pill uses, so the
            // badged pills sit on one rhythm.
            HStack(spacing: Theme.ui(4)) {
                Image(systemName: notifications.unreadCount > 0
                      ? "bell.badge.fill" : "bell")
                    .font(.system(size: Theme.ui(12.5), weight: .semibold))
                if notifications.unreadCount > 0 {
                    Text("\(min(notifications.unreadCount, 99))")
                        .font(.system(size: Theme.ui(10), weight: .bold, design: .rounded))
                        // Steady width as the count ticks within a digit count.
                        .monospacedDigit()
                        // Rigid: toolbar compression must not ellipsize the count.
                        .fixedSize()
                }
            }
            .foregroundStyle(notifications.unreadCount > 0
                ? (onRedPill ? Color.white : Theme.accent)
                : toolbarIconColor(hovering: hovering, onRed: onRedPill))
            .padding(.horizontal, Theme.ui(bare ? 6 : 9))
            .frame(height: TabBar.toolbarPillHeight)
            .glassPill(enabled: !bare)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Notifications")
        .onHover { hovering = $0 }
        .scaleEffect(hovering ? 1.12 : 1.0)
        .animation(Theme.Spring.snappy, value: hovering)
        .animation(Theme.Spring.snappy, value: notifications.unreadCount)
    }
}

struct UpdateIndicatorButton: View {
    @EnvironmentObject var updates: UpdateChecker
    @Environment(\.controlActiveState) private var controlActive
    @State private var hovering = false
    @State private var pulse = false
    /// Narrow window: collapse to an icon-only circle so the toolbar
    /// doesn't push the ⌘K / action pills off the bar.
    var compact: Bool = false

    /// Run the attention pulse only while this window is key. A
    /// repeatForever animation on a background window keeps compositing for
    /// no benefit — every other looping animation in the app is gated the
    /// same way.
    private func syncPulse() {
        if controlActive == .key {
            withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                pulse = true
            }
        } else {
            withAnimation(.easeInOut(duration: 0.3)) { pulse = false }
        }
    }

    private var label: String? {
        switch updates.phase {
        case .available:   return "Update"
        case .downloading: return "Downloading…"
        case .installing:  return "Installing…"
        default:           return nil
        }
    }

    var body: some View {
        if let label {
            Button {
                if updates.phase == .available { updates.promptInstall() }
            } label: {
                HStack(spacing: Theme.ui(5)) {
                    Image(systemName: updates.phase == .available
                          ? "arrow.down.circle.fill"
                          : "arrow.triangle.2.circlepath")
                        .font(.system(size: Theme.ui(11), weight: .bold))
                    if !compact {
                        Text(label)
                            .font(.system(size: Theme.ui(11), weight: .semibold, design: .rounded))
                            // Rigid: a squeezed cluster must collapse this to
                            // the compact circle, never ellipsize the label
                            // into a half-word sliver.
                            .fixedSize()
                    }
                }
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, compact ? 0 : 10)
                .frame(width: compact ? TabBar.toolbarPillHeight : nil,
                       height: TabBar.toolbarPillHeight)
                .glassPill()
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(Theme.accent.opacity(pulse ? 0.65 : 0.28), lineWidth: 1)
                        .allowsHitTesting(false)
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(updates.phase != .available)
            .onHover { hovering = $0 }
            .scaleEffect(hovering ? 1.1 : 1.0)
            .shadow(color: Theme.accent.opacity(pulse ? 0.45 : 0.18),
                    radius: pulse ? 7 : 3)
            .help("A new version of Conterm X is available")
            .onAppear { syncPulse() }
            .onChange(of: controlActive) { _, _ in syncPulse() }
            .animation(Theme.Spring.snappy, value: hovering)
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
        }
    }
}

/// Vertical-only: collapse the sidebar out of the layout so the
/// terminal takes the full width; it floats back in over the terminal
/// when the cursor hits the left edge. Lives in the vertical control
/// cluster so it only ever renders in vertical mode.
private struct AutoHideToggleButton: View {
    @EnvironmentObject var prefs: Preferences
    @Environment(\.onRedPill) private var onRedPill
    @State private var hovering = false
    var bare: Bool = false
    /// False inside the floating traffic-light pill, whose geometry is AppKit's
    /// and does not move with the interface size.
    var scaled: Bool = true

    var body: some View {
        Button {
            withAnimation(Theme.Spring.soft) {
                prefs.autoHideSidebar.toggle()
            }
        } label: {
            Image(systemName: prefs.autoHideSidebar
                  ? "sidebar.leading" : "sidebar.left")
                .font(.system(size: scaled ? Theme.ui(12) : 12, weight: .semibold))
                .foregroundStyle(prefs.autoHideSidebar
                    ? (onRedPill ? Color.white : Theme.accent)
                    : toolbarIconColor(hovering: hovering, onRed: onRedPill))
                .padding(.horizontal, bare ? 6 : 8)
                .frame(height: scaled ? TabBar.toolbarPillHeight : 26)
                .glassPill(enabled: !bare)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(prefs.autoHideSidebar
              ? "Auto-hide sidebar: on — hover the left edge to show it"
              : "Auto-hide sidebar: off")
        .onHover { hovering = $0 }
        .scaleEffect(hovering ? 1.12 : 1.0)
        .animation(Theme.Spring.snappy, value: hovering)
        .animation(Theme.Spring.snappy, value: prefs.autoHideSidebar)
    }
}

/// Floating top-left capsule: a clear footprint the native traffic
/// lights sit over, plus the auto-hide toggle. Rendered as a window
/// overlay by AppView whenever vertical + auto-hide is active, so the
/// pane area below it can use the full top of the window.
struct FloatingLightsAutohidePill: View {
    var body: some View {
        // Nothing in here scales — see the note on the spacer below. The
        // toggle is passed `scaled: false` for the same reason: it sits beside
        // fixed-size window buttons, so growing it pushes it off their line and
        // shrinking it strands it in the middle of the capsule.
        HStack(spacing: 6) {
            // SwiftUI prunes `Color.clear.frame(...)` in some layouts
            // (the frame collapses to 0pt), which let the auto-hide
            // icon ride up onto the native traffic lights. A clear
            // Rectangle keeps the footprint at its intended size:
            // 54pt is the lights group's span (close left edge → zoom
            // right edge, AppKit spacing preserved by the shifter).
            //
            // Deliberately unscaled, along with the pill's own height and
            // its horizontal padding. This pill is drawn *around* AppKit's
            // window buttons, and those are a fixed size at a fixed point
            // whatever the interface scale is — shrinking the space held
            // for them walks the auto-hide icon straight onto the lights,
            // and shrinking the height lifts the capsule off their centre
            // line.
            Rectangle()
                .fill(Color.clear)
                .frame(width: 54, height: 22)
            AutoHideToggleButton(bare: true, scaled: false)
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .modifier(ActionBarGlass(redAllowed: false, solid: true))
        // Never let the pill compress — a narrow sidebar would
        // otherwise push the auto-hide icon on top of the native
        // traffic lights (the lights' x is fixed at the window edge).
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// "Drop a tab here" target: rings the wrapped view in the target's
/// accent while a tab drag hovers it, and resolves the dragged tab's id
/// on release. Only `TabDrag`'s private type triggers it — foreign drags
/// (text, files) pass through untouched. The drop itself is handled by
/// the AppKit `TabDropCatcher` overlay (see its note on why not `.onDrop`).
struct TabDropTarget: ViewModifier {
    let accent: Color
    let corner: CGFloat
    let onTab: @MainActor (UUID) -> Void
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay(TabDropCatcher(
                onTargeted: { targeted = $0 },
                onDropTab: onTab))
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(accent, lineWidth: 1.5)
                    .opacity(targeted ? 0.9 : 0)
                    .allowsHitTesting(false)
            )
            .animation(Theme.Spring.snappy, value: targeted)
    }
}

/// Collapsible folder header for a tab group in the vertical sidebar tree.
/// A disclosure chevron, the group's color dot + name, and a tab count;
/// clicking folds/unfolds the group's rows.
private struct TabFolderHeader: View {
    let name: String
    let color: Color
    let count: Int
    let collapsed: Bool
    var onToggle: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: Theme.ui(7)) {
                Image(systemName: "chevron.right")
                    .font(.system(size: Theme.ui(9), weight: .bold))
                    .foregroundStyle(Theme.textSecondary)
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                Circle()
                    .fill(color)
                    .frame(width: Theme.ui(8), height: Theme.ui(8))
                    .shadow(color: color.opacity(0.5), radius: 2)
                Text(name)
                    .font(.system(size: Theme.ui(12), weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(count)")
                    .font(.system(size: Theme.ui(10), weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, Theme.ui(8))
            .padding(.vertical, Theme.ui(5))
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hovering ? Theme.selectionFill : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Theme.Spring.snappy, value: hovering)
    }
}
