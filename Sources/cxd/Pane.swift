import CxCore
import CxSys
import Foundation

/// A program, its pty and its screen: a shell, or what a block of another type
/// runs. Everything runs on the main queue.
final class Pane {
    let id: String
    let created: Date
    private(set) var pid: pid_t = -1
    private(set) var size: Cx.Size
    let screen: Screen
    /// The terminals that show it.
    let viewers: Viewers
    var isShown: Bool { !viewers.isEmpty }
    /// The name it was given.
    var label: String? { didSet { keep(); onState?() } }
    /// Signs what programs here say about resuming.
    private let token: String
    private var scanner = OSCScanner()
    private(set) var resume: ResumeReport? { didSet { keep() } }
    var onExit: ((Pane) -> Void)?
    var onOutput: (() -> Void)?
    /// Something in its state is another, besides what `activity` tells.
    var onState: (() -> Void)?
    var onEvent: ((String, JSON) -> Void)?
    var onClosed: ((Int32?) -> Void)?
    /// Another pane with that name.
    var sharesName: ((String) -> String?)?
    private(set) var printedAt: Date?
    var line: String? { screen.lastLine(prompt: !running && (activity.atInput || !activity.reports)) }
    private(set) var exitStatus: Int32?
    /// How the last program to end did, also once another runs.
    private(set) var lastStatus: Int32 = 0
    let activity: Activity
    /// Counts reads, so a search of the screen is repeated only when it changed.
    private(set) var outputs = 0
    /// What the shell was started with.
    let baseEnv: [String: String]
    /// Where the agents of a pane with this environment keep their files. A copy
    /// of the app for a test names a home of its own, which its shells take, and
    /// the server's is another then.
    static func home(of env: [String: String]) -> String { env["CONTERM_USER_HOME"] ?? env["HOME"] ?? NSHomeDirectory() }
    /// The same without what was meant for this one alone, for one started
    /// beside it.
    let lends: [String: String]

    /// Keeps the shell and its pty, also without this server.
    private var hold: Hold
    private var fd: Int32 { hold.pty }
    private var writer: Writer
    /// How much of the output has been dealt with.
    private var at: UInt64
    private var ending = false
    private var startDir: String?
    /// The folder it was opened in, also when the machine went down since: it
    /// came back in the one it was in then. Nil when that isn't known.
    private(set) lazy var from: String? = {
        let folder = startDir ?? Self.home(of: baseEnv)
        // As a shell that starts there says it.
        guard let real = realpath(folder, nil) else { return folder }
        defer { free(real) }
        return String(cString: real)
    }()
    func comesBack(from before: SavedPane?) {
        guard let before else { return }
        label = before.label
        from = before.from
        activity.recall(did: before.did)
    }
    /// Runs one program rather than a shell to type commands into.
    let isProgram: Bool
    /// Whether it stays, screen and viewers and all, when its program ends.
    var stays: (() -> Bool)?
    /// Its program ended and it stayed.
    var onEnded: ((Int32) -> Void)?
    /// How often it has ended, for who waits for the next time.
    private(set) var endings = 0
    private var startedAt = Date()

    static let highWater = 1 << 20, lowWater = 1 << 18

    init(id: String, size: Cx.Size, cwd: String?, env lent: [String: String], own: [String: String] = [:],
         history: Data? = nil, command: String? = nil) throws {
        self.id = id
        self.size = size
        self.startDir = cwd
        let env = lent.merging(own) { $1 }
        baseEnv = env
        lends = lent
        created = Date()
        token = (0..<4).map { _ in String(UInt64.random(in: .min ... .max), radix: 36) }.joined()
        activity = Activity()
        screen = Screen(size: size)
        viewers = Viewers(of: screen)
        at = 0

        isProgram = command != nil
        (hold, announces) = try Self.start(command, id: id, token: token, cwd: cwd, env: env, size: size)
        pid = hold.pid
        writer = Writer(fd: hold.pty)
        if let history, !history.isEmpty {
            history.withUnsafeBytes { screen.write($0) }
            Data("\u{1b}[0m\r\n".utf8).withUnsafeBytes { screen.write($0) }
            // The program didn't print it, so only a snapshot has it.
            snapshot()
        }
        noteSize()
        keepNow()
        begin()
    }

