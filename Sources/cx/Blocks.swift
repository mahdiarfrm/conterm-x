import CxCore
import CxSys
import Foundation

extension LuaValue {
    var json: JSON {
        switch self {
        case .null: .null
        case .bool(let b): .flag(b)
        case .int(let i): .integer(i)
        case .number(let d): d.isFinite ? .number(d) : .null
        case .string(let s): .text(s)
        case .list(let l): .list(l.map(\.json))
        case .table(let t): .object(t.mapValues(\.json))
        }
    }
    init(_ j: JSON) {
        self = switch j {
        case .null: .null
        case .flag(let b): .bool(b)
        case .integer(let i): .int(i)
        case .number(let d): .number(d)
        case .text(let s): .string(s)
        case .list(let l): .list(l.map(LuaValue.init))
        case .object(let o): .table(o.mapValues(LuaValue.init))
        }
    }
}

/// The server's connection of a block that runs here, and the checks that keep
/// a block to its contract. A mistake is found where the file makes it.
final class BlockPipe {
    static let shared = BlockPipe()
    private(set) var fd: Int32 = -1
    private var parser = Cx.Parser()
    private var contract: BlockContract?
    /// The state is kept, and told with each change. What a method gives is
    /// only sent to who asked: a view of a large folder has two thousand rows.
    private static let most = 1 << 20, given = 4 << 20

    /// Takes over the socket the program was started with. What the file and
    /// its commands print goes to the server's log.
    func start() {
        fd = dup(STDIN_FILENO)
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        let null = open("/dev/null", O_RDONLY)
        dup2(null, STDIN_FILENO)
        close(null)
        dup2(STDERR_FILENO, STDOUT_FILENO)
        setvbuf(stdout, nil, _IOLBF, 0)
    }

    /// What the server asks next, or nil when it is gone.
    func read() -> [LuaValue]? {
        frames()?.compactMap { d in
            guard case .table(var t)? = try? JSONDecoder().decode(LuaValue.self, from: d) else { return nil }
            t["type"] = .string("ask")
            return .table(t)
        }
    }
    func frames() -> [Data]? {
        var buf = [UInt8](repeating: 0, count: 65536)
        let n = Foundation.read(fd, &buf, buf.count)
        if n < 0, errno == EINTR || errno == EAGAIN { return [] }
        guard n > 0 else { return nil }
        parser.push(Data(buf[0..<n]))
        var out: [Data] = []
        while let (_, d) = try? parser.next() { out.append(d) }
        return out
    }

    private func say(_ s: BlockHost.Say) { if let d = try? Cx.frame(json: s) { _ = CxSocket.writeAll(fd, d) } }
    func fail(_ why: String) { var s = BlockHost.Say(); s.error = why; say(s) }

    private func checked(_ what: String, most: Int = BlockPipe.most, _ body: (BlockContract) throws -> JSON) throws -> JSON {
        guard let contract else { throw LuaFailure(text: "not in a block") }
        do {
            let v = try body(contract)
            guard try JSONEncoder().encode(v).count <= most else {
                throw BlockFailure("\(what) is larger than \(most >> 20 == 1 ? "a megabyte" : "\(most >> 20) megabytes")")
            }
            return v
        } catch let e as BlockFailure { throw LuaFailure(text: e.description) }
    }

