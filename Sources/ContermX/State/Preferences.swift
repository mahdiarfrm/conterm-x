import Combine
import Foundation
import SwiftUI

extension Notification.Name {
    /// Posted by `Ghostty.App.reloadConfig` after libghostty's config
    /// has been rebuilt. Lets `Preferences` re-parse view-scoped
    /// values like `background-blur` that aren't fed back through
    /// libghostty's surface APIs.
    static let contermConfigReloaded =
        Notification.Name("conterm.configReloaded")
}

/// User-tunable application preferences, persisted in UserDefaults. We
/// route every property through `@Published + didSet` (rather than
/// SwiftUI's `@AppStorage`, which only fires correctly inside Views)
/// so observers across the app react to changes everywhere.
@MainActor
final class Preferences: ObservableObject {
    /// Window layout. `horizontal`/`vertical` place the tab bar on top or
    /// in a sidebar; `agents` swaps the sidebar's tab list for the live
    /// agent roster — the window becomes agent-first.
    enum TabOrientation: String, CaseIterable, Identifiable {
        case horizontal, vertical
        var id: String { rawValue }
        /// What it is called everywhere; `title` is the same for a menu.
        var label: String {
            switch self {
            case .horizontal: "Tabs on top"
            case .vertical: "Tabs in sidebar"
            }
        }
        var title: String {
            switch self {
            case .horizontal: "Tabs on Top"
            case .vertical: "Tabs in Sidebar"
            }
        }
        /// Stands for the choice itself, wherever the layouts are offered.
        static let layoutSymbol = "rectangle.3.group"
        var symbol: String {
            switch self {
            case .horizontal: "rectangle.topthird.inset.filled"
            case .vertical: "rectangle.leadingthird.inset.filled"
            }
        }
    }

    /// Goes to the next layout, and from the last to the first.
    func cycleTabOrientation() {
        let all = TabOrientation.allCases
        let i = all.firstIndex(of: tabOrientation) ?? 0
        tabOrientation = all[(i + 1) % all.count]
    }

