import CxCore
import CxSys
import Foundation

/// What `cx.…` does: the requests the commands of the same names make, with
/// the refusal given back to the script instead of ending the program.
final class LuaCommands {
    static let shared = LuaCommands()

    private struct Watch { var fd: Int32; var parser = Cx.Parser() }
    private var watches: [Int: Watch] = [:]
    /// One connection for each machine, kept: over ssh a new one takes a while.
    private var open: [String: Int32] = [:]
    /// The pane an action was started from, and the machine that is on.
    private let here = ProcessInfo.processInfo.environment["CX_PANE"].flatMap { $0.isEmpty ? nil : $0 }
    static let home = ProcessInfo.processInfo.environment["CX_HOST"].flatMap { $0.isEmpty ? nil : $0 }

    func perform(_ name: String, _ a: LuaValue, on host: String?) -> Result<LuaValue, LuaFailure> {
        do { return .success(try perform(name, Asked(name, a), host)) }
        catch let e as LuaFailure { return .failure(e) }
        catch { return .failure(LuaFailure(text: "cx.\(name): \(error)")) }
    }

    /// The arguments of one call, with what is wrong with them said plainly.
    private struct Asked {
        let name: String, all: LuaValue
        init(_ name: String, _ all: LuaValue) { self.name = name; self.all = all }
        func failure(_ s: String) -> LuaFailure {
            LuaFailure(text: "cx.\(name == "blocks" ? "block." + (all["verb"]?.string ?? "list") : name): \(s)")
        }
        func text(_ k: String) throws -> String {
            guard let s = try some(k) else { throw failure("\(k) is missing") }
            return s
        }
        func some(_ k: String) throws -> String? {
            guard let v = all[k] else { return nil }
            guard let s = v.string else { throw failure("\(k) must be text") }
            return s
        }
        func seconds(_ k: String) throws -> Double? {
            guard let v = all[k] else { return nil }
            guard let n = v.number, n >= 0, n.isFinite else { throw failure("\(k) must be a number of seconds") }
            return n
        }
        func flag(_ k: String) -> Bool { all[k]?.isTrue == true }
    }

    private func connection(_ host: String?) throws -> Int32 {
        if let fd = open[host ?? ""] { return fd }
        let fd = try host.map { try CxRemote.connect($0) } ?? CxSocket.connectOrStart(server: serverPath())
        open[host ?? ""] = fd
        return fd
    }

    private func ask(_ r: Cx.Request, _ host: String?, timeout: Double? = 5) throws -> Cx.Reply {
        let fd = try connection(host)
        do {
            let reply = try CxSocket.call(fd, r, timeoutMS: timeout.map { Int32(min($0 * 1000, 2e9)) } ?? -1)
            guard reply.ok else { throw LuaFailure(text: "cx.\(r.op.rawValue): \(reply.error ?? "refused")") }
            return reply
        } catch let e as LuaFailure { throw e } catch {
            // An answer that comes later must not be taken for the next one.
            close(fd)
            open[host ?? ""] = nil
            throw error
        }
    }

    private func blocks(_ q: BlockRequest, _ host: String?, timeout: Double? = 5) throws -> Cx.Reply {
        var r = Cx.Request(op: .block)
        r.block = q
        return try ask(r, host, timeout: timeout)
    }

    private func match(_ s: String, _ ids: [String], _ what: String, _ a: Asked) throws -> String {
        if ids.contains(s) { return s }
        let hits = s.count >= 4 ? ids.filter { $0.lowercased().hasPrefix(s.lowercased()) } : []
        guard hits.count < 2 else { throw a.failure("\(s) matches \(hits.count) \(what)s") }
        guard let hit = hits.first else { throw a.failure("no such \(what): \(s)") }
        return hit
    }

