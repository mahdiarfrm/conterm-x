import AppKit
import Combine
import SwiftUI

/// One terminal that slides down over whatever is in front, on a key that
/// works from any app. Its shell runs on while it is out of sight.
@MainActor
final class QuickTerminal: ObservableObject {
    static let shared = QuickTerminal()

    enum KeyState { case off, on, taken }
    @Published private(set) var keyState = KeyState.off
    /// Set while Settings waits for a new shortcut, which may be this one.
    @Published var recording = false { didSet { if recording != oldValue { register() } } }

    /// The key pressed for it. Esc leaves things as they were, and a key that
    /// can't be one is passed over.
    func record(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 53, flags.isEmpty { return recording = false }
        guard let key = HotKey(code: event.keyCode, flags: flags) else { return }
        app?.prefs.quickTerminalKey = key
        recording = false
    }

    private(set) var state: AppState?
    private var panel: QuickPanel?
    private var registration: HotKeyRegistration?
    private var watch = Set<AnyCancellable>()
    private var observers: [NSObjectProtocol] = []
    private weak var app: AppDelegate?
    /// Counts showing and hiding, so the end of one that was turned round
    /// does nothing.
    private var turn = 0
    private(set) var isShown = false

    /// A copy under test must not take the key from the one in use.
    nonisolated static func mayRegister(env: [String: String], isolated: Bool) -> Bool {
        env["CONTERM_QUICK_TERMINAL"] != nil || !isolated && env["CONTERM_BACKGROUND"] == nil
    }

    func follow(_ app: AppDelegate) {
        self.app = app
        guard Self.mayRegister(env: ProcessInfo.processInfo.environment, isolated: InstanceState.isolated) else { return }
        let prefs = app.prefs!
        prefs.$quickTerminal.combineLatest(prefs.$quickTerminalKey)
            .removeDuplicates { $0 == $1 }
            // Once for both, when they are set together.
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.register() }
            .store(in: &watch)
    }

    private func register() {
        // The old one first: it may be the same key.
        registration = nil
        guard !watch.isEmpty, !recording, let prefs = app?.prefs, prefs.quickTerminal else { return keyState = .off }
        registration = HotKeyRegistration(prefs.quickTerminalKey) { [weak self] in self?.toggle() }
        keyState = registration == nil ? .taken : .on
        clog("conterm: quick terminal key \(prefs.quickTerminalKey.stored) \(keyState)")
    }

    func toggle() { isShown ? hide() : show() }

    // MARK: - Its shell

    private static let key = "conterm.quickTerminalShell"

    /// The same shell again after a relaunch, if the server still has it.
    private static func shellID() -> UUID {
        if let kept = InstanceState.defaults.string(forKey: key).flatMap(UUID.init(uuidString:)) { return kept }
        let id = UUID()
        InstanceState.defaults.set(id.uuidString, forKey: key)
        return id
    }

    /// Shells that are this terminal's, so no list offers them as lost.
    var shells: [UUID] {
        (state?.tabs.flatMap { $0.paneTree.root.leaves() }.map(\.id) ?? [])
            + (InstanceState.defaults.string(forKey: Self.key).flatMap(UUID.init(uuidString:)).map { [$0] } ?? [])
    }

    /// Ends what runs in it, for a quit that keeps nothing.
    func end() {
        for id in Set(shells) { CxServer.kill(id) }
        drop()
    }

    /// Its shell has exited: the next one shown is new.
    fileprivate func drop() {
        InstanceState.defaults.removeObject(forKey: Self.key)
        state?.undoClose.flush()
        for pane in state?.tabs.flatMap({ $0.paneTree.root.leaves() }) ?? [] { pane.controller?.forceFreeSurface() }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        state = nil
        isShown = false
        turn += 1
    }

    // MARK: - The panel

    private func make() -> QuickPanel? {
        if let panel { return panel }
        guard let app, let prefs = app.prefs, let ghostty = Ghostty.App.shared else { return nil }
        let tree = SessionStore.PaneTreeSnapshot.leaf(cwd: nil, scrollback: nil, agentSession: nil, paneID: Self.shellID().uuidString)
        let state = AppState(prefs: prefs, ghostty: ghostty, showLaunchOverlay: false, restore: SessionStore.Window(
            frame: "", tabs: [.init(title: "Quick Terminal", customTitle: true, cwd: nil, indexLabel: "Quick Terminal", tree: tree)],
            selectedIndex: 0))
        state.isQuick = true
        state.notificationStore = app.notifications
        let panel = QuickPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let slide = NSView()
        slide.wantsLayer = true
        let host = NSHostingView(rootView: QuickTerminalView()
            .environmentObject(state).environmentObject(prefs).environmentObject(app.notifications))
        host.safeAreaRegions = []
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        slide.addSubview(host)
        panel.contentView = NSView()
        panel.contentView?.addSubview(slide)
        slide.autoresizingMask = [.width, .height]
        panel.slide = slide
        state.ownWindow = panel
        self.panel = panel
        self.state = state
        observers = [
            NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.hide() }
            },
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: panel, queue: .main) { [weak state] _ in
                MainActor.assumeIsolated { state?.syncSurfaceOcclusion() }
            },
        ]
        return panel
    }

    /// Room around the panel for its shadow; above it, only the gap.
    nonisolated static let margin: CGFloat = 32
    nonisolated static let gap: CGFloat = 8

    /// The window for a screen: centred under the menu bar, the panel in it
    /// at most 1280 wide and a little under half as tall as the screen.
    nonisolated static func frame(in visible: CGRect) -> CGRect {
        let width = min(1280, visible.width - 2 * gap) + 2 * margin
        let height = max(240, (visible.height * 0.46).rounded()) + gap + margin
        return CGRect(x: (visible.midX - width / 2).rounded(), y: visible.maxY - height, width: width, height: height)
    }

    func show() {
        guard let panel = make(), let slide = panel.slide,
              let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? .main
        else { return }
        // A hidden app shows no panel. Only this one appears: there are no windows.
        if app?.away != nil { NSApp.unhideWithoutActivation() }
        isShown = true
        turn += 1
        panel.setFrame(Self.frame(in: screen.visibleFrame), display: true)
        slide.frame = panel.contentView!.bounds
        slide.subviews.first?.frame = slide.bounds
        if AppDelegate.inBackground {
            // For a capture: behind the user's own windows, and without the keyboard.
            panel.level = .normal
            panel.orderBack(nil)
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
        PaneMotion.drop(slide, in: true)
        Sounds.play(.open)
        state?.syncSurfaceOcclusion()
        state?.focusActiveSurface()
    }

    func hide() {
        guard isShown, let panel, let slide = panel.slide else { return }
        isShown = false
        turn += 1
        let mine = turn
        PaneMotion.drop(slide, in: false)
        Sounds.play(.close)
        DispatchQueue.main.asyncAfter(deadline: .now() + PaneMotion.dropOut) { [weak self] in
            guard let self, self.turn == mine else { return }
            panel.orderOut(nil)
            if self.app?.away != nil { NSApp.hide(nil) }
        }
    }
}

