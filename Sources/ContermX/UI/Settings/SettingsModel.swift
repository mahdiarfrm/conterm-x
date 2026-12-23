import AppKit

/// What Settings shows, kept while it is closed so it opens where it was left.
@MainActor
final class SettingsModel: ObservableObject {
    static let shared = SettingsModel()

    @Published var page: SettingsPage = .general
    @Published var query = ""
    /// The row to bring into view once its page is up.
    @Published var target: SettingsEntry.ID?
    /// The terminal window it is open over, for what belongs to one window.
    @Published var terminal: AppState?

    func open(_ entry: SettingsEntry) {
        page = entry.page
        target = entry.id
    }

    func show(_ page: SettingsPage? = nil, at entry: SettingsEntry? = nil) {
        guard let app = NSApp.delegate as? AppDelegate else { return }
        if app.windows.isEmpty { app.newWindow(nil) }
        guard let state = app.state else { return }
        if let page { self.page = page }
        if let entry { open(entry) }
        query = ""
        terminal = state
        NSApp.keyWindow?.makeFirstResponder(nil)
        state.settingsOpen = true
    }

    func close() { terminal?.settingsOpen = false }

    /// Esc clears a search first.
    func escape() {
        if query.isEmpty { close() } else { query = "" }
    }
}