    func perform(_ name: String, _ a: LuaValue) throws -> LuaValue {
        var s = BlockHost.Say()
        switch name {
        case "block-contract":
            let c = try Self.contract(a)
            s.declares = try a["declares"].map(Self.program)
            // The server starts what is declared, and connects a stream to the path
            // that the state names, without another call that could be refused.
            if s.declares != nil || !c.streams.isEmpty, let no = LuaCommands.shared.grant?.refusal(.run, "terminal") { throw LuaFailure(text: no) }
            contract = c
            s.contract = c
            s.hears = (a["hears"]?.list ?? []).compactMap(\.string)
            if c.type == BlockContract.terminal.type { try Self.checkTerminal(s.declares) }
        case "block-opened":
            _ = try checked("the state") { try $0.state.check(a["state"]?.json ?? .null, of: "the state") }
            s.opened = true
        case "block-state":
            let v = try checked("the state") { try $0.state.check(a["state"]?.json ?? .null, of: "the state", partly: true) }
            s.state = v
            say(s)
            return LuaValue(v)
        case "block-clear":
            let names = (a["names"]?.list ?? []).compactMap(\.string)
            s.state = try checked("the state") { try $0.state.check(.object(Dictionary(names.map { ($0, .null) }) { $1 }), of: "the state", partly: true) }
        case "block-start-program", "block-type", "block-stop":
            guard contract?.isAttachable == true else { throw LuaFailure(text: "the block has no terminal: say what runs in it with terminal = …") }
            switch name {
            case "block-type": s.type = (a["text"]?.string ?? "") + (a["enter"]?.isTrue == true ? "\r" : "")
            case "block-stop": s.stop = true
            default:
                s.start = try Self.program(a)
            }
        case "block-close": s.close = true
        case "block-page":
            lastPage += 1
            s.page = lastPage
            s.what = a["what"]?.string
            s.data = a["args"]?.json
            s.within = a["within"]?.number
            say(s)
            return .int(lastPage)
        case "block-stores":
            guard let contract else { throw LuaFailure(text: "a store belongs to a block") }
            return .list(BlockJournal.names(of: contract.type).map(LuaValue.string))
        case "block-store": return .table(["folder": .string(try store(a).folder)])
        case "block-store-read":
            let r = try store(a).read(after: a["after"]?.line ?? 0)
            return .table(["entries": .list(r.entries.map(LuaValue.init)), "last": .int(r.last)])
        case "block-store-add":
            guard let e = a["entry"], case .object(let o) = e.json, !o.isEmpty else { throw LuaFailure(text: "an entry is a table with names") }
            return try store(a).add(e.json, seen: a["seen"]?.line).map { .int($0) } ?? .bool(false)
        case "block-notify":
            s.event = "notice"
            guard let title = a["title"]?.string, !title.isEmpty else { throw LuaFailure(text: "say what to tell: self:notify(\"Title\", \"More\")") }
            s.data = .object(some: ["title": .text(title), "text": a["text"]?.string.map { .text($0) }, "asks": a["asks"]?.isTrue == true ? .flag(true) : nil,
                                        "pane": a["pane"]?.string.map { .text($0) }])
        case "block-tell":
            let event = a["name"]?.string ?? ""
            s.event = event
            s.data = try checked("what \(event) gives") { c in
                guard let e = c.events.first(where: { $0.name == event }) else {
                    throw BlockFailure("the block has no event “\(event)”" + (c.events.isEmpty ? "" : "; it has \(c.events.map(\.name).joined(separator: ", "))"))
                }
                return try e.gives.check(a["data"]?.json ?? .null, of: event)
            }
        case "block-answer":
            s.answer = a["call"]?.line
            if let e = a["error"]?.string { s.error = e } else {
                let method = a["method"]?.string ?? ""
                do {
                    s.result = try checked("what \(method) gives", most: Self.given) { c in
                        var v = try c.method(method).gives.check(a["result"]?.json ?? .null, of: "what \(method) gives")
                        if method == BlockView.method.name {
                            v = BlockView.tidy(v)
                            let view = try BlockView(v, of: c)
                            if let grant = LuaCommands.shared.grant {
                                if let no = grant.refusal(view) { throw BlockFailure(no) }
                                if !grant.has(.web), case .object(var o) = v { o["links"] = .flag(false); v = .object(o) }
                            }
                            if let p = view.parts?.first(where: { BlockView.Kind(rawValue: $0.kind) == nil }) {
                                throw BlockFailure("there is no part “\(p.kind)”; there are \(BlockView.Kind.allCases.map(\.rawValue).joined(separator: ", "))")
                            }
                        }
                        return v
                    }
                }
                catch let e as LuaFailure { s.error = e.text }
            }
        default: throw LuaFailure(text: "cx has no “\(name)”")
        }
        say(s)
        return .null
    }

    private var lastPage = 0
    private var stores: [String: BlockJournal] = [:]
    private func store(_ a: LuaValue) throws -> BlockJournal {
        guard let contract else { throw LuaFailure(text: "a store belongs to a block") }
        guard let name = a["name"]?.string, !name.isEmpty else { throw LuaFailure(text: "a store needs a name") }
        if let s = stores[name] { return s }
        let s = try BlockJournal(type: contract.type, name: name)
        stores[name] = s
        return s
    }

    /// Every new tab waits for this one, so there is nothing in it to go wrong later.
    private static func checkTerminal(_ p: BlockHost.Program?) throws {
        guard let p else { throw LuaFailure(text: "terminal.lua has about and terminal = { shell, folder, env }, and nothing else; a type of another name can do more") }
        guard p.command == nil else { throw LuaFailure(text: "a terminal has a shell and no command; a type of another name can have one") }
        if let shell = p.env?["SHELL"], access(shell, X_OK) != 0 { throw LuaFailure(text: "there is no shell at \(shell)") }
    }