    private func pane(_ a: Asked, _ host: String?) throws -> String {
        if let s = try a.some("pane") { return try pane(s, a, host) }
        guard let here, host == Self.home else { throw a.failure("name a pane") }
        return here
    }
    private func pane(_ s: String, _ a: Asked, _ host: String?) throws -> String {
        if UUID(uuidString: s) != nil { return s }
        let all = try ask(.init(op: .list), host).panes ?? []
        if let p = all.first(where: { $0.label == s }) { return p.id }
        var ids = all.map(\.id)
        // As for the commands: a block of another type can be moved like a pane.
        if !ids.contains(where: { $0.lowercased().hasPrefix(s.lowercased()) }) {
            ids += try elsewhere(host).keys + ((try? blocks(.init(.list), host).blocks)?.map(\.id) ?? [])
        }
        return try match(s, ids, "pane", a)
    }

    /// The machines of the panes that run on another than their session is kept on.
    private func elsewhere(_ host: String?) throws -> [String: String] {
        (try ask(.init(op: .sessions), host).sessions ?? []).reduce(into: [:]) { all, s in
            if s.host == nil { all.merge(s.hosts ?? [:]) { a, _ in a } }
        }
    }
    /// Asks a pane, on whichever machine it runs. Most run where their session
    /// is, so only a pane unknown there is looked for.
    private func reach(_ r: Cx.Request, _ host: String?, timeout: Double? = 5) throws -> Cx.Reply {
        do { return try ask(r, host, timeout: timeout) } catch let e as LuaFailure {
            guard e.text.contains("no such pane"), let id = r.id, let there = try elsewhere(host)[id] else { throw e }
            return try ask(r, there, timeout: timeout)
        }
    }
    /// Opens a pane on the machine `on` with its place in a session kept here.
    /// Nil when it is to run here like any other.
    private func startElsewhere(_ a: Asked, _ host: String?, beside: String?, session: String?) throws -> LuaValue? {
        guard let there = try a.some("on") ?? beside.flatMap({ try elsewhere(host)[$0] }), there != host else { return nil }
        guard CxRemote.isValid(there) else { throw a.failure("on must be the name of a machine") }
        let made = try start(.new, a, there) { $0.elsewhere = true }
        guard let id = made["pane"]?.string else { throw a.failure("the machine gave no pane") }
        var r = Cx.Request(op: .place)
        r.placement = .init(pane: id, beside: beside, axis: beside == nil ? nil : a.flag("down") ? .vertical : .horizontal,
                            cwd: try a.some("cwd"), host: there)
        r.sessionID = session
        r.text = try a.some("command")
        do { return .table(["pane": .string(id), "session": .string(try ask(r, host).session ?? "")]) } catch {
            _ = try? ask(.init(op: .kill, id: id), there)
            throw error
        }
    }

    /// The same for a block of any type. With no place here it is that
    /// machine's own.
    private func openElsewhere(_ asked: BlockRequest, _ a: Asked, _ host: String?, _ there: String) throws -> String {
        guard CxRemote.isValid(there) else { throw a.failure("on must be the name of a machine") }
        var q = asked
        q.beside = nil; q.axis = nil; q.session = nil
        guard asked.beside != nil || asked.session != nil else { return try blocks(q, there, timeout: 15).block ?? "" }
        guard let type = q.type, let c = try blocks(.init(.inspect, type: type), there, timeout: 15).contract else { throw a.failure("type is missing") }
        if c.api == nil, c.type == BlockContract.terminal.type { throw a.failure("Conterm X on \(there) is too old for that; update it, or use cx.split") }
        q.elsewhere = true
        let id = try blocks(q, there, timeout: 15).block ?? ""
        var r = Cx.Request(op: .place)
        r.placement = .init(pane: id, beside: asked.beside, axis: asked.beside == nil ? nil : asked.axis ?? .horizontal,
                            cwd: q.folder, type: c.isAttachable ? nil : type, host: there)
        r.sessionID = asked.session
        r.text = c.title(opening: q.args)
        do { _ = try ask(r, host) } catch {
            _ = try? ask(.init(op: .kill, id: id), there)
            throw error
        }
        return id
    }