    private static func start(_ command: String?, id: String, token: String, cwd: String?, env: [String: String], size: Cx.Size) throws -> (Hold, announces: Bool) {
        let pw = getpwuid(getuid())
        let home = pw.map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        let login = pw.map { String(cString: $0.pointee.pw_shell) } ?? (CxTools.isMac ? "/bin/zsh" : "/bin/sh")
        let shell = env["SHELL"].flatMap { access($0, X_OK) == 0 ? $0 : nil } ?? login
        let name = (shell as NSString).lastPathComponent
        var full = environment(env, id: id, shell: shell, home: home, integrates: command == nil)
        full["OSC7577_TOKEN"] = token
        // A leading dash is how a shell learns it is a login shell, which
        // finds the programs that the user finds.
        guard command == nil else {
            return (try Hold(shell: shell, argv: ["-" + name, "-c", command!], env: full, cwd: cwd, home: home, size: size), false)
        }
        let announces = switch name {
        case "zsh": full["ZDOTDIR"]?.hasSuffix("/shell-integration/zsh") == true
        case "bash": full["GHOSTTY_BASH_INJECT"] != nil
        case "fish": full["GHOSTTY_SHELL_INTEGRATION_XDG_DIR"] != nil
        default: false
        }
        return (try Hold(shell: shell, argv: ["-" + name] + (full["GHOSTTY_BASH_INJECT"] == nil ? [] : ["--posix"]),
                         env: full, cwd: cwd, home: home, size: size), announces)
    }

    /// Runs another program where the last one ended. Who looks on goes on
    /// doing so.
    func restart(_ command: String?, cwd: String?, env: [String: String]) throws {
        guard pid <= 0 else { return }
        let (new, _) = try Self.start(command, id: id, token: token, cwd: cwd ?? startDir, env: env, size: size)
        hold = new
        writer = Writer(fd: new.pty)
        pid = new.pid
        at = 0
        exitStatus = nil
        ending = false
        viewers.letGo()
        startDir = cwd ?? startDir
        startedAt = Date()
        scanner = OSCScanner()
        lastKept = nil
        // The new holder has none of what is on the screen.
        snapshot()
        noteSize()
        keepNow()
        listen()
        onState?()
    }

    /// Takes over a shell that an earlier server started. Its screen comes from
    /// the last snapshot and what was printed since.
    init(_ hold: Hold) {
        let kept = Kept.read(hold.meta)
        self.hold = hold
        id = kept.id
        pid = hold.pid
        created = kept.created
        startDir = kept.startDir
        baseEnv = kept.baseEnv
        lends = kept.lends ?? kept.baseEnv
        token = kept.token
        announces = kept.announces
        isProgram = kept.isProgram ?? false
        startedAt = kept.created
        activity = Activity(kept.activity)
        writer = Writer(fd: hold.pty)
        let from = cx_ring_base(hold.ring), seen = cx_ring_seen(hold.ring)
        let before = hold.withSnapshot { Screen(snapshot: $0) } ?? nil
        if before == nil, from > 0 { log("no screen of \(kept.id) from before; it goes on with what was printed since") }
        var sizes: [cx_ring_size] = [], next = cx_ring_size()
        while cx_ring_size_from(hold.ring, from, UInt32(sizes.count), &next) != 0 { sizes.append(next) }
        func size(_ s: cx_ring_size) -> Cx.Size { .init(cols: s.cols, rows: s.rows, xpix: s.xpix, ypix: s.ypix) }
        self.size = sizes.last.map(size) ?? kept.size
        screen = before ?? Screen(size: sizes.first.map(size) ?? kept.size)
        viewers = Viewers(of: screen)
        at = from
        label = kept.label
        resume = kept.resume
        pendingCommand = kept.pendingCommand
        // The last server has answered and told of all this already.
        while at < seen {
            while let s = sizes.first, s.at <= at { screen.resize(size(s)); sizes.removeFirst() }
            let part = hold.output(from: at, to: min(seen, sizes.first?.at ?? seen))
            guard !part.isEmpty else { break }
            screen.write(part)
            _ = scanner.push(part)
            at += UInt64(part.count)
        }
        sizes.forEach { screen.resize(size($0)) }
        savedAt = -1
        if let folder = kept.from { self.from = folder }
        begin()
        activity.resumed(title: screen.title)
        if let c = pendingCommand { typeWhenReady(c) }
    }