    @Published var tabOrientation: TabOrientation {
        didSet { ud.set(tabOrientation.rawValue, forKey: K.orientation) }
    }
    @Published var launchAnimationEnabled: Bool {
        didSet { ud.set(launchAnimationEnabled, forKey: K.launchAnim) }
    }
    @Published var hasLaunched: Bool {
        didSet { ud.set(hasLaunched, forKey: K.launched) }
    }
    @Published var sidebarWidth: Double {
        didSet { ud.set(sidebarWidth, forKey: K.sidebar) }
    }
    /// Glass frost, 0…1. The window is one sheet of Liquid Glass over the
    /// desktop (panes sit on top as opaque tiles), so this only changes how
    /// the glass *looks*, never its cost: 0 ≈ clear (the desktop reads
    /// through), 1 ≈ heavy frost. Clear and frosted both composite once
    /// over the static desktop. Does not touch libghostty's desktop blur.
    @Published var glassiness: Double {
        didSet { ud.set(glassiness, forKey: K.glassiness) }
    }
    /// Light vs dark glass tint. OFF (default) = dark glass, which the
    /// chrome's text colors are tuned for. ON = a light tint.
    /// While following macOS this tracks the system; a write from any
    /// other control snaps back to it.
    @Published var lightGlass: Bool {
        didSet {
            if followSystemAppearance, lightGlass == ThemeCatalog.systemIsDark {
                lightGlass = !ThemeCatalog.systemIsDark
                return
            }
            ud.set(lightGlass, forKey: K.lightGlass)
        }
    }
    /// The two settings under this as the one choice they are.
    enum Brightness: String, CaseIterable { case light, dark, matchMac }
    var brightness: Brightness {
        get { followSystemAppearance ? .matchMac : lightGlass ? .light : .dark }
        set {
            followSystemAppearance = newValue == .matchMac
            // After it: turning that off brings back the tint from before.
            if newValue != .matchMac { lightGlass = newValue == .light }
        }
    }
    /// Follow macOS light/dark: drives `lightGlass` from the system, and
    /// `ThemeCatalog` rewrites the theme block with `lightThemeID` or
    /// `darkThemeID` whenever macOS switches.
    @Published var followSystemAppearance: Bool {
        didSet {
            guard followSystemAppearance != oldValue else { return }
            ud.set(followSystemAppearance, forKey: K.followSystemAppearance)
            if followSystemAppearance {
                // Remember the manual tint, theme source and picked theme so
                // turning this off restores them.
                ud.set(lightGlass, forKey: K.manualLightGlass)
                ud.set(themeFromConfig, forKey: K.manualThemeFromConfig)
                ud.set(UserConfigStore.managedThemeID() ?? "", forKey: K.manualThemeID)
                syncLightGlassToSystem()
                themeFromConfig = false
            } else {
                if let manual = ud.object(forKey: K.manualLightGlass) as? Bool {
                    lightGlass = manual
                }
                // Only ever back on: the config may have been chosen meanwhile.
                if ud.bool(forKey: K.manualThemeFromConfig) { themeFromConfig = true }
            }
        }
    }
    /// Picker theme ids for each appearance while following the system.
    @Published var lightThemeID: String? {
        didSet { ud.set(lightThemeID, forKey: K.lightThemeID) }
    }
    @Published var darkThemeID: String? {
        didSet { ud.set(darkThemeID, forKey: K.darkThemeID) }
    }
    /// The managed theme from before following the system; empty when there
    /// was none, nil when following was never turned on.
    var manualThemeID: String? { ud.string(forKey: K.manualThemeID) }
    /// Called at launch and, through `ThemeCatalog.bind`, on every macOS
    /// appearance change.
    func syncLightGlassToSystem() {
        guard followSystemAppearance else { return }
        let light = !ThemeCatalog.systemIsDark
        if lightGlass != light { lightGlass = light }
    }
    /// Theme source. OFF (default): the Settings ▸ Theme picker owns
    /// the terminal colors (written as a managed block in the conterm
    /// config). ON: defer to the user's own Ghostty config — the picker
    /// is disabled and its managed block is removed, so a hand-tuned
    /// `background`/`palette` (or a `config-file`-included Ghostty config)
    /// sets the colors. The actual block add/remove + reload is driven by
    /// `ThemeCatalog`; this only persists the chosen source.
    @Published var themeFromConfig: Bool {
        didSet { ud.set(themeFromConfig, forKey: K.themeFromConfig) }
    }
    /// How the window dresses behind the panes.
    /// - `glass`: one sheet of real Liquid Glass over the desktop.
    /// - `blur`: the classic behind-window frosted material
    ///   (`NSVisualEffectView`).
    /// - `solid`: opaque window, no glass anywhere. Drives the window's
    ///   opacity in `WindowController`.
    /// The three measure power-equivalent (docs/POWER-TESTS-2026-07.md
    /// §1) — the choice is purely visual. Tri-state on purpose: no bool
    /// facade, so a writer can never collapse `.blur` into another mode.
    enum GlassMode: String, CaseIterable {
        case glass, blur, solid
    }
    @Published var glassMode: GlassMode {
        didSet { ud.set(glassMode.rawValue, forKey: K.glassMode) }
    }

    /// The type of block that a new tab opens.
    @Published var newTab: String {
        didSet { ud.set(newTab, forKey: K.newTab) }
    }
    @Published var appIcon: AppIcon {
        didSet { ud.set(appIcon.rawValue, forKey: K.appIcon) }
    }

