import Foundation
import GhosttyKit

extension Ghostty {
    /// One-time library initialization. Must run before any other ghostty_*
    /// call. Safe to call multiple times — the second is a no-op.
    @MainActor
    static func initializeOnce() {
        struct Once { @MainActor static var done = false }
        guard !Once.done else { return }
        Once.done = true

        // Point libghostty at our bundled resources (themes,
        // shell-integration scripts). Must happen BEFORE ghostty_init
        // — libghostty reads GHOSTTY_RESOURCES_DIR once at startup.
        // Without this, shell-integration silently no-ops.
        if let path = Bundle.main.path(forResource: "ghostty", ofType: nil) {
            setenv("GHOSTTY_RESOURCES_DIR", path, 1)
        }

        // ALSO set TERMINFO to our bundled xterm-ghostty terminfo
        // entry. libghostty propagates this env var to every spawned
        // shell, which then knows how to decode the Kitty keyboard
        // protocol CSI-u sequences libghostty emits for modified
        // keys. Without this, ncurses on the user's machine falls
        // back to xterm-256color terminfo (which doesn't know
        // xterm-ghostty's extended key sequences), and zsh plugins
        // misfire on every modified-key press — symptoms include:
        //   - `e` typing 1–4 times in zsh-autosuggest setups
        //   - `Ctrl+Opt+Up` typing `;7;13~` instead of doing the
        //     terminal cursor-move it's mapped to
        //   - OSC 7 emits getting corrupted by overlapping CSI-u
        //     reads inside the shell-integration prompt cycle.
        // This is the SINGLE biggest UX difference between Ghostty.app
        // and Conterm-before-this-fix; Ghostty.app bundles + exports
        // the same terminfo at app launch.
        if let terminfoPath = Bundle.main.path(forResource: "terminfo", ofType: nil) {
            setenv("TERMINFO", terminfoPath, 1)
        }

        var args: [UnsafeMutablePointer<CChar>?] = [
            strdup("Conterm X"),
            nil,
        ]
        // ghostty_init parses argv during the call and doesn't retain it,
        // so the strdup'd entries can be released once it returns.
        defer { args.forEach { if let p = $0 { free(p) } } }
        args.withUnsafeMutableBufferPointer { buf in
            _ = ghostty_init(UInt(buf.count - 1), buf.baseAddress)
        }
    }

    /// Run the libghostty CLI action this process was started with and
    /// exit with its status. The shell integration's `ssh` wrapper runs
    /// `"$GHOSTTY_BIN_DIR/ghostty" +ssh …`; GHOSTTY_BIN_DIR is this binary's
    /// directory, where the bundle links `ghostty` to it.
    static func runCLIAction() -> Never {
        _ = ghostty_init(UInt(CommandLine.argc), CommandLine.unsafeArgv)
        ghostty_cli_try_action()
        // Reached only when libghostty found no action in the arguments.
        FileHandle.standardError.write(Data("conterm: unknown action \(CommandLine.arguments.dropFirst().first ?? "")\n".utf8))
        exit(1)
    }

    /// The version without its build metadata: `1.4.0-main+83fb956` reads
    /// `1.4.0-main`.
    @MainActor static let engine: TerminalEngine = {
        let raw = buildInfo.version
        let core = raw.split(separator: "+", maxSplits: 1).first.map(String.init) ?? raw
        // `ghostty_build_mode_e`, in header order.
        let modes = ["Debug", "Release, safe", "Release, fast", "Release, small"], mode = Int(buildInfo.mode.rawValue)
        return TerminalEngine(name: "libghostty", version: String(core.trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(14)),
                              build: modes.indices.contains(mode) ? modes[mode] : "Unknown",
                              credits: ["libghostty, the terminal core, by Mitchell Hashimoto.", "Ghostty's shell integration scripts for zsh and bash."])
    }()

    /// Library build info — useful for an about panel.
    static var buildInfo: (mode: ghostty_build_mode_e, version: String) {
        let raw = ghostty_info()
        let version = NSString(
            bytes: raw.version,
            length: Int(raw.version_len),
            encoding: NSUTF8StringEncoding
        ) as String? ?? "unknown"
        return (raw.build_mode, version)
    }
}
