import CxCore
import CxSys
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
    private(set) var exitStatus: Int32?
    let activity = Activity()
    /// Counts reads, so a search of the screen is repeated only when it changed.
    private(set) var outputs = 0
    /// What the shell was started with, for one started beside it.
    let baseEnv: [String: String]

    private var fd: Int32 = -1
    private var writer: Writer!
    private var reader: DispatchSourceRead?
    private var readerPaused = false
    private var ending = false
    private var process: ExitWatch?
    private var buffer = [UInt8](repeating: 0, count: 65536)
    private let startDir: String?

    static let highWater = 1 << 20, lowWater = 1 << 18

    init(id: String, size: Cx.Size, cwd: String?, env: [String: String], history: Data? = nil) throws {
        self.id = id
        self.size = size
        self.startDir = cwd
        baseEnv = env
        screen = Screen(size: size)

        let pw = getpwuid(getuid())
        let home = pw.map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        let login = pw.map { String(cString: $0.pointee.pw_shell) } ?? (CxTools.isMac ? "/bin/zsh" : "/bin/sh")
        let shell = env["SHELL"].flatMap { access($0, X_OK) == 0 ? $0 : nil } ?? login
        let name = (shell as NSString).lastPathComponent
        let full = Self.environment(env, id: id, shell: shell, home: home)
        announces = switch name {
        case "zsh": full["ZDOTDIR"]?.hasSuffix("/shell-integration/zsh") == true
        case "bash": full["GHOSTTY_BASH_INJECT"] != nil
        case "fish": full["GHOSTTY_SHELL_INTEGRATION_XDG_DIR"] != nil
        default: false
        }
        // A leading dash is how a shell learns it is a login shell.
        pid = withCStrings(["-" + name] + (full["GHOSTTY_BASH_INJECT"] == nil ? [] : ["--posix"])) { argv in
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
        if let history, !history.isEmpty {
            // Before listening, so nothing in it is taken for news.
            history.withUnsafeBytes { screen.write($0) }
            Data("\u{1b}[0m\r\n".utf8).withUnsafeBytes { screen.write($0) }
        }
        screen.listen()
        screen.onMark = { [weak self] in self?.marked($0) }
        screen.onNotify = { [weak self] in self?.activity.notified($0) }
        startReading()
        process = ExitWatch(pid) { [weak self] in self?.finish() }
    }

    /// Ghostty injects its shell integration into shells it starts itself.
    /// It started `cx` here, so the injection is repeated for the real shell.
    static func environment(_ base: [String: String], id: String, shell path: String, home: String) -> [String: String] {
        var env = base
        env["CX_PANE"] = id
        // Agent hooks find the pane by this one.
        if UUID(uuidString: id) != nil { env["CONTERM_PANE_ID"] = id }
        // Last, so it only makes `cx` available and shadows nothing.
        let dirs = (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        if !dirs.contains(CxTools.directory) { env["PATH"] = (dirs + [CxTools.directory]).joined(separator: ":") }
        env["CX_SOCKET"] = CxSocket.path
        env["TERM"] = env["TERM"] ?? "xterm-256color"
        env["SHLVL"] = nil
        guard let res = env["GHOSTTY_RESOURCES_DIR"] else { return env }
        switch (path as NSString).lastPathComponent {
        case "zsh":
            let dir = res + "/shell-integration/zsh"
            if access(dir + "/.zshenv", R_OK) == 0, env["ZDOTDIR"] != dir {
                if let old = env["ZDOTDIR"] { env["GHOSTTY_ZSH_ZDOTDIR"] = old }
                env["ZDOTDIR"] = dir
            }
        // The Mac's own bash is too old for it.
        case "bash" where path != "/bin/bash" || !CxTools.isMac:
            // In POSIX mode bash reads only `ENV`; the script there leaves
            // that mode and reads the usual files itself.
            let script = res + "/shell-integration/bash/ghostty.bash"
            guard access(script, R_OK) == 0 else { break }
            if let old = env["ENV"] { env["GHOSTTY_BASH_ENV"] = old }
            env["ENV"] = script
            env["GHOSTTY_BASH_INJECT"] = "1"
            if env["HISTFILE"] == nil {
                env["HISTFILE"] = (env["HOME"] ?? home) + "/.bash_history"
                env["GHOSTTY_BASH_UNEXPORT_HISTFILE"] = "1"
            }
        case "fish":
            let dir = res + "/shell-integration"
            env["GHOSTTY_SHELL_INTEGRATION_XDG_DIR"] = dir
            let old = env["XDG_DATA_DIRS"] ?? "/usr/local/share:/usr/share"
            if !old.split(separator: ":").contains(Substring(dir)) { env["XDG_DATA_DIRS"] = dir + ":" + old }
        default: break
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
        let n = sysRead(fd, &buffer, buffer.count)
        if n > 0 {
            buffer.withUnsafeBytes { feed(UnsafeRawBufferPointer(rebasing: $0[0..<n])) }
            if let client {
                if !ending { client.send(.output, Data(buffer[0..<n])) }
                // A program printing faster than the screen can draw waits,
                // exactly as it would on a terminal of its own.
                if !ending, client.writer.pending > Self.highWater { pause() }
            }
            flushInjected()
            outputs += 1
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
        exitStatus = Int32(code)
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
        // The screen says nothing of an agent's state, so an app that just
        // drew the pane is told once it has.
        if activity.agent != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                if let self, self.activity.agent != nil { self.activity.onChange?(.agent) }
            }
        }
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

    func input(_ d: Data) {
        if d.contains(0x0D) || d.contains(0x0A) { activity.submitted() }
        writer.write(d)
    }

    // MARK: Commands

    /// Whether a program other than the shell holds the terminal.
    private var foreground: Bool { let g = tcgetpgrp(fd); return g > 0 && g != pid }
    var running: Bool { activity.running(foreground: foreground) }

    /// Types a command as soon as the shell is ready for one: at its first
    /// prompt, or after a moment for a shell that doesn't announce it. One set
    /// up to announce it may have much to load first.
    func typeWhenReady(_ command: String) {
        pendingCommand = command
        let left = created.timeIntervalSinceNow + (announces && !activity.reports ? 15 : 2)
        if activity.atInput || left <= 0 { return typePending() }
        DispatchQueue.main.asyncAfter(deadline: .now() + left) { [weak self] in self?.typePending() }
    }
    /// Started with the script that marks prompts and commands.
    private let announces: Bool
    private(set) var pendingCommand: String?
    private func typePending() {
        guard let c = pendingCommand, pid > 0 else { return }
        pendingCommand = nil
        // Pasted as one, a command of several lines runs as one.
        activity.typed = c
        let several = c.contains("\n") && activity.reports
        input(Data(((several ? "\u{1b}[200~\(c)\u{1b}[201~" : c) + "\r").utf8))
    }

    private func marked(_ m: Screen.Mark) {
        activity.mark(m)
        switch m {
        case .input: DispatchQueue.main.async { [weak self] in self?.typePending() }
        case .output: if capturing { captured = Data(); startsHere = true }
        case .finished: if captured != nil { output = render(captured!); captured = nil; capturing = false }
        case .prompt: break
        }
    }

    /// The next command's output, kept for `run`. Bounded: past the limit
    /// only the end is kept, which is where results are.
    private var capturing = false
    func captureNext() { capturing = true; output = nil }
    private(set) var output: String?
    private var captured: Data?
    private var startsHere = false
    private static let captureLimit = 4 << 20

    /// Hands output to the screen in pieces that each start at a prompt mark,
    /// so a mark's callback says exactly where in the output it was.
    private func feed(_ raw: UnsafeRawBufferPointer) {
        guard capturing else { screen.write(raw); return }
        var starts = [0]
        let mark: [UInt8] = [0x1B, 0x5D, 0x31, 0x33, 0x33, 0x3B]  // ESC ] 133 ;
        var i = 1
        while i + mark.count <= raw.count {
            if raw[i] == 0x1B, (1..<mark.count).allSatisfy({ raw[i + $0] == mark[$0] }) { starts.append(i) }
            i += 1
        }
        for (k, s) in starts.enumerated() {
            let piece = UnsafeRawBufferPointer(rebasing: raw[s..<(k + 1 < starts.count ? starts[k + 1] : raw.count)])
            startsHere = false
            screen.write(piece)
            guard captured != nil else { continue }
            var d = Data(piece)
            if startsHere {
                // Everything up to the end of the mark is not output.
                if let bel = d.firstIndex(of: 0x07) { d = Data(d[(bel + 1)...]) }
                else if let st = d.range(of: Data([0x1B, 0x5C])) { d = Data(d[st.upperBound...]) }
            }
            captured!.append(d)
            if captured!.count > Self.captureLimit { captured = Data(captured!.suffix(Self.captureLimit / 2)) }
        }
    }

    /// Output as it would read on screen: colours and redrawn lines resolved.
    private func render(_ d: Data) -> String {
        // Most output is plain lines, maybe coloured. That needs no screen,
        // whose history is limited.
        let text = String(decoding: d, as: UTF8.self)
            .replacingOccurrences(of: "\u{1b}\\[[0-9;:]*m", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\r\n", with: "\n")
        if !text.unicodeScalars.contains(where: { $0.value < 0x20 && $0 != "\n" && $0 != "\t" }) {
            return Self.trimmed(text)
        }
        let s = Screen(size: size, history: 64 << 20)
        d.withUnsafeBytes { s.write($0) }
        return Self.trimmed(s.plainText)
    }

    /// What to keep of it, or nil when nothing changed since the last time.
    func changesToSave() -> SavedPane? {
        guard outputs != savedAt else { return nil }
        savedAt = outputs
        var h = screen.history()
        // Without the empty rows under the prompt, which would push the new one
        // to the bottom of the window.
        while let last = h.last, last == 0x0A || last == 0x0D || last == 0x20 { h.removeLast() }
        // Whole lines from the end, if it is long.
        if h.count > 2 << 20 {
            h = Data(h.suffix(2 << 20))
            if let nl = h.firstIndex(of: 0x0A) { h = Data(h[(nl + 1)...]) }
        }
        return SavedPane(id: id, cwd: cwd, history: h, agent: activity.agent)
    }
    private var savedAt = 0

    /// Without the blank lines a shell leaves on its way back to the prompt.
    private static func trimmed(_ s: String) -> String {
        guard let end = s.lastIndex(where: { !$0.isWhitespace }) else { return "" }
        return String(s[...end])
    }

    // MARK: Reports from outside the pane

    private var injected: [Data] = []

    /// Adds a report to the pane's output, as if a program in it had written
    /// it, so the screen and an attached app both learn of it.
    func inject(_ report: String) {
        injected.append(Data(report.utf8))
        flushInjected()
    }
    private func flushInjected() {
        guard !injected.isEmpty, !screen.midSequence else { return }
        let all = injected
        injected = []
        for d in all {
            d.withUnsafeBytes { screen.write($0) }
            client?.send(.output, d)
        }
    }

    func kill() {
        guard pid > 0 else { return }
        let target = pid
        // A shell cannot finish exiting while its last output sits unread in
        // the pty, so a stalled client must not hold the reader back now.
        ending = true
        unpause()
        sysKill(-target, SIGHUP)
        sysKill(target, SIGHUP)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.pid == target else { return }
            sysKill(-target, SIGKILL)
            sysKill(target, SIGKILL)
        }
    }

    var cwd: String? { screen.pwd.flatMap(Self.localPath) ?? startDir }

    /// Shells report their folder as a URL naming the machine, so one inside
    /// ssh isn't mistaken for a folder here.
    static func localPath(_ reported: String) -> String? {
        if reported.hasPrefix("/") { return reported }
        guard let r = reported.range(of: "://") else { return nil }
        let rest = reported[r.upperBound...]
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        let host = rest[..<slash].lowercased()
        var name = [CChar](repeating: 0, count: 256)
        gethostname(&name, 255)
        let mine = String(cString: name).lowercased()
        func short(_ s: String) -> Substring { s.prefix { $0 != "." } }
        guard host.isEmpty || host == "localhost" || short(host) == short(mine) else { return nil }
        let path = String(rest[slash...])
        // kitty's scheme carries the path as it is.
        return reported.hasPrefix("file:") ? path.removingPercentEncoding ?? path : path
    }

    var info: Cx.PaneInfo {
        var i = Cx.PaneInfo(id: id, pid: pid, size: size, attached: client != nil,
                            cwd: cwd, title: screen.title, created: created)
        i.running = running
        i.command = activity.command
        i.exitCode = activity.exitCode
        i.agent = activity.agent
        return i
    }
}
