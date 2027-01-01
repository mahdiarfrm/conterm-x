import SwiftUI

/// The pages of Settings.
enum SettingsPage: String, CaseIterable, Identifiable {
    case general, appearance, theme, tabs, terminal, agents, machines, plugins, notifications
    case palette, shortcuts, advanced, about

    var id: String { rawValue }

    /// In sidebar order: the app and how it looks, what works in it and where,
    /// and what one looks up.
    static let groups: [[SettingsPage]] = [
        [.general, .appearance, .theme, .tabs, .terminal],
        [.agents, .notifications, .machines, .plugins],
        [.palette, .shortcuts, .advanced, .about],
    ]

    /// By name, for what leads to a page. Permissions was one of its own.
    init?(named name: String) {
        self.init(rawValue: name == "permissions" ? "general" : name)
    }

    var label: String {
        switch self {
        case .palette: "Command palette"
        default: rawValue.capitalized
        }
    }

    var symbol: String {
        switch self {
        case .general:       "gearshape"
        case .appearance:    "macwindow"
        case .theme:         "paintpalette"
        case .tabs:          "rectangle.topthird.inset.filled"
        case .terminal:      "terminal"
        case .agents:        NamedSymbol.agents
        case .machines:      "macbook.and.iphone"
        case .plugins:       "puzzlepiece.extension"
        case .notifications: "bell.badge"

        case .palette:       "command"
        case .shortcuts:     "keyboard"
        case .advanced:      "gearshape.2"
        case .about:         "info.circle"
        }
    }

    @MainActor @ViewBuilder
    var content: some View {
        switch self {
        case .general:       GeneralPage()
        case .appearance:    AppearancePage()
        case .theme:         ThemePage()
        case .tabs:          TabsPage()
        case .terminal:      TerminalPage()
        case .agents:        AgentsPage()
        case .machines:      MachinesPage()
        case .plugins:       PluginsPage()
        case .notifications: NotificationsPage()

        case .palette:       PalettePage()
        case .shortcuts:     ShortcutsPage()
        case .advanced:      AdvancedPage()
        case .about:         AboutPage()
        }
    }
}

/// One setting: its name, where it lives and the words that find it. The
/// rows, the search field in Settings and the command palette all read this
/// table, so a name can't differ between them.
struct SettingsEntry: Identifiable {
    /// Raw values are the palette's command ids, which its ranking remembers.
    enum ID: String, CaseIterable {
        case rememberWindowState, staysInBackground, menuBarItem, soundEffects, soundVolume, launchAnimation, setup, permissions
        case autoCheckUpdates, checkUpdates, backup, restore
        case glassMode, lightGlass, glassiness, opaquePanes, paneCornerRadius, uiScale, appIcon
        case theme, themeFromConfig, followSystemAppearance
        case newTab, tabLayout, tabNumbersOnly, fitTabsToTitles
        case autoHideSidebar, showLayoutSwitcher
        case fontFamily, fontSize, showPaneTitleBar, remoteArrowKeys, launchCommandDelay, pagesBeside, nativeEditor, lowPowerRendering
        case quickTerminal, quickTerminalKey
        case claude, codex, opencode, gemini, cxSkill, agentToolBubbles
        case commandAlerts, blinkOnAttention, dockBadge, briefingEnabled, briefingAfterHours
        case paletteOrder, shortcuts
        case tailscaleAccount, insideVPN, connectMachines, tailscale, addPhone, startAtLogin
        case installPlugin
        case config, reloadConfig, useDefaultConfig, backgroundBlur, diagnosticLogging
        case about
    }

    let id: ID
    let title: String
    let page: SettingsPage
    let keywords: String
    var symbol: String { page.symbol }
    /// Set for a plain on/off setting, which the palette flips in place.
    var toggle: ReferenceWritableKeyPath<Preferences, Bool>?
    /// Reaches the terminals through the libghostty config.
    var reloads = false

    init(_ id: ID, _ title: String, _ page: SettingsPage, _ keywords: String,
         toggle: ReferenceWritableKeyPath<Preferences, Bool>? = nil, reloads: Bool = false) {
        self.id = id
        self.title = title
        self.page = page
        self.keywords = keywords
        self.toggle = toggle
        self.reloads = reloads
    }

    func matches(_ query: String) -> Bool {
        let q = query.lowercased()
        return title.lowercased().contains(q) || keywords.contains(q)
            || page.label.lowercased().contains(q)
    }