    /// What the next server is told of the pane besides its output.
    private struct Kept: Codable, Equatable {
        var id: String, created: Date, startDir: String?, baseEnv: [String: String], token: String, announces: Bool
        var isProgram: Bool?
        /// Unless it is all of `baseEnv`.
        var lends: [String: String]?
        var size: Cx.Size, label: String?, resume: ResumeReport?, pendingCommand: String?, activity: Activity.State
        var from: String?

        /// As much as can be read of what another version left. Its shell runs
        /// on either way, and nobody could get to one that wasn't taken over.
        static func read(_ d: Data) -> Kept {
            if let all = try? JSONDecoder().decode(Kept.self, from: d) { return all }
            let parts = (try? JSONDecoder().decode([String: JSON].self, from: d)) ?? [:]
            func part<T: Decodable>(_ key: String) -> T? {
                parts[key].flatMap { try? JSONEncoder().encode($0) }.flatMap { try? JSONDecoder().decode(T.self, from: $0) }
            }
            return Kept(id: part("id") ?? UUID().uuidString, created: part("created") ?? Date(), startDir: part("startDir"), baseEnv: part("baseEnv") ?? [:],
                        token: part("token") ?? UUID().uuidString, announces: part("announces") ?? false, isProgram: part("isProgram"), lends: part("lends"),
                        size: part("size") ?? Cx.Size(cols: 80, rows: 24), label: part("label"), resume: part("resume"),
                        pendingCommand: nil, activity: part("activity") ?? .init(), from: part("from"))
        }
    }
    private var lastKept: Kept?
    private var keeping = false
    /// Soon, so that several changes make one message.
    private func keep() {
        guard !keeping else { return }
        keeping = true
        DispatchQueue.main.async { [weak self] in
            self?.keeping = false
            self?.keepNow()
        }
    }
    private func keepNow() {
        guard pid > 0 else { return }
        let k = Kept(id: id, created: created, startDir: startDir, baseEnv: baseEnv, token: token, announces: announces, isProgram: isProgram,
                     lends: lends == baseEnv ? nil : lends,
                     size: size, label: label, resume: resume, pendingCommand: pendingCommand, activity: activity.state, from: from)
        guard k != lastKept, let d = try? JSONEncoder().encode(k) else { return }
        lastKept = k
        hold.keep(d)
    }

    private func snapshot() {
        guard let sent = screen.withSnapshot({ hold.keep(snapshot: $0, at: at) }), sent else {
            // Better a screen that begins later than a program that waits.
            hold.keep(snapshot: UnsafeRawBufferPointer(start: nil, count: 0), at: at)
            return log("no snapshot of \(id)")
        }
    }
    private func noteSize() {
        let s = cx_ring_size(at: at, cols: size.cols, rows: size.rows, xpix: size.xpix, ypix: size.ypix)
        if cx_ring_add_size(hold.ring, s) == 0 { needsSnapshot = true }
    }
    /// Its last sizes were too many to note.
    private var needsSnapshot = false

    private func begin() {
        viewers.size = { [weak self] in self?.size ?? .init(cols: 80, rows: 24, xpix: 0, ypix: 0) }
        viewers.away = { [weak self] in self.flatMap { p in p.way.map { ($0, p.startDir) } } }
        viewers.onSize = { [weak self] in self?.take($0) }
        viewers.onRoom = { [weak self] in DispatchQueue.main.async { self?.consume() } }
        screen.onReply = { [weak self] data in
            if let self, !self.viewers.answers { self.writer.write(data) }
        }
        // Only now, so nothing from before is taken for news.
        screen.listen()
        screen.onMark = { [weak self] in self?.marked($0) }
        screen.onNotify = { [weak self] body in
            guard let self else { return }
            if let r = body.range(of: "conterm-agent:") {
                let parts = body[r.upperBound...].split(separator: ":", maxSplits: 2)
                if parts.count == 3, parts[1] == "tool" { self.onTool?(String(parts[2])) }
            }
            self.activity.notified(body)
        }
        activity.screen = { [weak self] in self?.screen.shown ?? "" }
        activity.home = Self.home(of: baseEnv)
        listen()
    }
    private func listen() {
        hold.onNews = { [weak self] in self?.consume() }
        hold.listen()
    }

