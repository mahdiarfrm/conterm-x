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

    /// What of the caller's environment means anything on another machine.
    /// The server there supplies the rest.
    public static func travellingEnvironment() -> [String: String] {
        ProcessInfo.processInfo.environment.filter { k, _ in k == "LANG" || k.hasPrefix("LC_") }
    }
}
