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
        let ours = folders.flatMap { PluginFiles.list($0, programs: true) }
        // A plugin may not say what every terminal is.
        for (name, path) in ours + InstalledPlugin.all.flatMap({ $0.files("blocks") }).filter({ $0.name != TerminalFile.type }) {
            guard BlockContract.isName(name), !out.contains(where: { $0.type == name }) else { continue }
            out.append(.init(type: name, path: path))
        }
        return out
    }

    /// With the terminal first, which is there without a file too.
    static var types: [BlockTypeInfo] {
        let all = all
        return [all.first { $0.type == TerminalFile.type } ?? .init(type: TerminalFile.type)] + all.filter { $0.type != TerminalFile.type }
    }

    /// Types that have another name now, for blocks that are open since before
    /// and for what people have written down.
    private static let renamed = ["preview": "browser"]

    /// A type by its name, or the full path of a file.
    static func path(_ type: String) throws -> String {
        if type.hasPrefix("/") {
            guard type.hasSuffix(".lua") ? access(type, R_OK) == 0 : PluginFiles.isProgram(type) else { throw BlockFailure("cannot read \(type)") }
            return type
        }
        guard let t = all.first(where: { $0.type == type }) ?? renamed[type].flatMap({ new in all.first { $0.type == new } }), let p = t.path else {
            throw BlockFailure("there is no type of block “\(type)”; there are \(types.map(\.type).joined(separator: ", "))")
        }
        return p
    }
}

/// The process a file runs in: `cx block host`. Apart from the server, so that
/// one that hangs or crashes takes nothing with it.
private typealias BlockProgram = ToolProgram<BlockHost.Say>
private extension ToolProgram<BlockHost.Say> {
    convenience init(path: String, folder: String?, id: String) throws {
        try self.init(["block", "host", path, folder ?? CxTools.basicEnvironment()["HOME"] ?? "/"], env: ["CX_BLOCK": id])
    }
    func ask(_ a: BlockHost.Ask) { write(a) }
    func close(asking: Bool) {
        guard asking else { return end() }
        var a = BlockHost.Ask()
        a.close = true
        end(saying: a)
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
    /// Asks the page that an app shows for it: what, how long that may take.
    var askPage: ((JSON, Double, @escaping BlockAnswer) -> Void)?
    /// The line that would take up again what ran before the machine went down.
    var resume: String?
    private var hears: Set<String> = []
    /// To run once the program that is there has ended.
    private var next: BlockHost.Program?
    let folder: String?
    private let path: String, args: JSON
    private enum Life {
        /// Has no program: it has yet to start, or `problem` says why.
        case down
        /// Its program isn't ready for what is asked of it already.
        case starting(BlockProgram, asked: [BlockHost.Ask])
        case ready(BlockProgram)
        /// Its file has nothing more to do, so it needs no process.
        case declared
        /// Its shell may still be on its way out.
        case closed
    }
    private var life = Life.down
    private var program: BlockProgram? {
        switch life {
        case .starting(let p, _), .ready(let p): p
        case .down, .declared, .closed: nil
        }
    }
    private var isReady: Bool { if case .ready = life { true } else { false } }
    private var isClosed: Bool { if case .closed = life { true } else { false } }
    private var opened: ((Result<FileBlock, BlockFailure>) -> Void)?
    private var calls: [Int: (answer: BlockAnswer, since: Date, ends: Bool)] = [:]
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
    static func inspect(path: String, patience: Double = patience, _ done: @escaping (Result<(contract: BlockContract, declares: BlockHost.Program?), BlockFailure>) -> Void) {
        do {
            let p = try BlockProgram(path: path, folder: nil, id: "")
            var answer: ((Result<(contract: BlockContract, declares: BlockHost.Program?), BlockFailure>) -> Void)? = done
            func give(_ r: Result<(contract: BlockContract, declares: BlockHost.Program?), BlockFailure>) { p.close(asking: false); answer?(r); answer = nil }
            p.onSay = { s in give(s.contract.map { .success(($0.completed, s.declares)) } ?? .failure(.init(s.error ?? "it is no block"))) }
            p.onEnd = { give(.failure(.init("its program ended"))) }
            DispatchQueue.main.asyncAfter(deadline: .now() + patience) { give(.failure(.init("it did not say what it is"))) }
        } catch { done(.failure(error as? BlockFailure ?? .init("\(error)"))) }
    }
    private static let patience = 10.0

    private func start() {
        do {
            let p = try BlockProgram(path: path, folder: folder, id: id)
            life = .starting(p, asked: [])
            p.onSay = { [weak self] in self?.said($0) }
            p.onEnd = { [weak self] in self?.ended() }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience) { [weak self, weak p] in
                if let self, let p, program === p, !isReady { broke("it did not get ready") }
            }
        } catch { broke("\(error)") }
    }

    /// Why it may have no program, if it is of a plugin that may run none. Its
    /// process has asked the same, but that is the one with the plugin in it.
    private var refusal: String? { PluginGrant.of(path)?.refusal(.run, PluginFiles.name(path)) }

    private func said(_ s: BlockHost.Say) {
        if let c = s.contract {
            if s.declares != nil || !c.streams.isEmpty, let refusal { return broke(refusal) }
            own = c
            hears = Set(s.hears ?? [])
            if let p = s.declares { return declared(p) }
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
            var asked: [BlockHost.Ask] = []
            if case .starting(let p, let a) = life { life = .ready(p); asked = a }
            problem = nil
            isSaved = true
            if let opened { self.opened = nil; opened(.success(self)) }
            asked.forEach(tell)
            onState?()
        }
        if let n = s.answer, let answer = calls.removeValue(forKey: n)?.answer {
            answer(s.error.map { .failure(.init($0)) } ?? .success(s.result ?? .object([:])))
        } else if s.answer == nil, let e = s.error { broke(e) }
        if let e = s.event { onEvent?(e, s.data ?? .object([:])) }
        if let n = s.page { ask(page: n, for: s.what ?? "", s.data ?? .object([:]), within: s.within ?? 30) }
        if let p = s.start { run(p) }
        if let t = s.type, refusal == nil, let terminal, terminal.pid > 0 { terminal.input(Data(t.utf8)) }
        if s.stop == true { next = nil; terminal?.kill() }
        if s.close == true { close() }
    }