    private func session(_ a: Asked, _ host: String?) throws -> String {
        guard let s = try a.some("session") else {
            let me = try pane(a, host)
            guard let s = try ask(.init(op: .list), host).panes?.first(where: { $0.id == me })?.session else {
                throw a.failure("this pane is in no session; name one")
            }
            return s
        }
        let all = try ask(.init(op: .sessions), host).sessions ?? []
        let meant = Cx.SessionInfo.called(s, in: all)
        guard meant.count < 2 else { throw a.failure("\(meant.count) sessions are named \(s)") }
        return try meant.first?.id ?? match(s, all.map(\.id), "session", a)
    }

    private func start(_ op: Cx.Request.Op, _ a: Asked, _ host: String?, command: String? = nil,
                       _ fill: (inout Cx.Request) throws -> Void) throws -> LuaValue {
        var r = Cx.Request(op: op)
        r.cwd = try a.some("cwd")
        if host == nil {
            r.cwd = r.cwd.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).standardizedFileURL.path }
                ?? (op == .split ? nil : FileManager.default.currentDirectoryPath)
            var folder: ObjCBool = false
            if let d = r.cwd, !FileManager.default.fileExists(atPath: d, isDirectory: &folder) || !folder.boolValue {
                throw a.failure("no such folder: \(d)")
            }
            r.env = CxTools.basicEnvironment(tools: (serverPath() as NSString).deletingLastPathComponent)
        } else {
            guard r.cwd.map({ $0.hasPrefix("/") || $0.hasPrefix("~") }) ?? true else { throw a.failure("cwd needs a full path on \(host!)") }
            r.env = CxTools.travellingEnvironment()
        }
        r.text = try command ?? a.some("command")
        if let env = a.all["env"] {
            guard case .table(let t) = env else { throw a.failure("env must be a table of names and values") }
            r.set = try t.mapValues { v in
                guard let s = v.string else { throw a.failure("env must be a table of names and values") }
                return s
            }
        }
        try fill(&r)
        let reply = try ask(r, host)
        return .table(["pane": .string(reply.pane ?? ""), "session": .string(reply.session ?? "")])
    }

    /// What the file that runs was allowed, when it is of an installed plugin.
    /// Asked here, below Lua, where nothing a plugin does to Lua gets around it.
    var grant: PluginGrant?

    private static func need(_ name: String, _ a: LuaValue, _ host: String?) -> PluginNeed? {
        // Another machine is reached as the user, by ssh.
        guard host == nil else { return .run }
        switch name {
        case "ui-files", "ui-file": return .read
        // A page can be any file, and code can be run in it.
        case "ui-exec", "ui-work", "block-start-program", "block-type", "block-page": return .run
        case _ where name.hasPrefix("ui-") || name.hasPrefix("block-"), "sleep": return nil
        case "sessions", "panes", "layout", "timeline", "read", "wait", "events", "next": return .look
        case "blocks" where ["types", "list", "inspect"].contains(a["verb"]?.string): return .look
        default: return .run
        }
    }

    private func perform(_ name: String, _ a: Asked, _ host: String?) throws -> LuaValue {
        if let grant, let n = Self.need(name, a.all, host), let no = grant.refusal(n, "cx." + name) { throw LuaFailure(text: no) }
        if name.hasPrefix("block-"), name != "block-start" { return try BlockPipe.shared.perform(name, a.all) }
        if name.hasPrefix("ui-") || name == "block-start" { return try PluginScreen.shared.perform(name, a.all) }
        switch name {
        case "new":
            let label = try a.some("name")
            return try start(.new, a, host) { $0.label = label }
        case "tab":
            let s = try session(a, host)
            if let v = try startElsewhere(a, host, beside: nil, session: s) { return v }
            return try start(.tab, a, host) { $0.sessionID = s }
        case "split":
            let p = try pane(a, host)
            if let v = try startElsewhere(a, host, beside: p, session: nil) { return v }
            return try start(.split, a, host) { $0.id = p; $0.axis = a.flag("down") ? .vertical : .horizontal }
        case "plugin":
            let p = try pane(a, host), words = try [a.text("name")] + (a.all["args"]?.list ?? []).compactMap(\.string)
            let line = "cx plugin run " + words.map(Arguments.quoted).joined(separator: " ")
            return try start(.split, a, host, command: line) {
                $0.id = p; $0.axis = a.flag("down") ? .vertical : .horizontal
                $0.set = ["CX_PLUGIN_PANE": p]
            }
        case "run":
            var r = Cx.Request(op: .run, id: try pane(a, host))
            r.text = try a.text("command")
            let reply = try reach(r, host, timeout: a.seconds("timeout"))
            return .table(["status": reply.exitCode.map { .int(Int($0)) } ?? .null, "output": .string(reply.text ?? "")])
        case "send":
            var r = Cx.Request(op: .send, id: try pane(a, host))
            r.text = try a.text("text") + (a.flag("enter") ? "\r" : "")
            _ = try reach(r, host)
        case "key":
            var r = Cx.Request(op: .send, id: try pane(a, host))
            r.text = try (a.all["keys"]?.list ?? []).map { k in
                guard let b = TerminalKeys.bytes(k.string ?? "") else { throw a.failure("unknown key \(k.string ?? "")") }
                return b
            }.joined()
            guard r.text?.isEmpty == false else { throw a.failure("name a key") }
            _ = try reach(r, host)
        case "read":
            let text = try reach(.init(op: .read, id: pane(a, host)), host).text ?? ""
            guard let n = a.all["lines"]?.number else { return .string(text) }
            var lines = text.components(separatedBy: "\n")
            while lines.last?.isEmpty == true { lines.removeLast() }
            return .string(lines.suffix(Int(max(0, min(n, 1e9)))).joined(separator: "\n"))
        case "wait":
            var r = Cx.Request(op: .wait, id: try pane(a, host))
            r.text = try a.some("text")
            r.until = r.text != nil ? .text : a.flag("agent") ? .agent : a.flag("exit") ? .exit : .idle
            // One that is gone already has ended.
            if r.until == .exit, try ask(.init(op: .list), host).panes?.contains(where: { $0.id == r.id }) != true,
               try elsewhere(host)[r.id ?? ""] == nil { return .bool(true) }
            do {
                let reply = try reach(r, host, timeout: a.seconds("timeout"))
                return r.until == .agent ? .string(reply.text ?? "ended") : .bool(true)
            } catch is CxSocket.TimedOut { return .bool(false) }
        case "sessions": return try .init(encoding: ask(.init(op: .sessions), host).sessions ?? [])
        case "panes": return try .init(encoding: ask(.init(op: .list), host).panes ?? [])
        case "kill":
            let id = try pane(a, host)
            if let there = try elsewhere(host)[id] {
                do { _ = try ask(.init(op: .kill, id: id), there) } catch let e as LuaFailure where e.text.contains("no such pane") {}
                // An app that shows it may have been quicker to take it away.
                do { _ = try ask(.init(op: .kill, id: id), host) } catch is LuaFailure {}
            } else { _ = try ask(.init(op: .kill, id: id), host) }
        case "finish":
            // Which one is not to be guessed at.
            _ = try a.text("session")
            let id = try session(a, host)
            let far = try ask(.init(op: .sessions), host).sessions?.first { $0.id == id }?.hosts ?? [:]
            _ = try ask(.init(op: .end, id: id), host)
            for (pane, there) in far { do { _ = try ask(.init(op: .kill, id: pane), there) } catch let e as LuaFailure where e.text.contains("no such pane") {} }
        case "blocks":
            var q = BlockRequest(BlockRequest.Verb(rawValue: try a.text("verb")) ?? .list)
            guard q.verb != .take, q.verb != .answer else { throw a.failure("only an app has pages") }
            q.type = try a.some("type"); q.id = try a.some("block"); q.method = try a.some("method"); q.folder = try a.some("cwd")
            q.args = a.all["args"]?.json
            q.beside = try a.some("beside").map { try pane($0, a, host) }
            q.axis = a.flag("down") ? .vertical : nil
            if try a.some("session") != nil { q.session = try session(a, host) }
            if let id = q.id {
                let all = try blocks(.init(.list), host).blocks ?? []
                q.id = try all.first { $0.state["name"]?.text == id }?.id ?? match(id, all.map(\.id), "block", a)
            }
            if q.verb == .open, let there = try a.some("on") ?? q.beside.flatMap({ try elsewhere(host)[$0] }), there != host {
                return .string(try openElsewhere(q, a, host, there))
            }
            let r = try blocks(q, host, timeout: q.verb == .call ? a.seconds("timeout") : 15)
            switch q.verb {
            case .types: return try .init(encoding: r.types ?? [])
            case .list: return try .init(encoding: r.blocks ?? [])
            case .inspect: return try .init(encoding: r.contract)
            case .open: return .string(r.block ?? "")
            case .call: return LuaValue(r.result ?? .null)
            case .close, .take, .answer: return .null
            }
        case "rename":
            var r = Cx.Request(op: .rename, id: try session(a, host))
            r.label = try a.text("name")
            _ = try ask(r, host)
        case "layout":
            let s = try ask(.init(op: .session, id: try session(a, host)), host).sessions?.first
            guard let all = s?.layout.flatMap(Arrangement.init) else { throw a.failure("cannot read that layout") }
            return LuaValue(all.outline)
        case "undo", "redo":
            var r = Cx.Request(op: .undo, id: try session(a, host))
            r.on = name == "undo"
            _ = try ask(r, host)
        case "branch":
            var r = Cx.Request(op: .branch, id: try session(a, host))
            r.number = try a.some("at").flatMap { UInt64($0) }
            return LuaValue.string(try ask(r, host).session ?? "")
        case "timeline":
            var r = Cx.Request(op: .timeline, id: try session(a, host))
            r.lines = try a.some("lines").flatMap { Int($0) }
            let all = try ask(r, host).timeline ?? []
            return LuaValue(try JSONDecoder().decode(JSON.self, from: JSONEncoder().encode(all)))
        case "label":
            var r = Cx.Request(op: .label, id: try pane(a, host))
            r.label = try a.some("name") ?? ""
            _ = try reach(r, host)
        case "zoom", "swap", "resize", "move":
            var r = Cx.Request(op: .act, id: try pane(a, host))
            let other = try a.some("other").map { try pane($0, a, host) }
            switch name {
            case "zoom": r.text = a.flag("off") ? "unzoom" : "zoom"
            case "swap":
                guard let other else { throw a.failure("name the other pane") }
                r.text = "swap \(other)"
            case "move": r.text = (["move", other] + [a.flag("down") ? "down" : nil]).compactMap { $0 }.joined(separator: " ")
            default:
                let way = try a.text("direction"), percent = try a.seconds("percent") ?? 10
                guard LayoutChange.Direction(rawValue: way) != nil, percent > 0, percent < 100 else { throw a.failure("say left, right, up or down, and a percentage") }
                r.text = "resize \(way) \(percent)"
            }
            guard try ask(r, host).text != nil else { throw a.failure("no app is showing that pane") }
        case "report":
            var r = Cx.Request(op: .report, id: try pane(a, host))
            let state = try a.text("state")
            if state != "end" {
                guard let phase = Cx.Agent.Phase(rawValue: state) else { throw a.failure("report working, attention, ready or end") }
                r.agent = .init(tool: try a.some("tool") ?? "generic", phase: phase)
            }
            _ = try reach(r, host)
        case "focus", "open":
            // These may have to start the app, which the command knows how to do.
            let what = try name == "focus" ? pane(a, host) : a.text("what")
            let (status, said) = try execute([CxTools.directory + "/cx"] + (host.map { ["-S", $0] } ?? []) + [name, what], cwd: nil)
            guard status == 0 else {
                throw LuaFailure(text: said.hasPrefix("cx: ") ? "cx.\(name): " + said.dropFirst(4) : "cx.\(name): \(said)")
            }
        case "app":
            let what = try a.text("name")
            guard CxActions.builtin.contains(what) else {
                throw a.failure("“\(what)” is not one of \(CxActions.builtin.sorted().joined(separator: ", "))")
            }
            var r = Cx.Request(op: .act)
            r.text = what
            // The app is on this machine, wherever the pane is.
            guard try ask(r, nil).text != nil else { throw a.failure("the app is not running") }
        case "sleep":
            guard let s = try a.seconds("seconds") else { throw a.failure("say for how many seconds") }
            fflush(stdout)
            Thread.sleep(forTimeInterval: s)
        case "exec":
            let line = try a.text("command"), cwd = try a.some("cwd")
            if let h = host, CxRemote.tailnetName(h) != nil {
                // No ssh there; the server runs it.
                let (status, output) = try Far.output(h, cwd.map { "cd \(Arguments.quoted($0)) && \(line)" } ?? line)
                return .table(["status": .int(Int(status)), "output": .string(output)])
            }
            let argv = try host.map { h in
                try CxRemote.commandLine(h, cwd.map { "cd \(Arguments.quoted($0)) && \(line)" } ?? line)
            } ?? ["/bin/sh", "-c", line]
            let (status, output) = try execute(argv, cwd: host == nil ? cwd : nil)
            // So ends ssh when it can't get there, and so may the command. Only
            // where nothing else gets through either was it ssh.
            if status == 255, let host, try execute(CxRemote.commandLine(host, "exit 0"), cwd: nil).0 == 255 {
                throw a.failure(output.isEmpty ? "\(host) can't be reached" : output)
            }
            return .table(["status": .int(Int(status)), "output": .string(output)])
        case "events":
            let fd = try host.map { try CxRemote.connect($0) } ?? CxSocket.connectOrStart(server: serverPath())
            var watch = Cx.Request(op: .watch)
            watch.blocks = a.flag("blocks")
            guard CxSocket.writeAll(fd, try Cx.frame(json: watch)) else { throw a.failure("the server closed the connection") }
            var w = Watch(fd: fd)
            // From its answer on nothing is missed.
            guard try next(&w, .json, until: Date(timeIntervalSinceNow: 5)) != nil else { throw a.failure("the server did not answer") }
            let id = watches.count + 1
            watches[id] = w
            return .int(id)
        case "next":
            guard let id = a.all["handle"]?.number.map({ Int($0) }), var w = watches[id] else { return .bool(false) }
            let limit = try a.seconds("timeout").map { Date(timeIntervalSinceNow: $0) }
            defer { watches[id] = w }
            while let d = try next(&w, .event, until: limit) {
                let e = try JSONDecoder().decode(LuaValue.self, from: d)
                let fits = try ["event", "pane", "session", "block", "name"].allSatisfy { k in
                    guard let want = try a.some(k) else { return true }
                    let has = e[k]?.string ?? ""
                    return has == want || k != "event" && k != "name" && want.count >= 4 && has.lowercased().hasPrefix(want.lowercased())
                }
                if fits { return e }
            }
            return .bool(false)
        default: throw LuaFailure(text: "cx has no “\(name)”")
        }
        return .null
    }

    /// The next frame of a kind, or nil once the time is up or the server gone.
    private func next(_ w: inout Watch, _ wanted: Cx.Kind, until: Date?) throws -> Data? {
        var buf = [UInt8](repeating: 0, count: 65536)
        fflush(stdout)
        while true {
            while let (kind, d) = try w.parser.next() { if kind == wanted { return d } }
            var p = pollfd(fd: w.fd, events: Int16(POLLIN), revents: 0)
            let r = poll(&p, 1, until.map { Int32(max(0, min($0.timeIntervalSinceNow * 1000, 2e9))) } ?? -1)
            if r < 0 && errno == EINTR { continue }
            guard r > 0 else { return nil }
            let n = read(w.fd, &buf, buf.count)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { return nil }
            w.parser.push(Data(buf[0..<n]))
        }
    }

    private func execute(_ argv: [String], cwd: String?) throws -> (Int32, String) {
        fflush(stdout)
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: argv[0])
        p.arguments = Array(argv.dropFirst())
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: (cwd as NSString).expandingTildeInPath) }
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = out
        try p.run()
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        var s = String(decoding: d, as: UTF8.self)
        while s.hasSuffix("\n") { s.removeLast() }
        // As a shell counts one ended by a signal.
        return (p.terminationReason == .uncaughtSignal ? 128 + p.terminationStatus : p.terminationStatus, s)
    }
}

