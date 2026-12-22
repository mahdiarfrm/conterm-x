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
    @State private var sidebarDropMounted = false
    @StateObject private var reduceTransparency = ReduceTransparencyObserver()

    /// Pending left-edge reveal; cancelled when the cursor leaves the
    /// trigger strip before the dwell elapses.
    @State private var edgeRevealTask: Task<Void, Never>?

    var body: some View {
        ZStack(alignment: .top) {
            backdrop
            content
            // Floating vertical sidebar (auto-hide mode). Above the
            // terminal, below the modal overlays so palette/search
            // still cover it.
            floatingSidebar.id("overlay.sidebar")
            // Floating glass capsule top-left holding the native
            // traffic-light footprint + auto-hide toggle. Vertical tabs
            // only; the panes own the full top rather than losing it to
            // a wide empty strip.
            floatingTopLeftLightsPill.id("overlay.lights")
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
                notificationsOverlay.windowBound().id("overlay.notifications").zIndex(11)
                // Opened from the agent center (14) and the briefing (15),
                // so it sits above both — a review that appears behind the
                // thing you clicked reads as nothing having happened.
                worktreeOverlay.windowBound().id("overlay.worktree").zIndex(17)
                agentToolsOverlay.windowBound().id("overlay.agentTools").zIndex(13)
                briefingOverlay.windowBound().id("overlay.briefing").zIndex(15)
                closePromptOverlay.windowBound().id("overlay.closePrompt").zIndex(25)
                // Over Settings, which backup and update checks are asked from.
                dropAlertOverlay.windowBound().id("overlay.alert").zIndex(26)
                agentCenterOverlay.windowBound().id("overlay.agentCenter").zIndex(14)
                renameOverlay.windowBound().id("overlay.rename").zIndex(12)
                groupRenameOverlay.windowBound().id("overlay.groupRename").zIndex(13)
                sessionRenameOverlay.windowBound().id("overlay.sessionRename").zIndex(13)
                paletteOverlay.windowBound().id("overlay.palette").zIndex(20)
                settingsOverlay.windowBound().id("overlay.settings").zIndex(21)
                launchOverlay.windowBound().id("overlay.launch").zIndex(30)
                // Over the palette and Settings, under the quit prompt and
                // alerts, which can still be raised while it's up.
                setupWizardOverlay.windowBound().id("overlay.setup").zIndex(22)
            }
            .windowBound()
            .zIndex(10)
        }
        // Color scheme follows the Glass tint: light tint → light
        // appearance so the adaptive Theme colors flip to DARK text
        // (legible on the light glass), dark tint → dark appearance
        // with light text. Previously this was pinned to .dark, which
        // left light text on the light-tinted glass (washed out).
        .preferredColorScheme(prefs.lightGlass ? .light : .dark)
        .ignoresSafeArea()
        // Re-focus the active surface whenever something that could have
        // stolen the responder closes or rearranges the view tree.
        .onChange(of: prefs.tabOrientation) { _, _ in state.focusActiveSurface() }
        .onChange(of: state.paletteOpen)    { _, open in if !open { state.focusActiveSurface() } }
        .onChange(of: state.settingsOpen)   { _, open in if !open { state.focusActiveSurface() } }
        .onChange(of: state.searchOpen)     { _, open in if !open { state.focusActiveSurface() } }
        .onChange(of: state.notificationsOpen) { _, open in if !open { state.focusActiveSurface() } }
        .onChange(of: state.agentCenterOpen) { _, open in if !open { state.focusActiveSurface() } }
        // Always start collapsed when auto-hide turns on / orientation
        // leaves vertical, so it can't get stuck open.
        .onChange(of: prefs.autoHideSidebar)  { _, _ in sidebarRevealed = false; sidebarDropMounted = false }
        .onChange(of: prefs.tabOrientation)   { _, _ in sidebarRevealed = false; sidebarDropMounted = false }
        .onChange(of: state.launchOverlayVisible) { _, vis in if !vis { state.focusActiveSurface() } }
        .onChange(of: state.setupWizardVisible) { _, vis in if !vis { state.focusActiveSurface() } }
    }

    // MARK: - Layers

    /// The single window glass sheet. One sheet of real Liquid Glass over
    /// the desktop fills the whole window; the panes sit on top as opaque
    /// tiles, so glass only ever shows where there's no terminal under it
    /// (the top bar + the gaps between panes). It samples the *static*
    /// desktop — never the streaming terminal — so it composites once and
    /// stays free, clear or frosted (`prefs.glassiness`). Solid mode
    /// swaps it for a plain opaque backdrop.
    @ViewBuilder
    private var backdrop: some View {
        // The three modes measure power-equivalent (POWER-TESTS-2026-07
        // §1) — compositor cost tracks content throughput, not
        // translucency — so the pick is purely visual.
        switch prefs.glassMode {
        case .solid:
            // Fully opaque window: no desktop read-through anywhere.
            solidBackdrop
        case .blur:
            // Standard behind-window frosted material; the desktop shows
            // through the top bar + gaps. Follows-window-active-state
            // flattens it whenever the window isn't key.
            classicBlurBackdrop
        case .glass:
            // Always-on glass. The sheet only ever samples the static
            // desktop (the panes are opaque tiles on top), so it
            // composites once whether the window is focused or not.
            LiquidGlassBackdrop(glassiness: prefs.glassiness,
                                light: prefs.lightGlass)
        }
    }

    /// The Frost slider maps to a tint wash over the material, so the
    /// clear↔frosted axis keeps meaning in blur mode too.
    ///
    /// Plate density keys off Solid panes. Solid: the backdrop shows
    /// only in the top bar + gaps, so the dense `.underWindowBackground`
    /// plate and the darker wash floor carry the chrome look.
    /// See-through: the backdrop is the pane background itself, and a
    /// translucent terminal transmits only a fraction of it — the
    /// material must stay the thin HUD plate with a near-zero wash
    /// floor or nothing reads through the cells.
    private var classicBlurBackdrop: some View {
        let seeThroughPanes = !prefs.opaquePanes
        return GlassBackground(material: seeThroughPanes ? .hudWindow
                                                         : .underWindowBackground,
                        forcedAppearance: prefs.lightGlass ? .aqua : .darkAqua)
            .overlay(
                (prefs.lightGlass
                    ? Theme.backdropLight
                        .opacity((seeThroughPanes ? 0.04 : 0.10) + 0.35 * prefs.glassiness)
                    : Color(red: 0.05, green: 0.06, blue: 0.09)
                        .opacity((seeThroughPanes ? 0.06 : 0.20) + 0.40 * prefs.glassiness))
            )
            .ignoresSafeArea()
    }

    private var solidBackdrop: some View {
        (prefs.lightGlass
            ? Theme.backdropLight
            : Color(red: 0.07, green: 0.08, blue: 0.11))
            .opacity(0.92)
            .ignoresSafeArea()
    }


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
        let isAgents = mode == .agents
        // Both vertical-tabs and agents place a left sidebar; the top tab
        // bar is hidden in either.
        let isSidebar = isVertical || isAgents
        let hideTabBar = isSidebar
        // Auto-hide (vertical tabs only): the inline sidebar leaves the
        // layout entirely so the terminal gets the full width; it
        // comes back as the floating overlay on left-edge hover.
        let sidebarFloating = isVertical && prefs.autoHideSidebar
        let showVerticalSidebar = isVertical && !sidebarFloating
        // The agent sidebar is always shown in agents mode (it's the
        // window's navigator, not a tab list that can be single-hidden).
        let showSidebarSlot = showVerticalSidebar || isAgents
        return HStack(spacing: 0) {
            // Left sidebar slot: the vertical tab bar (always mounted, per
            // positional identity) with the agent navigator layered over it
            // in agents mode. Conditionally mounting AgentSidebar here
            // doesn't shift `paneArea`'s index — it lives in the VStack.
            ZStack {
                TabBar(orientation: .vertical)
                    .opacity(showVerticalSidebar ? 1 : 0)
                    .allowsHitTesting(showVerticalSidebar)
                if isAgents { AgentSidebar() }
            }
            .frame(width: showSidebarSlot ? prefs.sidebarWidth + 8 : 0)
            .clipped()

            VStack(spacing: 0) {
                TabBar(orientation: .horizontal)
                    .padding(.top, hideTabBar ? 0 : 6)
                    .padding(.leading, hideTabBar ? 0 : 78)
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
        // Show in BOTH auto-hide states. The pill lives at fixed
        // window coordinates, so it stays aligned with the native
        // traffic lights regardless of sidebar width — which the
        // inline (sidebar-interior) version did not survive on
        // resize.
        if isVertical {
            ZStack(alignment: .topLeading) {
                // The capsule's midline sits on the lights' circle-center
                // row, and its 8pt inner padding starts at the close
                // button's left edge (WindowChrome.trafficLightLeftX =
                // leading 6 + padding 8) — the lights read as wrapped by
                // the pill, not floating near it.
                FloatingLightsAutohidePill()
                    .padding(.leading, 6)
                    .padding(.top, WindowChrome.trafficLightCenterY - 16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(true)
            .transition(.opacity)
        }
    }

    // MARK: - Floating vertical sidebar (auto-hide)

    private func revealSidebar() {
        sidebarDropMounted = true
        // The drop mounts closed and opens on the next pass, so it has a
        // collapsed state to grow from.
        DispatchQueue.main.async {
            withAnimation(Theme.Spring.soft) { sidebarRevealed = true }
        }
    }

    private func hideSidebar() {
        withAnimation(Theme.Spring.soft) { sidebarRevealed = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            if !sidebarRevealed { sidebarDropMounted = false }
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
                    // Centered in the 12pt gutter between the window edge
                    // and the pane tile.
                    Capsule()
                        .fill(Color.white.opacity(0.16))
                        .frame(width: 3, height: 42)
                        .padding(.leading, 4.5)
                        .frame(maxHeight: .infinity, alignment: .center)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                // The panel itself: the real vertical TabBar on a
                // `LiquidDrop` that swells out of the edge pill and
                // collapses back into it. The bar carries its own
                // margins, so the drop hugs it; +8 covers the trailing
                // resize handle. Only the rows fade and slide — the
                // surface's motion is the drop's own.
                TabBar(orientation: .vertical, revealed: sidebarRevealed,
                       floatingPanel: true)
                    .frame(width: prefs.sidebarWidth + 8)
                    .frame(maxHeight: .infinity)
                    .modifier(FloatingSidebarSurface(
                        revealed: sidebarRevealed, drop: floatingSidebarCard))
                    // The card starts below the lights pill (pill bottom
                    // ≈ 40pt) so the pill is unambiguously the window's,
                    // never straddling the card's corner curve.
                    .padding(.top, 46)
                    .padding(.bottom, 8)
                    .padding(.leading, 6)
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

    /// The sliding panel's surface. The drop refracts the panes it covers;
    /// collapsed, it is the thin pill on the window's left edge, so opening
    /// reads as that pill swelling into the panel. Without Metal it falls
    /// back to the flat overlay bed, faded with the rows.
    @ViewBuilder
    private var floatingSidebarCard: some View {
        if LiquidDrop.isAvailable {
            // Mounted only from reveal until the collapse has played: a
            // hidden panel keeps no Metal layer in the window. The margin is
            // trimmed on the top and leading edges so the layer never
            // reaches under the traffic lights, whose own glass samples
            // what lies beneath them.
            if sidebarDropMounted {
                let insets = EdgeInsets(top: 4, leading: 6,
                                        bottom: 8, trailing: LiquidDropView.bleed)
                LiquidDrop(open: sidebarRevealed, cornerRadius: 40,
                           light: prefs.lightGlass, flat: reduceTransparency.reduced,
                           bevel: 18,
                           collapseAnchor: CGPoint(x: 0, y: 0.5),
                           collapsedHalfSize: CGSize(width: 3, height: 24),
                           dispersion: 0.6, bleedInsets: insets,
                           sceneDim: 0)
                    .padding(.top, -insets.top)
                    .padding(.leading, -insets.leading)
                    .padding(.bottom, -insets.bottom)
                    .padding(.trailing, -insets.trailing)
            }
        } else {
            OverlayPanelBackground()
                .clipShape(RoundedRectangle(cornerRadius: 40, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 40, style: .continuous)
                    .strokeBorder(Theme.strokeStrong, lineWidth: 1))
                .shadow(color: .black.opacity(0.5), radius: 28, x: 8, y: 0)
                .opacity(sidebarRevealed ? 1 : 0)
        }
    }

    /// All tabs stay mounted; we just bring the selected one to the front
    /// with opacity 1 and disable hits on the rest. This preserves each
    /// tab's pane tree + live shell across tab switches. The crossfade
    /// is what the user sees.
    private var paneArea: some View {
        let isSidebar = prefs.tabOrientation != .horizontal
        return ZStack {
            if state.tabs.isEmpty {
                Text("No tabs open")
                    .foregroundStyle(Theme.textSecondary)
                    .font(.system(size: 13, design: .rounded))
            } else {
                ForEach(state.tabs) { tab in
                    let selected = (tab.id == state.selectedID)
                    TerminalContainer(tab: tab, isActive: selected)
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
        .padding(.horizontal, Theme.paneInset)
        .padding(.bottom, Theme.paneInset)
        // Sidebar modes have no tab bar above, so the tile floats in an
        // even frame on all sides — a tighter top inset leaves the
        // tile's stroke riding the window edge as a stray hairline.
        // Horizontal mode keeps 4 pt; the tab bar's tuned spacing above
        // supplies the rest.
        .padding(.top, isSidebar ? Theme.paneInset : 4)
    }


    /// Command palette. `PalettePresenter` owns its mount, dim and the
    /// open/close sequencing of its drops.
    @ViewBuilder
    private var paletteOverlay: some View {
        PalettePresenter()
    }

    /// Find bar. No scrim in either style: the match highlights live in the
    /// terminal's own renderer, so the bar floats top-trailing while the
    /// pane stays fully visible and interactive underneath.
    @ViewBuilder
    private var searchOverlay: some View {
        DropPanelPresenter(item: state.searchOpen ? true : nil,
                           alignment: .topTrailing,
                           insets: EdgeInsets(top: 52, leading: 0, bottom: 0, trailing: 14),
                           onDismiss: { state.closeSearch() }) { _ in
            SearchOverlay()
        }
    }

    @ViewBuilder
    private var worktreeOverlay: some View {
        BriefingPresenter(item: state.worktreeReview,
                          onDismiss: { state.closeWorktreeReview() }) { root in
            WorktreeOverlay(root: root)
                .environmentObject(state)
        }
    }

    @ViewBuilder
    private var agentToolsOverlay: some View {
        BriefingPresenter(item: state.agentTools,
                          onDismiss: { state.closeAgentTools() }) { target in
            AgentToolOverlay(target: target)
                .environmentObject(state)
        }
    }

    private var closePromptOverlay: some View {
        BriefingPresenter(item: state.closePrompt, alignment: .center,
                          insets: EdgeInsets(top: 0, leading: 0, bottom: 60, trailing: 0),
                          onDismiss: { state.answerClosePrompt(confirmed: false) }) { prompt in
            ClosePromptOverlay(prompt: prompt)
                .environmentObject(state)
        }
    }

    private var dropAlertOverlay: some View {
        BriefingPresenter(item: state.dropAlert, alignment: .center,
                          insets: EdgeInsets(top: 0, leading: 0, bottom: 60, trailing: 0),
                          onDismiss: { state.answerDropAlert() }) { alert in
            DropAlertOverlay(alert: alert)
                .environmentObject(state)
        }
    }

    @ViewBuilder
    private var briefingOverlay: some View {
        BriefingPresenter(item: state.briefingOpen ? true : nil,
                          onDismiss: { state.closeBriefing() }) { _ in
            BriefingOverlay()
                .environmentObject(state)
        }
    }

    /// Notification center. Anchored to the bell that opens it so it
    /// reads as dropping out of the pill: top-trailing for the
    /// horizontal toolbar bell; bottom-leading in both sidebar modes
    /// (vertical + agents), whose bell sits in the bottom action
    /// cluster. Soft dim — terminal stays readable behind it (same
    /// restraint as search, not the palette).
    @ViewBuilder
    private var notificationsOverlay: some View {
        let bottomLeft = prefs.tabOrientation != .horizontal
        DropPanelPresenter(
            item: state.notificationsOpen ? true : nil,
            alignment: bottomLeft ? .bottomLeading : .topTrailing,
            insets: bottomLeft
                ? EdgeInsets(top: 0, leading: 16, bottom: 52, trailing: 0)
                : EdgeInsets(top: 52, leading: 0, bottom: 0, trailing: 16),
            dim: NotificationsOverlay.dim,
            onDismiss: { withAnimation(Theme.Spring.snappy) { state.notificationsOpen = false } }
        ) { _ in
            NotificationsOverlay()
        }
    }

    /// Agent command center, docked to the right rail: a briefing card.
    @ViewBuilder
    private var agentCenterOverlay: some View {
        BriefingPresenter(item: state.agentCenterOpen ? true : nil,
                          alignment: .topTrailing,
                          insets: EdgeInsets(top: 52, leading: 0, bottom: 24, trailing: 16),
                          onDismiss: { state.toggleAgentCenter() }) { _ in
            AgentCenterView()
        }
    }

    /// Liquid Drop: keyed by tab id (the presenter needs an `Equatable`
    /// item); the panel outlives `renameTarget` by the length of its
    /// collapse, so the tab is looked up rather than captured.
    @ViewBuilder
    private var renameOverlay: some View {
        DropPanelPresenter(item: state.renameTarget?.id,
                           insets: EdgeInsets(top: 90, leading: 0, bottom: 0, trailing: 0),
                           dim: RenameOverlay.dim,
                           onDismiss: { state.cancelRename() }) { id in
            if let tab = state.tabs.first(where: { $0.id == id }) {
                RenameOverlay(tab: tab)
                    .id(id)
            }
        }
    }

    @ViewBuilder
    private var groupRenameOverlay: some View {
        DropPanelPresenter(item: state.renameGroupID,
                           insets: EdgeInsets(top: 90, leading: 0, bottom: 0, trailing: 0),
                           dim: GroupRenameOverlay.dim,
                           onDismiss: { state.cancelRenameGroup() }) { gid in
            GroupRenameOverlay(groupID: gid)
                .id(gid)
        }
    }

    private var sessionRenameOverlay: some View {
        DropPanelPresenter(item: state.renameSession,
                           insets: EdgeInsets(top: 90, leading: 0, bottom: 0, trailing: 0),
                           dim: RenameOverlay.dim,
                           onDismiss: { state.cancelRenameSession() }) { target in
            SessionRenameOverlay(target: target)
                .id(target.id)
        }
    }

    private var settingsOverlay: some View {
        BriefingPresenter(item: state.settingsOpen ? true : nil,
                          onDismiss: { state.toggleSettings() }) { _ in
            SettingsPanel()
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

    /// The welcome. One design in both interface styles: the style is
    /// chosen inside it, and nothing it picks reaches the window until
    /// Finish.
    @ViewBuilder
    private var setupWizardOverlay: some View {
        if let flow = state.welcomeFlow {
            WelcomeStage(flow: flow)
                .transition(.opacity)
        }
    }
}

/// The slide-out sidebar's surface and reveal: the rows fade and nudge in
/// while the `LiquidDrop` behind them does its own morph.
private struct FloatingSidebarSurface<Drop: View>: ViewModifier {
    let revealed: Bool
    let drop: Drop

    func body(content: Content) -> some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: 40, style: .continuous))
            .opacity(revealed ? 1 : 0)
            .offset(x: revealed ? 0 : -28)
            .background(drop)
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