    // MARK: Its program

    private func declared(_ p: BlockHost.Program) {
        do { _ = try own.takes.check(args, of: "opening a \(own.type)") } catch { return broke("\(error)") }
        program?.close(asking: false)
        life = .declared
        problem = nil
        isSaved = true
        if let opened { self.opened = nil; opened(.success(self)) }
        // It may have gone on without a server.
        if terminal == nil {
            let line = resume
            run(p)
            // A command begins anew; a shell can go on with what was in it.
            if p.command == nil, let line { terminal?.typeWhenReady(line) }
        }
        onState?()
    }

    private func run(_ p: BlockHost.Program) {
        guard !isClosed else { return }
        if let refusal { return broke(refusal) }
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
            try terminal.restart(p.command, cwd: p.folder, env: terminal.lends.merging(p.env ?? [:]) { $1 })
            terminal.call(it: contract.type)
        } catch {
            problem = "\(error)"
            log("\(contract.type) \(id): \(error)")
            onState?()
        }
    }
    private func follow(_ t: Pane) {
        t.stays = { [weak self] in self.map { !$0.isClosed && ($0.next != nil || $0.hears.contains(BlockContract.ended.name)) } ?? false }
        t.onEnded = { [weak self] code in
            guard let self else { return }
            let data = JSON.object(["status": .integer(Int(code))])
            onEvent?(BlockContract.ended.name, data)
            if let p = next { next = nil; run(p) } else { heard(BlockContract.ended.name, data) }
        }
    }
    /// Something happened in its terminal, which its file may want to know.
    func heard(_ event: String, _ data: JSON) {
        guard hears.contains(event), !isClosed else { return }
        var a = BlockHost.Ask()
        a.heard = event; a.data = data
        tell(a)
    }
    private func ask(page n: Int, for what: String, _ args: JSON, within: Double) {
        let asked = program
        func answer(_ r: Result<JSON, BlockFailure>) {
            // The program that comes after it has asked nothing.
            guard let asked, asked === program else { return }
            var a = BlockHost.Ask()
            a.page = n
            switch r {
            case .success(let v): a.data = v
            case .failure(let e): a.error = e.description
            }
            asked.ask(a)
        }
        guard let askPage else { return answer(.failure(PageAsks.nobody)) }
        askPage(.object(["what": .text(what), "args": args]), within, answer)
    }
    private func tell(_ a: BlockHost.Ask) {
        if case .down = life { start() }
        switch life {
        case .ready(let p): p.ask(a)
        case .starting(let p, let asked): life = .starting(p, asked: asked + [a])
        case .down, .declared, .closed: break
        }
    }
    /// Its terminal is gone, and it with it.
    func terminalClosed(_ status: Int32?) {
        end()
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
        if wasReady, long, !isClosed { start() }
    }

    private func broke(_ why: String) {
        guard !isClosed else { return }
        program?.close(asking: false)
        life = .down
        refuseCalls(why)
        if let opened { self.opened = nil; return opened(.failure(.init(why))) }
        problem = why
        log("\(contract.type) \(id): \(why)")
        onState?()
    }

    func call(_ method: String, _ args: JSON, for client: Client, _ answer: @escaping BlockAnswer) {
        guard !isClosed else { return answer(.failure(.init("the block was closed"))) }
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
        calls[last] = (answer, Date(), own.methods.contains { $0.name == method && $0.effect == .end && $0.gives.isEmpty })
        tell(a)
    }

    func close() {
        guard !isClosed else { terminal?.kill(); return }
        end()
        // It is gone when its shell is, as a terminal would be.
        if let terminal, terminal.pid > 0 { terminal.kill() } else { terminal?.endViewers(); onClosed?(nil) }
    }
    /// It was there for one call, so there is nothing for it to see to at its end.
    var isPassing = false
    private func end() {
        program?.close(asking: isReady && !isPassing)
        life = .closed
        // What was to end it has, before it could say so.
        for (n, c) in calls where c.ends { calls[n] = nil; c.answer(.success(.object([:]))) }
        refuseCalls("the block was closed")
        if let opened { self.opened = nil; opened(.failure(.init("the block was closed"))) }
    }
    private func refuseCalls(_ why: String) {
        let left = calls
        calls = [:]
        for c in left.values { c.answer(.failure(.init(why))) }
    }

    var isStarting: Bool { program != nil && !isReady && problem == nil }
    /// A file may forget to answer a call. The one who called learns of it when
    /// the server is replaced, which can't wait for that for good.
    var isQuiet: Bool { calls.values.allSatisfy { $0.since.timeIntervalSinceNow < -300 } && (isReady || problem != nil) && terminal?.isQuiet != false }
    /// Before the server goes: nothing it does from here on would be kept.
    func leave() {
        program?.onSay = nil
        program?.onEnd = nil
        program?.endNow()
        life = .down
    }

    private var unsaved = true
    func save(to server: Server) {
        terminal?.save(to: server)
        guard unsaved, isSaved, !isClosed else { return }
        unsaved = false
        server.store.save(record)
    }
    var record: Record { .init(id: id, created: created, path: path, args: args, folder: folder, state: kept, contract: own) }
}