/// `cx do`.
func luaDo(_ words: [String]) -> Never {
    guard let first = words.first else { fail("do needs a file, -e CODE or --action NAME", 64) }
    let rest = Array(words.dropFirst())
    do {
        switch first {
        case "-e":
            guard let code = rest.first else { fail("-e needs a line of Lua", 64) }
            let status = try LuaEngine(host: host).run(code: code, arguments: Array(rest.dropFirst()))
            fflush(stdout); exit(status)
        case "--action":
            guard let name = rest.first else { fail("--action needs a name", 64) }
            let env = ProcessInfo.processInfo.environment
            let engine = try LuaEngine(host: host ?? LuaCommands.home)
            let config = try engine.configure(file: CxConfig.path)
            // One of the user's own goes before the app's of the same name.
            if CxActions.builtin.contains(name), !config.actions.contains(where: { $0.name == name }) {
                exit(try LuaEngine(host: host).run(code: "cx.app(...)", arguments: [name]))
            }
            var context: [String: LuaValue] = [:]
            for (k, v) in ["pane": "CX_PANE", "session": "CX_SESSION", "cwd": "CX_CWD", "host": "CX_HOST"] {
                if let s = env[v], !s.isEmpty { context[k] = .string(s) }
            }
            // From a shell only the pane is known; the server knows the rest.
            if context["session"] == nil, let p = env["CX_PANE"],
               case .success(let all) = LuaCommands.shared.perform("panes", .table([:]), on: LuaCommands.home),
               let me = all.list.first(where: { $0["id"]?.string == p }) {
                context["session"] = me["session"]
                context["cwd"] = context["cwd"] ?? me["cwd"]
            }
            try engine.run(action: name, context: context)
            fflush(stdout); exit(0)
        default:
            guard access(first, R_OK) == 0 else { fail("cannot read \(first)", 2) }
            let status = try LuaEngine(host: host).run(file: first, arguments: rest)
            fflush(stdout); exit(status)
        }
    } catch let e as LuaFailure { fflush(stdout); fail(e.text) } catch { fflush(stdout); fail("\(error)") }
}