/// Takes the keyboard without bringing the app forward, so the app under it
/// has it back the moment the panel goes.
final class QuickPanel: NSPanel {
    var slide: NSView?

    override init(contentRect: NSRect, styleMask: NSWindow.StyleMask, backing: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: styleMask, backing: backing, defer: flag)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        // Drawn by the panel's view: the window's own would stay behind
        // while the picture slides.
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        title = "Quick Terminal"
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    /// ⌘W puts it away; the shell runs on.
    override func performClose(_ sender: Any?) { QuickTerminal.shared.hide() }
    /// The app closes a window whose last shell exited.
    override func close() { QuickTerminal.shared.drop() }

    /// What works in it. The rest would reach the window behind.
    func route(_ event: NSEvent) -> NSEvent? {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard mods.contains(.command) else { return event }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        switch Self.answer(key, shift: mods.contains(.shift)) {
        case .hide:  QuickTerminal.shared.hide(); return nil
        case .pass:  return event
        case .drop:  return nil
        }
    }

    enum Answer { case hide, pass, drop }
    nonisolated static func answer(_ key: String, shift: Bool) -> Answer {
        switch (key, shift) {
        case ("w", false): .hide
        case ("t", _), ("d", _), ("w", true), ("k", _), ("i", true), ("f", _), ("g", _), ("e", _), ("\\", true), ("a", true), ("\r", _),
             ("n", true), ("m", _), ("]", _), ("[", _): .drop
        default: .pass
        }
    }
}

struct QuickTerminalView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Glass.windowCorner, style: .continuous)
        ZStack {
            WindowBackdrop().clipShape(shape)
            if let tab = state.selectedTab {
                TerminalContainer(tab: tab, isActive: true).padding(Glass.gap)
            }
        }
        .compositingGroup()
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
        .padding(.top, QuickTerminal.gap)
        .padding([.horizontal, .bottom], QuickTerminal.margin)
        .preferredColorScheme(prefs.lightGlass ? .light : .dark)
    }
}
