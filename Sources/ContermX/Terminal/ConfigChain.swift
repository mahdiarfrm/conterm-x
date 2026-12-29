import Foundation

extension Ghostty.App {
    /// Which `*-inherit-working-directory` keys are on, resolved from
    /// the config chain and refreshed on every reload. libghostty applies
    /// these itself for a surface created with no explicit
    /// `working_directory`; Conterm X reads them because it hands over a
    /// cwd of its own for tabs and splits.
    struct InheritWorkingDirectory {
        var window = true
        var tab = true
        var split = true

        func applies(to context: Ghostty.SurfaceContext) -> Bool {
            switch context {
            case .window: return window
            case .tab: return tab
            case .split: return split
            }
        }
    }

    /// When true (the default), Conterm X ignores any pre-existing
    /// Ghostty config on the machine and uses only its own bundled
    /// defaults — so it looks/behaves identically everywhere. When
    /// false, it also layers in the user's ~/.config/ghostty/config
    /// (and the macOS Ghostty app's config). Read straight from
    /// UserDefaults so the config loader stays decoupled from the
    /// Preferences object. Key matches `Preferences.K.useDefaultConfig`.
    /// "Safe mode" — when ON, Conterm X ignores ALL user config
    /// (~/.config/ghostty/config AND ~/.config/conterm-x/config) and
    /// boots on the genuine Ghostty default, so a broken config
    /// can't stop the terminal from starting. Default OFF: normal
    /// mode uses the user's config (conterm config highest priority).
    nonisolated static var useDefaultGhosttyConfig: Bool {
        InstanceState.defaults.object(forKey: "conterm.useDefaultConfig")
            as? Bool ?? false
    }

    /// Whether the remote arrow-key bindings are enabled in
    /// Preferences. Read from UserDefaults so the config loader
    /// stays decoupled from the Preferences object. Key matches
    /// `Preferences.K.remoteArrowKeys`.
    nonisolated static var remoteArrowKeys: Bool {
        InstanceState.defaults.object(forKey: "conterm.sshCompatMode")
            as? Bool ?? false
    }

    /// Whether low-power rendering is enabled in Preferences. Read
    /// from UserDefaults so the config loader stays decoupled from
    /// the Preferences object. Key matches
    /// `Preferences.K.lowPowerRendering`. ON injects
    /// `window-vsync = false` so an idle terminal stops presenting
    /// on every display refresh — the dominant WindowServer cost on
    /// Conterm X's non-opaque glass window.
    nonisolated static var lowPowerRendering: Bool {
        InstanceState.defaults.object(forKey: "conterm.lowPowerRendering")
            as? Bool ?? true
    }

    /// Builds the Conterm X firstword config text — defaults that
    /// differ from Ghostty's but stay user-overridable. Loaded
    /// after the bundled default and BEFORE the user config, so a
    /// line in ~/.config/conterm-x/config wins over anything here.
    /// Settings that must always win belong in `lastwordText()`
    /// instead.
    /// `colors` are the default theme's lines, or none.
    nonisolated static func firstwordText(colors: [String] = [], opacity: Double = 1) -> String {
        return """
        # Conterm X firstword — overridable defaults.

        # Treat ⌥ as Alt for terminal input on both sides.
        # SurfaceView's translation-mods round-trip reads this value
        # via `ghostty_surface_key_translation_mods` and strips
        # Option from the character-composition pass while still
        # reporting Alt as a physical modifier — so ⌥a is encoded
        # by libghostty as ESC+a (or the kitty alt form) rather
        # than reaching the PTY as a macOS-composed `å`. Override
        # to `false` in user config to restore the platform glyph
        # composition (⌥e e → é).
        macos-option-as-alt = true

        # Selecting text copies it to the system clipboard. Ghostty's
        # macOS default is `none`; `clipboard` keeps the system
        # clipboard (and Clipboard History, fed by the write callback)
        # in step with the selection.
        copy-on-select = clipboard

        # Keep text clear of the pane's edge and round corners, and of
        # the pill at its top.
        window-padding-x = 8
        window-padding-y = \(Glass.paneTop),6

        # Below 1, the window's blurred material shows through.
        background-opacity = \(opacity)
        """ + colors.map { "\n" + $0 }.joined()
    }

    /// The default theme, unless the user's config has colours or a theme
    /// of its own. All or nothing: laid under someone's own background,
    /// our text colours could be unreadable on it.
    nonisolated static func defaultColorLines(config: String = InstanceState.configPath("config"),
                                              in dirs: [URL] = ThemeCatalog.themeDirectories()) -> [String] {
        if !useDefaultGhosttyConfig, TerminalColors.areSet(inConfig: config) { return [] }
        return ThemeCatalog.colorLines(forThemeID: ThemeCatalog.darkDefault, in: dirs)
    }

