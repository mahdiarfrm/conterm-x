import CxCore
import Foundation

final class Client {
    let writer: Writer
    private let fd: Int32
    private unowned let server: Server
    private var parser = Cx.Parser()
    private var reader: DispatchSourceRead?
    private weak var pane: Pane?
    var isAttached: Bool { pane != nil }
    private var closing = false
    private(set) var watching = false
    private(set) var watchesOutput = false
    /// Told of blocks of every type, and not of panes besides.
    private(set) var topics: Set<Topic> = [.pane]
    private(set) var isApp = false
    /// The phone or tablet it is.
    private(set) var device: String?
    private var buffer = [UInt8](repeating: 0, count: 65536)

    /// Who it is, when it came over the tailnet.
    private let who: String?
    /// The login of one who sees only what is shared with them.
    let guest: String?
    var attachedTo: String? { pane?.id }
    func hears(_ e: Cx.Event) -> Bool { guest.map { server.tells($0, of: e) } ?? true }
    /// Tells a guest that it is over. What they are yet to read is from before;
    /// nothing is added to it, and reading slowly doesn't keep them here.
    func sendAway() {
        guard !closing else { return }
        send(.json, (try? JSONEncoder().encode(Cx.Reply(ok: false, error: "it is no longer shared with you"))) ?? Data())
        pane?.detach(self)
        pane = nil
        watching = false
        closeAfterFlush()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.close() }
    }
    private let since = Date()
    var info: Cx.ClientInfo { .init(who: who, app: isApp, pane: pane?.id, since: since) }
    /// The socket now belongs to a stream.
    private final class Fate { var givenAway = false }
    /// Apart from the client, which may be gone when its reader ends.
    private let fate = Fate()

    init(fd: Int32, server: Server, who: String?, guest: String? = nil) {
        self.fd = fd
        self.who = who
        self.guest = guest
        self.server = server
        writer = Writer(fd: fd)
        let r = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        r.setEventHandler { [weak self] in self?.readable() }
        r.setCancelHandler { [fate] in if !fate.givenAway { sysClose(fd) } }
        reader = r
        r.resume()
    }

    /// One that has stopped reading is let go rather than remembered for.
    func sendEvent(_ d: Data) {
        if writer.pending > 1 << 20 { close() } else { send(.event, d) }
    }

    /// How much may wait to be read before no more is answered. One of the
    /// user's own is only kept from using up the machine by mistake.
    private var most: Int { guest == nil ? 64 << 20 : 4 << 20 }
    private var isHeld = false
    private func hold() {
        guard !isHeld, !closing else { return }
        if let full, full.isFull({ [weak self] in self?.release(); self?.goOnSoon() }) {
            stopReading()
            return
        }
        full = nil
        guard writer.pending > most else { return }
        stopReading()
        writer.onRoom = { [weak self] in
            guard let self else { return }
            if writer.failed { return close() }
            guard writer.pending <= most / 2 else { return }
            release()
            goOnSoon()
        }
    }
    private func goOnSoon() { DispatchQueue.main.async { [weak self] in self?.goOn() } }
    /// The terminal it typed in last.
    private weak var full: Pane?
    private func stopReading() {
        isHeld = true
        reader?.suspend()
        lookWhetherGone()
    }
    /// Not being read from, it would not be missed either.
    private func lookWhetherGone() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, isHeld, !closing else { return }
            var p = pollfd(fd: fd, events: 0, revents: 0)
            if poll(&p, 1, 0) > 0, p.revents & Int16(POLLHUP | POLLERR) != 0 { close() } else { lookWhetherGone() }
        }
    }
    private func release() {
        guard isHeld else { return }
        isHeld = false
        writer.onRoom = nil
        reader?.resume()
    }

    func send(_ kind: Cx.Kind, _ data: Data) { writer.write(Cx.frame(kind, data)) }

    func reply(_ r: Cx.Reply) {
        let r = guest.map { server.cut(r, for: $0) } ?? r
        if let d = try? Cx.frame(json: r) { writer.write(d) }
    }

    private func readable() {
        let n = read(fd, &buffer, buffer.count)
        if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
        guard n > 0 else { close(); return }
        guard !closing else { return }
        parser.push(Data(buffer[0..<n]))
        goOn()
    }
    private func goOn() {
        do {
            while !closing, !isHeld, let (kind, payload) = try parser.next() { handle(kind, payload); hold() }
        } catch { close() }
    }

    private func handle(_ kind: Cx.Kind, _ payload: Data) {
        switch kind {
        case .input:
            if let guest {
                // What their terminal says by itself would answer for the user's.
                guard let pane, server.share(guest, of: pane.id)?.typing == true, !Pane.isAnswer(payload) else { return }
                full = pane
                return pane.input(payload, from: self)
            }
            if !Pane.isAnswer(payload), !Pane.isMotion(payload) { server.typedOn = device }
            full = pane
            pane?.input(payload, from: self)
        case .resize: if let s = Cx.Size(data: payload) { pane?.resize(s, for: self) }
        case .json:
            guard let r = try? JSONDecoder().decode(Cx.Request.self, from: payload) else {
                reply(.init(ok: false, error: "unreadable request")); return
            }
            guard r.v == Cx.protocolVersion else {
                reply(.init(ok: false, error: "protocol \(r.v) is not supported (server speaks \(Cx.protocolVersion))")); return
            }
            handle(r)
        default: break
        }
    }

    private func handle(_ asked: Cx.Request) {
        var r = asked
        if let guest {
            switch server.admit(asked, from: guest) {
            case .success(let cut): r = cut
            case .failure(let e): return reply(.init(ok: false, error: e.description))
            }
        }
        var ok = Cx.Reply(ok: true)
        if let d = r.device { device = d }
        switch r.op {
        case .ping: ok.serverPID = getpid()
        case .list: ok.panes = server.panes.map { id, p in
                var i = p.info
                i.type = server.blocks[id]?.listedType
                i.session = server.sessions.session(of: i.id)
                return i
            }.sorted { $0.created < $1.created }
            ok.saved = Array(server.store.panes)
        case .attach:
            guard let id = r.id, !id.isEmpty else { return reply(.init(ok: false, error: "attach needs a pane id")) }
            let size = r.size ?? Cx.Size(cols: 80, rows: 24)
            do {
                if let b = server.blocks[id], b.contract.isAttachable, b.terminal == nil {
                    // Its program is on its way.
                    return withTerminal(of: b) { [weak self] r in
                        guard let self else { return }
                        switch r {
                        case .success(let p):
                            ok.created = false
                            reply(ok)
                            show(p, size)
                        case .failure(let e): reply(.init(ok: false, error: e.description))
                        }
                    }
                }
                // A shell must not take the place of a block of another type.
                if let b = server.blocks[id], !b.contract.isAttachable {
                    var no = Cx.Reply(ok: false, error: "\(b.contract.type) is no terminal; update Conterm X here to see it")
                    no.block = b.contract.type
                    return reply(no)
                }
                let existing = server.pane(id)
                if existing == nil, r.existingOnly == true { return reply(.init(ok: false, error: "no such pane: \(id)")) }
                let p = try existing ?? server.open(id: id, size: size, cwd: r.cwd, env: r.env ?? CxTools.basicEnvironment())
                ok.created = existing == nil
                reply(ok)
                show(p, size)
            } catch { reply(.init(ok: false, error: "\(error)")) }
            return
        case .server:
            return server.tailnet.settled { [weak self] in
                guard let self else { return }
                ok.server = self.server.info()
                self.reply(ok)
            }
        case .machines:
            return server.tailnet.machines { [weak self] in
                switch $0 {
                case .success(let all): ok.machines = all; self?.reply(ok)
                case .failure(let e): self?.reply(.init(ok: false, error: "\(e)"))
                }
            }
        case .pair, .devices:
            // Who comes over the network can't let others in.
            if let who { return reply(.init(ok: false, error: "\(who): only at the machine itself")) }
            let pairing = server.pairing
            do {
                switch (r.op, r.text) {
                case (.pair, "start"): try pairing.begin(hosts: r.allow ?? [])
                case (.pair, "yes"): try pairing.answer(true)
                case (.pair, "no"): try pairing.answer(false)
                case (.pair, "stop"): pairing.cancel()
                case (.devices, "remove"): try pairing.remove(r.id ?? "")
                default: break
                }
            } catch { return reply(.init(ok: false, error: "\(error)")) }
            return pairing.settled { [weak self] in
                ok.pairing = pairing.info
                ok.devices = pairing.devices
                self?.reply(ok)
            }
        case .node: ok.node = server.tailnet.nodeInfo
        case .login:
            do { try server.tailnet.login(r.on ?? true) } catch { return reply(.init(ok: false, error: "\(error)")) }
            server.checkIdle()
            ok.node = server.tailnet.nodeInfo
        case .logout:
            return server.tailnet.logout { [weak self] why in
                guard let self else { return }
                self.server.checkIdle()
                ok.node = self.server.tailnet.nodeInfo
                ok.text = why
                self.reply(ok)
            }
        case .clients: ok.clients = server.clientList
        case .pack, .unpack:
            do {
                if r.op == .pack {
                    if let known = r.known { ok.parcel = try server.pack(r.id ?? "", known: known) } else { ok.parcel = try server.pack(r.id ?? "") }
                } else { ok.session = try server.unpack(r.parcel ?? Data(), foreign: r.elsewhere == true) }
            } catch { return reply(.init(ok: false, error: "\(error)")) }
        case .mirror:
            let all = server.mirrors, id = r.id ?? ""
            do {
                switch r.text {
                case "start": ok.mirrors = [try all.start(id, to: r.host ?? "")]
                case "stop": ok.mirrors = try all.stop(id, to: r.host)
                case "known": ok.known = try all.known(id)
                case "keep": ok.known = try all.keep(id, r.parcel ?? Data(), from: r.label ?? "another machine")
                case "open": ok.session = try all.open(id)
                case "remove": try all.remove(id)
                default: ok.mirrors = all.all
                }
            } catch { return reply(.init(ok: false, error: "\(error)")) }
        case .timeline:
            do { ok.timeline = try server.sessions.timeline(r.id ?? "", last: min(max(r.lines ?? 100, 1), History.most)) }
            catch { return reply(.init(ok: false, error: "\(error)")) }
        case .undo:
            do { ok.changes = try server.undo(r.id ?? "", again: r.on == false, who: who) } catch { return reply(.init(ok: false, error: "\(error)")) }
        case .branch:
            do { ok.session = try server.branch(r.id ?? "", at: r.number) } catch { return reply(.init(ok: false, error: "\(error)")) }
        case .share:
            if let who { return reply(.init(ok: false, error: "\(who): only at the machine itself")) }
            do { ok.shares = try server.share(r) } catch { return reply(.init(ok: false, error: "\(error)")) }
        case .stop:
            let running = server.panes.count
            guard running == 0 || r.on == true else {
                return reply(.init(ok: false, error: "\(running) shell\(running == 1 ? "" : "s") would end"))
            }
            reply(ok)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [server] in server.stop() }
            return
        case .tailnet:
            do { if let on = r.on { try server.tailnet.set(on: on, allow: r.allow) } } catch { return reply(.init(ok: false, error: "\(error)")) }
            server.checkIdle()
            return server.tailnet.settled { [weak self] in
                guard let self else { return }
                ok.server = self.server.info()
                self.reply(ok)
            }
        case .browse:
            var e = Cx.Event(.browse, pane: r.id)
            e.text = r.text
            let phone = server.phone
            if let what = r.text, what.hasPrefix("/") {
                var s = stat()
                let isThere = stat(what, &s) == 0
                if phone != nil, !isThere || s.st_mode & S_IFMT != S_IFREG {
                    ok = .init(ok: false, error: "only a file can be sent to the user's phone; pack a folder first")
                    ok.text = "phone"
                    break
                }
                if isThere { e.bytes = Int64(s.st_size) }
            }
            ok.text = phone != nil ? "phone" : server.hasApp ? "app" : nil
            server.offer(e, to: phone)
        case .pipe:
            if let no = Policy.current.refusal(.files) { return reply(.init(ok: false, error: no)) }
            var env = CxTools.basicEnvironment()
            env["COPYFILE_DISABLE"] = "1"   // no ._ files in what tar packs
            let done = server.began()
            Streams.pipe(handOver(), r.text ?? "", env: env.merging(r.set ?? [:]) { $1 }, then: done)
            return
        case .dial:
            if let no = Policy.current.refusal(.ports) { return reply(.init(ok: false, error: no)) }
            let done = server.began()
            Streams.dial(handOver(), r.text ?? "localhost", r.port ?? 0, then: done)
            return
        case .lend:
            if let no = Policy.current.refusal(.ports) { return reply(.init(ok: false, error: no)) }
            do {
                let l = try Lent(port: r.port ?? 0) { [weak self] id in
                    var e = Cx.Event(.connection); e.text = id
                    if let d = try? JSONEncoder().encode(e) { self?.sendEvent(d) }
                }
                server.lent[ObjectIdentifier(self)] = l
                ok.text = String(l.port)
            } catch { return reply(.init(ok: false, error: "\(error)")) }
        case .answer:
            guard let c = r.id.flatMap(server.takeLent) else {
                return reply(.init(ok: false, error: "that connection is gone"))
            }
            let done = server.began(), s = handOver()
            s.send(Cx.Reply(ok: true))
            Thread.detachNewThread { s.join(c); done() }
            return
        case .sessions: ok.sessions = server.sessions.list(live: server.blocks)
        case .session:
            guard let s = r.id.flatMap({ server.sessions.get($0, live: server.blocks) }) else {
                return reply(.init(ok: false, error: "no such session: \(r.id ?? "")"))
            }
            ok.sessions = [s]
        case .block:
            guard let q = r.block else { return reply(.init(ok: false, error: "block needs a request")) }
            return handle(q)
        case .put:
            guard let s = r.session else { return reply(.init(ok: false, error: "put needs a session")) }
            do {
                let t = try server.sessions.put(s, window: r.window, elsewhere: r.elsewhere == true, who: who) { server.blocks[$0] != nil }
                ok.revision = t.revision
                ok.changes = t.lacks.isEmpty ? nil : t.lacks
                for c in t.made { server.tell(c, in: s.id) }
            } catch { return reply(.init(ok: false, error: "\(error)")) }
        case .end:
            guard let id = r.id else { return reply(.init(ok: false, error: "end needs a session id")) }
            let s = server.sessions.get(id, live: server.blocks)
            if r.onlyIfDead == true, (s?.live ?? 0) > 0 { break }
            for p in Set((s?.panes ?? []) + (r.panes ?? [])) {
                if let live = server.blocks[p] { live.close() } else { server.store.remove(p) }
            }
            server.sessions.remove(id)
        case .watch:
            watching = true
            watchesOutput = r.on == true
            topics = r.blocks == true ? [.terminal, .other] : r.others == true ? [.pane, .other] : [.pane]
            isApp = r.label == "app"
            server.checkIdle()
            ok.journal = server.journal.name
            ok.number = server.journal.last
            // The journal has what happened to the others too.
            if guest != nil { ok.missed = r.after != nil ? true : nil; ok.journal = nil; ok.number = nil; break }
            if let after = r.after {
                let old = server.journal.since(after, in: r.journal, of: topics)
                ok.missed = old == nil
                reply(ok)
                for d in old ?? [] { send(.event, d) }
                return
            }
        case .new, .tab, .split:
            do {
                var beside: (any Block)?
                var session: String? = r.op == .new && r.elsewhere == true ? nil : UUID().uuidString
                if r.op == .split {
                    guard let b = r.id.flatMap({ server.blocks[$0] }) else {
                        return reply(.init(ok: false, error: "no such pane: \(r.id ?? "")"))
                    }
                    beside = b
                    session = try server.home(of: b)
                } else if r.op == .tab {
                    guard let id = r.sessionID, server.sessions.get(id, live: [:]) != nil else {
                        return reply(.init(ok: false, error: "no such session: \(r.sessionID ?? "")"))
                    }
                    session = id
                }
                let p = try server.start(r, in: session, beside: beside)
                ok.pane = p.id
                ok.session = session
            } catch { return reply(.init(ok: false, error: "\(error)")) }
        case .place:
            guard let p = r.placement else { return reply(.init(ok: false, error: "place needs a placement")) }
            do { ok.session = try server.place(p, in: r.sessionID, title: r.text) } catch { return reply(.init(ok: false, error: "\(error)")) }
            ok.pane = p.pane
        case .show, .focus:
            // One on another machine is for the app to look up.
            if let host = r.host {
                var e = Cx.Event(r.op == .show ? .show : .focus, pane: r.op == .focus ? r.id : nil,
                                 session: r.op == .show ? r.id : r.sessionID)
                e.host = host
                ok.text = server.hasApp ? "app" : nil
                server.tell(e)
                break
            }
            let id = r.op == .show ? r.id : r.id.flatMap { server.sessions.session(of: $0) }
            guard let id, server.sessions.get(id, live: [:]) != nil else {
                return reply(.init(ok: false, error: "no such \(r.op == .show ? "session" : "pane"): \(r.id ?? "")"))
            }
            // With no app and no Mac to start one on, none will come to close it.
            if server.hasApp || CxTools.isMac {
                do { try server.sessions.setOpen(id) } catch { return reply(.init(ok: false, error: "\(error)")) }
            }
            // No text means no app was there to act on it.
            ok.text = server.hasApp ? "app" : nil
            ok.session = id
            server.tell(.init(r.op == .show ? .show : .focus, pane: r.op == .focus ? r.id : nil, session: id))
        case .act:
            if let id = r.id, server.blocks[id] == nil, server.sessions.session(of: id) == nil { return reply(.init(ok: false, error: "no such pane: \(id)")) }
            var e = Cx.Event(.act, pane: r.id)
            e.command = r.text
            // A pane in no record yet is one that only its window knows.
            if let id = r.id, let c = LayoutChange((r.text ?? "").split(separator: " ").map(String.init), of: id),
               let s = server.sessions.session(of: id) {
                do {
                    guard let made = try server.sessions.change(s, c) else { return reply(.init(ok: false, error: Self.cannot(c))) }
                    e.change = made
                    e.session = s
                } catch { return reply(.init(ok: false, error: "\(error)")) }
                server.tell(e)
                ok.text = "done"
                break
            }
            ok.text = server.hasApp ? "app" : nil
            server.tell(e)
        case .regroup:
            guard let id = r.id, let change = r.regroup else { return reply(.init(ok: false, error: "regroup needs a session and a change")) }
            var e = Cx.Event(.regrouped, session: id)
            do {
                e.change = try server.sessions.regroup(id, change)
                e.regroup = e.change?.regroup
            } catch { return reply(.init(ok: false, error: "\(error)")) }
            server.tell(e)
        case .rename:
            guard let id = r.id, server.sessions.get(id, live: [:]) != nil else {
                return reply(.init(ok: false, error: "no such session: \(r.id ?? "")"))
            }
            let name = r.label?.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = name?.isEmpty == false ? name : nil
            var e = Cx.Event(.renamed, session: id)
            do { e.change = try server.sessions.rename(id, label) } catch { return reply(.init(ok: false, error: "\(error)")) }
            e.label = label
            server.tell(e)
        case .kill:
            guard let b = r.id.flatMap({ server.blocks[$0] }) else {
                // Of one on another machine only the place is here to be ended.
                do { if let id = r.id, try server.sessions.dropElsewhere(id) { break } } catch { return reply(.init(ok: false, error: "\(error)")) }
                return reply(.init(ok: false, error: "no such pane: \(r.id ?? "")"))
            }
            b.close()
        case .send, .read, .report, .run, .wait, .label: return call(r)
        }
        reply(ok)
    }

    /// The requests of before there were blocks, as calls of whatever has the
    /// method.
    private func call(_ r: Cx.Request) {
        let name = r.op == .label ? "rename" : r.op.rawValue
        guard let p = r.id.flatMap({ server.blocks[$0] }), p.contract.methods.contains(where: { $0.name == name }) else {
            // It may have been quicker than the question.
            if r.op == .wait, r.until == .exit, let code = r.id.flatMap(server.exitCode) {
                var ok = Cx.Reply(ok: true)
                ok.exitCode = code
                return reply(ok)
            }
            return reply(.init(ok: false, error: "no such pane: \(r.id ?? "")"))
        }
        let text = r.text.map { JSON.text($0) }
        let args: [String: JSON?] = switch r.op {
        case .send: ["text": text ?? .text("")]
        case .run: ["command": text ?? .text("")]
        case .wait: ["until": .text((r.until ?? .idle).rawValue), "text": text]
        case .label: ["name": r.label.map { .text($0) }]
        case .report: ["phase": .text(r.agent?.phase.rawValue ?? "end"), "tool": r.agent.map { .text($0.tool) }]
        default: ["lines": r.lines.map { .integer($0) }]
        }
        call(p, name, .object(some: args)) { [weak self] in
            switch $0 {
            case .failure(let e): self?.reply(.init(ok: false, error: e.description))
            case .success(let v):
                var ok = Cx.Reply(ok: true)
                ok.text = v["text"]?.text ?? v["agent"]?.text
                ok.exitCode = v["status"]?.integer.flatMap(Int32.init(exactly:))
                self?.reply(ok)
            }
        }
    }

    /// One at a time: the one before would go on being sent.
    private func show(_ p: Pane, _ size: Cx.Size) {
        guard !closing else { return }
        if let old = pane, old !== p { old.detach(self) }
        pane = p
        p.attach(self, size: size)
    }

    private static func cannot(_ c: LayoutChange) -> String {
        switch c.kind {
        case .resize: "there is no divider to move that way"
        case .swap: "only two panes in one tab can trade places"
        case .move where c.other == nil: "it is alone in its tab already"
        default: "that pane is not in the session"
        }
    }

    /// The one way to a block's methods.
    private func call(_ b: any Block, _ method: String, _ args: JSON, _ answer: @escaping BlockAnswer) {
        do {
            let m = try b.contract.method(method)
            let args = try m.takes.check(args, of: method)
            if m.effect == .act, device != nil { server.typedOn = device }
            full = b.terminal
            b.call(method, args, for: self, answer)
        } catch { answer(.failure(error as? BlockFailure ?? .init("\(error)"))) }
    }

    /// Answers a call once `check` has something to say.
    func later(_ check: @escaping () -> Result<JSON, BlockFailure>?, _ answer: @escaping BlockAnswer) {
        guard guest == nil || server.waiters.count(self) < 16 else { return answer(.failure(.init("too much is being waited for"))) }
        server.waiters.add(self, check, answer)
    }

    /// A block's terminal, once its program has started.
    func withTerminal(of b: any Block, _ done: @escaping (Result<Pane, BlockFailure>) -> Void) {
        later({ [weak b] in
            guard let b else { return .failure(.init("the block was closed")) }
            return b.terminal != nil ? .success(.null) : b.problem.map { .failure(.init($0)) }
        }) { [weak b] r in
            switch r {
            case .success: done(b?.terminal.map { .success($0) } ?? .failure(.init("the block was closed")))
            case .failure(let e): done(.failure(e))
            }
        }
    }

    private func handle(_ q: BlockRequest) {
        func finish<T>(_ r: Result<T, BlockFailure>, _ fill: (inout Cx.Reply, T) -> Void) {
            switch r {
            case .success(let v):
                var ok = Cx.Reply(ok: true)
                fill(&ok, v)
                reply(ok)
            case .failure(let e): reply(.init(ok: false, error: e.description))
            }
        }
        func block() throws -> any Block {
            guard let b = q.id.flatMap({ server.blocks[$0] }) else { throw BlockFailure("no such block: \(q.id ?? "")") }
            return b
        }
        do {
            switch q.verb {
            case .types: finish(.success(builtInBlocks.map { BlockTypeInfo(type: $0.contract.type) } + BlockFiles.all)) { $0.types = $1 }
            case .list: finish(.success(server.blocks.values.map(server.info).sorted { $0.created < $1.created })) { $0.blocks = $1 }
            case .inspect where q.id != nil:
                let b = try block()
                finish(.success(b)) { $0.contract = $1.contract; $0.blocks = [server.info($1)] }
            case .inspect:
                if let t = builtInBlock(q.type) { return finish(.success(t.contract)) { $0.contract = $1 } }
                FileBlock.inspect(path: try BlockFiles.path(q.type ?? "")) { [weak self] r in
                    guard self != nil else { return }
                    finish(r) { $0.contract = $1 }
                }
            case .open:
                let beside = try q.beside.map { id in
                    guard let b = server.blocks[id] else { throw BlockFailure("no such pane: \(id)") }
                    return b
                }
                if let s = q.session, server.sessions.get(s, live: [:]) == nil { throw BlockFailure("no such session: \(s)") }
                let session = try beside.map(server.home) ?? q.session
                server.open(type: q.type ?? "", args: q.args ?? .null, folder: q.folder ?? beside?.state["folder"]?.text,
                            in: session != nil || q.elsewhere == true ? .init(session: session, beside: beside, axis: q.axis) : nil) { [weak self] r in
                    guard self != nil else { return }
                    finish(r) { $0.block = $1; $0.session = session; $0.contract = self?.server.blocks[$1]?.contract }
                }
            case .call:
                call(try block(), q.method ?? "", q.args ?? .null) { [weak self] r in
                    guard self != nil else { return }
                    finish(r) { $0.result = $1 }
                }
            case .close:
                try block().close()
                reply(.init(ok: true))
            }
        } catch { reply(.init(ok: false, error: "\(error)")) }
    }

    func closeAfterFlush() {
        closing = true
        if writer.pending == 0 { close(); return }
        writer.onDrain = { [weak self] in
            guard let self, self.writer.pending == 0 || self.writer.failed else { return }
            self.close()
        }
    }

    /// Stops serving the connection and gives it to a stream.
    private func handOver() -> CxStream {
        fate.givenAway = true
        let s = CxStream(fd, parser: parser, server: true)
        close()
        return s
    }

    private func close() {
        closing = true
        pane?.detach(self)
        pane = nil
        // One that is held can't be let go of.
        release()
        writer.cancel()
        reader?.cancel()
        reader = nil
        server.drop(self)
    }
}