    /// "Safe mode" recovery switch. OFF by default: Conterm X uses your
    /// config (~/.config/conterm-x/config has top priority). Turn ON to
    /// boot on Ghostty's genuine defaults and ignore your config —
    /// useful when a config edit breaks the terminal so you can fix
    /// the file. Applied live via a config reload.
    @Published var useDefaultConfig: Bool {
        didSet { ud.set(useDefaultConfig, forKey: K.useDefaultConfig) }
    }
    /// Remember window position + size between launches. macOS handles
    /// the actual persistence via NSWindow.setFrameAutosaveName.
    @Published var rememberWindowState: Bool {
        didSet { ud.set(rememberWindowState, forKey: K.windowSaveState) }
    }
    /// ⌘Q closes the windows and leaves the app running; see `Quitting`.
    @Published var staysInBackground: Bool {
        didSet { ud.set(staysInBackground, forKey: K.staysInBackground) }
    }
    /// Show a confirmation dialog on ⌘Q with a "save session" toggle.
    /// Lets the user bail out of an accidental quit and choose whether
    /// the next launch restores tabs/panes or starts fresh.
    /// The X in the menu bar.
    /// The quick terminal's key, which works from any app.
    @Published var quickTerminal: Bool {
        didSet { ud.set(quickTerminal, forKey: K.quickTerminal) }
    }
    @Published var quickTerminalKey: HotKey {
        didSet { ud.set(quickTerminalKey.stored, forKey: K.quickTerminalKey) }
    }
    @Published var menuBarItem: Bool {
        didSet { ud.set(menuBarItem, forKey: K.menuBarItem) }
    }
    /// The welcome was finished or skipped. Quitting in the middle leaves
    /// it unset, so it comes back at the next start.
    @Published var hasCompletedSetup: Bool {
        didSet { ud.set(hasCompletedSetup, forKey: K.hasCompletedSetup) }
    }
    /// Someone who used the app before there was a welcome has launched it but
    /// never finished one, and doesn't get it now.
    var needsWelcome: Bool { !hasCompletedSetup && !hasLaunched }
    /// User-defined order for the command palette's main list. Stores
    /// command IDs (e.g. "reveal_finder", "sessions") in the order
    /// the user wants them to appear. Commands not listed here are
    /// appended at the end in their built-in default order, so a new
    /// release that adds a command never silently hides it from a
    /// user who has customised their list.
    @Published var paletteCommandOrder: [String] {
        didSet { ud.set(paletteCommandOrder, forKey: K.paletteOrder) }
    }
    /// Command IDs the user has hidden from the ⌘K palette list. The
    /// command's keyboard shortcut / menu item still works — this only
    /// removes the row from the palette. Stored as an array; order is
    /// irrelevant (membership only).
    @Published var hiddenPaletteCommands: Set<String> {
        didSet { ud.set(Array(hiddenPaletteCommands), forKey: K.hiddenPaletteCommands) }
    }
    /// Show the floating per-pane title bar (dir name + ⌥N chip).
    /// Off = no title bar, more room for terminal output.
    @Published var showPaneTitleBar: Bool {
        didSet {
            ud.set(showPaneTitleBar, forKey: K.showPaneTitleBar)
            // The terminals leave room for it at their top.
            if oldValue != showPaneTitleBar { (NSApp?.delegate as? AppDelegate)?.reloadConfigAndReapplyBlur() }
        }
    }
    /// Show the layout-mode switcher (horizontal / vertical / agents) in
    /// the toolbar. OFF hides it for people who stick with one layout.
    @Published var showLayoutSwitcher: Bool {
        didSet { ud.set(showLayoutSwitcher, forKey: K.showLayoutSwitcher) }
    }
    /// Pulse a pane's border while its Claude agent is waiting on you
    /// (the "needs you" / attention state).
    @Published var soundEffects: Bool {
        didSet { ud.set(soundEffects, forKey: Sounds.key) }
    }
    /// 0…1, of the system's volume.
    @Published var soundVolume: Double {
        didSet { ud.set(soundVolume, forKey: Sounds.volumeKey) }
    }
    @Published var blinkOnAttention: Bool {
        didSet { ud.set(blinkOnAttention, forKey: K.blinkOnAttention) }
    }
    @Published var dockBadge: Bool {
        didSet { ud.set(dockBadge, forKey: K.dockBadge) }
    }
    /// A bubble beside a pane's agent pill for each infrastructure call in
    /// flight (terraform, kubectl, docker, ssh…), and the finished ones as
    /// a row of history at the pane's top right.
    @Published var agentToolBubbles: Bool {
        didSet { ud.set(agentToolBubbles, forKey: K.agentToolBubbles) }
    }
    /// Pane tile corner radius (0…24). Default 20 = the window's own radius;
    /// lower it toward the ~10 pt system radius for tighter corners.
    /// `Theme.paneCorner` reads this key.
    @Published var paneCornerRadius: Double {
        didSet {
            ud.set(paneCornerRadius, forKey: K.paneCornerRadius)
            Theme.reloadPaneCorner()   // Theme caches it for the tile layout
        }
    }
    /// How large the chrome around the terminal is drawn, as a multiple. The
    /// terminal's own font size is separate and untouched. `Theme.ui(_:)` reads
    /// this key; chrome that hasn't been migrated to it yet is unaffected.
    private var scaleSettles: Task<Void, Never>?
    @Published var uiScale: Double {
        didSet {
            ud.set(uiScale, forKey: K.uiScale)
            Theme.reloadUIScale()
            // The terminals leave room for a pill of this size. A slider passes
            // many on its way.
            guard oldValue != uiScale else { return }
            scaleSettles?.cancel()
            scaleSettles = Task {
                try? await Task.sleep(for: .milliseconds(300))
                if !Task.isCancelled { (NSApp?.delegate as? AppDelegate)?.reloadConfigAndReapplyBlur() }
            }
        }
    }
    /// Seconds to wait after a new tab's surface mounts before typing an
    /// auto-run command (an SSH shortcut, an agent)
    /// into it. Surface-mounted ≠ shell-ready: a heavy `.zshrc` can still be
    /// loading, and a command typed too early is lost. Raise it for slow
    /// shell startups. Read statically by the spawn helpers via
    /// `Preferences.resolvedLaunchDelay`.
    @Published var launchCommandDelay: Double {
        didSet { ud.set(launchCommandDelay, forKey: K.launchCommandDelay) }
    }
    /// Surface shell-command results (libghostty OSC 133 marks): a
    /// transient ✓/✗ + duration badge in the pane's corner when a
    /// command fails or runs a while, and a notification when a
    /// long-running command finishes while you're looking elsewhere.
    /// Needs shell integration, which Ghostty enables by default.
    @Published var commandAlerts: Bool {
        didSet { ud.set(commandAlerts, forKey: K.commandAlerts) }
    }
    /// Check GitHub for a newer release each time Conterm X launches. The
    /// check is silent — it only lights up the toolbar update pill when
    /// something newer exists. Manual checks always work regardless.
    @Published var autoCheckUpdates: Bool {
        didSet {
            ud.set(autoCheckUpdates, forKey: K.autoCheckUpdates)
            UpdateChecker.shared.checksAutomatically = autoCheckUpdates
        }
    }
    /// Summarise what happened while the app went unattended.
    @Published var briefingEnabled: Bool {
        didSet {
            ud.set(briefingEnabled, forKey: K.briefingEnabled)
            Briefing.shared.enabled = briefingEnabled
        }
    }
    /// Hours unattended before a return is worth summarising.
    @Published var briefingAfterHours: Double {
        didSet {
            ud.set(briefingAfterHours, forKey: K.briefingAfterHours)
            Briefing.shared.afterHours = briefingAfterHours
        }
    }

