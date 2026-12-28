import SwiftUI

/// Top-level SwiftUI hierarchy. Composes the glass backdrop, tab bar (in
/// horizontal OR vertical layout), the active terminal pane, and the
/// floating command palette overlay.
struct AppView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var prefs: Preferences
    @EnvironmentObject var notifications: NotificationStore

    /// Vertical auto-hide: is the floating sidebar currently slid in?
    /// Driven purely by left-edge / panel hover, never persisted.
    @State private var sidebarRevealed = false
    @State private var sidebarSurfaceMounted = false

    /// Pending left-edge reveal; cancelled when the cursor leaves the
    /// trigger strip before the dwell elapses.
    @State private var edgeRevealTask: Task<Void, Never>?

    var body: some View {
        ZStack(alignment: .top) {
            backdrop
            if let home = state.home, let tab = state.tabs.first {
                VStack(spacing: 0) {
                    TabWindowBar(tab: tab, home: home).padding(.bottom, 2)
                    paneArea
                }
            } else { content }
            // Floating vertical sidebar (auto-hide mode). Above the
            // terminal, below the modal overlays so palette/search
            // still cover it.
            if state.home == nil { floatingSidebar.id("overlay.sidebar") }
            // Floating glass capsule top-left holding the native
            // traffic-light footprint + auto-hide toggle. Vertical tabs
            // only; the panes own the full top rather than losing it to
            // a wide empty strip.
            if state.home == nil { floatingTopLeftLightsPill.id("overlay.lights") }
            // Stable explicit identities. These overlays are
            // conditionally-rendered siblings; without fixed `.id`s,
            // toggling any one of them shifts the ZStack positional
            // identity of the others, tearing down + recreating them.
            // For the launch overlay that meant `onAppear` re-firing
            // and the intro animation restarting forever (a permanent
            // ~50% CPU redraw storm that read as a frozen "loading
            // animation").
            // Overlays live in one `windowBound` layer, and each is bound
            // again inside it. The hosting view publishes this stack's
            // minimum size as the window's, and a ZStack is as large as its
            // largest child — so one card taller than a small window would
            // otherwise raise the window's minimum, grow the stack past it,
            // and re-centre the tab bar and panes off its edges. Anything
            // added to the layer is bound by construction.
            ZStack(alignment: .top) {
                // Explicit zIndex on every modal overlay: a ZStack child
                // being REMOVED falls back to z 0, which puts its exit
                // transition underneath the opaque terminal content — the
                // close animation plays invisibly and reads as an instant
                // pop. Pinning each overlay above the content keeps the
                // exit on screen.
                searchOverlay.windowBound().id("overlay.search").zIndex(10)
                UndoNote(closes: state.undoClose, isOurs: state.wasClosedHere, isFront: state.isFrontWindow) { state.reopenClosed() }
                    .windowBound().id("overlay.undo").zIndex(9)
                TransfersOverlay().windowBound().id("overlay.transfers").zIndex(8)
                notificationsOverlay.windowBound().id("overlay.notifications").zIndex(11)
                tailnetOverlay.windowBound().id("overlay.tailnet").zIndex(11)
                // Opened from the agent center (14) and the briefing (15),
                // so it sits above both — a review that appears behind the
                // thing you clicked reads as nothing having happened.
                worktreeOverlay.windowBound().id("overlay.worktree").zIndex(17)
                sessionOverlay.windowBound().id("overlay.session").zIndex(17)
                agentToolsOverlay.windowBound().id("overlay.agentTools").zIndex(13)
                briefingOverlay.windowBound().id("overlay.briefing").zIndex(15)
                // Over Settings, which backup and update checks are asked from.
                dropAlertOverlay.windowBound().id("overlay.alert").zIndex(26)
                agentCenterOverlay.windowBound().id("overlay.agentCenter").zIndex(14)
                switcherOverlay.windowBound().id("overlay.switcher").zIndex(14)
                CrossingPresenter(model: state.crossing) { state.tabOverview.paneArea }
                    .windowBound().id("overlay.crossing").zIndex(13)
                renameOverlay.windowBound().id("overlay.rename").zIndex(12)
                groupRenameOverlay.windowBound().id("overlay.groupRename").zIndex(13)
                sessionRenameOverlay.windowBound().id("overlay.sessionRename").zIndex(13)
                settingsOverlay.windowBound().id("overlay.settings").zIndex(16)
                TabOverviewHost(model: state.tabOverview).windowBound().id("overlay.tabs").zIndex(11)
                paletteOverlay.windowBound().id("overlay.palette").zIndex(20)
                launchOverlay.windowBound().id("overlay.launch").zIndex(30)
                SignalLayer(model: state.signals) { state.tabOverview.paneArea }.windowBound().id("overlay.signals").zIndex(24)
                // Over the palette, under the quit prompt and
                // alerts, which can still be raised while it's up.
                setupWizardOverlay.windowBound().id("overlay.setup").zIndex(22)
            }
            .windowBound()
            .zIndex(10)
        }
        // Color scheme follows the Glass tint: light tint → light
        // appearance so the adaptive Theme colors flip to DARK text
        // (legible on the light glass), dark tint → dark appearance
        // with light text.
        .preferredColorScheme(state.welcomeLight ?? prefs.lightGlass ? .light : .dark)
        .ignoresSafeArea()
        // Re-focus the active surface whenever something that could have
        // stolen the responder closes or rearranges the view tree.
        .onChange(of: prefs.tabOrientation) { _, _ in state.focusActiveSurface() }
        .onChange(of: state.isCovered) { _, covered in
            covered ? state.releaseTerminal() : state.focusActiveSurface()
            if !covered { News.shared.look() }
        }
        .onAppear { News.shared.look() }
        .onChange(of: state.paletteOpen)    { _, open in if !open { state.focusActiveSurface() } }
        .onChange(of: state.searchOpen)     { _, open in if !open { state.focusActiveSurface() } }
        .onChange(of: state.notificationsOpen) { _, open in if !open { state.focusActiveSurface() } }
        .onChange(of: state.tailnetOpen) { _, open in if !open { state.focusActiveSurface() } }
        .onChange(of: state.settingsOpen) { _, open in if !open { state.focusActiveSurface() } }
        .onChange(of: state.agentCenterOpen) { _, open in if !open { state.focusActiveSurface() } }
        // Always start collapsed when auto-hide turns on / orientation
        // leaves vertical, so it can't get stuck open.
        .onChange(of: prefs.autoHideSidebar)  { _, _ in sidebarRevealed = false; sidebarSurfaceMounted = false }
        .onChange(of: prefs.tabOrientation)   { _, _ in sidebarRevealed = false; sidebarSurfaceMounted = false }
        .onChange(of: state.launchOverlayVisible) { _, vis in
            guard !vis else { return }
            state.focusActiveSurface()
            News.shared.look()
        }
        .onChange(of: state.setupWizardVisible) { _, vis in if !vis { state.focusActiveSurface() } }
    }

    // MARK: - Layers

    private var backdrop: some View { WindowBackdrop().ignoresSafeArea().opacity(state.isLeaving ? 0 : 1) }

    /// Single stable layout for both tab-bar orientations.
    ///
    /// Always renders both possible tab bars and collapses the inactive
    /// one to zero space + hide. SwiftUI uses positional identity for
    /// unkeyed children, so conditionally rendering one or the other
    /// would shift `paneArea`'s child index and remount the pane subtree.
    /// `paneArea` carries a stable `.id("paneArea")` for the same reason.
    private var content: some View {
        let mode = prefs.tabOrientation
        let isVertical = mode == .vertical
        let isSidebar = isVertical
        let hideTabBar = isSidebar
        // Auto-hide (vertical tabs only): the inline sidebar leaves the
        // layout entirely so the terminal gets the full width; it
        // comes back as the floating overlay on left-edge hover.
        let sidebarFloating = isVertical && prefs.autoHideSidebar
        let showVerticalSidebar = isVertical && !sidebarFloating
        let showSidebarSlot = showVerticalSidebar
        return HStack(spacing: 0) {
            // Always mounted, for its place among the views to stay the same.
            GlassSidebar()
                .opacity(showVerticalSidebar ? 1 : 0)
                .allowsHitTesting(showVerticalSidebar)
            .frame(width: showSidebarSlot ? prefs.sidebarWidth + 8 : 0)
            .clipped()

            VStack(spacing: 0) {
                GlassTabBar()
                    .gesture(
                        TapGesture(count: 2).onEnded { _ in
                            NSApp.keyWindow?.performZoom(nil)
                        }
                    )
                    .frame(height: !hideTabBar ? nil : 0)
                    .opacity(!hideTabBar ? 1 : 0)
                    .allowsHitTesting(!hideTabBar)
                    // Collapsed, the bar clips to its zero height; shown, the
                    // clip extends below it so the selected tab's drop shadow
                    // fades out instead of ending in a hard edge. The panes
                    // are laid after the bar, so they stay on top of it.
                    .clipShape(BottomBleedRect(bleed: hideTabBar ? 0 : 20))
                    // The gap that floats the bar clear of the panes. Tuned
                    // so the toolbar pills sit the same distance below the
                    // window top as above the pane: top = 6 pad + 4 centering
                    // = 10; bottom = 4 centering + 2 here + 4 paneArea inset
                    // = 10.
                    .padding(.bottom, hideTabBar ? 0 : 2)

                paneArea.id("paneArea")
            }
        }
        .animation(Theme.Spring.soft, value: sidebarFloating)
        .animation(Theme.Spring.soft, value: prefs.tabOrientation)
    }

    // MARK: - Floating lights+autohide pill (vertical tabs)

    /// A small Liquid Glass capsule anchored to the very top-left of
    /// the window. Contains the AppKit traffic-light footprint (so the
    /// system buttons sit "inside" the capsule) and the auto-hide
    /// toggle. Rendered in vertical-tab mode, where the pane area would
    /// otherwise carry a wide empty strip across its top.
    @ViewBuilder
    private var floatingTopLeftLightsPill: some View {
        let isVertical = prefs.tabOrientation == .vertical
        // The sidebar holds the lights itself whenever it is there.
        if isVertical, prefs.autoHideSidebar, !sidebarRevealed {
            HiddenSidebarLights()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .transition(.opacity)
        }
    }

    // MARK: - Floating vertical sidebar (auto-hide)

    private func revealSidebar() {
        sidebarSurfaceMounted = true
        // Mounts hidden and shows on the next pass, so it has a state to
        // come from.
        DispatchQueue.main.async {
            withAnimation(Theme.Spring.soft) { sidebarRevealed = true }
        }
    }

    private func hideSidebar() {
        withAnimation(Theme.Spring.soft) { sidebarRevealed = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            if !sidebarRevealed { sidebarSurfaceMounted = false }
        }
    }

    /// Off-layout sidebar that slides in over the terminal when the
    /// cursor hits the left edge. Only exists in vertical + auto-hide.
    @ViewBuilder
    private var floatingSidebar: some View {
        if prefs.tabOrientation == .vertical && prefs.autoHideSidebar {
            ZStack(alignment: .leading) {
                // Invisible left-edge trigger. Thin so it barely
                // shadows the terminal's click area.
                Color.clear
                    .frame(width: 8)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    // Reveal needs intent: a brief dwell filters cursor
                    // flicks that overshoot into the strip, and a drag
                    // (selection swept to the edge) never reveals.
                    .onHover { inside in
                        edgeRevealTask?.cancel()
                        guard inside else { return }
                        edgeRevealTask = Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 120_000_000)
                            guard !Task.isCancelled,
                                  NSEvent.pressedMouseButtons == 0 else { return }
                            revealSidebar()
                        }
                    }

                // "There's a hidden sidebar here" affordance — a faint
                // pill on the edge, only while collapsed.
                if !sidebarRevealed {
                    // Centered in the gap between the window edge
                    // and the pane tile.
                    Capsule()
                        .fill(Color.white.opacity(0.16))
                        .frame(width: 3, height: 42)
                        .padding(.leading, (Glass.gap - 3) / 2)
                        .frame(maxHeight: .infinity, alignment: .center)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                GlassSidebar(floating: true)
                    .frame(width: prefs.sidebarWidth + 8)
                    .modifier(FloatingSidebarSurface(
                        revealed: sidebarRevealed, surface: floatingSidebarCard))
                    .padding(Glass.gap)
                    .onHover { hovering in
                        if hovering { revealSidebar() } else { hideSidebar() }
                    }
                    // offset/opacity only move the pixels — the hidden
                    // panel's hover region stays parked over its resting
                    // footprint (the window's left ~sidebar-width), and
                    // any mouse travel there would reveal it. While
                    // collapsed, the edge strip is the only opener.
                    .allowsHitTesting(sidebarRevealed)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .ignoresSafeArea()
        }
    }

    /// The sliding panel's surface. Mounted only from reveal until it has
    /// gone again: a hidden panel keeps no glass in the window.
    @ViewBuilder
    private var floatingSidebarCard: some View {
        if sidebarSurfaceMounted {
            Color.clear
                .glassPanel(corner: Glass.windowCorner - 4)
                .opacity(sidebarRevealed ? 1 : 0)
                .offset(x: sidebarRevealed ? 0 : -28)
        }
    }

    /// All tabs stay mounted; we just bring the selected one to the front
    /// with opacity 1 and disable hits on the rest. This preserves each
    /// tab's pane tree + live shell across tab switches. The crossfade
    /// is what the user sees.
    private var paneArea: some View {
        let isSidebar = prefs.tabOrientation != .horizontal && state.home == nil
        return ZStack {
            if state.tabs.isEmpty {
                VStack(spacing: 14) {
                    WelcomeWordmark(style: WelcomeColor.wordmark(prefs.lightGlass), height: 72)
                    Text("No tabs open").foregroundStyle(Theme.textSecondary)
                }
            } else {
                ForEach(state.tabs) { tab in
                    let selected = (tab.id == state.selectedID)
                    Group {
                        if state.isAway(tab) { AwayPage(tab: tab) } else { TerminalContainer(tab: tab, isActive: selected) }
                    }
                        .opacity(selected ? 1 : 0)
                        .allowsHitTesting(selected)
                        .zIndex(selected ? 1 : 0)
                        // Linear-easeOut crossfade is far cheaper than a
                        // spring across N Metal-backed views and feels
                        // snappier on a switch.
                        .animation(.easeOut(duration: 0.12), value: selected)
                }
            }
        }
        .modifier(FadesForCrossing(model: state.crossing))
        .background(GeometryReader { geo in
            let frame = geo.frame(in: .global)
            Color.clear.onChange(of: frame, initial: true) { _, f in state.tabOverview.paneArea = f }
        })
        .padding(.horizontal, Glass.gap)
        .padding(.bottom, Glass.gap)
        // Sidebar modes have no tab bar above, so the tile floats in an
        // even frame on all sides — a tighter top inset leaves the
        // tile's stroke riding the window edge as a stray hairline.
        // Horizontal mode keeps 4 pt; the tab bar's tuned spacing above
        // supplies the rest.
        .padding(.top, isSidebar ? Glass.gap : 4)
    }


    private var paletteOverlay: some View {
        PanelPresenter(item: state.paletteOpen ? true : nil, alignment: .top, insets: EdgeInsets(),
                       onDismiss: { state.togglePalette() }) { _ in
            // A fifth of the way down, as Spotlight sits. Only mounted while
            // open, over the presenter's scrim.
            GeometryReader { geo in
                CommandPalette()
                    .frame(maxWidth: .infinity)
                    .padding(.top, geo.size.height / 5)
                    .padding(.bottom, 24)
            }
        }
    }

    /// Find bar. No scrim: the match highlights live in the terminal's own
    /// renderer, so the pane under the bar stays visible and interactive.
    private var searchOverlay: some View {
        PanelPresenter(item: state.searchOpen ? true : nil,
                       alignment: .topTrailing, insets: PanelInsets.popover, dim: nil,
                       onDismiss: { state.closeSearch() }) { _ in
            SearchOverlay()
        }
    }

    private var worktreeOverlay: some View {
        PanelPresenter(item: state.worktreeReview,
                       onDismiss: { state.closeWorktreeReview() }) { root in
            WorktreeOverlay(root: root)
        }
    }

    private var sessionOverlay: some View {
        PanelPresenter(item: state.sessionPanel,
                       onDismiss: { state.closeSessionPanel() }) { page in
            SessionPanel(page, of: state)
        }
    }

    private var agentToolsOverlay: some View {
        PanelPresenter(item: state.agentTools,
                       onDismiss: { state.closeAgentTools() }) { target in
            AgentToolOverlay(target: target)
        }
    }

    private var dropAlertOverlay: some View {
        PanelPresenter(item: state.dropAlert, dim: 0.2,
                       onDismiss: { state.answerDropAlert() }) { alert in
            DropAlertOverlay(alert: alert)
        }
    }

    private var briefingOverlay: some View {
        PanelPresenter(item: state.briefingOpen ? true : nil,
                       onDismiss: { state.closeBriefing() }) { _ in
            BriefingOverlay()
        }
    }

    private var settingsOverlay: some View {
        PanelPresenter(item: state.settingsOpen ? true : nil,
                       onDismiss: { state.settingsOpen = false }) { _ in
            SettingsView(model: .shared)
        }
    }

    /// Notification center, dropping from the bell that opens it: top right
    /// under the horizontal bar, bottom left in the sidebar layouts, whose
    /// bell sits in the bottom row.
    private var notificationsOverlay: some View {
        let sidebar = prefs.tabOrientation != .horizontal
        return PanelPresenter(
            item: state.notificationsOpen ? true : nil,
            alignment: sidebar ? .bottomLeading : .topTrailing,
            insets: sidebar ? PanelInsets.sidebarPopover : PanelInsets.popover,
            dim: 0,
            onDismiss: { state.notificationsOpen = false }
        ) { _ in
            NotificationsOverlay()
        }
    }

    private var tailnetOverlay: some View {
        let sidebar = prefs.tabOrientation != .horizontal
        return PanelPresenter(
            item: state.tailnetOpen ? true : nil,
            alignment: sidebar ? .bottomLeading : .topTrailing,
            insets: sidebar ? PanelInsets.sidebarPopover : PanelInsets.popover,
            dim: 0,
            onDismiss: { state.tailnetOpen = false }
        ) { _ in
            TailnetPanel()
        }
    }

    private var switcherOverlay: some View {
        SwitcherPresenter(model: state.switcher)
    }

    private var agentCenterOverlay: some View {
        PanelPresenter(item: state.agentCenterOpen ? true : nil,
                       alignment: .topTrailing, insets: PanelInsets.popover, dim: 0,
                       onDismiss: { state.toggleAgentCenter() }) { _ in
            AgentCenterView()
        }
    }

    /// Keyed by tab id (the presenter needs an `Equatable` item); the panel
    /// outlives `renameTarget` by its way out, so the tab is looked up
    /// rather than captured.
    private var renameOverlay: some View {
        PanelPresenter(item: state.renameTarget?.id,
                       onDismiss: { state.cancelRename() }) { id in
            if let tab = state.tabs.first(where: { $0.id == id }) {
                RenameOverlay(tab: tab)
                    .id(id)
            }
        }
    }

    private var groupRenameOverlay: some View {
        PanelPresenter(item: state.renameGroupID,
                       onDismiss: { state.cancelRenameGroup() }) { gid in
            GroupRenameOverlay(groupID: gid)
                .id(gid)
        }
    }

    private var sessionRenameOverlay: some View {
        PanelPresenter(item: state.renameSession,
                       onDismiss: { state.cancelRenameSession() }) { target in
            SessionRenameOverlay(target: target)
                .id(target.id)
        }
    }

    /// Intro overlay; visible only on launch when enabled.
    @ViewBuilder
    private var launchOverlay: some View {
        if state.launchOverlayVisible {
            LaunchOverlayHost(light: prefs.lightGlass) {
                state.dismissLaunchOverlay()
            }
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private var setupWizardOverlay: some View {
        if let flow = state.welcomeFlow {
            WelcomeStage(flow: flow)
                .transition(.opacity)
        }
    }
}

/// The slide-out sidebar's rows fade and slide in, over their surface.
private struct FloatingSidebarSurface<Surface: View>: ViewModifier {
    let revealed: Bool
    let surface: Surface

    func body(content: Content) -> some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: 40, style: .continuous))
            .opacity(revealed ? 1 : 0)
            .offset(x: revealed ? 0 : -28)
            .background(surface)
    }
}