    /// Settings named by the query come before those only described by it.
    static func search(_ query: String, in entries: [SettingsEntry]) -> [SettingsEntry] {
        let hits = entries.filter { $0.matches(query) }
        let named = { (e: SettingsEntry) in e.title.localizedCaseInsensitiveContains(query) }
        return hits.filter(named) + hits.filter { !named($0) }
    }

    @MainActor
    func set(_ on: Bool, in prefs: Preferences) {
        guard let toggle else { return }
        prefs[keyPath: toggle] = on
        Sounds.play(.toggle)
        if reloads { Ghostty.App.shared?.reloadConfig() }
    }

    @MainActor static func entry(_ id: ID) -> SettingsEntry { byID[id]! }
    @MainActor private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    /// What search offers: updates are left out of a build without them.
    @MainActor
    static var available: [SettingsEntry] {
        UpdateChecker.isOffered ? all
            : all.filter { $0.id != .autoCheckUpdates && $0.id != .checkUpdates }
    }

    @MainActor static let all: [SettingsEntry] = [
        .init(.rememberWindowState, "Restore windows", .general,
              "remember window state size position frame relaunch session", toggle: \.rememberWindowState),
        .init(.staysInBackground, "Stay in the background", .general,
              "quit close windows keep running dock notifications agents completely", toggle: \.staysInBackground),
        .init(.menuBarItem, "Show in the menu bar", .general,
              "menubar status item icon x logo agents waiting", toggle: \.menuBarItem),
        .init(.soundEffects, "Sound effects", .general, "audio click tick noise mute silent quiet", toggle: \.soundEffects),
        .init(.soundVolume, "Volume", .general, "sound effects loud quiet audio"),
        .init(.launchAnimation, "Launch animation", .general,
              "splash intro startup preview play", toggle: \.launchAnimationEnabled),
        .init(.setup, "Welcome guide", .general, "wizard setup first run onboarding"),
        .init(.permissions, "Permissions", .general, "set up permissions full disk access screen recording notifications privacy tcc allow grant"),
        .init(.autoCheckUpdates, "Check for updates automatically", .general,
              "release new version daily manual", toggle: \.autoCheckUpdates),
        .init(.checkUpdates, "Check for updates now", .general, "release new version"),
        .init(.backup, "Back up", .general, "export save sessions settings file"),
        .init(.restore, "Restore a backup", .general, "import load sessions settings file"),

        .init(.appIcon, "App icon", .appearance, "dock logo picture x cutout eclipse window reeded glass close-up"),
        .init(.glassMode, "Window material", .appearance, "glass blur solid opaque window mode flat"),
        .init(.lightGlass, "Light or dark", .appearance, "light tint appearance white glass mode bright"),
        .init(.followSystemAppearance, "Match macOS light and dark", .appearance,
              "follow system appearance auto theme", toggle: \.followSystemAppearance),
        .init(.glassiness, "Hide the desktop behind", .appearance, "frost glass blur transparency clear tint opacity"),
        .init(.opaquePanes, "Solid background behind text", .appearance, "solid terminal opaque backing translucent tile glass blur panes background",
              toggle: \.opaquePanes),
        .init(.paneCornerRadius, "Pane corners", .appearance, "radius round sharp"),
        .init(.uiScale, "Interface size", .appearance, "scale zoom bigger smaller chrome"),

        .init(.theme, "Theme", .theme, "colors palette swatch dark light scheme"),
        .init(.themeFromConfig, "Use colors from the config file", .theme,
              "theme palette ghostty source terminal config", toggle: \.themeFromConfig),

        .init(.tabLayout, "Layout", .tabs, "tab layout tabs on top in sidebar horizontal vertical agents orientation"),
        .init(.newTab, "New tabs open", .tabs, "block type terminal files plugin default"),
        .init(.tabNumbersOnly, "Show tabs as numbers", .tabs, "horizontal compact title",
              toggle: \.tabNumbersOnly),
        .init(.fitTabsToTitles, "Fit tabs to titles", .tabs, "horizontal width compact",
              toggle: \.fitTabsToTitles),
        .init(.autoHideSidebar, "Hide the sidebar automatically", .tabs, "vertical auto-hide collapse edge reveal",
              toggle: \.autoHideSidebar),
        .init(.showLayoutSwitcher, "Layout button", .tabs, "switcher vertical toolbar horizontal agents segments",
              toggle: \.showLayoutSwitcher),

        .init(.fontFamily, "Font", .terminal, "family typeface monospaced"),
        .init(.fontSize, "Font size", .terminal, "text points bigger smaller"),
        .init(.showPaneTitleBar, "Pane title", .terminal, "directory name header dir chip pill bar",
              toggle: \.showPaneTitleBar),
        .init(.remoteArrowKeys, "Arrow keys for vim and tmux", .terminal, "remote arrow keys ssh word jump motion shift option control csi",
              toggle: \.remoteArrowKeys, reloads: true),
        .init(.launchCommandDelay, "Wait before typing a command", .terminal, "launch command delay ssh shell startup slow zshrc"),
        .init(.pagesBeside, "Local Pages Beside the Terminal", .terminal, "browser localhost link url server web page click open",
              toggle: \.pagesBeside),
        .init(.nativeEditor, "Native Neovim", .terminal, "neovim nvim vim editor gui smooth scrolling block draw",
              toggle: \.nativeEditor),
        .init(.lowPowerRendering, "Redraw only on new output", .terminal, "efficient rendering low power vsync battery performance idle",
              toggle: \.lowPowerRendering, reloads: true),

        .init(.quickTerminal, "Quick terminal", .general, "hotkey global shortcut dropdown quake slide drop down top anywhere",
              toggle: \.quickTerminal),
        .init(.quickTerminalKey, "Quick terminal shortcut", .general, "hotkey global key record change"),

        .init(.claude, "Claude Code", .agents, "integration hooks status"),
        .init(.codex, "Codex", .agents, "integration hooks status trust"),
        .init(.opencode, "opencode", .agents, "integration plugin status"),
        .init(.gemini, "Gemini CLI", .agents, "integration hooks status google"),
        .init(.cxSkill, "Let agents use terminals", .agents, "cx skill command splits"),
        .init(.agentToolBubbles, "Show what agents run", .agents, "tool bubbles calls commands files searches terraform kubectl docker ssh git calls",
              toggle: \.agentToolBubbles),

        .init(.commandAlerts, "Command alerts", .notifications, "osc 133 result badge notification finished failed",
              toggle: \.commandAlerts),
        .init(.blinkOnAttention, "Highlight a pane that needs you", .notifications,
              "blink pulse agent attention border waiting", toggle: \.blinkOnAttention),
        .init(.dockBadge, "Badge on the Dock icon", .notifications,
              "count number waiting agents attention", toggle: \.dockBadge),
        .init(.briefingEnabled, "Summary when you return", .notifications, "while you were away briefing",
              toggle: \.briefingEnabled),
        .init(.briefingAfterHours, "Away for at least", .notifications, "hours briefing while you were away"),

        .init(.paletteOrder, "Palette commands", .palette, "reorder hide show order"),
        .init(.shortcuts, "Keyboard shortcuts", .shortcuts, "keys bindings hotkeys"),

        .init(.tailscaleAccount, "Tailscale", .machines, "sign in out login logout account tailnet network vpn"),
        .init(.insideVPN, "Keep Tailscale inside my VPN", .machines, "proxy tunnel route around privacy company tailnet network"),
        .init(.connectMachines, "Connect my machines automatically", .machines, "auto discover find scan tailscale tailnet"),
        .init(.tailscale, "Open to my devices over Tailscale", .machines, "tailnet remote network share server phone iphone"),
        .init(.addPhone, "Add to iPhone or iPad", .machines, "qr code scan pair phone ios camera"),
        .init(.installPlugin, "Install a plugin", .plugins, "extension block lua git repository add-on"),
        .init(.startAtLogin, "Start the server at login", .machines, "boot launch background daemon"),
        .init(.config, "Config file", .advanced, "ghostty conterm edit reference link reset"),
        .init(.reloadConfig, "Reload the config", .advanced, "refresh apply"),
        .init(.useDefaultConfig, "Ignore the config file", .advanced, "safe mode recovery default boot problem",
              toggle: \.useDefaultConfig, reloads: true),
        .init(.backgroundBlur, "Background blur", .advanced, "desktop blur radius wallpaper config"),
        .init(.diagnosticLogging, "Diagnostic logging", .advanced, "debug log clog troubleshoot",
              toggle: \.diagnosticLogging),

        .init(.about, "About Conterm X", .about, "version license credits libghostty"),
    ]
}
