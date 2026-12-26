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
    /// Every terminal showing the pane. The last is the one in use: it answers
    /// the program's questions, which two would answer twice.
    private(set) var clients: [Client] = []
    var client: Client? { clients.last }
    private var sizes: [ObjectIdentifier: Cx.Size] = [:]
    /// Terminals with fewer rows than the pane. What the program prints would
    /// be scrambled there, so they are sent pictures of the screen.
    private var pictured: Set<ObjectIdentifier> = []
    private var picturing = false
    /// Terminals that read slower than the program prints. They get pictures
    /// too, and everything anew once the program is quiet.
    private var behind: Set<ObjectIdentifier> = []
    private var catchingUp = false
    /// The name it was given.
    var label: String?
    /// Signs what programs here say about resuming.
    private let token = (0..<4).map { _ in String(UInt64.random(in: .min ... .max), radix: 36) }.joined()
    private var scanner = OSCScanner()
    private(set) var resume: ResumeReport?
    var onExit: ((Pane) -> Void)?
    var onOutput: (() -> Void)?
    private(set) var printedAt: Date?
    var line: String? { screen.lastLine(prompt: !running && (activity.atInput || !activity.reports)) }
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
        var full = Self.environment(env, id: id, shell: shell, home: home)
        full["OSC7577_TOKEN"] = token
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
            // One that is behind hasn't seen the question.
            guard let self, self.client.map({ self.behind.contains(ObjectIdentifier($0)) }) ?? true else { return }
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
            if !ending, !clients.isEmpty {
                let d = Data(buffer[0..<n])
                for c in clients where follows(c) { c.send(.output, d) }
                picture()
                holdBack()
            }
            for r in buffer.withUnsafeBytes({ scanner.push(UnsafeRawBufferPointer(rebasing: $0[0..<n])) }) { reported(r) }
            flushInjected()
            outputs += 1
            return true
        }
        if n < 0 && (errno == EINTR) { return true }
        if n == 0 || errno != EAGAIN { stopReading() }
        return false
    }

    private func follows(_ c: Client) -> Bool {
        !pictured.contains(ObjectIdentifier(c)) && !behind.contains(ObjectIdentifier(c))
    }

    /// A program printing faster than the screen can draw waits, exactly as it
    /// would on a terminal of its own. It doesn't wait long for one terminal
    /// while another keeps up, nor for one that has stopped reading.
    private func holdBack() {
        guard !readerPaused, clients.contains(where: { follows($0) && $0.writer.pending > Self.highWater }) else { return }
        pause()
        pauses += 1
        // Any terminal can be slow for a moment.
        review(pauses, after: 0.05, [:])
    }
    /// Looks at who keeps the program waiting. `before` is what each had yet to
    /// read the last time.
    private func review(_ pause: Int, after delay: Double, _ before: [ObjectIdentifier: Int]) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, readerPaused, pauses == pause else { return }
            let slow = clients.filter { self.follows($0) && $0.writer.pending >= Self.lowWater }
            let left = Dictionary(uniqueKeysWithValues: slow.map { (ObjectIdentifier($0), $0.writer.pending) })
            let othersKeepUp = clients.contains { self.follows($0) && $0.writer.pending < Self.lowWater }
            for c in slow where othersKeepUp || before[ObjectIdentifier(c)] == left[ObjectIdentifier(c)] { leaveBehind(c) }
            if clients.contains(where: { self.follows($0) && $0.writer.pending >= Self.lowWater }) { review(pause, after: 2, left) } else { unpause() }
        }
    }
    /// Tells one pause from the next.
    private var pauses = 0

    private func leaveBehind(_ c: Client) {
        guard behind.insert(ObjectIdentifier(c)).inserted else { return }
        c.send(.output, Data("\u{1b}c\u{1b}[3J".utf8))
        catchUp()
    }

    /// Not while the program still prints a lot: the whole history again and
    /// again would keep a slow terminal behind for good.
    private func catchUp() {
        guard !behind.isEmpty, !catchingUp else { return }
        catchingUp = true
        let before = outputs
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            catchingUp = false
            guard outputs == before else { return catchUp() }
            for c in clients where c.writer.pending == 0 && behind.remove(ObjectIdentifier(c)) != nil {
                if follows(c) { redraw(c) }
            }
        }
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
        for c in clients {
            if behind.remove(ObjectIdentifier(c)) != nil, follows(c) { redraw(c) }
            c.send(.exit, withUnsafeBytes(of: Int32(code).littleEndian) { Data($0) })
            c.closeAfterFlush()
        }
        clients = []
        onExit?(self)
    }

    /// As the program in it last set it.
    var title: String? { screen.title }

    /// Adds a terminal. All show the same, as wide as the narrowest and as high
    /// as the one in use.
    func attach(_ new: Client, size: Cx.Size) {
        clients.removeAll { $0 === new }
        clients.append(new)
        sizes[ObjectIdentifier(new)] = size
        fit()
        new.writer.onDrain = { [weak self, weak new] in
            guard let self else { return }
            if let new, new.writer.pending == 0, self.behind.contains(ObjectIdentifier(new)) {
                self.picture()
                self.catchUp()
            }
            guard !self.clients.contains(where: { self.follows($0) && $0.writer.pending >= Self.lowWater }) else { return }
            self.unpause()
        }
        unpause()
        new.send(.output, screen.replay(rows: size.rows))
        // The screen says nothing of an agent's state, so an app that just
        // drew the pane is told once it has.
        if activity.agent != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                if let self, self.activity.agent != nil { self.activity.onChange?(.agent) }
            }
        }
    }

    func detach(_ c: Client) {
        guard clients.contains(where: { $0 === c }) else { return }
        clients.removeAll { $0 === c }
        sizes[ObjectIdentifier(c)] = nil
        pictured.remove(ObjectIdentifier(c))
        behind.remove(ObjectIdentifier(c))
        fit()
        unpause()
    }

    func resize(_ s: Cx.Size, for c: Client) {
        sizes[ObjectIdentifier(c)] = s
        // Someone is at it: its window or its keyboard changed.
        if !use(c) { fit() }
    }

    /// Makes it the one in use. False if it was already.
    private func use(_ c: Client) -> Bool {
        guard clients.last !== c, let i = clients.firstIndex(where: { $0 === c }) else { return false }
        clients.append(clients.remove(at: i))
        let before = size, wasPicture = pictured.contains(ObjectIdentifier(c))
        fit()
        // It showed the pane at another height, with its lines elsewhere.
        if size.rows != before.rows, !wasPicture { redraw(c) }
        return true
    }

    /// Everything anew, for a terminal that has shown something else.
    private func redraw(_ c: Client) {
        // It gets that anyway, once it has caught up.
        guard !behind.contains(ObjectIdentifier(c)) else { return }
        c.send(.output, Data("\u{1b}c\u{1b}[3J".utf8) + screen.replay(rows: sizes[ObjectIdentifier(c)]?.rows))
    }

    /// Shows the end of the screen to those that are too low for all of it or
    /// too slow. At most so often: nobody types there.
    private func picture() {
        guard !(pictured.isEmpty && behind.isEmpty), !picturing else { return }
        picturing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            picturing = false
            // One that hasn't drawn the last yet gets the next.
            var waits = false
            for c in clients where !follows(c) {
                guard let rows = sizes[ObjectIdentifier(c)]?.rows else { continue }
                // One that is behind says when it has room: it may never.
                if c.writer.pending > 0 { waits = waits || !behind.contains(ObjectIdentifier(c)) } else { c.send(.output, screen.picture(rows: Int(rows))) }
            }
            if waits { picture() }
        }
    }

    private func fit() {
        guard var s = clients.last.flatMap({ sizes[ObjectIdentifier($0)] }) else { return }
        for o in sizes.values where o != s {
            if o.cols < s.cols { s.cols = o.cols; s.xpix = o.xpix }
        }
        if s != size {
            size = s
            screen.resize(s)
            _ = cx_set_winsize(fd, s.cols, s.rows, s.xpix, s.ypix)
        }
        for c in clients {
            let id = ObjectIdentifier(c)
            guard let own = sizes[id] else { continue }
            if own.rows < size.rows {
                // Reset, it reports no mouse and no focus for a program it
                // doesn't show.
                if pictured.insert(id).inserted { c.send(.output, Data("\u{1b}c\u{1b}[3J".utf8)) }
            } else if pictured.remove(id) != nil { redraw(c) }
        }
        picture()
    }

    func input(_ d: Data) {
        if d.contains(0x0D) || d.contains(0x0A) { activity.submitted() }
        writer.write(d)
    }

    /// Typed at one of the terminals, or its answer to a program's question.
    func input(_ d: Data, from c: Client) {
        if clients.count > 1, clients.last !== c {
            if Self.isAnswer(d) || Self.isMotion(d) { return }
            // Whoever types has it from now on.
            _ = use(c)
        }
        input(d)
    }

    /// Whether the mouse only moved over it: `ESC [ < button ; …`, where 32 is
    /// for motion.
    static func isMotion(_ d: Data) -> Bool {
        let b = [UInt8](d.prefix(8))
        guard b.count > 3, b[0] == 0x1B, b[1] == 0x5B, b[2] == 0x3C else { return false }
        return Int(String(decoding: b[3...].prefix { 0x30...0x39 ~= $0 }, as: UTF8.self)).map { $0 & 32 != 0 } ?? false
    }

    /// Whether a terminal sent this by itself: a status, colour or cursor
    /// report, or that it gained or lost focus.
    static func isAnswer(_ d: Data) -> Bool {
        let b = [UInt8](d.prefix(64))
        guard b.count > 2, b[0] == 0x1B else { return false }
        if b[1] == 0x5D || b[1] == 0x50 || b[1] == 0x5F { return true }
        guard b[1] == 0x5B else { return false }
        if b[2] == 0x3F || b[2] == 0x3E { return true }
        if b.count == 3, b[2] == 0x49 || b[2] == 0x4F { return true }
        guard let end = b.dropFirst(2).first(where: { 0x40...0x7E ~= $0 }) else { return false }
        return [0x52, 0x6E, 0x63, 0x74].contains(end)   // R n c t
    }

    private func reported(_ r: String) {
        let body = r.dropFirst(5)
        if r.hasPrefix("7577;") {
            switch ResumeReport.read(body, token: token) {
            case .ignored: break
            case .clear(let pid): if resume?.pid == pid { resume = nil; changed = true }
            case .set(let new): if resume != new { resume = new; changed = true }
            }
        } else if body == "?" {
            writer.write(Data(ProgramStatus.answer.utf8))
        } else if activity.reported(body) {
            // An app follows agents by what their hooks print.
            tell(activity.agent)
        }
    }
    private func tell(_ a: Cx.Agent?) {
        inject("\u{1b}]9;conterm-agent:\(a?.tool ?? "generic"):\(a.map { ["ready": "idle", "working": "prompt"][$0.phase.rawValue] ?? "attention" } ?? "end"):\u{07}")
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
    /// Before its first prompt, for as long as one can be waited for.
    var isStarting: Bool { !activity.reports && -created.timeIntervalSinceNow < (announces ? 15 : 2) }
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
        if case .prompt = m { forgetResume() }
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
        printedAt = Date()
        onOutput?()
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
        guard outputs != savedAt || changed else { return nil }
        savedAt = outputs
        changed = false
        var h = screen.history()
        // Without the empty rows under the prompt, which would push the new one
        // to the bottom of the window.
        while let last = h.last, last == 0x0A || last == 0x0D || last == 0x20 { h.removeLast() }
        // Whole lines from the end, if it is long.
        if h.count > 2 << 20 {
            h = Data(h.suffix(2 << 20))
            if let nl = h.firstIndex(of: 0x0A) { h = Data(h[(nl + 1)...]) }
        }
        return SavedPane(id: id, cwd: cwd, history: h, agent: activity.agent, resume: resume, label: label)
    }
    private var savedAt = 0
    var changed = false

    /// Back at the prompt, a program that is gone has nothing to come back to.
    /// Asked a little later: when the Mac goes down it dies first.
    private func forgetResume() {
        guard let r = resume else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.pid > 0, self.resume == r, sysKill(r.pid, 0) != 0, errno == ESRCH else { return }
            self.resume = nil
            self.changed = true
        }
    }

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
            for c in clients where follows(c) { c.send(.output, d) }
        }
        picture()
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
        var i = Cx.PaneInfo(id: id, pid: pid, size: size, attached: !clients.isEmpty,
                            cwd: cwd, title: screen.title, created: created)
        i.running = running
        i.command = activity.command
        i.exitCode = activity.exitCode
        i.agent = activity.agent
        i.label = label
        i.viewers = clients.count
        i.line = line
        i.changed = printedAt?.timeIntervalSince1970
        return i
    }
}
