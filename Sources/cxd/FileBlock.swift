import CxCore
import CxSys
import Foundation

/// The types that come from files. None is run before it is asked for.
enum BlockFiles {
    /// The user's first; one of theirs replaces one of the same name that came
    /// with Conterm X.
    private static var folders: [String] {
        [(CxConfig.path as NSString).deletingLastPathComponent + "/blocks", (CxTools.directory as NSString).deletingLastPathComponent + "/Resources/blocks"]
    }

    static func own(_ type: String) -> String { folders[0] + "/" + type + ".lua" }

    static var all: [BlockTypeInfo] {
        var out: [BlockTypeInfo] = []
        // Those of installed plugins last, so that none takes the place of another.
        for (name, path) in folders.flatMap({ PluginFiles.list($0, programs: true) }) + InstalledPlugin.all.flatMap({ $0.files("blocks") }) {
            guard BlockContract.isName(name), builtInBlock(name) == nil, !out.contains(where: { $0.type == name }) else { continue }
            out.append(.init(type: name, path: path))
        }
        return out
    }

    /// A type by its name, or the full path of a file.
    static func path(_ type: String) throws -> String {
        if type.hasPrefix("/") {
            guard type.hasSuffix(".lua") ? access(type, R_OK) == 0 : PluginFiles.isProgram(type) else { throw BlockFailure("cannot read \(type)") }
            return type
        }
        guard let t = all.first(where: { $0.type == type }), let p = t.path else {
            throw BlockFailure("there is no type of block “\(type)”; there are \((builtInBlocks.map { $0.contract.type } + all.map(\.type)).joined(separator: ", "))")
        }
        return p
    }
}

/// The process a file runs in: `cx block host`. Apart from the server, so that
/// one that hangs or crashes takes nothing with it.
private final class BlockProgram {
    var onSay: ((BlockHost.Say) -> Void)?
    /// Once, when it has ended by itself or as asked.
    var onEnd: (() -> Void)?
    let started = Date()
    private let fd: Int32, pid: pid_t
    private let writer: Writer
    private var reader: DispatchSourceRead?
    private var parser = Cx.Parser()
    private var watch: ExitWatch?
    private var isOver = false
    /// Until each has ended and been collected.
    nonisolated(unsafe) private static var all: [ObjectIdentifier: BlockProgram] = [:]

    init(path: String, folder: String?, id: String) throws {
        let env = ProcessInfo.processInfo.environment
        var its = CxTools.basicEnvironment()
        for k in ["CONTERM_STATE_HOME", "CX_INIT", "CX_BLOCK_STRICT"] { its[k] = env[k] }
        its["CX_SOCKET"] = CxSocket.path
        its["CX_BLOCK"] = id
        its["PATH"] = (its["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin") + ":" + CxTools.directory
        let words = [CxTools.directory + "/cx", "block", "host", path, folder ?? its["HOME"] ?? "/"]
        var fd: Int32 = -1
        pid = withCStrings(words) { a in withCStrings(its.map { "\($0)=\($1)" }) { e in cx_spawn_piped(words[0], a, e, &fd, nil) } }
        guard pid > 0 else { throw BlockFailure("cannot start \(words[0]): \(String(cString: strerror(errno)))") }
        self.fd = fd
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        writer = Writer(fd: fd)
        let r = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        r.setEventHandler { [weak self] in self?.readable() }
        r.setCancelHandler { sysClose(fd) }
        reader = r
        r.resume()
        watch = ExitWatch(pid) { [weak self] in self?.ended() }
        Self.all[ObjectIdentifier(self)] = self
    }

    func ask(_ a: BlockHost.Ask) { if let d = try? Cx.frame(json: a) { writer.write(d) } }

    private func readable() {
        var buf = [UInt8](repeating: 0, count: 65536)
        let n = read(fd, &buf, buf.count)
        if n < 0, errno == EAGAIN || errno == EINTR { return }
        // Its end is told of by the watch; without this the source never rests.
        guard n > 0 else { hangUp(); return }
        parser.push(Data(buf[0..<n]))
        do {
            while let (_, d) = try parser.next() { onSay?(try JSONDecoder().decode(BlockHost.Say.self, from: d)) }
        } catch {
            log("a block's program said something unreadable")
            sysKill(pid, SIGKILL)
        }
    }
    private func hangUp() {
        writer.cancel()
        reader?.cancel()
        reader = nil
    }
    private func ended() {
        guard !isOver else { return }
        // What it said last may still be unread.
        while reader != nil {
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&p, 1, 0) > 0 else { break }
            readable()
        }
        over()
        var s: Int32 = 0
        waitpid(pid, &s, 0)
        onEnd?()
    }
    private func over() {
        isOver = true
        hangUp()
        watch?.cancel()
        Self.all[ObjectIdentifier(self)] = nil
    }

