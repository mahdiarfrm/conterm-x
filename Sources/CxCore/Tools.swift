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

    /// `26.1 (25B78)`, from `Version 26.1 (Build 25B78)`.
    public static var systemVersion: String {
        ProcessInfo.processInfo.operatingSystemVersionString.replacingOccurrences(of: "Version ", with: "").replacingOccurrences(of: "Build ", with: "")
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

    /// The path of a program that came with them for machines without it, as
    /// Neovim does with the app for the Mac.
    public static func bundled(_ name: String, tools: String = directory) -> String? {
        guard name.wholeMatch(of: /[a-z][a-z0-9-]*/) != nil else { return nil }
        let path = (tools as NSString).deletingLastPathComponent + "/Resources/\(name)/bin/\(name)"
        return access(path, X_OK) == 0 ? path : nil
    }

    /// The app they came in, by its identifier.
    static func app(of tools: String = directory) -> String? { plist(of: tools)["CFBundleIdentifier"] as? String }
    /// And its version.
    public static func appVersion(of tools: String = directory) -> String? { plist(of: tools)["CFBundleShortVersionString"] as? String }

    private static func plist(of tools: String) -> [String: Any] {
        let contents = URL(fileURLWithPath: tools).deletingLastPathComponent()
        guard contents.lastPathComponent == "Contents", let d = try? Data(contentsOf: contents.appendingPathComponent("Info.plist")) else { return [:] }
        return (try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any]) ?? [:]
    }

    /// What a shell needs when no pane of the app's is there to copy from: the
    /// user's basics, and the terminal the app will show it in. Nothing else of
    /// the caller's, which may be an agent with variables of its own.
    public static func basicEnvironment(tools: String = directory) -> [String: String] {
        let mine = ProcessInfo.processInfo.environment
        var env = mine.filter { k, _ in
            ["HOME", "USER", "LOGNAME", "SHELL", "PATH", "LANG", "TMPDIR", "SSH_AUTH_SOCK"].contains(k) || k.hasPrefix("LC_")
        }
        let res = (tools as NSString).deletingLastPathComponent + "/Resources"
        if access(res + "/terminfo", R_OK) == 0, access(res + "/ghostty", R_OK) == 0 {
            env["TERM"] = "xterm-ghostty"
            env["TERMINFO"] = res + "/terminfo"
            env["COLORTERM"] = "truecolor"
            env["TERM_PROGRAM"] = "ghostty"
            env["GHOSTTY_RESOURCES_DIR"] = res + "/ghostty"
        }
        return env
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