    /// Ghostty injects its shell integration into shells it starts itself.
    /// It started `cx` here, so the injection is repeated for the real shell.
    static func environment(_ base: [String: String], id: String, shell path: String, home: String, integrates: Bool = true) -> [String: String] {
        var env = base
        env["CX_PANE"] = id
        // Agent hooks find the pane by this one.
        if UUID(uuidString: id) != nil { env["CONTERM_PANE_ID"] = id }
        // Last, so it only makes `cx` available and shadows nothing. But before
        // another copy, whose `cx` would be there if this one was started in a
        // pane of it, and may be older than what is asked of it here.
        var dirs = (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        let own = CxTools.directory, other = dirs.firstIndex { $0 != own && access($0 + "/cxd", X_OK) == 0 } ?? dirs.endIndex
        if !dirs[..<other].contains(own) { dirs.insert(own, at: other); env["PATH"] = dirs.joined(separator: ":") }
        env["CX_SOCKET"] = CxSocket.path
        env["TERM"] = env["TERM"] ?? "xterm-256color"
        env["SHLVL"] = nil
        guard integrates, let res = env["GHOSTTY_RESOURCES_DIR"] else { return env }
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

    /// Deals with what the program has printed. Never with all of it at once:
    /// the other panes want their turn.
    private func consume() {
        // What a shell printed before it ended goes to everyone, as fast as it
        // may: no program is there to wait.
        let status = hold.exitStatus
        if status != nil || hold.isLost { viewers.letGo() }
        for _ in 0..<4 {
            guard !viewers.areFull, pid > 0 else { return }
            let part = hold.output(from: at, to: .max)
            guard !part.isEmpty else {
                if let status { return finish(status) }
                // The holder was killed. The shell loses its terminal with it.
                if hold.isLost { finish(1 << 8) }
                return
            }
            printed(part)
            at += UInt64(part.count)
            if activity.state != lastKept?.activity || resume != lastKept?.resume { keepNow() }
            // Not inside an escape code, which the listener would lose, unless
            // the program is about to have to wait.
            let kept = at - cx_ring_base(hold.ring)
            if (kept > Hold.capacity / 2 || needsSnapshot) && (!screen.midSequence || kept > Hold.capacity / 4 * 3) {
                needsSnapshot = false
                snapshot()
            }
            hold.seen(at)
        }
        DispatchQueue.main.async { [weak self] in self?.consume() }
    }

    private func printed(_ part: UnsafeRawBufferPointer) {
        feed(part)
        if !ending { viewers.show(part) }
        for r in scanner.push(part) { reported(r) }
        activity.printed(title: screen.title)
        lookForPrompt()
        flushInjected()
        outputs += 1
    }

    private func finish(_ status: Int32) {
        guard pid > 0 else { return }
        let code = (status & 0x7f) == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
        exitStatus = Int32(code)
        lastStatus = Int32(code)
        endings += 1
        pid = -1
        writer.cancel()
        goOn()
        hold.end()
        if stays?() == true { return stay(Int32(code)) }
        endViewers()
        onExit?(self)
    }
    /// Tells who looks on that there will be no more to see.
    func endViewers() { viewers.end(lastStatus) }

    private func stay(_ code: Int32) {
        // What the program had switched on would spoil what comes after it. Only
        // from the alternate screen: that also puts the cursor back to where it
        // was before, over what was printed since.
        if screen.onAlternate { inject("\u{1b}[?1049l") }
        inject("\u{1b}[?1000l\u{1b}[?1002l\u{1b}[?1003l\u{1b}[?1006l\u{1b}[?1004l\u{1b}[?2004l\u{1b}[?1l\u{1b}>\u{1b}[<u\u{1b}[?25h\u{1b}[0m\r\n")
        if activity.agent != nil { tell(nil) }
        onState?()
        onEnded?(code)
    }

    /// As the program in it last set it.
    var title: String? { screen.title }
    /// Until the program says what it is.
    func call(it name: String) { inject("\u{1b}]2;\(name)\u{07}") }

    /// Has its program draw the terminal, if it leaves that to apps, and then
    /// goes on.
    func look(_ then: @escaping () -> Void) { viewers.look(then) }

    /// `apart`: for one that draws the program itself.
    func attach(_ new: Client, size: Cx.Size, apart: Bool = false) {
        viewers.add(new, size: size, apart: apart)
        // The screen says nothing of an agent's state, so an app that just
        // drew the pane is told once it has.
        if activity.agent != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                if let self, self.activity.agent != nil { self.activity.onChange?(.agent) }
            }
        }
    }

