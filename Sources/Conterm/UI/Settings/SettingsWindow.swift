import AppKit
import Combine
import SwiftUI

/// What the Settings window shows. It outlives the window, so Settings
/// reopens on the page it was closed on.
@MainActor
final class SettingsModel: ObservableObject {
    @Published var page: SettingsPage = .general
    @Published var query = ""
    /// The row a search result asked for, until its page has scrolled to it.
    @Published var target: SettingsEntry.ID?
    /// The terminal window in front, for what belongs to one window: its
    /// theme, the launch animation, setup.
    @Published var terminal: AppState?

    func open(_ entry: SettingsEntry) {
        page = entry.page
        target = entry.id
    }
}

/// The app's one Settings window. The terminals stay usable beside it, and
/// closing either never closes the other, except that Settings goes with the
/// last terminal so it can't keep an app without terminals alive.
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()

    private let model = SettingsModel()
    private var window: UtilityWindow?
    private var cancellables: Set<AnyCancellable> = []

    private static let frameKey = "conterm.settingsWindowFrame"

    func show(_ page: SettingsPage? = nil, at entry: SettingsEntry? = nil) {
        guard let app = NSApp.delegate as? AppDelegate else { return }
        if let page { model.page = page }
        if let entry { model.open(entry) }
        if page != nil || entry != nil { model.query = "" }
        model.terminal = app.state
        let window = window ?? make(app)
        self.window = window
        window.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }

    private func make(_ app: AppDelegate) -> UtilityWindow {
        let root = SettingsView(model: model)
            .environmentObject(model)
            .environmentObject(app.prefs)
            .environmentObject(app.themes)
            .environmentObject(app.fonts)
        let host = NSHostingController(rootView: root)
        host.sceneBridgingOptions = [.title, .toolbars]
        host.sizingOptions = []

        let win = UtilityWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 600),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        // ARC owns it; AppKit's own release on close would be a second one.
        win.isReleasedWhenClosed = false
        win.contentViewController = host
        win.toolbarStyle = .unified
        win.contentMinSize = NSSize(width: 700, height: 420)
        // Opens where the terminal is, a full-screen one included.
        win.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        win.delegate = self
        win.onEscape = { [model] in
            guard !model.query.isEmpty else { return false }
            model.query = ""
            return true
        }
        // In the instance's own defaults: an autosave name would write to the
        // installed app's.
        win.setContentSize(NSSize(width: 780, height: 600))
        win.center()
        if let saved = InstanceState.defaults.string(forKey: Self.frameKey) { win.setFrame(from: saved) }

        // A terminal closing behind Settings may have been the front one.
        NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak app] _ in
                guard let self, self.window != nil else { return }
                self.model.terminal = app?.state
            }
            .store(in: &cancellables)
        return win
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model.terminal = (NSApp.delegate as? AppDelegate)?.state
    }

    /// Opened from the palette, Settings took the keyboard before the
    /// terminal had it back.
    func windowDidResignKey(_ notification: Notification) {
        DispatchQueue.main.async {
            guard let app = NSApp.delegate as? AppDelegate,
                  let key = app.windows.first(where: { $0.window.isKeyWindow }),
                  key.window.firstResponder === key.window else { return }
            key.state.focusActiveSurface()
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window else { return }
        InstanceState.defaults.set(window.frameDescriptor, forKey: Self.frameKey)
        cancellables = []
        model.query = ""
        model.target = nil
        model.terminal = nil
        // Dropped rather than kept hidden, where it would redraw for every
        // preference that changes.
        self.window = nil
    }
}