    /// Asks it to end, and sees to it.
    func close(asking: Bool) {
        onSay = nil
        onEnd = nil
        guard !isOver else { return }
        if asking {
            var a = BlockHost.Ask()
            a.close = true
            ask(a)
        } else {
            // It ends when its connection does, and its commands with it.
            shutdown(fd, Int32(SHUT_RDWR))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            if let self, !isOver { sysKill(pid, SIGKILL) }
        }
    }
    /// At once, before this process becomes another that knows nothing of it.
    func endNow() {
        guard !isOver else { return }
        shutdown(fd, Int32(SHUT_RDWR))
        over()
        var s: Int32 = 0
        for _ in 0..<30 { if waitpid(pid, &s, WNOHANG) != 0 { return }; usleep(10_000) }
        sysKill(pid, SIGKILL)
        waitpid(pid, &s, 0)
    }
}

/// A block whose type is a Lua file. Its state is on disk, so it is there again
/// after its program, the server or the machine has gone down.
final class FileBlock: Block {
    struct Record: Codable {
        var id: String, created: Date, path: String, args: JSON, folder: String?, state: JSON, contract: BlockContract
    }
    let id: String
    let created: Date
    /// What the file says, and that with what the terminal brings.
    private var own: BlockContract { didSet { contract = own.completed } }
    private(set) var contract: BlockContract
    private var kept: JSON
    var state: JSON {
        guard own.isAttachable else { return kept }
        return .object(kept.fields.merging((terminal?.state ?? Self.noTerminal).fields) { a, _ in a })
    }
    /// Before its program has started.
    private static let noTerminal = JSON.object(["running": .flag(false), "viewers": .integer(0), "pid": .integer(0),
                                                 "size": .object(["cols": .integer(0), "rows": .integer(0)])])
    private(set) var problem: String?
    private(set) var terminal: Pane?
    /// Gives it a terminal with a program in it.
    var makeTerminal: ((BlockHost.Program, FileBlock) throws -> Pane)?
    /// The line that would take up again what ran before the machine went down.
    var resume: String?
    private var hears: Set<String> = []
    /// To run once the program that is there has ended.
    private var next: BlockHost.Program?
    private var isClosing = false
    let folder: String?
    private let path: String, args: JSON
    private var program: BlockProgram?
    private var isReady = false
    private var opened: ((Result<FileBlock, BlockFailure>) -> Void)?
    private var calls: [Int: BlockAnswer] = [:]
    /// Those that came before it was ready for them.
    private var queue: [BlockHost.Ask] = []
    private var last = 0
    private var isSaved = false

    var onState: (() -> Void)?
    var onEvent: ((String, JSON) -> Void)?
    var onClosed: ((Int32?) -> Void)?

    /// Opens a new one, which is there once `opened` is told so.
    init(path: String, args: JSON, folder: String?, opened: @escaping (Result<FileBlock, BlockFailure>) -> Void) {
        id = UUID().uuidString
        created = Date()
        own = BlockContract(type: "", about: "")
        contract = own
        kept = .object([:])
        self.path = path; self.args = args; self.folder = folder; self.opened = opened
        start()
    }
    /// One from before, with its terminal if that has gone on without a server.
    init(_ r: Record, terminal: Pane?) {
        id = r.id; created = r.created; args = r.args; folder = r.folder; kept = r.state; own = r.contract
        contract = r.contract.completed
        self.terminal = terminal
        // The app may have been moved, and its files with it.
        path = access(r.path, R_OK) == 0 ? r.path : (try? BlockFiles.path(r.contract.type)) ?? r.path
        isSaved = true
        if let terminal { follow(terminal) }
        start()
    }

