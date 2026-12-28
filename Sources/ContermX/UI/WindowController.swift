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

    let window: NSWindow
    let state: AppState
    private var glassObservers: [NSObjectProtocol] = []
    private var glassCancellables = Set<AnyCancellable>()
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
         insteadOf leaving: AppState? = nil,
         in old: NSWindow? = nil,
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
        let win = old ?? NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.recordingSize ?? NSSize(width: 1100, height: 700)),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        if let old {
            let picture = leaving?.crossing.way != nil
            state.isArriving = picture
            Self.fade(to: host, in: old, leaving: leaving, within: !picture ? 0.8 : state.host == nil ? 1.5 : 6) { [weak state, weak leaving] in
                guard let state else { return true }
                return state.hasDrawn && (!picture || state.hasJoined && leaving?.crossing.hasLanded != false)
            } then: { [weak state] in state?.isArriving = false }
        } else { win.contentView = host }
        FrameHitchMonitor.shared.start(in: host)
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
        // Position/size persistence (Ghostty's window-save-state). Set
        // the autosave name BEFORE makeKeyAndOrderFront so AppKit
        // restores any previously-saved frame on first display. We
        // only apply for the FIRST window with each name; secondary
        // windows we open via ⌘N cascade from there as macOS does
        // out-of-the-box.
        if old != nil {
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
        WindowChrome.apply(to: win)
        // The window is non-opaque so the glass or blur backdrop shows the
        // desktop in the top bar + gaps; the panes are opaque tiles, so the
        // streaming terminal never drags the window through a per-frame
        // desktop recomposite. Solid mode makes the whole window opaque.
        prefs.$glassMode
            .map { $0 == .solid }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak win] solid in
                if let win { WindowChrome.setOpaque(solid, on: win) }
            }
            .store(in: &glassCancellables)
        // One for a tab comes to the front once it has the terminals.
        if showing == nil { win.makeKeyAndOrderFront(nil) }
        self.window = win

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
        glassObservers = [
            nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                           object: win, queue: .main) { [weak state, weak win] _ in
                MainActor.assumeIsolated {
                    state?.syncSurfaceOcclusion()
                    // SwiftUI may leave out what changed while the window was
                    // covered, such as a panel that was opened then.
                    if win?.occlusionState.contains(.visible) == true { state?.objectWillChange.send() }
                }
            },
        ]
        if let showing { follow(showing.tab, in: showing.home) }

        // Background blur is owned by libghostty + the user's
        // `background-blur` config value. `ghostty_set_window_background_blur`
        // reads that value and applies the window-level CGS blur using
        // libghostty's own setup (which clips to the window's rounded
        // corners). The Settings "Desktop blur" slider edits the
        // config value and reloads, then re-applies via this same call
        // (see AppDelegate.reapplyWindowBlur) — Conterm X never sets the
        // CGS radius directly.
        if let app = ghostty {
            let handle = Unmanaged.passUnretained(win).toOpaque()
            DispatchQueue.main.async {
                ghostty_set_window_background_blur(app.handle, handle)
            }
        }

        // Pull focus to the first SurfaceView once SwiftUI has had a
        // chance to mount it (staggered retries).
        for delay in [0.05, 0.20, 0.45] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.state.focusActiveSurface()
            }
        }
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
            .store(in: &glassCancellables)
        let nc = NotificationCenter.default
        Publishers.Merge(nc.publisher(for: NSWindow.didMoveNotification, object: window), nc.publisher(for: NSWindow.didResizeNotification, object: window))
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self, weak home] _ in
                guard let self, tabWindowIsOpen else { return }
                noteFrame()
                home?.rememberTabWindows()
            }
            .store(in: &glassCancellables)
        // One moved a moment ago hasn't been written down yet.
        nc.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self, weak home] _ in self?.noteFrame(); home?.rememberTabWindows() }
            .store(in: &glassCancellables)
    }

    private var tabWindowIsOpen: Bool { state.home.map { h in state.tabs.first.map(h.isAway) ?? false } ?? false }
    /// Full screen is a state, and no place to come back to.
    private func noteFrame() { if !window.styleMask.contains(.fullScreen) { state.restingFrame = window.frame } }

    /// Shows `new` in place of what the window has, which stays in sight until
    /// the terminals behind it have something to show.
    private static func fade(to new: NSView, in window: NSWindow, leaving: AppState?, within: TimeInterval, ready: @escaping @MainActor () -> Bool,
                             then: @escaping () -> Void = {}) {
        guard let before = window.contentView, let frame = before.superview else { return window.contentView = new }
        window.contentView = new
        before.frame = new.frame
        before.autoresizingMask = [.width, .height]
        frame.addSubview(before, positioned: .above, relativeTo: new)
        let latest = Date() + within
        func look() {
            guard ready() || Date() > latest else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { MainActor.assumeIsolated { look() } }
                return
            }
            // Also when the time is up, or Esc would be kept from the terminal for good.
            then()
            // Layers with glass among them fade each by itself, and the ground
            // would shine through the panes on it. The new one has the same.
            leaving?.isLeaving = true
            NSAnimationContext.runAnimationGroup { c in
                c.duration = fadeTime
                c.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                before.animator().alphaValue = 0
            } completionHandler: { MainActor.assumeIsolated { before.removeFromSuperview() } }
        }
        look()
    }
    private static let fadeTime = 0.22
    /// What a window showed is out of sight after this long.
    static let faded = 0.8 + fadeTime + 0.1

    isolated deinit {
        let nc = NotificationCenter.default
        for o in glassObservers { nc.removeObserver(o) }
    }
}