    /// What a terminal looks like now, for what is shown beside one.
    nonisolated static func shownColors(_ defaults: [String] = defaultColorLines()) -> TerminalColors {
        defaults.isEmpty && !useDefaultGhosttyConfig
            ? .inConfig(InstanceState.configPath("config"), light: InstanceState.defaults.bool(forKey: "conterm.lightGlass"))
            : TerminalColors(lines: defaults)
    }

    /// Builds the Conterm X lastword config text — the block that
    /// is applied AFTER any user config so a few correctness-only
    /// settings (shell integration, control-key encoding, word
    /// separators, etc.) always win. Lives in one place because
    /// both `init?()` and `applyConfigChain()` write the same
    /// content, and the content varies with user preferences.
    nonisolated static func lastwordText() -> String {
        // `ssh-env` is the only ssh wrapper feature Conterm X wants.
        // It pins TERM to xterm-256color for the remote, which every
        // ncurses build resolves, and forwards COLORTERM so remote
        // apps still detect true color. At least one `ssh-*` feature
        // must stay listed — the wrapper only defines itself when
        // one matches, and without it TERM crosses as xterm-ghostty.
        //
        // `ssh-terminfo` is deliberately absent. It would install
        // xterm-ghostty on the remote, but it decides the entry is
        // already present by running `infocmp` there, so a host
        // whose `infocmp` reads a different terminfo database than
        // its readline (a Homebrew-on-Linux PATH) reports success
        // and then garbles every keystroke. Conterm X forces legacy
        // xterm encoding anyway — see the keybind block below — so
        // the richer terminfo buys nothing worth that risk.
        let sshBlock = """
        shell-integration-features = cursor,sudo,title,ssh-env
        """
        // Standard xterm CSI modifier sequences for the arrows.
        // Opt-in because they displace Ghostty's `adjust_selection`
        // bindings on Shift+Arrow in every pane, local ones
        // included; the trade buys word- and line-motions inside
        // remote vim, tmux, and similar TUIs.
        let arrowBlock = remoteArrowKeys ? """

        keybind = shift+arrow_left=csi:1;2D
        keybind = shift+arrow_right=csi:1;2C
        keybind = shift+arrow_up=csi:1;2A
        keybind = shift+arrow_down=csi:1;2B
        keybind = alt+arrow_left=csi:1;3D
        keybind = alt+arrow_right=csi:1;3C
        keybind = alt+arrow_up=csi:1;3A
        keybind = alt+arrow_down=csi:1;3B
        keybind = ctrl+arrow_left=csi:1;5D
        keybind = ctrl+arrow_right=csi:1;5C
        keybind = ctrl+arrow_up=csi:1;5A
        keybind = ctrl+arrow_down=csi:1;5B
        keybind = shift+alt+arrow_left=csi:1;4D
        keybind = shift+alt+arrow_right=csi:1;4C
        keybind = shift+alt+arrow_up=csi:1;4A
        keybind = shift+alt+arrow_down=csi:1;4B
        """ : ""
        // Power: with vsync off, the renderer stops presenting on
        // every display refresh and presents only when the terminal
        // content changes. Conterm X's window is non-opaque (the glass
        // backdrop shows through), so each present forces WindowServer
        // to re-composite the whole translucent window — a continuous
        // foreground cost even on an idle pane. Empty when the
        // preference is off so libghostty keeps its `window-vsync`
        // default (on).
        let vsyncBlock = lowPowerRendering ? """

        window-vsync = false
        """ : ""
        return """
        # Conterm X lastword — functional correctness only (no taste).
        shell-integration = detect

        # Word separators for double-click word-select. Quoted so
        # whitespace (space + tab) is preserved through the config
        # parser and treated as a real boundary alongside the
        # usual shell-meta characters.
        selection-word-chars = " \\t'\\"|:;,()[]{}<>$"

        \(sshBlock)
        \(arrowBlock)
        \(vsyncBlock)

        # Force LEGACY (xterm-compatible) encoding for control keys
        # AND Escape. libghostty's Kitty CSI-u keyboard protocol
        # breaks programs that don't opt into it (Python TUIs,
        # ncurses apps, and crucially **vim over SSH** to a server
        # that lacks xterm-ghostty terminfo — Esc gets sent as
        # \\e[27u, which remote vim doesn't recognise, so you can't
        # leave insert mode to :wq). Forcing raw \\x1b makes Escape
        # work everywhere, exactly like a classic xterm.
        keybind = escape=text:\\x1b
        keybind = ctrl+a=text:\\x01
        keybind = ctrl+b=text:\\x02
        keybind = ctrl+c=text:\\x03
        keybind = ctrl+d=text:\\x04
        keybind = ctrl+e=text:\\x05
        keybind = ctrl+f=text:\\x06
        keybind = ctrl+g=text:\\x07
        keybind = ctrl+h=text:\\x08
        keybind = ctrl+i=text:\\x09
        keybind = ctrl+j=text:\\x0a
        keybind = ctrl+k=text:\\x0b
        keybind = ctrl+l=text:\\x0c
        keybind = ctrl+m=text:\\x0d
        keybind = ctrl+n=text:\\x0e
        keybind = ctrl+o=text:\\x0f
        keybind = ctrl+p=text:\\x10
        keybind = ctrl+q=text:\\x11
        keybind = ctrl+r=text:\\x12
        keybind = ctrl+s=text:\\x13
        keybind = ctrl+t=text:\\x14
        keybind = ctrl+u=text:\\x15
        keybind = ctrl+v=text:\\x16
        keybind = ctrl+w=text:\\x17
        keybind = ctrl+x=text:\\x18
        keybind = ctrl+y=text:\\x19
        keybind = ctrl+z=text:\\x1a
        # Complete the C0 control range past the a–z run. Without
        # these, Ctrl+[ / \\ / ] take libghostty's printable-Ctrl path
        # and emit Kitty CSI-u, so Ctrl+[ never reaches vim as Esc.
        # Mapping them to text: makes SurfaceView.sendKey yield to the
        # binding instead of stripping Ctrl (see `ctrl.isBinding`).
        keybind = ctrl+bracket_left=text:\\x1b
        keybind = ctrl+backslash=text:\\x1c
        keybind = ctrl+bracket_right=text:\\x1d
        # Ctrl+Space is the one remaining C0 byte (NUL) that isn't
        # keyboard-layout dependent: every layout has a space bar.
        # Readline/emacs read it as set-mark. Without the bind it takes
        # the printable-Ctrl path and reaches the shell as a literal
        # space. (Ctrl+^/_/@/? are layout-specific and left to the
        # encoder.)
        keybind = ctrl+space=text:\\x00
        # Cmd+Delete deletes to the start of the line, matching every
        # other macOS text field. \\x15 is Ctrl+U (readline
        # unix-line-discard). Without this, Super carries no C0
        # encoding and the chord reaches the shell as a bare Backspace.
        keybind = super+backspace=text:\\x15
        """
    }