/// `cx config check`, and `cx config dump`, which is for the app.
func luaConfig(_ what: String) throws {
    guard what == "check" || what == "dump" else { fail("config check", 64) }
    let path = CxConfig.path
    var c = CxConfig()
    guard access(path, R_OK) == 0 else {
        if what == "dump" { try printJSON(c) } else { try finished("there is no \(path)") }
        return
    }
    // What the file prints must not end up in the answer.
    fflush(stdout)
    let answer = dup(STDOUT_FILENO)
    dup2(STDERR_FILENO, STDOUT_FILENO)
    do { c = try LuaEngine().configure(file: path) } catch let e as LuaFailure {
        // `…/init.lua:3: text`; a long path is cut short by Lua.
        let hit = e.text.range(of: #"\.lua:\d+: "#, options: .regularExpression)
        let line = hit.flatMap { Int(e.text[$0].filter(\.isNumber)) }
        c.problems = [.init(line: line, text: hit.map { String(e.text[$0.upperBound...]) } ?? e.text)]
    }
    fflush(stdout)
    dup2(answer, STDOUT_FILENO)
    _ = c.machine()
    if what == "dump" { try printJSON(c); return }
    if json, !c.problems.isEmpty {
        try printJSON(JSON.object(["ok": .flag(false), "problems": .init(encoding: c.problems)]))
        exit(1)
    }
    for p in c.problems { CxSocket.complain(Data("init.lua:\(p.line.map { "\($0):" } ?? "") \(p.text)\n".utf8)) }
    guard c.problems.isEmpty else { exit(1) }
    let named = c.actions.filter { $0.hidden != true }.count
    try finished("\(path): \(named) action\(named == 1 ? "" : "s"), \(c.keys.count) key\(c.keys.count == 1 ? "" : "s"), no problems")
}