    /// Vertical mode only: collapse the sidebar out of the layout so the
    /// terminal uses the full width, and float it back in (over the
    /// terminal, on the glass layer) when the cursor hits the left edge.
    @Published var autoHideSidebar: Bool {
        didSet { ud.set(autoHideSidebar, forKey: K.autoHideSidebar) }
    }
    /// Horizontal tab pills hug their titles: no share of the bar's spare
    /// width, and no space kept for the ⌘N badge and close button on tabs
    /// that aren't selected — the close button shows over the pill's end
    /// on hover instead. More labelled tabs fit before they turn to numbers.
    @Published var fitTabsToTitles: Bool {
        didSet { ud.set(fitTabsToTitles, forKey: K.fitTabsToTitles) }
    }
    /// Horizontal tab pills always show a status dot and number instead
    /// of the title, each at its number's width, however wide the bar.
    @Published var tabNumbersOnly: Bool {
        didSet { ud.set(tabNumbersOnly, forKey: K.tabNumbersOnly) }
    }
    /// Stop libghostty presenting the terminal on every display refresh
    /// (`window-vsync = false`). Conterm X's window is non-opaque so the
    /// glass backdrop shows through; every surface present then makes
    /// WindowServer re-composite the whole translucent window, so a
    /// foreground pane pulls a continuous slice of a WindowServer core
    /// even while idle. With vsync off the renderer presents only when
    /// content actually changes, so an idle pane costs the compositor
    /// nothing. Trade-off: fast scroll / streaming can tear slightly.
    /// Injected into the libghostty config chain via `lastwordText()`;
    /// a relaunch guarantees the renderer's display link is rebuilt.
    @Published var lowPowerRendering: Bool {
        didSet { ud.set(lowPowerRendering, forKey: K.lowPowerRendering) }
    }
    /// Send the standard xterm modifier sequences for
    /// `Shift`/`Option`/`Ctrl + Arrow`, so word- and line-motions work
    /// inside remote vim, tmux, and similar TUIs. OFF by default: the
    /// bindings are global, so `Shift+Arrow` stops extending
    /// libghostty's local text selection while this is on.
    @Published var remoteArrowKeys: Bool {
        didSet {
            ud.set(remoteArrowKeys, forKey: K.remoteArrowKeys)
        }
    }
    /// A link to a server of the machine itself is shown in a block.
    @Published var pagesBeside: Bool {
        didSet { ud.set(pagesBeside, forKey: K.pagesBeside) }
    }
    /// Neovim blocks are drawn by the app. Off, they are the terminal they run in.
    @Published var nativeEditor: Bool {
        didSet { ud.set(nativeEditor, forKey: K.nativeEditor) }
    }
    /// Write internal diagnostics to ~/Library/Logs/ContermX/conterm.log.
    /// A development aid, OFF by default. `clog` reads this same
    /// UserDefaults key directly (via `DiagnosticLog`) so the logging
    /// path needs no Preferences reference.
    @Published var diagnosticLogging: Bool {
        didSet { ud.set(diagnosticLogging, forKey: K.diagnosticLogging) }
    }