    /// What a file promises, without a block of it.
    static func inspect(path: String, _ done: @escaping (Result<BlockContract, BlockFailure>) -> Void) {
        do {
            let p = try BlockProgram(path: path, folder: nil, id: "")
            var answer: ((Result<BlockContract, BlockFailure>) -> Void)? = done
            func give(_ r: Result<BlockContract, BlockFailure>) { p.close(asking: false); answer?(r); answer = nil }
            p.onSay = { give($0.contract.map { .success($0.completed) } ?? .failure(.init($0.error ?? "it is no block"))) }
            p.onEnd = { give(.failure(.init("its program ended"))) }
            DispatchQueue.main.asyncAfter(deadline: .now() + patience) { give(.failure(.init("it did not say what it is"))) }
        } catch { done(.failure(error as? BlockFailure ?? .init("\(error)"))) }
    }
    private static let patience = 10.0

    private func start() {
        isReady = false
        do {
            let p = try BlockProgram(path: path, folder: folder, id: id)
            program = p
            p.onSay = { [weak self] in self?.said($0) }
            p.onEnd = { [weak self] in self?.ended() }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience) { [weak self, weak p] in
                if let self, let p, program === p, !isReady { broke("it did not get ready") }
            }
        } catch { broke("\(error)") }
    }

    private func said(_ s: BlockHost.Say) {
        if let c = s.contract {
            own = c
            hears = Set(s.hears ?? [])
            do {
                var a = BlockHost.Ask()
                // A file that has changed may not know all of the old state.
                let old = JSON.object(kept.fields.filter { k, v in c.state.first { $0.name == k }?.fit(v) != nil })
                let args = try c.takes.check(args, of: "opening a \(c.type)")
                a.open = .init(id: id, args: args, state: isSaved ? old : nil)
                a.open?.running = terminal.map { $0.pid > 0 }
                a.open?.resume = resume
                if isSaved { kept = old }
                program?.ask(a)
            } catch { broke("\(error)") }
        }
        if let new = s.state { change(new) }
        if s.opened == true {
            isReady = true
            problem = nil
            isSaved = true
            if let opened { self.opened = nil; opened(.success(self)) }
            for a in queue { program?.ask(a) }
            queue = []
            onState?()
        }
        if let n = s.answer, let answer = calls.removeValue(forKey: n) {
            answer(s.error.map { .failure(.init($0)) } ?? .success(s.result ?? .object([:])))
        } else if s.answer == nil, let e = s.error { broke(e) }
        if let e = s.event { onEvent?(e, s.data ?? .object([:])) }
        if let p = s.start { run(p) }
        if let t = s.type, let terminal, terminal.pid > 0 { terminal.input(Data(t.utf8)) }
        if s.stop == true { next = nil; terminal?.kill() }
        if s.close == true { close() }
    }

    // MARK: Its program

    private func run(_ p: BlockHost.Program) {
        guard !isClosing else { return }
        do {
            guard let terminal else {
                let t = try makeTerminal?(p, self)
                terminal = t
                resume = nil
                t.map(follow)
                onState?()
                return
            }
            guard terminal.pid <= 0 else { next = p; terminal.kill(); return }
            try terminal.restart(p.command ?? "", cwd: p.folder, env: terminal.baseEnv.merging(p.env ?? [:]) { $1 })
            terminal.call(it: contract.type)
        } catch {
            problem = "\(error)"
            log("\(contract.type) \(id): \(error)")
            onState?()
        }
    }
    private func follow(_ t: Pane) {
        t.stays = { [weak self] in self.map { !$0.isClosing && ($0.next != nil || $0.hears.contains(BlockContract.ended.name)) } ?? false }
        t.onEnded = { [weak self] code in
            guard let self else { return }
            let data = JSON.object(["status": .integer(Int(code))])
            onEvent?(BlockContract.ended.name, data)
            if let p = next { next = nil; run(p) } else { heard(BlockContract.ended.name, data) }
        }
    }
    /// Something happened in its terminal, which its file may want to know.
    func heard(_ event: String, _ data: JSON) {
        guard hears.contains(event), !isClosing else { return }
        var a = BlockHost.Ask()
        a.heard = event; a.data = data
        tell(a)
    }
    private func tell(_ a: BlockHost.Ask) {
        if program == nil { start() }
        if isReady { program?.ask(a) } else if program != nil { queue.append(a) }
    }
    /// Its terminal is gone, and it with it.
    func terminalClosed(_ status: Int32?) {
        isClosing = true
        endProgram()
        onClosed?(status)
    }

    private func change(_ new: JSON) {
        var all = kept.fields
        for (k, v) in new.fields { all[k] = v == .null ? nil : v }
        guard .object(all) != kept else { return }
        kept = .object(all)
        unsaved = true
        onState?()
    }

    private func ended() {
        let long = program.map { $0.started.timeIntervalSinceNow < -10 } ?? false
        let wasReady = isReady
        broke("its program ended")
        // One that fails as soon as it starts would do so for ever. The next
        // call tries again.
        if wasReady, long { start() }
    }

    private func broke(_ why: String) {
        program?.close(asking: false)
        program = nil
        isReady = false
        queue = []
        let left = calls
        calls = [:]
        for answer in left.values { answer(.failure(.init(why))) }
        if let opened { self.opened = nil; return opened(.failure(.init(why))) }
        problem = why
        log("\(contract.type) \(id): \(why)")
        onState?()
    }

    func call(_ method: String, _ args: JSON, for client: Client, _ answer: @escaping BlockAnswer) {
        guard !isClosing else { return answer(.failure(.init("the block was closed"))) }
        guard own.methods.contains(where: { $0.name == method }) else {
            // The contract has it, so it is the terminal's.
            return client.withTerminal(of: self) { r in
                switch r {
                case .success(let t): t.call(method, args, for: client, answer)
                case .failure(let e): answer(.failure(e))
                }
            }
        }
        last += 1
        var a = BlockHost.Ask()
        a.call = last; a.method = method; a.args = args
        if program == nil { start() }
        guard program != nil else { return answer(.failure(.init(problem ?? "it can't be started"))) }
        calls[last] = answer
        if isReady { program?.ask(a) } else { queue.append(a) }
    }

    func close() {
        guard !isClosing else { terminal?.kill(); return }
        isClosing = true
        endProgram()
        // It is gone when its shell is, as a terminal would be.
        if let terminal, terminal.pid > 0 { terminal.kill() } else { terminal?.leaveAll(); onClosed?(nil) }
    }
    private func endProgram() {
        program?.close(asking: isReady)
        program = nil
        for answer in calls.values { answer(.failure(.init("the block was closed"))) }
        calls = [:]
    }

    var isStarting: Bool { program != nil && !isReady && problem == nil }
    var isQuiet: Bool { calls.isEmpty && (isReady || problem != nil) && terminal?.isQuiet != false }
    /// Before the server goes: nothing it does from here on would be kept.
    func leave() {
        program?.onSay = nil
        program?.onEnd = nil
        program?.endNow()
        program = nil
        isReady = false
    }

    private var unsaved = true
    func save(to server: Server) {
        terminal?.save(to: server)
        guard unsaved, isSaved, !isClosing else { return }
        unsaved = false
        server.savedBlocks.save(record)
    }
    var record: Record { .init(id: id, created: created, path: path, args: args, folder: folder, state: kept, contract: own) }
}

/// One file per block from a file, beside those of the panes.
final class SavedBlocks {
    private let dir = (CxSocket.path as NSString).deletingPathExtension + "-blocks"
    /// Whether every record could be read.
    private(set) var isWhole = true

    func load() -> [FileBlock.Record] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".json") }.compactMap { name in
            let r = fm.contents(atPath: dir + "/" + name).flatMap { try? JSONDecoder().decode(FileBlock.Record.self, from: $0) }
            if r == nil { log("unreadable block \(name), left in place"); isWhole = false }
            return r
        }
    }
    func save(_ r: FileBlock.Record) {
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(r).write(to: URL(fileURLWithPath: file(r.id)), options: .atomic)
            chmod(file(r.id), 0o600)
        } catch { log("cannot save \(r.id): \(error)") }
    }
    func remove(_ id: String) { try? FileManager.default.removeItem(atPath: file(id)) }
    private func file(_ id: String) -> String { dir + "/" + id + ".json" }
}