    /// Without a command it is the shell.
    private static func program(_ a: LuaValue) throws -> BlockHost.Program {
        let command = a["command"]?.string
        guard command?.isEmpty != true else { throw LuaFailure(text: "say what runs in the terminal, as a command line") }
        return .init(command: command, folder: a["folder"]?.string, env: a["env"]?.json.fields.compactMapValues(\.text))
    }

    private static func contract(_ d: LuaValue) throws -> BlockContract {
        func fields(_ v: LuaValue?, _ of: String) throws -> [BlockContract.Field] {
            try (v?.list ?? []).map { f in
                guard let name = f["name"]?.string, let about = f["about"]?.string else {
                    throw LuaFailure(text: "write what is in \(of) as { \"name\", \"text\", \"What it is\" }")
                }
                guard let kind = f["kind"]?.string.flatMap(BlockContract.Kind.init) else {
                    throw LuaFailure(text: "\(name) in \(of) must be \(BlockContract.Kind.allCases.map(\.rawValue).joined(separator: ", "))")
                }
                let options = f["options"]?.list.compactMap(\.string) ?? []
                return .init(name, kind, about, required: f["required"]?.isTrue == true ? true : nil, options: options.isEmpty ? nil : options,
                             path: f["path"]?.isTrue == true ? true : nil, pane: f["pane"]?.isTrue == true ? true : nil, page: f["page"]?.isTrue == true ? true : nil)
            }
        }
        var c = BlockContract(type: d["type"]?.string ?? "", about: d["about"]?.string ?? "")
        guard !c.about.isEmpty else { throw LuaFailure(text: "say what the block is, with about") }
        if let api = d["api"] {
            guard let n = api.number.flatMap(Int.init(exactly:)) else { throw LuaFailure(text: "api must be a whole number, the version of the contract the file was written for") }
            c.api = n
            // What a newer version has more of can't be judged by this one.
            if let p = c.problem { throw LuaFailure(text: p) }
        }
        // For who is told of it, no reason to fail where it runs already.
        if ProcessInfo.processInfo.environment["CX_BLOCK_STRICT"] != nil, let extra = d["unknown"]?.list.compactMap(\.string), !extra.isEmpty {
            throw LuaFailure(text: "there is no \(extra.joined(separator: ", ")) in what a block says of itself")
        }
        c.takes = try fields(d["takes"], "takes")
        c.again = d["again"]?.string
        c.state = try fields(d["state"], "state")
        c.methods = try (d["methods"]?.list ?? []).map { m in
            let name = m["name"]?.string ?? ""
            if name == BlockView.method.name { return BlockView.method }
            guard let about = m["about"]?.string else { throw LuaFailure(text: "say what \(name) does: \(name) = { \"What it does\", run = … }") }
            guard let effect = BlockContract.Effect(rawValue: m["effect"]?.string ?? "act") else {
                throw LuaFailure(text: "the effect of \(name) must be look, act or end")
            }
            let long = m["long"]?.isTrue == true
            if long, let api = c.api, api < 6 { throw LuaFailure(text: "long came with version 6 of the contract: write api = 6") }
            return try .init(name, about, effect, takes: fields(m["takes"], "what \(name) takes"), gives: fields(m["gives"], "what \(name) gives"),
                             long: long ? true : nil, page: m["page"]?.isTrue == true ? true : nil)
        }
        c.events = try (d["events"]?.list ?? []).map { e in
            let name = e["name"]?.string ?? ""
            guard let about = e["about"]?.string else { throw LuaFailure(text: "say what \(name) means: \(name) = { \"What happened\" }") }
            return try .init(name, about, gives: fields(e["gives"], "what \(name) gives"))
        }
        if d["terminal"]?.isTrue == true { c.streams = [BlockContract.terminalStream] }
        for s in d["streams"]?.list ?? [] {
            let name = s["name"]?.string ?? ""
            guard let about = s["about"]?.string, let at = s["at"]?.string else {
                throw LuaFailure(text: "write a stream as \(name) = { \"What it is\", at = \"the field of the state with the path of its socket\" }")
            }
            c.streams.append(.init(name, about, at: at))
        }
        if c.streams.contains(where: { $0.at != nil }), let api = c.api, api < 2 {
            throw LuaFailure(text: "streams came with version 2 of the contract: write api = 2")
        }
        if let u = d["unsaved"] {
            guard let at = u["at"]?.string, let save = u["save"], let method = save["method"]?.string else {
                throw LuaFailure(text: "write unsaved as { at = \"the list in the state with the names of it\", save = { method = \"what saves all of it\" } }")
            }
            c.unsaved = .init(at: at, save: .init(method, save["args"]?.json))
        }
        if c.again != nil || c.unsaved != nil, let api = c.api, api < 4 {
            throw LuaFailure(text: "again and unsaved came with version 4 of the contract: write api = 4")
        }
        c.kept = d["kept"]?.isTrue == true ? true : nil
        if c.kept != nil, let api = c.api, api < 6 { throw LuaFailure(text: "kept came with version 6 of the contract: write api = 6") }
        if let p = c.problem { throw LuaFailure(text: p) }
        return c
    }

