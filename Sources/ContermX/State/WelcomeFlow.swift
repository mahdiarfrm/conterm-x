import AppKit
import CxCore
import SwiftUI

/// One run of the welcome: where it is and what has been chosen. Choices are
/// written at the end, by Start or by Skip, and only those that were changed,
/// so going through it again and touching nothing changes nothing.
@MainActor
final class WelcomeFlow: ObservableObject {
    enum Page: Int, CaseIterable { case welcome, look, devices, agents, access, ready }

    enum Look: Hashable {
        case dark, light, matchMac
        /// Colours chosen elsewhere before this run.
        case keep
        case use(Source)
    }

    /// An app whose settings can be taken over.
    enum Source: String, Hashable { case ghostty = "Ghostty", conterm = "Conterm" }

    struct Choices: Equatable {
        var look = Look.dark
        /// The desktop blurred behind the terminal, or a solid ground.
        var isBlurred = true
        var fontSize = 13.0
        var agents = false
        /// The agents that show in their panes what they do.
        var status: Set<AgentIntegration> = []
    }

    /// As things are; `choices` is written where it differs.
    let start: Choices
    let sources: [Source]
    /// The agents there are on this Mac. Those that aren't have no switch here.
    let found: [AgentIntegration]
    /// The window's tint as it is, which `start.look` keeps.
    private let startsLight: Bool

    @Published var choices: Choices {
        didSet { if choices.look != oldValue.look { onLook?(isLight) } }
    }
    @Published private(set) var page = Page.welcome
    @Published private(set) var isForward = true
    /// Shown on the devices page in place of Tailscale's own state, set only by
    /// the inspection steps.
    enum Pretence: String { case connecting, connected }
    @Published var pretence: Pretence?
    /// Everything is saved, and the stage plays its way out.
    @Published private(set) var isLeaving = false

    var onLook: ((Bool) -> Void)?
    var onDone: (() -> Void)?
    var setStatus: (AgentIntegration, Bool) -> Void = { $0.set($1) }
    private weak var prefs: Preferences?

    init(start: Choices, sources: [Source] = [], found: [AgentIntegration] = [], startsLight: Bool = false, prefs: Preferences? = nil) {
        self.start = start
        self.sources = sources
        self.found = found
        self.startsLight = startsLight
        self.prefs = prefs
        choices = start
        // CONTERM_WELCOME_PAGE=<page> opens there, to inspect one page.
        let asked = ProcessInfo.processInfo.environment["CONTERM_WELCOME_PAGE"]
        page = Page.allCases.first { "\($0)" == asked } ?? .welcome
    }

    convenience init(prefs: Preferences) {
        let size = UserConfigStore.read(key: "font-size").flatMap(Double.init) ?? 13
        let found = AgentIntegration.found(home: InstanceState.userHome)
        self.init(start: Choices(look: Self.look(theme: ThemeCatalog.themeInEffect(), follows: prefs.followSystemAppearance,
                                                 light: prefs.lightThemeID, dark: prefs.darkThemeID),
                                 isBlurred: !prefs.opaquePanes && prefs.glassMode != .solid,
                                 fontSize: size, agents: CxSkill.isInstalled(home: InstanceState.userHome),
                                 status: Set(found.filter(\.isInstalled))),
                  sources: Self.sources(), found: found, startsLight: prefs.lightGlass, prefs: prefs)
    }

    // MARK: - Moving

    var isLast: Bool { page == Page.allCases.last }
    var canGoBack: Bool { page != .welcome }

    func next() {
        guard !isLeaving else { return }
        guard let after = Page(rawValue: page.rawValue + 1) else { return end() }
        isForward = true
        page = after
    }

    func back() {
        guard !isLeaving, let before = Page(rawValue: page.rawValue - 1) else { return }
        isForward = false
        page = before
    }

    /// Start and Skip both keep what was chosen: the look is on screen by
    /// then, so dropping it would be the surprise.
    func end() {
        guard !isLeaving else { return }
        if let prefs { save(to: prefs) }
        isLeaving = true
    }

    /// The stage is gone.
    func complete() {
        onDone?()
        onDone = nil
    }

    // MARK: - Look

    static func look(theme: String?, follows: Bool, light: String?, dark: String?) -> Look {
        if follows { return light == ThemeCatalog.lightDefault && dark == ThemeCatalog.darkDefault ? .matchMac : .keep }
        return switch theme {
        case ThemeCatalog.darkDefault: .dark
        case ThemeCatalog.lightDefault: .light
        default: .keep
        }
    }