extension View {
    /// Takes exactly the space it is offered and asks for none of its own,
    /// whatever its content would need: an overlay that cannot fit overflows
    /// inside its own layer instead of resizing the layout beneath it. Its
    /// flexible content — scrolling bodies — is offered the window's size
    /// and shrinks to it.
    func windowBound() -> some View {
        // Top-aligned, as the root stack places its children.
        frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity,
              alignment: .top)
    }
}

/// A clip rectangle that reaches `bleed` points past the bottom edge, so
/// shadows hanging below a view survive the clip. Animatable, so the
/// bleed eases with the view's own collapse.
private struct BottomBleedRect: Shape {
    var bleed: CGFloat

    var animatableData: CGFloat {
        get { bleed }
        set { bleed = newValue }
    }

    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY,
                    width: rect.width, height: rect.height + bleed))
    }
}

/// Under the machine's name, where the panel comes from.
private struct SwitcherPresenter: View {
    @ObservedObject var model: SwitcherModel
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var prefs: Preferences

    /// The name is only in the bar; beside a sidebar the panel stands at the edge.
    private var leading: CGFloat {
        prefs.tabOrientation == .horizontal ? max(model.origin.minX - 4, 2 * Glass.gap) : 2 * Glass.gap
    }

    var body: some View {
        PanelPresenter(item: model.isOpen ? true : nil, alignment: .topLeading,
                       insets: EdgeInsets(top: PanelInsets.popover.top, leading: leading, bottom: 24, trailing: 2 * Glass.gap),
                       dim: 0, onDismiss: { model.close() }) { _ in
            Switcher(model: model)
        }
        .onChange(of: model.isOpen) { _, open in if !open { state.focusActiveSurface() } }
    }
}