    /// Paint each pane on a solid opaque backing instead of letting a
    /// translucent terminal reveal the window material behind it. Purely
    /// visual — translucent panes measure power-equivalent to opaque ones
    /// (docs/POWER-TESTS-2026-07.md §1) — OFF by default so the chosen
    /// material shows through the cells.
    @Published var opaquePanes: Bool {
        didSet { ud.set(opaquePanes, forKey: K.opaquePanes) }
    }
    /// Window background-blur radius. Initialised from the user's
    /// libghostty `background-blur` config value and kept in sync by
    /// the live Background blur slider (which also writes it back to
    /// the config). Drives the real CGS Gaussian blur via `WindowBlur`.
    /// 0 = no blur. The config file remains the persisted source of
    /// truth, so the value transfers with a Ghostty config.
    @Published var paneBlurRadius: Int = 0

    private let ud = InstanceState.defaults

    /// Default for `launchCommandDelay`. Sized above a typical shell's rc
    /// load, below anything that reads as sluggish.
    static let launchCommandDelayDefault: Double = 0.6

    /// The launch delay read without a live `Preferences` instance — the
    /// pane-spawn helpers that type a command into a new tab are static.
    /// Mirrors the `launchCommandDelay` pref and its default.
    static var resolvedLaunchDelay: Double {
        InstanceState.defaults.object(forKey: K.launchCommandDelay) as? Double
            ?? launchCommandDelayDefault
    }

    private enum K {
        static let orientation = "conterm.tabOrientation"
        static let launchAnim  = "conterm.launchAnimation"
        static let launched    = "conterm.hasLaunched"
        static let sidebar     = "conterm.sidebarWidth"
        static let glassiness       = "conterm.glassiness"
        static let windowSaveState  = "conterm.rememberWindowState"
        static let quickTerminal = "conterm.quickTerminal"
        static let quickTerminalKey = "conterm.quickTerminalKey"
        static let staysInBackground = "conterm.staysInBackground"
        static let menuBarItem = "conterm.menuBarItem"
        static let hasCompletedSetup = "conterm.hasCompletedSetup"
        static let paletteOrder      = "conterm.paletteCommandOrder"
        static let hiddenPaletteCommands = "conterm.hiddenPaletteCommands"
        static let paletteSeeds     = "conterm.paletteSeeds"
        static let showPaneTitleBar = "conterm.showPaneTitleBar"
        static let showLayoutSwitcher = "conterm.showLayoutSwitcher"
        static let blinkOnAttention = "conterm.blinkOnAttention"
        static let dockBadge = "conterm.dockBadge"
        static let agentToolBubbles = "conterm.agentToolBubbles"
        static let paneCornerRadius = "conterm.paneCornerRadius"
        static let uiScale          = "conterm.uiScale"
        static let launchCommandDelay = "conterm.launchCommandDelay"
        static let commandAlerts    = "conterm.commandAlerts"
        static let autoCheckUpdates  = "conterm.autoCheckUpdates"
        static let briefingEnabled  = "conterm.briefingEnabled"
        static let briefingAfterHours = "conterm.briefingAfterHours"
        static let autoHideSidebar  = "conterm.autoHideSidebar"
        static let fitTabsToTitles  = "conterm.tabsFitTitles"
        static let tabNumbersOnly   = "conterm.tabNumbersOnly"
        static let lowPowerRendering = "conterm.lowPowerRendering"
        static let useDefaultConfig = "conterm.useDefaultConfig"
        static let lightGlass       = "conterm.lightGlass"
        static let themeFromConfig  = "conterm.themeFromConfig"
        static let followSystemAppearance = "conterm.followSystemAppearance"
        static let lightThemeID     = "conterm.lightThemeID"
        static let darkThemeID      = "conterm.darkThemeID"
        static let manualLightGlass = "conterm.manualLightGlass"
        static let manualThemeID    = "conterm.manualThemeID"
        static let manualThemeFromConfig = "conterm.manualThemeFromConfig"
        static let solidGlass        = "conterm.solidGlass"   // pre-glassMode migration source
        static let glassMode         = "conterm.glassMode"
        static let appIcon           = "conterm.appIcon"
        static let newTab            = "conterm.newTab"
        // Stored under the pre-rename name so an existing opt-in carries
        // over; the setting narrowed to the arrow bindings once
        // `ssh-terminfo` came off the default feature set.
        static let remoteArrowKeys  = "conterm.sshCompatMode"
        static let opaquePanes      = "conterm.opaquePanes"
        static let pagesBeside      = "conterm.pagesBeside"
        static let nativeEditor     = "conterm.nativeEditor"
        static let diagnosticLogging = "conterm.diagnosticLogging"
    }