    /// Whether the window is light with the look chosen.
    var isLight: Bool {
        if choices.look == start.look { return startsLight }
        switch choices.look {
        case .dark: return false
        case .light: return true
        case .matchMac: return !ThemeCatalog.systemIsDark
        case .keep: return startsLight
        case .use: return colors.isLight
        }
    }

    /// What the sample is drawn in.
    var colors: TerminalColors {
        func own(_ id: String) -> TerminalColors { TerminalColors(lines: ThemeCatalog.colorLines(forThemeID: id)) }
        switch choices.look {
        case .dark: return own(ThemeCatalog.darkDefault)
        case .light: return own(ThemeCatalog.lightDefault)
        case .matchMac: return own(ThemeCatalog.systemIsDark ? ThemeCatalog.darkDefault : ThemeCatalog.lightDefault)
        case .keep: return .inConfig(UserConfigStore.path, light: !ThemeCatalog.systemIsDark)
        case .use(let source):
            return .inConfig(Self.path(of: source), light: !ThemeCatalog.systemIsDark, includesFirst: source == .conterm)
        }
    }

    // MARK: - Other apps' settings

    static func path(of source: Source) -> String {
        source == .ghostty ? SetupAssistant.ghosttyConfigPath : SetupAssistant.contermOriginalPath
    }

    /// Conterm's settings are copied, so they are offered only while there are
    /// none here to replace. Ghostty's are included, above any that are here.
    static func sources() -> [Source] {
        var found: [Source] = []
        if SetupAssistant.hasSettings(at: path(of: .ghostty)), !SetupAssistant.isLinkedToGhostty() { found.append(.ghostty) }
        if SetupAssistant.hasSettings(at: path(of: .conterm)), !SetupAssistant.hasSettings(at: UserConfigStore.path) {
            found.append(.conterm)
        }
        return found
    }

    // MARK: - Saving

    private func save(to prefs: Preferences) {
        prefs.hasLaunched = true
        prefs.hasCompletedSetup = true
        if choices.agents != start.agents {
            if choices.agents {
                do { try CxSkill.install(home: InstanceState.userHome) } catch { clog("conterm: \(error)") }
            } else {
                CxSkill.remove(home: InstanceState.userHome)
            }
        }
        for agent in found where choices.status.contains(agent) != start.status.contains(agent) {
            setStatus(agent, choices.status.contains(agent))
        }
        if choices.isBlurred != start.isBlurred {
            prefs.opaquePanes = !choices.isBlurred
            if choices.isBlurred, prefs.glassMode == .solid { prefs.glassMode = .blur }
        }
        guard let app = NSApp?.delegate as? AppDelegate else { return }
        if choices.look != start.look { save(choices.look, to: prefs, app.themes) }
        if choices.fontSize != start.fontSize, !takesOver { app.fonts.apply(size: choices.fontSize) }
        app.fonts.reload()
    }

    /// Everything comes from another app's config, the font size too.
    var takesOver: Bool { if case .use = choices.look { true } else { false } }

    private func save(_ look: Look, to prefs: Preferences, _ themes: ThemeCatalog) {
        let light = isLight
        if look != .matchMac { prefs.followSystemAppearance = false }
        prefs.themeFromConfig = false
        switch look {
        case .dark, .light:
            themes.apply(id: look == .dark ? ThemeCatalog.darkDefault : ThemeCatalog.lightDefault)
        case .matchMac:
            prefs.lightThemeID = ThemeCatalog.lightDefault
            prefs.darkThemeID = ThemeCatalog.darkDefault
            // Its observers write the theme for how macOS is now.
            prefs.followSystemAppearance = true
        case .use(let source):
            if source == .ghostty { SetupAssistant.linkGhosttyConfig() } else { SetupAssistant.copyContermConfig() }
            // Colours picked here earlier would go over the ones just chosen.
            if source == .ghostty { UserConfigStore.removeManagedThemeBlock() }
            themes.reloadCurrent()
            (NSApp.delegate as? AppDelegate)?.reloadConfigAndReapplyBlur()
            prefs.refreshPaneBlurFromConfig()
        case .keep: break
        }
        if look != .matchMac { prefs.lightGlass = light }
    }
}
