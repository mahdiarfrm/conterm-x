import CxCore
import CxSys
import Foundation

/// `cx doctor [FILE]`: what is installed here and whether it answers, for a report
/// that anybody may read. So it has only versions, numbers and words of our own.
func doctor(_ a: Arguments) throws {
    guard host == nil else { fail("run it there: cx doctor", 64) }
    let report = Doctor.report()
    guard let file = a.words.first else { return json ? try printJSON(["text": report]) : print(report) }
    let url = URL(fileURLWithPath: (file as NSString).expandingTildeInPath)
    guard access(url.path, F_OK) != 0 else { fail("\(file) is there already") }
    try Data((report + "\n").utf8).write(to: url, options: .withoutOverwriting)
    try finished("written to \(file)")
}

private enum Doctor {
    static func report() -> String {
        let parts = [("Versions", versions()), ("System", system()), ("Reachable", reachable()), ("Log of the server", log()), ("Crash reports", crashes())]
        return """
            Conterm X, \(ISO8601DateFormatter().string(from: Date()))
            Without names, addresses, paths and what is on the screen. In the log a … stands for them.
            """ + parts.filter { !$0.1.isEmpty }.map { "\n\n" + ([$0.0] + $0.1.map { "  " + $0 }).joined(separator: "\n") }.joined()
    }

    private static func row(_ name: String, _ value: String) -> String { name.padding(toLength: 16, withPad: " ", startingAt: 0) + value }
    private static func count(_ n: Int, _ what: String) -> String { "\(n) \(what)\(n == 1 ? "" : "s")" }

    /// The answer, or why there is none, and how long that took.
    private static let server: (info: Cx.ServerInfo?, why: String, ms: Int) = {
        let from = Pulse.now
        func ms() -> Int { Int((Pulse.now - from) * 1000) }
        do {
            let r = try request(.init(op: .server), timeout: 8)
            return (r.server, r.error == "no server is running" ? "not running" : "refuses: " + Diagnosis.plain(r.error ?? ""), ms())
        } catch { return (nil, "doesn't answer: " + Diagnosis.plain("\(error)"), ms()) }
    }()

    // MARK: Parts

    private static func versions() -> [String] {
        var out = CxTools.isMac ? [row("app", CxTools.appVersion() ?? "none that this cx is a part of")] : []
        out.append(row("cx", Cx.version))
        if let s = server.info {
            out.append(row("server", (s.version ?? "0.32.0 or older") + (s.outdated ? "; another is installed and takes over as soon as nobody is typing" : "")))
            // One of another version couldn't be served, and its shell isn't counted.
            out.append(row("holders", "\(count(s.panes, "shell")), version \(CX_HOLD_VERSION)"))
        }
        let resources = (CxTools.directory as NSString).deletingLastPathComponent + "/Resources"
        let missing = ["cxd", "cx-hold"].filter { access(CxTools.directory + "/" + $0, X_OK) != 0 }
            + [("terminfo", "terminfo"), ("ghostty", "shell integration")].filter { access(resources + "/" + $0.0, R_OK) != 0 }.map(\.1)
        out.append(row("missing parts", missing.isEmpty ? "none" : missing.joined(separator: ", ")))
        out.append(row("plugins", "\(InstalledPlugin.all.count) installed"))
        return out
    }

    private static func system() -> [String] {
        var u = utsname()
        uname(&u)
        func text<T>(_ t: T) -> String { withUnsafeBytes(of: t) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }
        let v = ProcessInfo.processInfo.operatingSystemVersionString
        var out: [String] = []
        if CxTools.isMac {
            // Version 26.1 (Build 25B78)
            out.append(row("macOS", v.replacingOccurrences(of: "Version ", with: "").replacingOccurrences(of: "Build ", with: "")))
        } else {
            let name = (try? String(contentsOfFile: "/etc/os-release", encoding: .utf8))?.split(separator: "\n").first { $0.hasPrefix("PRETTY_NAME=") }
            // Who builds a kernel can add a name to its version.
            out.append(row("Linux", (name.map { $0.dropFirst(12).trimmingCharacters(in: ["\""]) } ?? v) + ", kernel \(text(u.release).prefix { $0.isNumber || $0 == "." })"))
        }
        out.append(row("processor", text(u.machine)))
        let env = ProcessInfo.processInfo.environment, shell = ((env["SHELL"] ?? "") as NSString).lastPathComponent
        out.append(row("shell", ["zsh", "bash", "fish", "sh", "dash", "ksh", "tcsh", "nu", "elvish"].contains(shell) ? shell : "another"))
        out.append(row("run in a pane", env["CX_PANE"]?.isEmpty == false ? "yes" : "no"))
        return out
    }

    // MARK: What answers

    private static func reachable() -> [String] {
        let env = ProcessInfo.processInfo.environment
        var out: [String] = []
        if env["CX_SOCKET"]?.isEmpty == false { out.append(row("address", "another than the usual, from CX_SOCKET")) }
        guard let s = server.info else { return out + [row("server", server.why)] }
        let up = max(0, Int(Date().timeIntervalSince(s.started)))
        out.append(row("server", "answers in \(server.ms) ms, running for \(up / 86400) d \(up % 86400 / 3600) h \(up % 3600 / 60) min"))
        out.append(row("holds", "\(count(s.panes, "shell")) in \(count(s.sessions, "session"))"))
        out.append(row("at login", CxService.isInstalled ? "yes" : "no"))
        let all = (try? request(.init(op: .clients), timeout: 5).clients) ?? []
        out.append(row("connected", "\(all.count(where: \.app)) by the app, \(all.count { !$0.app }) by cx, \(all.count { $0.who != nil }) of all from other machines"))
        let t = s.tailnet, uses = ["built-in", "installed"].contains(t.uses) ? ", with the \(t.uses!) Tailscale" : ""
        out.append(row("Tailscale", (!t.on ? "off" : t.problem.map { "on, but " + Diagnosis.plain($0) } ?? (t.listening ? "on, listening" : "on, starting")) + uses))
        if let m = try? request(.init(op: .machines), timeout: 8).machines {
            out.append(row("other machines", "\(m.count) on the tailnet, \(m.count(where: \.online)) online, \(m.count { $0.online && $0.open }) that let this one in"))
        }
        if let d = try? request(.init(op: .devices), timeout: 5).devices { out.append(row("paired devices", "\(d.count)")) }
        return out
    }

    // MARK: What went wrong

    private static func log() -> [String] {
        let f = (CxSocket.path as NSString).deletingLastPathComponent + "/cxd.log"
        guard let text = FileManager.default.contents(atPath: f).map({ String(decoding: $0.suffix(256 << 10), as: UTF8.self) }) else { return [] }
        return text.split(separator: "\n").compactMap { Diagnosis.plain(line: String($0)) }.suffix(40)
    }

    private static func crashes() -> [String] {
        let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
        return Diagnosis.crashes(in: (try? FileManager.default.contentsOfDirectory(atPath: home + "/Library/Logs/DiagnosticReports")) ?? []).suffix(10)
    }
}
