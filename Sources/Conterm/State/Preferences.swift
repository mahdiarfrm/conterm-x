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
        case horizontal, vertical, agents
        var id: String { rawValue }
        var label: String { rawValue.capitalized }
    }

    /// Advance the layout: Horizontal → Vertical → Agents → Horizontal.
    func cycleTabOrientation() {
        let all = TabOrientation.allCases
        let i = all.firstIndex(of: tabOrientation) ?? 0
        tabOrientation = all[(i + 1) % all.count]
    }

    /// Accent for the action cluster (bell / search / ⌘K) and the new-tab
    /// `+`. `mono` returns both to plain glass; a colour gives the cluster a
    /// saturated fill and lights the `+` in its yellow. Colours are kept
    /// dark/saturated enough for white glyphs.
    enum ActionAccent: String, CaseIterable, Identifiable {
        case mono, red, orange, yellow, green, blue, purple, pink
        var id: String { rawValue }
        var isColored: Bool { self != .mono }
        var label: String { self == .mono ? "Mono" : rawValue.capitalized }
        /// Saturated fill for the action cluster; nil = monochrome glass.
        var fill: Color? {
            switch self {
            case .mono:   return nil
            case .red:    return Color(red: 1.00, green: 0.18, blue: 0.18)
            case .orange: return Color(red: 1.00, green: 0.50, blue: 0.16)
            case .yellow: return Color(red: 0.945, green: 0.835, blue: 0.0)
            case .green:  return Color(red: 0.26, green: 0.74, blue: 0.40)
            case .blue:   return Color(red: 0.24, green: 0.52, blue: 1.00)
            case .purple: return Color(red: 0.58, green: 0.40, blue: 1.00)
            case .pink:   return Color(red: 0.97, green: 0.34, blue: 0.62)
            }
        }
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
    /// other control (Tint, the palette toggle) snaps back to it.
    @Published var lightGlass: Bool {
        didSet {
            if followSystemAppearance, lightGlass == ThemeCatalog.systemIsDark {
                lightGlass = !ThemeCatalog.systemIsDark
                return
            }
            ud.set(lightGlass, forKey: K.lightGlass)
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
    /// Theme source. OFF (default): the Settings ▸ Appearance picker owns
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
    /// Show a confirmation dialog on ⌘Q with a "save session" toggle.
    /// Lets the user bail out of an accidental quit and choose whether
    /// the next launch restores tabs/panes or starts fresh.
    @Published var confirmBeforeQuit: Bool {
        didSet { ud.set(confirmBeforeQuit, forKey: K.confirmBeforeQuit) }
    }
    /// First-run setup wizard has been completed OR skipped. Until this
    /// is true the wizard reappears after the launch animation on every
    /// start (so a user who quit mid-wizard still gets it next time).
    @Published var hasCompletedSetup: Bool {
        didSet { ud.set(hasCompletedSetup, forKey: K.hasCompletedSetup) }
    }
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
        didSet { ud.set(showPaneTitleBar, forKey: K.showPaneTitleBar) }
    }
    /// Show the layout-mode switcher (horizontal / vertical / agents) in
    /// the toolbar. OFF hides it for people who stick with one layout.
    @Published var showLayoutSwitcher: Bool {
        didSet { ud.set(showLayoutSwitcher, forKey: K.showLayoutSwitcher) }
    }
    /// Pulse a pane's border while its Claude agent is waiting on you
    /// (the "needs you" / attention state).
    @Published var blinkOnAttention: Bool {
        didSet { ud.set(blinkOnAttention, forKey: K.blinkOnAttention) }
    }
    /// A bubble beside a pane's agent pill for each infrastructure call in
    /// flight (terraform, kubectl, docker, ssh…), and the finished ones as
    /// a row of history at the pane's top-left.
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
    @Published var uiScale: Double {
        didSet {
            ud.set(uiScale, forKey: K.uiScale)
            Theme.reloadUIScale()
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
        didSet { ud.set(autoCheckUpdates, forKey: K.autoCheckUpdates) }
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
    /// Horizontal mode only: tuck the tab bar's trailing toolbar cluster
    /// (layout switcher, bell / search / ⌘K) away, leaving
    /// the collapse chevron as the way back. Frees the bar for tab pills.
    @Published var toolbarCollapsed: Bool {
        didSet { ud.set(toolbarCollapsed, forKey: K.toolbarCollapsed) }
    }
    /// Show the collapse chevron at the bar's trailing edge. Hiding it
    /// also brings the cluster back — with no chevron there'd be no way
    /// to re-expand from the bar.
    @Published var showToolbarCollapse: Bool {
        didSet { ud.set(showToolbarCollapse, forKey: K.showToolbarCollapse) }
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
    /// Write internal diagnostics to ~/Library/Logs/ContermX/conterm.log.
    /// A development aid, OFF by default. `clog` reads this same
    /// UserDefaults key directly (via `DiagnosticLog`) so the logging
    /// path needs no Preferences reference.
    @Published var diagnosticLogging: Bool {
        didSet { ud.set(diagnosticLogging, forKey: K.diagnosticLogging) }
    }

    /// Accent for the action cluster + new-tab `+`. `mono` = plain glass;
    /// a colour fills the cluster and lights the `+` yellow.
    @Published var actionAccent: ActionAccent {
        didSet { ud.set(actionAccent.rawValue, forKey: K.actionAccent) }
    }
    /// Color of the new-tab + disc, chosen independently of the action
    /// cluster's accent. `.mono` = a plain glass disc.
    @Published var newTabAccent: ActionAccent {
        didSet { ud.set(newTabAccent.rawValue, forKey: K.newTabAccent) }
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
        static let confirmBeforeQuit = "conterm.confirmBeforeQuit"
        static let hasCompletedSetup = "conterm.hasCompletedSetup"
        static let paletteOrder      = "conterm.paletteCommandOrder"
        static let hiddenPaletteCommands = "conterm.hiddenPaletteCommands"
        static let paletteSeeds     = "conterm.paletteSeeds"
        static let showPaneTitleBar = "conterm.showPaneTitleBar"
        static let showLayoutSwitcher = "conterm.showLayoutSwitcher"
        static let blinkOnAttention = "conterm.blinkOnAttention"
        static let agentToolBubbles = "conterm.agentToolBubbles"
        static let paneCornerRadius = "conterm.paneCornerRadius"
        static let uiScale          = "conterm.uiScale"
        static let launchCommandDelay = "conterm.launchCommandDelay"
        static let commandAlerts    = "conterm.commandAlerts"
        static let autoCheckUpdates  = "conterm.autoCheckUpdates"
        static let briefingEnabled  = "conterm.briefingEnabled"
        static let briefingAfterHours = "conterm.briefingAfterHours"
        static let autoHideSidebar  = "conterm.autoHideSidebar"
        static let toolbarCollapsed = "conterm.toolbarCollapsed"
        static let showToolbarCollapse = "conterm.showToolbarCollapse"
        static let fitTabsToTitles  = "conterm.fitTabsToTitles"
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
        // Stored under the pre-rename name so an existing opt-in carries
        // over; the setting narrowed to the arrow bindings once
        // `ssh-terminfo` came off the default feature set.
        static let remoteArrowKeys  = "conterm.sshCompatMode"
        static let actionAccent     = "conterm.actionAccent"
        static let newTabAccent     = "conterm.newTabAccent"
        static let opaquePanes      = "conterm.opaquePanes"
        static let diagnosticLogging = "conterm.diagnosticLogging"
    }

    init() {
        let ud = InstanceState.defaults
        self.tabOrientation = TabOrientation(
            rawValue: ud.string(forKey: K.orientation) ?? TabOrientation.horizontal.rawValue
        ) ?? .horizontal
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
        self.confirmBeforeQuit      = ud.object(forKey: K.confirmBeforeQuit) as? Bool ?? true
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
        self.blinkOnAttention       = ud.object(forKey: K.blinkOnAttention) as? Bool ?? true
        self.agentToolBubbles       = ud.object(forKey: K.agentToolBubbles) as? Bool ?? true
        self.paneCornerRadius       = ud.object(forKey: K.paneCornerRadius) as? Double ?? Double(Theme.defaultPaneCorner)
        self.uiScale                = ud.object(forKey: K.uiScale) as? Double ?? 1
        self.launchCommandDelay     = ud.object(forKey: K.launchCommandDelay) as? Double ?? Self.launchCommandDelayDefault
        self.commandAlerts          = ud.object(forKey: K.commandAlerts) as? Bool ?? true
        self.autoCheckUpdates       = ud.object(forKey: K.autoCheckUpdates) as? Bool ?? true
        self.briefingEnabled        = ud.object(forKey: K.briefingEnabled) as? Bool ?? true
        self.briefingAfterHours     = ud.object(forKey: K.briefingAfterHours) as? Double ?? 3
        self.autoHideSidebar        = ud.object(forKey: K.autoHideSidebar) as? Bool ?? false
        self.toolbarCollapsed       = ud.object(forKey: K.toolbarCollapsed) as? Bool ?? true
        self.showToolbarCollapse    = ud.object(forKey: K.showToolbarCollapse) as? Bool ?? true
        self.fitTabsToTitles        = ud.object(forKey: K.fitTabsToTitles) as? Bool ?? false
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
        self.remoteArrowKeys        = ud.object(forKey: K.remoteArrowKeys) as? Bool ?? false
        self.actionAccent           = ActionAccent(
            rawValue: ud.string(forKey: K.actionAccent) ?? ActionAccent.red.rawValue
        ) ?? .red
        self.newTabAccent           = ActionAccent(
            rawValue: ud.string(forKey: K.newTabAccent) ?? ActionAccent.yellow.rawValue
        ) ?? .yellow
        self.opaquePanes            = ud.object(forKey: K.opaquePanes) as? Bool ?? false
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
        return !hasLaunched || !hasCompletedSetup || launchAnimationEnabled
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

    /// The config file the Desktop blur slider should edit — i.e. the
    /// one the user actually uses, so the change takes effect and lands
    /// where they'd expect:
    ///   1. whichever file already defines `background-blur` (conterm
    ///      wins since it's loaded last / highest priority);
    ///   2. else the file the user otherwise configures with;
    ///   3. else the conterm overrides file.
    var backgroundBlurConfigTarget: String {
        if backgroundBlur(in: contermConfigPath) != nil { return contermConfigPath }
        if backgroundBlur(in: ghosttyConfigPath) != nil { return ghosttyConfigPath }
        if hasActiveSettings(in: contermConfigPath) { return contermConfigPath }
        if FileManager.default.fileExists(atPath: ghosttyConfigPath) { return ghosttyConfigPath }
        return contermConfigPath
    }

    /// Sync `paneBlurRadius` to the EFFECTIVE `background-blur` libghostty
    /// will use: the conterm config's value if set, else the Ghostty
    /// config's, else 0. Drives the Desktop blur slider's position.
    func refreshPaneBlurFromConfig() {
        paneBlurRadius = backgroundBlur(in: contermConfigPath)
            ?? backgroundBlur(in: ghosttyConfigPath)
            ?? 0
    }

    /// Write the `background-blur` value into the config the user uses
    /// (see `backgroundBlurConfigTarget`) and return the path written,
    /// so the caller can reload libghostty. Replaces the first
    /// uncommented assignment if present, otherwise appends one.
    @discardableResult
    func writeBackgroundBlurToConfig(_ value: Int) -> String {
        let path = backgroundBlurConfigTarget
        var lines = (try? String(contentsOfFile: path, encoding: .utf8))?
            .components(separatedBy: "\n") ?? []
        // Remove EVERY existing uncommented background-blur assignment
        // first. Leaving duplicates was the bug: libghostty uses the
        // LAST one, so editing the first line silently did nothing when
        // a stale later line (e.g. a leftover "background-blur = 0")
        // overrode it. Collapse to a single authoritative line.
        lines.removeAll { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            return !t.hasPrefix("#")
                && t.lowercased().hasPrefix("background-blur")
                && t.contains("=")
        }
        lines.append("background-blur = \(value)")
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir,
                                                 withIntermediateDirectories: true)
        try? lines.joined(separator: "\n")
            .write(toFile: path, atomically: true, encoding: .utf8)
        return path
    }
}