    func detach(_ c: Client) { viewers.remove(c) }
    /// See `Viewers.rest`.
    func rests(_ c: Client) -> Bool { viewers.rests(c) }
    func rest(_ c: Client, _ isOut: Bool, _ size: Cx.Size?) { isOut ? viewers.rest(c) : viewers.wake(c, size) }
    func resize(_ s: Cx.Size, for c: Client) { viewers.resize(s, for: c) }

    /// False while terminals show it, whose size it has.
    func resizeAlone(_ s: Cx.Size) -> Bool {
        guard viewers.isEmpty else { return false }
        take(s)
        return true
    }
    private func take(_ s: Cx.Size) {
        guard s != size else { return }
        size = s
        screen.resize(s)
        viewers.hasChanged()
        // Between two programs there is no pty, and its number may be another's.
        if pid > 0 {
            noteSize()
            _ = cx_set_winsize(fd, s.cols, s.rows, s.xpix, s.ypix)
        }
        onState?()
    }

    /// Nobody typed just now, and nothing waits to be typed or read, so that a
    /// change of servers loses nothing.
    var isQuiet: Bool { typedAt.timeIntervalSinceNow < -2 && writer.pending == 0 && pendingCommand == nil && !capture.isOn }
    private var typedAt = Date.distantPast
    /// The same of what its program was told over a socket of its own.
    func toldByItsOwn() { typedAt = Date() }

    /// Esc or ⌃C, as sent to a program with or without the keyboard protocol of
    /// Kitty. More than that may be the start of an arrow key.
    private static func breaksOff(_ d: Data) -> Bool {
        if d == Data([0x1B]) || d == Data([0x03]) { return true }
        guard d.count < 16, d.last == UInt8(ascii: "u") else { return false }
        return ["\u{1b}[27u", "\u{1b}[27;", "\u{1b}[99;5"].contains { d.starts(with: Data($0.utf8)) }
    }
    /// What is typed at the prompt of the agent in it. A key that answers a
    /// question of the agent is none of it: a `1` for "yes" has no Return after
    /// it, and would count as typed and not sent until the next one.
    private(set) var prompted = TypedLine()
    func input(_ d: Data) {
        typedAt = Date()
        if !screen.onAlternate { far.typed(d) { screen.beforeCursor } }
        if activity.agent != nil { if !activity.asks { prompted.typed(d) } } else if !prompted.isEmpty { prompted.forget() }
        if d.contains(0x0D) || d.contains(0x0A) { activity.submitted() }
        if Self.breaksOff(d) { activity.escaped() }
        writer.write(d)
    }
    /// Whether its program has a lot yet to read. Who types waits, as on any
    /// terminal; `then` is told once there is room again.
    func isFull(_ then: @escaping () -> Void) -> Bool {
        guard writer.pending > Self.highWater, !writer.failed else { return false }
        waiting.append(then)
        let w = writer
        w.onRoom = { [weak self, weak w] in if let w, w.pending < Self.lowWater || w.failed { self?.goOn() } }
        return true
    }
    private var waiting: [() -> Void] = []
    private func goOn() {
        writer.onRoom = nil
        let all = waiting
        waiting = []
        for then in all { then() }
    }