    /// The `config-file` entries of a config file, resolved the way
    /// libghostty resolves them: `?` marks an optional file, quotes are
    /// stripped, `~/` expands to home, relative paths resolve against
    /// the including file's directory, and an empty value clears the
    /// list.
    nonisolated static func configFileIncludes(in path: String) -> [(path: String, optional: Bool)] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        let baseDir = (path as NSString).deletingLastPathComponent
        var result: [(path: String, optional: Bool)] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            guard key == "config-file" else { continue }
            var value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if value.isEmpty { result.removeAll(); continue }
            var optional = false
            if value.hasPrefix("?") {
                optional = true
                value.removeFirst()
            }
            if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
                value = String(value.dropFirst().dropLast())
            }
            if value.hasPrefix("~/") {
                value = (InstanceState.userHome as NSString)
                    .appendingPathComponent(String(value.dropFirst(2)))
            } else if !value.hasPrefix("/") {
                value = (baseDir as NSString).appendingPathComponent(value)
            }
            result.append(((value as NSString).standardizingPath, optional))
        }
        return result
    }

    /// The file a new user finds, with nothing in it but comments.
    nonisolated static func seedConfig(at path: String) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let seed = """
        # Conterm X config. Ghostty syntax — full reference at
        # https://ghostty.org/docs/config/reference
        #
        # Conterm X reads only THIS file (plus its bundled
        # defaults). To also pull in your Ghostty config,
        # uncomment the next line:
        #
        # config-file = \(InstanceState.userHome)/.config/ghostty/config

        # font-family = "JetBrains Mono"
        # font-size = 13
        # theme = "Tokyo Night"
        # background-opacity = 0.85
        # cursor-style = block
        #
        # Conterm X treats ⌥ as Alt by default. Uncomment to
        # restore macOS accent composition (⌥e e → é):
        # macos-option-as-alt = false
        """
        try? seed.write(toFile: path, atomically: true, encoding: .utf8)
    }
}
