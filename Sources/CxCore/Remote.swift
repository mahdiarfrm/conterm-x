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
    /// Instead of it, and why, from a server that won't have us.
    public static let refusal = "cx-refused "

    /// Run by whatever shell the user has there, so `sh` does the looking.
    static let command = """
    exec sh -c 'for c in "$HOME/.local/share/conterm-x/Helpers/cx" /Applications/ContermX.app/Contents/Helpers/cx \
    "$HOME/Applications/ContermX.app/Contents/Helpers/cx" cx; do \
    p=$(command -v "$c") && exec "$p" proxy; done; exit 127'
    """

    public static func isValid(_ host: String) -> Bool {
        tailnetName(host) != nil ? !host.contains { $0.isWhitespace || $0 == "\0" } : SSHDial(address: host) != nil
    }

    /// The name in `ts://name`.
    public static func tailnetName(_ host: String) -> String? {
        host.hasPrefix(Tailscale.scheme) && host.count > Tailscale.scheme.count ? String(host.dropFirst(Tailscale.scheme.count)) : nil
    }
    /// What to call a machine in a sentence.
    public static func display(_ host: String) -> String {
        tailnetName(host) ?? (host.hasPrefix("ssh://") ? SSHDial(address: host)?.name : nil) ?? host
    }
    /// For `ssh`, up to the command it is to run there. Whoever asks, there are
    /// none for what isn't a name.
    private static func words(_ host: String) throws -> [String] {
        guard let dial = SSHDial(address: host) else { throw CxSocket.Failure("not a host: \(host)") }
        return dial.words
    }
    /// In a command line to be typed.
    static func quoted(_ host: String) -> String {
        host.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "@:/._-".unicodeScalars.contains($0) } ? host : "'\(host)'"
    }

    private static func greeted(_ fd: Int32, by name: String, timeout: Int) throws -> Int32 {
        var wait = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        var line: [UInt8] = [], b: UInt8 = 0
        var isSilent = false
        while line.last != 0x0A, line.count < 1000 {
            let n = read(fd, &b, 1)
            if n < 0, errno == EINTR { continue }
            isSilent = n < 0 && errno == EAGAIN
            guard n == 1 else { break }
            line.append(b)
        }
        let said = String(decoding: line, as: UTF8.self)
        guard said == greeting else {
            close(fd)
            throw CxSocket.Failure(said.hasPrefix(refusal) ? said.dropFirst(refusal.count).trimmingCharacters(in: .newlines)
                                                           : isSilent ? "\(name) does not answer" : "\(name) does not answer as Conterm X")
        }
        wait.tv_sec = 0
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        return fd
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
    public static func connect(_ host: String, unattended: Bool = false, timeout: Int = 10, onlyOwn: Bool = false) throws -> Int32 {
        guard isValid(host) else { throw CxSocket.Failure("not a host: \(host)") }
        if let name = tailnetName(host) {
            let fd = try greeted(Tailscale.connect(name, timeout: timeout, onlyOwn: onlyOwn), by: name, timeout: timeout)
            Reached.tell(host)
            return fd
        }
        // ssh won't make it, and without it there is no sharing.
        try? FileManager.default.createDirectory(atPath: NSHomeDirectory() + "/.ssh", withIntermediateDirectories: false,
                                                 attributes: [.posixPermissions: 0o700])
        var fd: Int32 = -1, errors: Int32 = -1
        let argv = try [ssh] + arguments(host, unattended: unattended, timeout: timeout) + words(host) + [command]
        let pid = withCStrings(argv) { a in
            withCStrings(ProcessInfo.processInfo.environment.map { "\($0)=\($1)" }) { e in
                unattended ? cx_spawn_piped(ssh, a, e, &fd, &errors) : cx_spawn_piped(ssh, a, e, &fd, nil)
            }
        }
        guard pid > 0 else { throw CxSocket.Failure("cannot run \(ssh): \(String(cString: strerror(errno)))") }
        defer { if errors >= 0 { close(errors) } }

        // A byte at a time, so nothing after the greeting is swallowed.
        let want = Array(greeting.utf8)
        var line: [UInt8] = [], b: UInt8 = 0
        while true {
            let n = read(fd, &b, 1)
            if n < 0 && errno == EINTR { continue }
            guard n == 1 else { break }
            line.append(b)
            if line.suffix(want.count) == want[...] {
                // It ends when the socket closes; someone has to collect it.
                Thread.detachNewThread { _ = collect(pid) }
                Reached.tell(host)
                return fd
            }
            if line.count > 1 << 16 { line.removeFirst(1 << 15) }
        }
        close(fd)
        if collect(pid) == 127 {
            throw CxSocket.Failure("\(notInstalled) \(display(host)); to install it: cx -S \(quoted(host)) install")
        }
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
        throw CxSocket.Failure(said.isEmpty ? "cannot reach Conterm X on \(display(host))" : said)
    }

    private static let notInstalled = "Conterm X is not installed on"
    /// Whether that is all that is wrong: the way there is open.
    public static func isNotInstalled(_ e: any Error) -> Bool { "\(e)".hasPrefix(notInstalled) }

    /// Seconds to wait before trying a machine again. Less and less often: a
    /// login that keeps being refused looks like an attack to the other side.
    /// The tailnet has no logins, and its machines come and go.
    public static func retryDelay(after failures: Int, to host: String = "") -> Int {
        min(5 << min(max(failures - 3, 0), 5), tailnetName(host) == nil ? 120 : 20)
    }

    /// How to run a command line on `host`, over the connection already there.
    public static func commandLine(_ host: String, _ command: String) throws -> [String] {
        try [ssh] + arguments(host, unattended: true) + words(host) + [command]
    }

    /// Runs a line of `sh` on `host` and returns what it printed. The line may
    /// hold no single quote: it is quoted for whatever shell the user has there.
    static func run(_ host: String, _ line: String, input: FileHandle = .nullDevice) throws -> String {
        // Putting it there takes a login; the tailnet has the way to it.
        let host = try tailnetName(host).map { n in
            guard let m = try Tailscale.status().find(n)?.nodes.first else { return n }
            // The built-in node is a way for Conterm X, not for ssh.
            if m.isNode { throw CxSocket.Failure("this needs ssh, which can't use the Tailscale built in here; give the name ssh knows \(n) by") }
            return m.dnsName
        } ?? host
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: ssh)
        p.arguments = try arguments(host, unattended: false) + words(host) + ["exec sh -c '\(line)'"]
        p.standardInput = input
        p.standardOutput = out
        do { try p.run() } catch { throw CxSocket.Failure("cannot run \(ssh): \(error.localizedDescription)") }
        let said = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        // What went wrong is on stderr already.
        guard p.terminationStatus == 0 else { throw CxSocket.Failure("nothing was installed on \(display(host))") }
        return String(decoding: said, as: UTF8.self)
    }

    /// Waits for a child to end. Its exit status, or -1 for a signal.
    private static func collect(_ pid: pid_t) -> Int32 {
        var s: Int32 = 0
        while waitpid(pid, &s, 0) < 0 { if errno != EINTR { return -1 } }
        return s & 0x7f == 0 ? (s >> 8) & 0xff : -1
    }

    /// `cx proxy`: joins stdin and stdout to this machine's server.
    public static func proxy(server: String) throws -> Never {
        let fd = try CxSocket.connectOrStart(server: server)
        guard CxSocket.writeAll(STDOUT_FILENO, Data(greeting.utf8)) else { exit(1) }
        // Each way by itself: a program that reads slowly holds up what is typed,
        // and not what it says.
        Thread.detachNewThread { relay(from: fd, to: STDOUT_FILENO) }
        relay(from: STDIN_FILENO, to: fd)
    }
    private static func relay(from: Int32, to: Int32) -> Never {
        var buf = [UInt8](repeating: 0, count: 65536)
        while true {
            var p = pollfd(fd: from, events: Int16(POLLIN), revents: 0)
            _ = poll(&p, 1, -1)
            let n = read(from, &buf, buf.count)
            if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard n > 0, CxSocket.writeAll(to, Data(buf[0..<n])) else { exit(0) }
        }
    }
}
