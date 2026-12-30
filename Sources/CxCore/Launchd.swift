#if os(macOS)
import CxSys
import Foundation

/// Has launchd start a server, and what a server needs beside it. macOS counts what an app starts itself as part of
/// that app for good: after it has quit, the Dock lists the app as running in the
/// background, and its button to stop that would end every shell.
public enum CxLaunchd {
    /// A private server is somebody's test, and would leave its job behind;
    /// CX_LAUNCHD=1 tries this with one.
    public static func isWanted(_ socket: String) -> Bool {
        if ProcessInfo.processInfo.environment["CX_LAUNCHD"] == "1" { return true }
        // Another home than the user's is a test's too, and launchd wouldn't pass it on.
        guard (socket as NSString).deletingLastPathComponent == (CxSocket.usual as NSString).deletingLastPathComponent else { return false }
        return CxService.isReal && getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } == NSHomeDirectory()
    }

    static func label(_ server: String, socket: String) -> String {
        let name = "app.conterm-x." + (server as NSString).lastPathComponent
        guard socket != CxSocket.usual else { return name }
        // The same in every program, unlike a Hasher's.
        let sum = socket.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        return name + "." + String(sum, radix: 16)
    }

    /// What of the caller's environment the server goes by. A shell's own, with
    /// its PATH and its secrets, is no business of a job's.
    static func environment(_ all: [String: String], socket: String) -> [String: String] {
        all.filter { k, _ in
            ["LANG", "SSH_AUTH_SOCK", "SSL_CERT_FILE", "SSL_CERT_DIR"].contains(k)
                || ["http_proxy", "https_proxy", "all_proxy", "no_proxy"].contains(k.lowercased())
                || ["CX_", "LC_", "CONTERM_"].contains { k.hasPrefix($0) } && !["CX_PANE", "CX_SESSION"].contains(k)
        }
        .merging(["CX_SOCKET": socket]) { $1 }
    }

    static func job(_ label: String, _ server: String, environment: [String: String], log: String) -> [String: Any] {
        ["Label": label, "ProgramArguments": [server], "EnvironmentVariables": environment, "RunAtLoad": true,
         "ProcessType": "Interactive", "AbandonProcessGroup": true, "StandardErrorPath": log]
    }

    /// False when launchd doesn't take it, as over SSH with nobody logged in.
    static func start(_ server: String, socket: String, log: String) -> Bool {
        guard isWanted(socket) else { return false }
        let label = label(server, socket: socket), domain = "gui/\(getuid())"
        // One at a time: what follows must not end what another has just started.
        let lock = open(log + ".start", O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        defer { if lock >= 0 { close(lock) } }
        var tries = 0
        // Not for ever: the app may wait for this with its window.
        while lock >= 0, flock(lock, LOCK_EX | LOCK_NB) != 0, tries < 200 { tries += 1; usleep(10_000) }
        guard lock >= 0, tries < 200 else { return false }
        if run(["print", domain + "/" + label]) == 0 {
            // A signal nobody minds, to learn whether it runs and only doesn't
            // answer yet. To take that out would end its shells.
            if run(["kill", "URG", domain + "/" + label]) == 0 { return true }
            // One that has ended stays known, with the program and environment of then.
            _ = run(["bootout", domain + "/" + label])
        }
        return bootstrap(job(label, server, environment: environment(ProcessInfo.processInfo.environment, socket: socket), log: log))
    }

    /// A program that works for the server at `socket`, as a job that says which
    /// app it belongs to. macOS then lets it do what the user has allowed that
    /// app. Below a server, which belongs to none, it wouldn't even be asked for.
    /// It has to find out by itself when the server is gone.
    static func helper(_ arguments: [String], for socket: String, app: String?, environment: [String: String], log: String) -> [String: Any] {
        var job: [String: Any] = ["Label": label(arguments[0], socket: socket), "ProgramArguments": arguments, "EnvironmentVariables": environment,
                                  "RunAtLoad": true, "ProcessType": "Interactive", "StandardErrorPath": log]
        job["AssociatedBundleIdentifiers"] = app
        return job
    }
    /// False when launchd doesn't take it. Not on the main queue: one that is
    /// still there from before is waited for.
    public static func startHelper(_ arguments: [String], for socket: String, environment: [String: String]) -> Bool {
        let job = helper(arguments, for: socket, app: CxTools.app(), environment: environment, log: (socket as NSString).deletingLastPathComponent + "/cxd.log")
        let label = "gui/\(getuid())/" + label(arguments[0], socket: socket)
        for _ in 0..<50 where run(["print", label]) == 0 {
            _ = run(["bootout", label])
            usleep(50_000)
        }
        return bootstrap(job)
    }
    /// launchd remembers one that has ended.
    public static func forgetHelper(_ program: String, for socket: String) { _ = run(["bootout", "gui/\(getuid())/" + label(program, socket: socket)]) }

    private static func bootstrap(_ job: [String: Any]) -> Bool {
        let file = NSTemporaryDirectory() + (job["Label"] as? String ?? "") + "." + UUID().uuidString + ".plist"
        guard let data = try? PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0),
              FileManager.default.createFile(atPath: file, contents: data, attributes: [.posixPermissions: 0o600]) else { return false }
        // launchd has read it by the time it answers.
        defer { unlink(file) }
        return run(["bootstrap", "gui/\(getuid())", file]) == 0
    }

    private static func run(_ arguments: [String]) -> Int32 {
        withCStrings(["/bin/launchctl"] + arguments) { cx_run_quietly("/bin/launchctl", $0) }
    }
}
#endif