    /// Typed at one of the terminals, or its answer to a program's question.
    func input(_ d: Data, from c: Client) {
        if let d = viewers.takes(d, from: c) { input(d) }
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
    private var foreground: Bool { guard pid > 0 else { return false }; let g = tcgetpgrp(fd); return g > 0 && g != pid }
    /// Where the `ssh` leads that has the terminal.
    var way: SSHDial? {
        let group = tcgetpgrp(fd)
        guard pid > 0, group > 0 else { return nil }
        // What a shell runs is in a group of its own. This is asked often, and to
        // find all of a group can mean to go through all that run.
        return (group == pid && !isProgram ? [Program(pid)].compactMap { $0 } : Program.all(in: group)).lazy.compactMap { $0.way(in: group) }.first
    }
    /// Whether what is typed goes to the agent that has spoken last. One that
    /// ended without a word is still known, and in a shell inside this one, or
    /// on another machine, nothing tells of that.
    var isAgentInFront: Bool {
        guard way == nil else { return false }
        return isProgram ? pid > 0 : foreground && !activity.atInput && activity.command.map(ShellLine.opensShell) != true
    }
    var running: Bool { isProgram ? pid > 0 : activity.running(foreground: foreground) }

    /// Types a command as soon as the shell is ready for one: at its first
    /// prompt, or after a moment for a shell that doesn't announce it. One set
    /// up to announce it may have much to load first.
    func typeWhenReady(_ command: String) {
        pendingCommand = command
        let left = startedAt.timeIntervalSinceNow + (announces && !activity.reports ? 15 : 2)
        if activity.atInput || left <= 0 { return typePending() }
        DispatchQueue.main.asyncAfter(deadline: .now() + left) { [weak self] in self?.typePending() }
    }
    /// Before its first prompt, for as long as one can be waited for.
    var isStarting: Bool { !activity.reports && -created.timeIntervalSinceNow < (announces ? 15 : 2) }
    /// Started with the script that marks prompts and commands.
    private let announces: Bool
    private(set) var pendingCommand: String? { didSet { keep() } }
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
        if case .output = m {
            surveyor.begins(pwd: screen.pwd, title: screen.title)
            look(after: 0.1)
        } else { look(after: 0) }
        // Another shell, or this one again.
        if activity.command != nil, activity.isShell { far = FarShell() }
        switch m { case .prompt, .finished: far.isInside = false; case .input, .output: break }
        reviewWork()
        switch m {
        case .input: DispatchQueue.main.async { [weak self] in self?.typePending() }
        case .output: capture.began()
        case .finished: capture.ended(render)
        case .prompt: break
        }
    }

    let capture = Capture()

    private func feed(_ raw: UnsafeRawBufferPointer) {
        printedAt = Date()
        onOutput?()
        // With its own shell in front it is where that says it is.
        look(after: foreground ? 0.3 : 0.1)
        capture.pass(raw, to: write)
    }
    private func write(_ part: UnsafeRawBufferPointer) {
        guard far.awaitsEcho, let end = part.firstIndex(of: 0x0A) else { return screen.write(part) }
        screen.write(.init(rebasing: part[..<end]))
        far.echoed(screen.cursorLine)
        screen.write(.init(rebasing: part[end...]))
        reviewWork()
    }

    // MARK: Work

    /// What is typed into a shell that says nothing of its commands.
    private var far = FarShell()
    /// Told when a command has gone on for longer than a moment, and when one
    /// that was told of is over.
    var onWork: ((Cx.Work) -> Void)?
    /// Told of each tool that an agent calls, in the words of its hook.
    var onTool: ((String) -> Void)?
    private var told: Doing?
    private struct Doing: Equatable {
        let command: String, began: Date, isFar: Bool
        var work: Cx.Work {
            var w = Cx.Work(command: command, ran: max(0, -began.timeIntervalSinceNow))
            if isFar { w.isFar = true }
            return w
        }
    }
    /// Most commands are over before anybody would ask what goes on.
    private static let moment = 2.0

    private var doing: Doing? {
        guard running, !isProgram else { return nil }
        // Some shells mark their commands without a name for them.
        if activity.isShell { return far.command.map { Doing(command: $0.line, began: $0.began, isFar: activity.command != nil || !activity.reports || far.isInside) } }
        guard let c = activity.command, let began = activity.began else { return nil }
        return Doing(command: c, began: began, isFar: false)
    }

