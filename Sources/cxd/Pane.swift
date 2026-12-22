import CxCore
import CxSys
import Darwin
import Foundation

/// One shell, its pty and its screen. Everything runs on the main queue.
final class Pane {
    let id: String
    let created = Date()
    private(set) var pid: pid_t = -1
    private(set) var size: Cx.Size
    let screen: Screen
    private(set) var client: Client?
    var onExit: ((Pane) -> Void)?

    private var fd: Int32 = -1
    private var writer: Writer!
    private var reader: DispatchSourceRead?
    private var readerPaused = false
    private var ending = false
    private var process: DispatchSourceProcess?
    private var buffer = [UInt8](repeating: 0, count: 65536)
    private let startDir: String?

    static let highWater = 1 << 20, lowWater = 1 << 18

    init(id: String, size: Cx.Size, cwd: String?, env: [String: String]) throws {
        self.id = id
        self.size = size
        self.startDir = cwd
        screen = Screen(size: size)

        let pw = getpwuid(getuid())
        let home = pw.map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        let login = pw.map { String(cString: $0.pointee.pw_shell) } ?? "/bin/zsh"
        let shell = env["SHELL"].flatMap { access($0, X_OK) == 0 ? $0 : nil } ?? login
        let name = (shell as NSString).lastPathComponent
        let full = Self.environment(env, id: id, shell: name)
        // A leading dash is how a shell learns it is a login shell.
        pid = withCStrings(["-" + name]) { argv in
            withCStrings(full.map { "\($0)=\($1)" }) { envp in
                cx_spawn_pty(shell, argv, envp, cwd, home, size.cols, size.rows, size.xpix, size.ypix, &fd)
            }
        }
        guard pid > 0 else { throw CxSocket.Failure("cannot start \(shell): \(String(cString: strerror(errno)))") }
        writer = Writer(fd: fd)
        screen.onReply = { [weak self] data in
            guard let self, self.client == nil else { return }
            self.writer.write(data)
        }
        startReading()
        let p = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        p.setEventHandler { [weak self] in self?.finish() }
        process = p
        p.resume()
    }

    /// Ghostty injects its shell integration into shells it starts itself.
    /// It started `cx` here, so the injection is repeated for the real shell.
    static func environment(_ base: [String: String], id: String, shell: String) -> [String: String] {
        var env = base
        env["CX_PANE"] = id
        env["CX_SOCKET"] = CxSocket.path
        env["TERM"] = env["TERM"] ?? "xterm-256color"
        env["SHLVL"] = nil
        if shell == "zsh", let res = env["GHOSTTY_RESOURCES_DIR"] {
            let dir = res + "/shell-integration/zsh"
            if access(dir + "/.zshenv", R_OK) == 0, env["ZDOTDIR"] != dir {
                if let old = env["ZDOTDIR"] { env["GHOSTTY_ZSH_ZDOTDIR"] = old }
                env["ZDOTDIR"] = dir
            }
        }
        return env
    }

    private func startReading() {
        let r = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        r.setEventHandler { [weak self] in _ = self?.readOnce() }
        reader = r
        r.resume()
    }

    /// Returns false once there is nothing more to read for now.
    private func readOnce() -> Bool {
        let n = Darwin.read(fd, &buffer, buffer.count)
        if n > 0 {
            buffer.withUnsafeBytes { screen.write(UnsafeRawBufferPointer(rebasing: $0[0..<n])) }
            if let client {
                if !ending { client.send(.output, Data(buffer[0..<n])) }
                // A program printing faster than the screen can draw waits,
                // exactly as it would on a terminal of its own.
                if !ending, client.writer.pending > Self.highWater { pause() }
            }
            return true
        }
        if n < 0 && (errno == EINTR) { return true }
        if n == 0 || errno != EAGAIN { stopReading() }
        return false
    }

    private func pause() { if let reader, !readerPaused { reader.suspend(); readerPaused = true } }
    private func unpause() { if let reader, readerPaused { readerPaused = false; reader.resume() } }
    private func stopReading() { unpause(); reader?.cancel(); reader = nil }

    private func finish() {
        guard pid > 0 else { return }
        unpause()
        // Last words: whatever the shell printed before it exited.
        for _ in 0..<256 { if !readOnce() { break } }
        var status: Int32 = 0
        waitpid(pid, &status, 0)
        let code = (status & 0x7f) == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
        pid = -1
        process?.cancel()
        stopReading()
        writer.cancel()
        close(fd)
        if let client {
            client.send(.exit, withUnsafeBytes(of: Int32(code).littleEndian) { Data($0) })
            client.closeAfterFlush()
        }
        client = nil
        onExit?(self)
    }

    /// The newest client wins: two terminals attached at once would both
    /// answer the program's queries.
    func attach(_ new: Client, size: Cx.Size) {
        if let old = client, old !== new {
            old.send(.detach, Data())
            old.closeAfterFlush()
        }
        client = new
        resize(size)
        new.writer.onDrain = { [weak self, weak new] in
            guard let self, let new, self.client === new, new.writer.pending < Self.lowWater else { return }
            self.unpause()
        }
        unpause()
        new.send(.output, screen.replay())
    }

    func detach(_ c: Client) {
        guard client === c else { return }
        client = nil
        unpause()
    }

    func resize(_ s: Cx.Size) {
        guard s != size else { return }
        size = s
        screen.resize(s)
        _ = cx_set_winsize(fd, s.cols, s.rows, s.xpix, s.ypix)
    }

    func input(_ d: Data) { writer.write(d) }

    func kill() {
        guard pid > 0 else { return }
        let target = pid
        // A shell cannot finish exiting while its last output sits unread in
        // the pty, so a stalled client must not hold the reader back now.
        ending = true
        unpause()
        Darwin.kill(-target, SIGHUP)
        Darwin.kill(target, SIGHUP)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.pid == target else { return }
            Darwin.kill(-target, SIGKILL)
            Darwin.kill(target, SIGKILL)
        }
    }

    var info: Cx.PaneInfo {
        Cx.PaneInfo(id: id, pid: pid, size: size, attached: client != nil,
                    cwd: screen.pwd ?? startDir, title: screen.title, created: created)
    }
}