    init() {
        let ud = InstanceState.defaults
        // "agents" was a layout of its own; the sidebar has them on top now.
        let layout = ud.string(forKey: K.orientation)
        self.tabOrientation = layout == "agents" ? .vertical : layout.flatMap(TabOrientation.init) ?? .horizontal
        self.launchAnimationEnabled = ud.object(forKey: K.launchAnim) as? Bool ?? true
        self.hasLaunched            = ud.bool(forKey: K.launched)
        // Clamp on load so a stale persisted value below the current
        // drag-handle minimum can't slip past — narrow sidebars push
        // the auto-hide icon over the native traffic lights.
        let storedWidth = ud.object(forKey: K.sidebar) as? Double ?? 180
        self.sidebarWidth           = max(260, min(360, storedWidth))
        // Default clear: the desktop reads through the glass. Frost up
        // toward 1.0 for more privacy / legibility on busy wallpapers.
        self.glassiness             = ud.object(forKey: K.glassiness) as? Double ?? 0.0
        self.rememberWindowState    = ud.object(forKey: K.windowSaveState) as? Bool ?? true
        self.quickTerminal          = ud.object(forKey: K.quickTerminal) as? Bool ?? true
        self.quickTerminalKey       = ud.string(forKey: K.quickTerminalKey).flatMap(HotKey.init(stored:)) ?? .controlGrave
        self.staysInBackground      = ud.object(forKey: K.staysInBackground) as? Bool ?? true
        self.menuBarItem            = ud.object(forKey: K.menuBarItem) as? Bool ?? true
        self.hasCompletedSetup      = ud.object(forKey: K.hasCompletedSetup) as? Bool ?? false
        var storedOrder             = ud.stringArray(forKey: K.paletteOrder) ?? []
        // A saved custom order that predates a built-in command would
        // push it to the bottom of the palette (reordered() appends
        // unknown IDs last). Splice late additions into their default
        // slot instead.
        if !storedOrder.isEmpty, !storedOrder.contains("agents") {
            let anchor = storedOrder.firstIndex(of: "shell_history")
                      ?? storedOrder.firstIndex(of: "sessions")
            storedOrder.insert("agents",
                               at: anchor.map { $0 + 1 } ?? storedOrder.endIndex)
            ud.set(storedOrder, forKey: K.paletteOrder)
        }
        if !storedOrder.isEmpty, !storedOrder.contains("open_vscode") {
            let anchor = storedOrder.firstIndex(of: "open_cursor")
            storedOrder.insert("open_vscode",
                               at: anchor.map { $0 + 1 } ?? storedOrder.endIndex)
            ud.set(storedOrder, forKey: K.paletteOrder)
        }
        if !storedOrder.isEmpty, !storedOrder.contains("clipboard_history") {
            let anchor = storedOrder.firstIndex(of: "shell_history")
            storedOrder.insert("clipboard_history",
                               at: anchor.map { $0 + 1 } ?? storedOrder.endIndex)
            ud.set(storedOrder, forKey: K.paletteOrder)
        }
        if !storedOrder.isEmpty, !storedOrder.contains("agent_next") {
            let anchor = storedOrder.firstIndex(of: "agents")
            storedOrder.insert("agent_next",
                               at: anchor.map { $0 + 1 } ?? storedOrder.endIndex)
            ud.set(storedOrder, forKey: K.paletteOrder)
        }
        if !storedOrder.isEmpty, !storedOrder.contains("agent_changes") {
            let anchor = storedOrder.firstIndex(of: "agent_next")
            storedOrder.insert("agent_changes",
                               at: anchor.map { $0 + 1 } ?? storedOrder.endIndex)
            ud.set(storedOrder, forKey: K.paletteOrder)
        }
        if !storedOrder.isEmpty, !storedOrder.contains("briefing") {
            let anchor = storedOrder.firstIndex(of: "agent_changes")
            storedOrder.insert("briefing",
                               at: anchor.map { $0 + 1 } ?? storedOrder.endIndex)
            ud.set(storedOrder, forKey: K.paletteOrder)
        }
        self.paletteCommandOrder    = storedOrder
        // Commands that ship hidden are seeded into the stored set
        // exactly once (recorded in paletteSeeds), so unhiding them in
        // Settings ▸ Palette sticks across launches.
        var hiddenCommands = Set(ud.stringArray(forKey: K.hiddenPaletteCommands) ?? [])
        var seeds = Set(ud.stringArray(forKey: K.paletteSeeds) ?? [])
        let shipHidden = ["open_vscode"]
        if !shipHidden.allSatisfy(seeds.contains) {
            for id in shipHidden where seeds.insert(id).inserted {
                hiddenCommands.insert(id)
            }
            ud.set(Array(hiddenCommands), forKey: K.hiddenPaletteCommands)
            ud.set(Array(seeds), forKey: K.paletteSeeds)
        }
        self.hiddenPaletteCommands  = hiddenCommands
        self.showPaneTitleBar       = ud.object(forKey: K.showPaneTitleBar) as? Bool ?? true
        self.showLayoutSwitcher     = ud.object(forKey: K.showLayoutSwitcher) as? Bool ?? true
        self.soundEffects           = ud.object(forKey: Sounds.key) as? Bool ?? true
        self.soundVolume            = ud.object(forKey: Sounds.volumeKey) as? Double ?? 1
        self.blinkOnAttention       = ud.object(forKey: K.blinkOnAttention) as? Bool ?? true
        self.dockBadge              = ud.object(forKey: K.dockBadge) as? Bool ?? true
        self.agentToolBubbles       = ud.object(forKey: K.agentToolBubbles) as? Bool ?? true
        self.paneCornerRadius       = ud.object(forKey: K.paneCornerRadius) as? Double ?? Double(Theme.defaultPaneCorner)
        self.uiScale                = ud.object(forKey: K.uiScale) as? Double ?? 1
        self.launchCommandDelay     = ud.object(forKey: K.launchCommandDelay) as? Double ?? Self.launchCommandDelayDefault
        self.commandAlerts          = ud.object(forKey: K.commandAlerts) as? Bool ?? true
        self.autoCheckUpdates       = ud.object(forKey: K.autoCheckUpdates) as? Bool ?? true
        self.briefingEnabled        = ud.object(forKey: K.briefingEnabled) as? Bool ?? true
        self.briefingAfterHours     = ud.object(forKey: K.briefingAfterHours) as? Double ?? 3
        self.autoHideSidebar        = ud.object(forKey: K.autoHideSidebar) as? Bool ?? false
        self.fitTabsToTitles        = ud.object(forKey: K.fitTabsToTitles) as? Bool ?? true
        self.tabNumbersOnly         = ud.object(forKey: K.tabNumbersOnly) as? Bool ?? false
        self.lowPowerRendering      = ud.object(forKey: K.lowPowerRendering) as? Bool ?? true
        self.useDefaultConfig       = ud.object(forKey: K.useDefaultConfig) as? Bool ?? false
        self.lightGlass             = ud.object(forKey: K.lightGlass) as? Bool ?? false
        self.themeFromConfig        = ud.object(forKey: K.themeFromConfig) as? Bool ?? false
        self.followSystemAppearance = ud.object(forKey: K.followSystemAppearance) as? Bool ?? false
        self.lightThemeID           = ud.string(forKey: K.lightThemeID)
        self.darkThemeID            = ud.string(forKey: K.darkThemeID)
        self.glassMode              = GlassMode(rawValue: ud.string(forKey: K.glassMode) ?? "")
            ?? (ud.object(forKey: K.solidGlass) as? Bool).map { $0 ? GlassMode.solid : .glass }
            ?? .blur
        self.newTab                 = ud.string(forKey: K.newTab) ?? Pane.terminal
        self.appIcon                = AppIcon(rawValue: ud.string(forKey: K.appIcon) ?? "") ?? .standard
        self.remoteArrowKeys        = ud.object(forKey: K.remoteArrowKeys) as? Bool ?? false
        // Colors chosen before the terminal was see-through stay on a solid
        // ground, unless the config had already asked for an opacity.
        let config = InstanceState.configPath("config")
        self.pagesBeside            = ud.object(forKey: K.pagesBeside) as? Bool ?? true
        self.nativeEditor           = ud.object(forKey: K.nativeEditor) as? Bool ?? true
        if ud.object(forKey: K.opaquePanes) == nil {
            ud.set(ud.bool(forKey: K.launched) && TerminalColors.areSet(inConfig: config) && !TerminalSheet.isSet(inConfig: config),
                   forKey: K.opaquePanes)
        }
        self.opaquePanes            = ud.bool(forKey: K.opaquePanes)
        self.diagnosticLogging      = ud.object(forKey: K.diagnosticLogging) as? Bool ?? false
        refreshPaneBlurFromConfig()
        syncLightGlassToSystem()
        // `didSet` doesn't fire during init, so the services these settings
        // drive are handed their values once here.
        Briefing.shared.enabled = briefingEnabled
        Briefing.shared.afterHours = briefingAfterHours
        NotificationCenter.default.addObserver(
            forName: .contermConfigReloaded,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPaneBlurFromConfig() }
        }
    }

    /// Whether the launch window opens on an intro. Until setup is done the
    /// intro is the welcome (AppState swaps it in); after that it's the
    /// launch animation, when enabled. `SPLASH_SCREEN=1` forces the launch
    /// animation and `SETUP_WIZARD=1` the welcome, for visual testing.
    var shouldShowLaunchOverlay: Bool {
        let env = ProcessInfo.processInfo.environment
        if env["SPLASH_SCREEN"] != nil || env["SETUP_WIZARD"] != nil { return true }
        return !hasLaunched || launchAnimationEnabled
    }

    private var ghosttyConfigPath: String {
        (InstanceState.userHome as NSString).appendingPathComponent(".config/ghostty/config")
    }
    private var contermConfigPath: String {
        InstanceState.configPath("config")
    }

    /// Read `background-blur` from a config file (last uncommented
    /// assignment wins, matching Ghostty's parse order). Returns nil if
    /// the key isn't present, so callers can fall through to the next
    /// config in the chain. `true` → 20 (Ghostty's default radius),
    /// `false` → 0, integers pass through.
    private func backgroundBlur(in path: String) -> Int? {
        guard let content = try? String(contentsOfFile: path, encoding: .utf8) else {
            return nil
        }
        var value: Int? = nil
        for raw in content.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard line.lowercased().hasPrefix("background-blur"),
                  let eq = line.firstIndex(of: "=") else { continue }
            let v = line[line.index(after: eq)...]
                .trimmingCharacters(in: .whitespaces)
                .lowercased()
            switch v {
            case "true":  value = 20
            case "false": value = 0
            default:      value = Int(v) ?? 0
            }
        }
        return value
    }

    /// Does a config file contain ANY uncommented setting (i.e. the
    /// user actually uses it, vs the all-commented seed template)?
    private func hasActiveSettings(in path: String) -> Bool {
        guard let content = try? String(contentsOfFile: path, encoding: .utf8) else {
            return false
        }
        for raw in content.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            return true
        }
        return false
    }

    /// Sync `paneBlurRadius` to the EFFECTIVE `background-blur` libghostty
    /// will use: the conterm config's value if set, else the Ghostty
    /// config's, else 0. Drives the Desktop blur slider's position.
    func refreshPaneBlurFromConfig() {
        paneBlurRadius = backgroundBlur(in: contermConfigPath)
            ?? backgroundBlur(in: ghosttyConfigPath)
            ?? 0
    }

}
