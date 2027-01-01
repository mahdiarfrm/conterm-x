import AppKit
import Combine
import GhosttyKit
import SwiftUI

/// One Conterm X window. Owns its own AppState (tabs, palette state,
/// etc.) but reads from the process-wide Ghostty.App and Preferences
/// singletons that AppDelegate holds. Multiple windows can
/// coexist; closing any one of them frees its tabs/panes; closing the
/// last one terminates the app.
@MainActor
final class WindowController {
    /// CONTERM_WINDOW_SIZE=1600x900 is for recordings.
    private static let recordingSize: NSSize? = {
        let p = ProcessInfo.processInfo.environment["CONTERM_WINDOW_SIZE"]?.split(separator: "x").compactMap { Double($0) } ?? []
        return p.count == 2 ? NSSize(width: p[0], height: p[1]) : nil
    }()

    private(set) var window: NSWindow
    let state: AppState
    /// What the session looks like. It stays the same view when it changes windows.
    private let content: NSView
    /// Counts the changes of windows: a fade that ends after another began has
    /// nothing more to do.
    private var changes = 0
    private var rests = false
    /// It runs on in a window that isn't on screen: its own shows another
    /// session, and some of its tabs are out in windows that stay.
    var isResting: Bool { rests && !window.isVisible }
    /// Until the window changes.
    private var windowObservers: [NSObjectProtocol] = [], windowFollowers = Set<AnyCancellable>()
    private var followers = Set<AnyCancellable>()
    // Two SEPARATE blur concerns, deliberately decoupled:
    //   • Terminal/window background blur  → owned ENTIRELY by
    //     libghostty via the user's `background-blur` config (set up
    //     once with ghostty_set_window_background_blur below). Conterm X
    //     never touches the window's CGS blur, so a configured
    //     `background-blur = 50` stays consistent regardless of focus.
    //   • Conterm X's own chrome glass (backdrop / pills / border) → the
    //     "Glass blur" slider (`prefs.glassiness`), which only feeds the
    //     SwiftUI LiquidGlassBackdrop tint. Cheap; no desktop re-blur.