    /// `cx block host`, which only the server runs.
    static func host(_ path: String, folder: String) -> Never {
        shared.start()
        // Or wherever the server is, if that is gone.
        _ = chdir(folder)
        do {
            let type = PluginFiles.name(path)
            if path.hasSuffix(".lua") { try LuaEngine().serve(file: path, type: type) } else { try ProgramHost(path, type: type).run() }
        }
        catch let e as LuaFailure { log(path, e.text); shared.fail(e.text) } catch { shared.fail("\(error)") }
        // Its commands go with it.
        _ = try? PluginScreen.shared.perform("ui-stop", .null)
        exit(1)
    }
    private static func log(_ path: String, _ s: String) { CxSocket.complain(Data("\(path): \(s)\n".utf8)) }
}

// MARK: `cx block`

func blockRequest(_ q: BlockRequest, timeout: Double? = 15) throws -> Cx.Reply {
    var r = Cx.Request(op: .block)
    r.block = q
    let fd = try connectOrStart()
    defer { close(fd) }
    let reply = try CxSocket.call(fd, r, timeoutMS: timeout.map { Int32(min($0 * 1000, 2e9)) } ?? -1)
    if !reply.ok {
        fail(reply.error == "unreadable request" ? "that server is older than blocks; update Conterm X there" : reply.error ?? "refused")
    }
    return reply
}

/// A block by its ID, the start of it, a terminal's name, or its type: the one
/// that is nearest.
func resolveBlock(_ s: String) throws -> BlockInfo {
    let all = try blockRequest(.init(.list)).blocks ?? []
    if let b = all.first(where: { $0.state["name"]?.text == s }) { return b }
    if s != BlockContract.terminal.type, all.contains(where: { $0.type == s }), let b = try nearest(s, of: all) { return b }
    if !all.contains(where: { $0.id.lowercased().hasPrefix(s.lowercased()) }), s.count >= 4 {
        let far = try elsewhere().filter { $0.key.lowercased().hasPrefix(s.lowercased()) }
        if far.count == 1, let one = far.first {
            host = one.value
            return try resolveBlock(one.key)
        }
    }
    let id = pick(s, from: all.map(\.id), "block")
    return all.first { $0.id == id }!
}

private func plain(_ v: JSON) -> String {
    // A page, or whoever wrote what a block shows, has no say over the terminal.
    if let t = v.text { return isatty(STDOUT_FILENO) == 1 ? t.withoutControls : t }
    let e = JSONEncoder()
    e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return String(decoding: (try? e.encode(v)) ?? Data(), as: UTF8.self)
}

func blockCommand(_ a: Arguments, json: Bool) throws {
    let words = Array(a.words.dropFirst(2))
    /// A type can be a file here; the server wants its full path.
    func type(_ s: String) -> String {
        guard host == nil, s.contains("/") || s.hasSuffix(".lua") else { return s }
        return URL(fileURLWithPath: (s as NSString).expandingTildeInPath).standardizedFileURL.path
    }
    switch a.word(0) {
    case "types":
        let all = try blockRequest(.init(.types)).types ?? []
        if json { return try printJSON(all) }
        for t in all { print("\(t.type)  \(t.path ?? "built in")") }
    case "list":
        let all = try blockRequest(.init(.list)).blocks ?? []
        if json { return try printJSON(all) }
        for b in all {
            print("\(b.id)  \(b.type)  \(b.problem.map { "not working: \($0)" } ?? plain(b.state["name"] ?? b.state["title"] ?? b.state))")
        }
    case "inspect":
        let types = try blockRequest(.init(.types)).types ?? [], s = a.word(1), t = type(s)
        let isType = t.hasPrefix("/") || types.contains { $0.type == t }
        let r = try blockRequest(isType ? .init(.inspect, type: t) : .init(.inspect, id: resolveBlock(s).id))
        guard let c = r.contract else { fail("the server gave no contract") }
        if json { return try printJSON(c) }
        print(c.described)
        if let b = r.blocks?.first { print("\nNow"); for (k, v) in b.state.fields.sorted(by: { $0.key < $1.key }) { print("  \(k)  \(plain(v))") } }
    case "open":
        let id = try openedBlock(a, type(a.word(1)), words)
        if json { try printJSON(["block": id]) } else { print(id) }
    case "check": try checkBlock(type(a.word(1)), words)
    case "call":
        let b = try resolveBlock(a.word(1))
        guard a.words.count > 2 else { fail("name a method; cx block inspect \(a.word(1)) lists them", 64) }
        try callBlock(b, a.word(2), Array(a.words.dropFirst(3)), literal: a.rest, a, json: json)
    case "close":
        let keeper = host, id = try resolveBlock(a.word(1)).id
        guard host == keeper else { host = keeper; return try kill(id) }
        _ = try blockRequest(.init(.close, id: id))
        try finished()
    case "new": try newBlock(a.word(1))
    default: fail("block types | list | inspect | open | call | close | new | check", 64)
    }
}

