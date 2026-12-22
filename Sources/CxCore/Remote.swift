import CxSys
import Foundation

/// The server on another machine, reached through the user's own `ssh`: its
/// config, keys and agent apply, and nothing listens on the network. There
/// `cx proxy` joins the connection to that machine's socket, so the protocol
/// is the same one from end to end.
public enum CxRemote {
    /// Printed by `cx proxy` once it is through. What a login script prints
    /// before it is skipped.
    public static let greeting = "cx-proxy 1\n"

    /// Run by whatever shell the user has there, so `sh` does the looking.
    static let command = """
    exec sh -c 'for c in "$HOME/.local/share/conterm-x/Helpers/cx" /Applications/ContermX.app/Contents/Helpers/cx \
    "$HOME/Applications/ContermX.app/Contents/Helpers/cx" cx; do \
    p=$(command -v "$c") && exec "$p" proxy; done; echo "cx: Conterm X is not installed on this machine" >&2; exit 127'
    """

    public static func isValid(_ host: String) -> Bool {
        // A leading dash would be read by ssh as an option.
        !host.isEmpty && !host.hasPrefix("-") && !host.contains { $0.isWhitespace || $0 == "\0" }
    }

    static func arguments(_ host: String, unattended: Bool, timeout: Int = 10) -> [String] {
        var a = ["-T", "-o", "ConnectTimeout=\(timeout)", "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=3",
                 // One login serves every pane and question to a machine.
                 "-o", "ControlMaster=auto", "-o", "ControlPersist=60", "-o", "ControlPath=~/.ssh/cx-%C"]
        // With nobody to answer, a password prompt must fail instead of wait.
        if unattended { a += ["-o", "BatchMode=yes"] }
        return a
    }

    static var ssh: String {
        ProcessInfo.processInfo.environment["CX_SSH"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/bin/ssh"
    }

    /// A socket that speaks to the server on `host`, started if need be.
    /// Blocks until it is through. Unattended, nothing is asked of the user
    /// and what ssh had to say is in the error.
    public static func connect(_ host: String, unattended: Bool = false, timeout: Int = 10) throws -> Int32 {
        guard isValid(host) else { throw CxSocket.Failure("not a host: \(host)") }
        // ssh won't make it, and without it there is no sharing.
        try? FileManager.default.createDirectory(atPath: NSHomeDirectory() + "/.ssh", withIntermediateDirectories: false,
                                                 attributes: [.posixPermissions: 0o700])
        var fd: Int32 = -1, errors: Int32 = -1
        let argv = [ssh] + arguments(host, unattended: unattended, timeout: timeout) + ["--", host, command]
        let pid = withCStrings(argv) { a in
            withCStrings(ProcessInfo.processInfo.environment.map { "\($0)=\($1)" }) { e in
                unattended ? cx_spawn_piped(ssh, a, e, &fd, &errors) : cx_spawn_piped(ssh, a, e, &fd, nil)
            }
        }
        guard pid > 0 else { throw CxSocket.Failure("cannot run \(ssh): \(String(cString: strerror(errno)))") }
        // It ends when the socket closes; someone has to collect it.
        Thread.detachNewThread { var s: Int32 = 0; while waitpid(pid, &s, 0) < 0, errno == EINTR {} }
        defer { if errors >= 0 { close(errors) } }

        // A byte at a time, so nothing after the greeting is swallowed.
        let want = Array(greeting.utf8)
        var line: [UInt8] = [], b: UInt8 = 0
        while true {
            let n = read(fd, &b, 1)
            if n < 0 && errno == EINTR { continue }
            guard n == 1 else { break }
            line.append(b)
            if line.suffix(want.count) == want[...] { return fd }
            if line.count > 1 << 16 { line.removeFirst(1 << 15) }
        }
        close(fd)
        var said = ""
        if errors >= 0 {
            // The shared connection can hold this open, so only what is there.
            _ = fcntl(errors, F_SETFL, O_NONBLOCK)
            var buf = [UInt8](repeating: 0, count: 4096)
            let n = read(errors, &buf, buf.count)
            if n > 0 {
                said = String(decoding: buf[0..<n], as: UTF8.self).split(whereSeparator: \.isNewline)
                    .last.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
            }
        }
        throw CxSocket.Failure(said.isEmpty ? "cannot reach Conterm X on \(host)" : said)
    }

    /// Seconds to wait before trying a machine again. Less and less often: a
    /// login that keeps being refused looks like an attack to the other side.
    public static func retryDelay(after failures: Int) -> Int { min(5 << min(max(failures - 3, 0), 5), 120) }

    /// `cx proxy`: joins stdin and stdout to this machine's server.
    public static func proxy(server: String) throws -> Never {
        let fd = try CxSocket.connectOrStart(server: server)
        guard CxSocket.writeAll(STDOUT_FILENO, Data(greeting.utf8)) else { exit(1) }
        var buf = [UInt8](repeating: 0, count: 65536)
        var fds = [pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0),
                   pollfd(fd: fd, events: Int16(POLLIN), revents: 0)]
        while true {
            if poll(&fds, 2, -1) < 0 { if errno == EINTR { continue }; exit(1) }
            for (i, out) in [(0, fd), (1, STDOUT_FILENO)] where fds[i].revents != 0 {
                let n = read(fds[i].fd, &buf, buf.count)
                if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
                guard n > 0, CxSocket.writeAll(out, Data(buf[0..<n])) else { exit(0) }
            }
        }
    }
}
