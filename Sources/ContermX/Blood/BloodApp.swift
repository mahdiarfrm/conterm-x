import AppKit
import CxCore

extension Ghostty {
    static let engine = TerminalEngine(
        name: "Blood", version: Bundle.main.object(forInfoDictionaryKey: "CXEngine") as? String ?? "0.0.26", build: nil,
        credits: ["Blood, the terminal core and its renderer, by Anomaly.", "Ghostty's shell integration scripts for zsh and bash."])

    /// Shells and configs name the resources by these. Whatever the app starts gets them too.
    @MainActor
    static func initializeOnce() {
        for (k, v) in CxTools.terminalEnvironment(resources: Bundle.main.resourcePath ?? "") { setenv(k, v, 1) }
    }

    /// `ghostty +ssh`, which the shell integration runs in place of `ssh`: another machine knows
    /// `xterm-256color`, and what the terminal can do beyond it is passed on.
    static func runCLIAction() -> Never {
        var words = Array(CommandLine.arguments.dropFirst())
        guard words.first == "+ssh" else {
            FileHandle.standardError.write(Data("conterm: unknown action \(words.first ?? "")\n".utf8))
            exit(1)
        }
        words.removeFirst()
        let flags = words.prefix { $0.hasPrefix("--") && $0 != "--" }
        words.removeFirst(flags.count)
        if words.first == "--" { words.removeFirst() }
        var ssh = ["/usr/bin/env", "ssh"]
        if !flags.contains("--forward-env=false") {
            setenv("TERM", "xterm-256color", 1)
            ssh += ["-o", "SetEnv COLORTERM=truecolor", "-o", "SendEnv TERM_PROGRAM TERM_PROGRAM_VERSION"]
        }
        var argv = (ssh + words).map { strdup($0) } + [nil]
        execv(ssh[0], &argv)
        perror("ssh")
        exit(127)
    }

    /// The app's side of its terminals: the config they share.
    @MainActor
    final class App {
        nonisolated(unsafe) static var shared: App?

        private(set) var config: TerminalConfig
        var inheritWorkingDirectory: InheritWorkingDirectory { config.inherit }
        private(set) var isActive = true

        init?() {
            Ghostty.initializeOnce()
            let path = InstanceState.configPath("config")
            if !FileManager.default.fileExists(atPath: path) { App.seedConfig(at: path) }
            config = App.config()
            App.shared = self
        }
        isolated deinit { if App.shared === self { App.shared = nil } }

        /// A terminal of an app in the background has no keyboard, whatever its window thinks.
        func setFocus(_ focused: Bool) {
            isActive = focused
            for c in SurfaceRegistry.allControllers() { c.focusChanged() }
        }

        /// Reads the files again, for every terminal. Windows with a theme of their own are given it
        /// again by whoever hears of this.
        func reloadConfig() {
            TerminalSheet.shared.refresh()
            config = App.config()
            for c in SurfaceRegistry.allControllers() { c.config = config }
            NotificationCenter.default.post(name: .contermConfigReloaded, object: nil)
        }

        /// Nil is the theme all share.
        func applyTheme(_ themeID: String?, to controllers: [SurfaceController]) {
            guard !controllers.isEmpty else { return }
            let c = App.config(themeID: themeID)
            for one in controllers { one.config = c }
        }

        /// From the first to the one that wins: Ghostty's defaults, ours, the files the user's config
        /// includes, that config, what has to be as it is, and the theme of a window.
        nonisolated static func config(themeID: String? = nil, path: String = InstanceState.configPath("config")) -> TerminalConfig {
            let own = themeID.map { ThemeCatalog.colorLines(forThemeID: $0) } ?? []
            var lines: [TerminalConfig.Line] = []
            if let url = Bundle.main.url(forResource: "ghostty-default", withExtension: "conf"), let text = try? String(contentsOf: url, encoding: .utf8) {
                lines += TerminalConfig.lines(text)
            }
            let colors = own.isEmpty ? defaultColorLines() : []
            lines += TerminalConfig.lines(firstwordText(colors: colors, opacity: TerminalSheet.currentOpacity(of: shownColors(colors))))
            if !useDefaultGhosttyConfig { lines += userLines(path) }
            lines += TerminalConfig.lines(lastwordText())
            // A theme that names no cursor or selection colour shouldn't get another's.
            var config = TerminalConfig(lines: lines, isLight: InstanceState.defaults.bool(forKey: "conterm.lightGlass"))
            guard !own.isEmpty else { return config }
            config.colors = .init()
            for l in own.compactMap(TerminalConfig.line) { config.colors.take(l) }
            // The opacity depends on the colours, unless it is the user's.
            if !TerminalSheet.isSet(inConfig: path) { config.opacity = TerminalSheet.currentOpacity(of: TerminalColors(lines: own)) }
            return config
        }

        /// The files a config includes come before it, and what those include after them.
        nonisolated static func userLines(_ path: String) -> [TerminalConfig.Line] {
            func read(_ p: String, seen: Set<String>, isMain: Bool) -> [TerminalConfig.Line] {
                guard !seen.contains(p), let text = try? String(contentsOfFile: p, encoding: .utf8) else { return [] }
                let own = TerminalConfig.lines(text).filter { $0.key != "config-file" }
                let more = configFileIncludes(in: p).flatMap { read($0.path, seen: seen.union([p]), isMain: false) }
                return isMain ? more + own : own + more
            }
            return read(path, seen: [], isMain: true)
        }

        /// The window server blurs what is behind the window as `background-blur` says, within its
        /// rounded corners. AppKit's own materials have a fixed radius.
        func blurBackground(of window: NSWindow) {
            guard config.opacity < 1 || config.blur == 0 else { return }
            _ = CGSSetWindowBackgroundBlurRadius(CGSDefaultConnectionForThread(), window.windowNumber, Int32(clamping: config.blur))
        }
    }

    /// Every terminal there is.
    @MainActor
    enum SurfaceRegistry {
        private static let all = NSHashTable<SurfaceController>.weakObjects()
        static func allControllers() -> [SurfaceController] { all.allObjects }
        static func register(_ c: SurfaceController) { all.add(c) }
        static func unregister(_ c: SurfaceController) { all.remove(c) }
    }
}

@_silgen_name("CGSDefaultConnectionForThread") private func CGSDefaultConnectionForThread() -> UInt32
@_silgen_name("CGSSetWindowBackgroundBlurRadius") private func CGSSetWindowBackgroundBlurRadius(_ connection: UInt32, _ window: Int, _ radius: Int32) -> Int32