    init(prefs: Preferences,
         ghostty: Ghostty.App?,
         themes: ThemeCatalog,
         fonts: FontCatalog,
         notifications: NotificationStore,
         tabGroups: TabGroupStore,
         showLaunchOverlay: Bool,
         restore: SessionStore.Window? = nil,
         insteadOf leaving: WindowController? = nil,
         in given: NSWindow? = nil,
         rests: Bool = false,
         showing: (tab: Tab, home: AppState)? = nil,
         frame: NSRect = .zero) {
        self.state = AppState(
            prefs: prefs,
            ghostty: ghostty,
            showLaunchOverlay: showLaunchOverlay,
            restore: restore,
            showing: showing
        )
        state.notificationStore = notifications
        // libghostty would start it in the folder of the terminal that had the
        // keyboard last, and that one is on another machine.
        if restore == nil, showing == nil, let before = leaving ?? (NSApp.delegate as? AppDelegate)?.frontWindow(), before.state.host != nil {
            state.selectedTab?.paneTree.activePane?.startingDir = InstanceState.userHome
        }
        // Before anything is drawn, or the terminals would start here and be
        // sized twice.
        if restore != nil {
            for out in TabWindows.match(TabWindows.remembered(state.sessionID), state.tabs) { state.away[out.tab.id] = .init() }
        }

        let root = AppView()
            .environmentObject(state)
            .environmentObject(prefs)
            .environmentObject(themes)
            .environmentObject(fonts)
            .environmentObject(notifications)
            .environmentObject(tabGroups)
            .environmentObject(UpdateChecker.shared)
            .frame(minWidth: showing == nil ? 700 : 480, minHeight: showing == nil ? 460 : 320)

        let host = NSHostingView(rootView: root)
        let win = given ?? Self.emptyWindow()
        content = host
        window = win
        self.rests = rests
        if given != nil, let leaving {
            let picture = leaving.state.crossing.way != nil
            state.isArriving = picture
            fade(over: leaving, within: !picture ? 0.8 : state.host == nil ? 1.5 : 6) { [weak state, weak left = leaving.state] in
                guard let state else { return true }
                return state.hasDrawn && (!picture || state.hasJoined && left?.crossing.hasLanded != false)
            } then: { [weak state] in state?.isArriving = false }
        } else { win.contentView = host }
        FrameHitchMonitor.shared.start(in: host)
        // Position/size persistence (Ghostty's window-save-state). Set
        // the autosave name BEFORE makeKeyAndOrderFront so AppKit
        // restores any previously-saved frame on first display. We
        // only apply for the FIRST window with each name; secondary
        // windows we open via ⌘N cascade from there as macOS does
        // out-of-the-box.
        if given != nil {
            // It is where the user has it.
        } else if showing != nil {
            win.setFrame(frame, display: false)
        } else if let r = restore {
            let frame = NSRectFromString(r.frame)
            if frame.width > 100 && frame.height > 100 {
                win.setFrame(frame, display: true)
            } else {
                win.center()
            }
        } else if prefs.rememberWindowState, Self.recordingSize == nil {
            // No per-session snapshot to honor — fall back to AppKit's
            // single-slot autosave. Multi-window sessions are now
            // remembered via SessionStore instead.
            win.setFrameAutosaveName("Conterm.Window")
        } else {
            win.center()
        }
        // One for a tab comes to the front once it has the terminals.
        dress(isShown: showing == nil && !rests)
        if let showing { follow(showing.tab, in: showing.home) }

        // Pull focus to the first SurfaceView once SwiftUI has had a
        // chance to mount it (staggered retries).
        for delay in [0.05, 0.20, 0.45] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.state.focusActiveSurface()
            }
        }
    }

    private static func emptyWindow() -> NSWindow {
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: recordingSize ?? NSSize(width: 1100, height: 700)),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Conterm X"
        // This window's lifetime is ARC-owned: WindowController holds the only
        // strong ref, kept alive by AppDelegate.windows until the willClose
        // handler drops it. NSWindow defaults isReleasedWhenClosed to true for
        // code-created windows, which would free it a second time on close — a
        // double-free that leaves a zombie NSWindow for a later autorelease-pool
        // drain. Must stay false so close runs through ARC alone.
        win.isReleasedWhenClosed = false
        // No implicit open/close window animation: AppKit's transform
        // animation snapshots the content (the panes' Metal surface layers)
        // and tears it down on a later CoreAnimation commit, which races the
        // surface free during close. Instant windows keep that teardown off
        // the animation path.
        win.animationBehavior = .none
        return win
    }

    /// What hangs on the window and not on the session.
    private func dress(isShown: Bool) {
        let win = window
        windowFollowers = []
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        WindowChrome.apply(to: win)
        // The window is non-opaque so the glass or blur backdrop shows the
        // desktop in the top bar + gaps; the panes are opaque tiles, so the
        // streaming terminal never drags the window through a per-frame
        // desktop recomposite. Solid mode makes the whole window opaque.
        state.prefs.$glassMode
            .map { $0 == .solid }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak win] solid in
                if let win { WindowChrome.setOpaque(solid, on: win) }
            }
            .store(in: &windowFollowers)
        if isShown { win.makeKeyAndOrderFront(nil) }

        // Back-link so AppState.closeTab can close THIS window.
        state.ownWindow = win

        // Pause libghostty renderers when this window isn't on screen
        // (other Space / occluded / minimized): streaming content otherwise
        // keeps drawing frames nobody can see. The glass sheet itself is
        // left alone — it only ever samples the static desktop, so it costs
        // nothing whether focused or not. This occlusion-state signal is
        // window-specific, so it stays local; the process-wide triggers
        // (app activate/resign, post-sleep wake) are fanned out to every
        // window once by AppDelegate's occlusion coordinator.
        let nc = NotificationCenter.default
        windowObservers = [
            nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                           object: win, queue: .main) { [weak self, weak win] _ in
                MainActor.assumeIsolated {
                    self?.state.syncSurfaceOcclusion()
                    guard win?.occlusionState.contains(.visible) == true else { return }
                    // Hidden with the app later on, it still has its place.
                    self?.rests = false
                    self?.arrive()
                    // SwiftUI may leave out what changed while the window was
                    // covered, such as a panel that was opened then.
                    self?.state.objectWillChange.send()
                }
            },
        ]

        // Background blur is owned by libghostty + the user's
        // `background-blur` config value. `ghostty_set_window_background_blur`
        // reads that value and applies the window-level CGS blur using
        // libghostty's own setup (which clips to the window's rounded
        // corners). The Settings "Desktop blur" slider edits the
        // config value and reloads, then re-applies via this same call
        // (see AppDelegate.reapplyWindowBlur) — Conterm X never sets the
        // CGS radius directly.
        if let app = state.ghostty {
            let handle = Unmanaged.passUnretained(win).toOpaque()
            DispatchQueue.main.async {
                ghostty_set_window_background_blur(app.handle, handle)
            }
        }
    }

    // MARK: Changing windows

    /// Another session takes the window, and this one goes on in one that is
    /// not on screen. Of the same size, so that no shell hears of it.
    func stepAside(at frame: NSRect) -> NSWindow {
        let given = window
        given.delegate = nil
        changes += 1
        rests = true
        window = Self.emptyWindow()
        window.setFrame(frame, display: false)
        dress(isShown: false)
        return given
    }

    /// Back on screen, in the window of the one that is `leaving`.
    func take(_ given: NSWindow, from leaving: WindowController) {
        let own = window
        changes += 1
        rests = false
        window = given
        fade(over: leaving, within: 0.8) { [weak state] in state?.hasDrawn ?? true }
        dress(isShown: true)
        own.delegate = nil
        own.close()
        state.syncSurfaceOcclusion()
        state.focusActiveSurface()
    }

    /// In the window it has now, also if it still fades in the one it had.
    private func arrive() {
        guard window.contentView !== content else { return }
        changes += 1
        putInWindow()
    }

    private func putInWindow() {
        NSAnimationContext.runAnimationGroup { $0.duration = 0; content.animator().alphaValue = 1 }
        state.isLeaving = false
        Ghostty.SurfaceView.movesWithTab = true
        window.contentView = content
        Ghostty.SurfaceView.movesWithTab = false
    }

    /// Named after its tab, for the Window menu and the Dock, and remembered
    /// where it is put.
    private func follow(_ tab: Tab, in home: AppState) {
        state.restingFrame = window.frame
        window.title = TabName(tab).main
        // The name follows the pane, which the tab doesn't announce.
        Publishers.Merge(tab.objectWillChange.map { _ in () }, tab.paneTree.objectWillChange.map { _ in () })
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self, weak tab] in if let self, let tab { window.title = TabName(tab).main } }
            .store(in: &followers)
        let nc = NotificationCenter.default
        Publishers.Merge(nc.publisher(for: NSWindow.didMoveNotification, object: window), nc.publisher(for: NSWindow.didResizeNotification, object: window))
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self, weak home] _ in
                guard let self, tabWindowIsOpen else { return }
                noteFrame()
                home?.rememberTabWindows()
            }
            .store(in: &followers)
        // One moved a moment ago hasn't been written down yet.
        nc.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self, weak home] _ in self?.noteFrame(); home?.rememberTabWindows() }
            .store(in: &followers)
    }

    private var tabWindowIsOpen: Bool { state.home.map { h in state.tabs.first.map(h.isAway) ?? false } ?? false }
    /// Full screen is a state, and no place to come back to.
    private func noteFrame() { if !window.styleMask.contains(.fullScreen) { state.restingFrame = window.frame } }

    /// Shows the session in place of what the window has, which stays in sight
    /// until the terminals behind it have something to show.
    private func fade(over leaving: WindowController, within: TimeInterval, ready: @escaping @MainActor () -> Bool, then: @escaping () -> Void = {}) {
        let change = leaving.changes, given = window
        // It may be on its way back before it was gone.
        let isGoing: @MainActor () -> Bool = { [weak leaving] in leaving.map { $0.changes == change } ?? true }
        guard let before = window.contentView, before !== content, let frame = before.superview else { return putInWindow() }
        let ends = leaving.state.closeOutcome != .detach
        // What moves has to have been drawn where it starts, and a question
        // collapses before what it was about goes.
        let soonest = Date() + (leaving.state.closeOutcome == .end ? AppDelegate.dropCollapses : ends ? 0.05 : 0)
        if ends { state.stand = .behind }
        putInWindow()
        before.frame = content.frame
        before.autoresizingMask = [.width, .height]
        frame.addSubview(before, positioned: .above, relativeTo: content)
        // Nothing else may keep it once its window is given away.
        let latest = Date() + within, left = leaving.state
        func look(_ leaving: WindowController?) {
            guard isGoing() else { state.stand = .here; return then() }
            guard ready() && Date() >= soonest || Date() > latest else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak leaving] in MainActor.assumeIsolated { look(leaving) } }
                return
            }
            // Also when the time is up, or Esc would be kept from the terminal for good.
            then()
            // Layers with glass among them fade each by itself, and the ground
            // would shine through the panes on it. The new one has the same.
            left.isLeaving = true
            if ends { (left.stand, state.stand, state.arrived) = (.fallen, .here, ProcessInfo.processInfo.systemUptime) }
            NSAnimationContext.runAnimationGroup { c in
                c.duration = ends ? Self.fallTime : Self.fadeTime
                c.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                before.animator().alphaValue = 0
            } completionHandler: { [weak leaving] in
                MainActor.assumeIsolated {
                    guard isGoing() else { return }
                    before.removeFromSuperview()
                    guard let leaving, leaving.window !== given else { return }
                    leaving.arrive()
                    leaving.state.crossing.stop(leaving.state)
                    // Nobody sees the terminals that are still in there.
                    leaving.state.syncSurfaceOcclusion()
                }
            }
        }
        look(leaving)
    }

    private static let fadeTime = 0.22, fallTime = 0.3
    /// What a window showed is out of sight after this long.
    static let faded = 0.8 + fallTime + 0.1

    isolated deinit {
        let nc = NotificationCenter.default
        for o in windowObservers { nc.removeObserver(o) }
    }
}