/// Calls a method, and prints what it gives. `folder`: where a path that is
/// typed is meant from. `byLine`: each thing in a list on a line of its own.
func callBlock(_ b: BlockInfo, _ name: String, _ given: [String], literal: [String], _ a: Arguments, json: Bool,
               from folder: String? = nil, on machine: String? = nil, byLine: Bool = false) throws {
    let m = given.isEmpty && literal.isEmpty ? nil : try blockRequest(.init(.inspect, id: b.id)).contract.map { c in
        do { return try c.method(name) } catch { fail("\(error)", 64) }
    }
    let r = try blockRequest(.init(.call, id: b.id, method: name, args: arguments(given, literal: literal, m?.takes ?? [], name, from: folder, on: machine)), timeout: a.number("--timeout"))
    try printResult(r.result ?? .object([:]), json: json, byLine: byLine)
}

func printResult(_ result: JSON, json: Bool, byLine: Bool) throws {
    if json { return try printJSON(result) }
    var fields = result.fields
    // The row to select is for the app, and says nothing that the others don't.
    if byLine, fields.count > 1 { fields["row"] = nil }
    if fields.count == 1, let v = fields.values.first {
        if byLine, case .list(let l) = v { for x in l { print(plain(x)) } } else { print(plain(v)) }
        return
    }
    for (k, v) in fields.sorted(by: { $0.key < $1.key }) { print("\(k): \(plain(v))") }
}

/// Opens a block where the options say, and gives its ID.
func openedBlock(_ a: Arguments, _ t: String, _ words: [String], literal: [String] = [], from: String? = nil) throws -> String {
    let beside = try a.values["--beside"]?.last.map(resolvePlace), session = try a.values["-s"]?.last.map(resolveSession)
    if let there = try Elsewhere(a, beside: beside, session: session) {
        // With no place here it is that machine's own, as with -S.
        guard beside != nil || session != nil else {
            host = there.machine
            return try openedHere(a, t, words, literal, beside: nil, session: nil, from: from)
        }
        let (id, placed, title) = try on(there.machine) {
            guard let c = try blockRequest(.init(.inspect, type: t)).contract else { fail("the server gave no contract") }
            // One that old gives a terminal a session there as well.
            if c.api == nil, c.type == BlockContract.terminal.type { fail("Conterm X on \(there.machine) is too old for that; update it, or use cx split --on") }
            var q = BlockRequest(.open, type: t, args: arguments(words, literal: literal, c.takes, t, from: from), folder: a.values["--cwd"]?.last)
            q.elsewhere = true
            return (try blockRequest(q).block ?? "", c.isAttachable ? nil : t, c.title(opening: q.args))
        }
        _ = try there.place(id, cwd: a.values["--cwd"]?.last, type: placed, title: title)
        return id
    }
    return try openedHere(a, t, words, literal, beside: beside, session: session, from: from)
}

private func openedHere(_ a: Arguments, _ t: String, _ words: [String], _ literal: [String], beside: String?, session: String?, from: String?) throws -> String {
    let c = words.isEmpty && literal.isEmpty ? nil : try blockRequest(.init(.inspect, type: t)).contract
    // On another machine only a folder that was named can be meant.
    let folder = a.values["--cwd"]?.last.map { host == nil ? URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).standardizedFileURL.path : $0 }
        ?? (host == nil ? FileManager.default.currentDirectoryPath : nil)
    var q = BlockRequest(.open, type: t, args: arguments(words, literal: literal, c?.takes ?? [], t, from: from), folder: folder)
    q.beside = beside
    if q.beside != nil, a.values["--cwd"] == nil { q.folder = nil }
    q.axis = a.flags.contains("--down") ? .vertical : nil
    q.session = session
    return try blockRequest(q).block ?? ""
}
