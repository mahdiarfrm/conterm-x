import CxSys
import Foundation

/// Where this copy of the tools is, and what came with it.
public enum CxTools {
    public static var isMac: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    /// The folder `cx` and `cxd` are in.
    public static let directory: String = {
        #if canImport(Darwin)
        var size: UInt32 = 4096
        var buf = [CChar](repeating: 0, count: 4096)
        _NSGetExecutablePath(&buf, &size)
        let me = String(cString: buf)
        #else
        let me = "/proc/self/exe"
        #endif
        return URL(fileURLWithPath: me).resolvingSymlinksInPath().deletingLastPathComponent().path
    }()

    /// What a shell needs when no pane of the app's is there to copy from: the
    /// user's basics, and the terminal the app will show it in. Nothing else of
    /// the caller's, which may be an agent with variables of its own.
    public static func basicEnvironment(tools: String = directory) -> [String: String] {
        let mine = ProcessInfo.processInfo.environment
        var env = mine.filter { k, _ in
            ["HOME", "USER", "LOGNAME", "SHELL", "PATH", "LANG", "TMPDIR", "SSH_AUTH_SOCK"].contains(k) || k.hasPrefix("LC_")
        }
        return env.merging(terminalEnvironment(resources: (tools as NSString).deletingLastPathComponent + "/Resources")) { $1 }
    }

    /// How programs know the app's terminal, with either engine. Nothing if what the variables name
    /// isn't there.
    public static func terminalEnvironment(resources: String) -> [String: String] {
        guard access(resources + "/terminfo", R_OK) == 0, access(resources + "/ghostty", R_OK) == 0 else { return [:] }
        return ["TERM": "xterm-ghostty", "TERMINFO": resources + "/terminfo", "COLORTERM": "truecolor",
                "TERM_PROGRAM": "ghostty", "GHOSTTY_RESOURCES_DIR": resources + "/ghostty"]
    }

    /// The caller's environment for a shell of its own, without what an agent
    /// sets for the commands it runs. Started from one, even by way of the app,
    /// the shell would have no colours, and an agent in it would take itself for
    /// a child of the first. The shell's own files can still set any of these.
    public static func inheritedEnvironment(_ all: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        let agents: Set = ["NO_COLOR", "FORCE_COLOR", "AI_AGENT", "CLAUDECODE", "CLAUDE_PROJECT_DIR", "CLAUDE_PLUGIN_ROOT", "CLAUDE_PLUGIN_DATA",
                           "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SESSION_ID", "CLAUDE_CODE_MESSAGING_SOCKET", "CLAUDE_CODE_MESSAGING_TOKEN",
                           "CLAUDE_CODE_CHILD_NOTES_DIR", "CLAUDE_CODE_LAUNCHED_BY_SESSION_IDS"]
        return all.filter { k, _ in !agents.contains(k) }
    }

    /// What of the caller's environment means anything on another machine.
    /// The server there supplies the rest.
    public static func travellingEnvironment() -> [String: String] {
        ProcessInfo.processInfo.environment.filter { k, _ in k == "LANG" || k.hasPrefix("LC_") }
    }
}