    private func reviewWork() {
        let now = doing
        if let old = told, old != now {
            told = nil
            var w = old.work
            w.isOver = true
            if !old.isFar { w.exitCode = activity.exitCode }
            onWork?(w)
        }
        guard told == nil, let now else { return }
        let left = now.began.timeIntervalSinceNow + Self.moment
        guard left <= 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + left + 0.01) { [weak self] in self?.reviewWork() }
            return
        }
        // It has the screen to itself: somebody sits at it.
        guard !screen.onAlternate else { return }
        told = now
        onWork?(now.work)
    }

    /// Whether the prompt is back, once what was printed is all there.
    private var isLooking = false
    private func lookForPrompt() {
        guard !isLooking, far.command != nil, activity.isShell else { return }
        isLooking = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            isLooking = false
            if !screen.onAlternate, far.rests(at: screen.beforeCursor) { reviewWork() }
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
        return SavedPane(id: id, cwd: cwd, history: h, agent: activity.agent, resume: resume, label: label, size: size, did: activity.did, from: from)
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
            viewers.show(d)
        }
    }

    func kill() {
        guard pid > 0 else { return }
        let target = pid
        // A shell cannot finish exiting while its last output sits unread in
        // the pty, so a stalled client must not hold the reader back now.
        ending = true
        viewers.letGo()
        hold.signal(SIGHUP)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.pid == target else { return }
            hold.signal(SIGKILL)
        }
    }

    /// Ends the shell the way a restart of the machine does.
    func hangUp() { if pid > 0 { hold.end() } }

    var cwd: String? { (site.away == nil ? screen.pwd.flatMap(Self.localPath) : nil) ?? site.folder ?? startDir }

    /// Told when somebody who types into it is elsewhere than before.
    var onSite: ((Cx.Site) -> Void)?
    private lazy var site: Cx.Site = survey()
    private var surveyor = Surveyor()
    /// The last look for an `ssh` among those that have the terminal. They seldom
    /// change as long as it is the same group, and on Linux to find them means to
    /// go through all that run: not for everything a program prints.
    private var seen: (group: pid_t, at: Date, way: SSHDial?)?
    private static let looksAnew = 2.0
    private func recentWay() -> SSHDial? {
        let group = tcgetpgrp(fd)
        if let seen, seen.group == group, group != pid {
            let left = seen.at.timeIntervalSinceNow + Self.looksAnew
            // One that came since may print no more.
            if left > 0 { look(after: left); return seen.way }
        }
        let now = way
        seen = (group, Date(), now)
        return now
    }
    private func survey() -> Cx.Site {
        let pwd = screen.pwd
        return surveyor.look(recentWay(), pwd: pwd, title: screen.title, own: pwd.flatMap(Self.localPath)) {
            // A shell that has only just been started may not be there yet.
            guard printedAt != nil || created.timeIntervalSinceNow < -2, let now = Program(pid)?.folder else { return startDir }
            // The system has it without links. Where it began it keeps the name it
            // was opened with.
            return startDir.flatMap { realpath($0, nil) }.map { defer { free($0) }; return String(cString: $0) } == now ? startDir : now
        }
    }
    /// A later look sees what an earlier one would have, so one that comes sooner
    /// than the one that is due is all that has to be added.
    private var looksAt: Date?
    private func look(after delay: Double) {
        let at = Date(timeIntervalSinceNow: delay)
        guard looksAt.map({ at < $0 }) ?? true else { return }
        looksAt = at
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, looksAt == at else { return }
            looksAt = nil
            guard pid > 0 else { return }
            let now = survey()
            guard now != site else { return }
            site = now
            onSite?(now)
        }
    }

    /// Shells report their folder as a URL naming the machine, so one inside
    /// ssh isn't mistaken for a folder here.
    static func localPath(_ reported: String) -> String? {
        if reported.hasPrefix("/") { return reported }
        guard let (host, folder) = Surveyor.parts(reported) else { return nil }
        return host.isEmpty || host == "localhost" || Surveyor.isSame(host, ThisMachine.name) ? folder : nil
    }

    var info: Cx.PaneInfo {
        var i = Cx.PaneInfo(id: id, pid: pid, size: size, attached: isShown,
                            cwd: cwd, title: screen.title, created: created)
        i.running = running
        i.command = activity.command
        i.did = activity.did
        // Of a shell that tells of no command it isn't known that nothing was done.
        let isUsed = printedAt.map { $0.timeIntervalSince(created) > 5 } ?? false
        i.from = activity.reports || !isUsed ? from : nil
        i.exitCode = activity.exitCode
        i.began = running && !isProgram ? activity.began?.timeIntervalSince1970 : nil
        i.work = told?.work
        i.agent = activity.agent
        i.agentSince = activity.phased?.timeIntervalSince1970
        i.site = site
        i.label = label
        i.viewers = viewers.count
        i.line = line
        i.changed = printedAt?.timeIntervalSince1970
        return i
    }
}
