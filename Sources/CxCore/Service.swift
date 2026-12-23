import CxSys
import Foundation

/// Starts the server at login and keeps it there, through what the system has
/// for that: a launch agent, or a systemd user service.
public enum CxService {
    static let label = "app.conterm-x.server"

    static var file: String {
        #if os(macOS)
        NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist"
        #else
        NSHomeDirectory() + "/.config/systemd/user/conterm-x.service"
        #endif
    }

    /// The unit of the Linux package, for its server, and the link that systemd
    /// makes when someone enables it.
    static let packaged = (unit: "/usr/lib/systemd/user/conterm-x.service", server: "/usr/lib/conterm-x/Helpers/cxd")
    static var enabled: String { (file as NSString).deletingLastPathComponent + "/default.target.wants/conterm-x.service" }

    /// Only the real server; a private one is somebody's test.
    static var isReal: Bool { (ProcessInfo.processInfo.environment["CX_SOCKET"] ?? "").isEmpty || CxSocket.isDefault }
    public static var isInstalled: Bool {
        isReal && (access(file, F_OK) == 0 || (!CxTools.isMac && access(enabled, F_OK) == 0))
    }

    static func contents(server: String, log: String, isMac: Bool) throws -> Data {
        guard isMac else {
            return Data("""
            [Unit]
            Description=Conterm X session server

            [Service]
            ExecStart="\(server)"
            Restart=on-failure
            KillMode=process

            [Install]
            WantedBy=default.target

            """.utf8)
        }
        let plist: [String: Any] = ["Label": label, "ProgramArguments": [server], "RunAtLoad": true, "ProcessType": "Interactive",
                                    // Told to stop, it stays stopped; crashed, it comes back.
                                    "KeepAlive": ["SuccessfulExit": false], "AbandonProcessGroup": true, "StandardErrorPath": log]
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    public static func install(server: String) throws {
        guard isReal else { throw CxSocket.Failure("CX_SOCKET is set: only the usual server starts at login") }
        // The package has a unit for its own server; one here would hide it,
        // and stay behind when the package goes.
        if CxTools.isMac || server != packaged.server || access(packaged.unit, F_OK) != 0 {
            let dir = (file as NSString).deletingLastPathComponent
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let log = (CxSocket.path as NSString).deletingLastPathComponent + "/cxd.log"
            try contents(server: server, log: log, isMac: CxTools.isMac).write(to: URL(fileURLWithPath: file), options: .atomic)
        }
        #if os(macOS)
        _ = run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"])
        guard run("/bin/launchctl", ["bootstrap", "gui/\(getuid())", file]) == 0 else { throw CxSocket.Failure("launchd did not take it") }
        #else
        _ = run("/usr/bin/env", ["systemctl", "--user", "daemon-reload"])
        guard run("/usr/bin/env", ["systemctl", "--user", "enable", "--now", "conterm-x"]) == 0 else { throw CxSocket.Failure("systemd did not take it") }
        #endif
    }

    public static func uninstall() throws {
        guard isInstalled else { return }
        // The file only: stopping the job would end the shells with it.
        #if !os(macOS)
        _ = run("/usr/bin/env", ["systemctl", "--user", "disable", "conterm-x"])
        #endif
        if access(file, F_OK) == 0 { try FileManager.default.removeItem(atPath: file) }
    }

    private static func run(_ tool: String, _ arguments: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}
