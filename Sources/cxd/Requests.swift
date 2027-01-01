import CxCore
import Foundation

/// What a client can ask for, apart from the methods of blocks. Each request
/// belongs to one of the functions here, by what it is about.
extension Client {
    /// Whatever goes wrong is told to the client as it is.
    func handle(_ asked: Cx.Request) {
        do {
            let r = try guest.map { try server.admit(asked, from: $0).get() } ?? asked
            if let d = r.device { device = d }
            if let ok = try answer(r) { reply(ok) }
        } catch { reply(.init(ok: false, error: "\(error)")) }
    }

    /// Nil when it is answered elsewhere: later, or by a block.
    private func answer(_ r: Cx.Request) throws -> Cx.Reply? {
        switch r.op {
        case .ping:
            server.confirmed(by: self)
            if watching || isAttached { asksForLife = true }
            return with { $0.serverPID = getpid() }
        case .clients: return with { $0.clients = server.clientList }
        case .watch: return watch(r)
        case .stop: return try stop(r)
        case .block: return try handle(r.block.orThrow("block needs a request"))
        case .send, .read, .report, .run, .wait, .label: return call(r)
        case .list, .attach, .rest, .new, .tab, .split, .place, .kill, .way: return try aboutPanes(r)
        case .sessions, .session, .put, .end, .rename, .regroup, .timeline, .undo, .branch, .pack, .unpack, .mirror: return try aboutSessions(r)
        case .show, .focus, .act, .browse: return try forTheApp(r)
        case .server, .machines, .tailnet, .node, .login, .logout, .pair, .devices, .share: return try aboutOthers(r)
        case .access:
            Access.look { [weak self] a in self?.reply(self!.with { $0.access = a }) }
            return nil
        case .pipe, .dial, .lend, .answer: return try stream(r)
        case .transfers: return try aboutTransfers(r)
        }
    }

    private func with(_ fill: (inout Cx.Reply) throws -> Void) rethrows -> Cx.Reply {
        var ok = Cx.Reply(ok: true)
        try fill(&ok)
        return ok
    }
    /// For the owner, sitting at this machine: who comes over the network can't
    /// let others in.
    private func onlyHere() throws {
        if let who { throw BlockFailure("\(who): only at the machine itself") }
    }

    // MARK: The server

    private func watch(_ r: Cx.Request) -> Cx.Reply? {
        watching = true
        watchesOutput = r.on == true
        watchesWork = r.work == true
        watchesTools = r.tools == true
        watchesSites = r.sites == true
        topics = r.blocks == true ? [.terminal, .other] : r.others == true ? [.pane, .other] : [.pane]
        isApp = r.label == "app"
        server.checkIdle()
        confirms = r.confirms == true
        // Once it has its answer.
        if device != nil { DispatchQueue.main.async { [weak self] in if let self { server.offerWaiting(to: self) } } }
        DispatchQueue.main.async { [weak self] in if let self { server.tellAsked(self) } }
        var ok = Cx.Reply(ok: true)
        guard guest == nil else {
            // The journal has what happened to the others too.
            ok.missed = r.after != nil ? true : nil
            return ok
        }
        ok.journal = server.journal.name
        ok.number = server.journal.last
        guard let after = r.after else { return ok }
        let old = server.journal.since(after, in: r.journal, of: topics)
        ok.missed = old == nil
        reply(ok)
        for d in old ?? [] { send(.event, d) }
        return nil
    }

    private func stop(_ r: Cx.Request) throws -> Cx.Reply? {
        let running = server.panes.count
        guard running == 0 || r.on == true else { throw BlockFailure("\(running) shell\(running == 1 ? "" : "s") would end") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [server] in server.stop() }
        return Cx.Reply(ok: true)
    }

    // MARK: Panes

    private func aboutPanes(_ r: Cx.Request) throws -> Cx.Reply? {
        switch r.op {
        case .attach: return try attach(r)
        case .rest:
            guard isAttached else { throw BlockFailure("nothing is attached here") }
            rest(r.on == true, r.size)
            return Cx.Reply(ok: true)
        case .place:
            let p = try r.placement.orThrow("place needs a placement")
            let session = try server.place(p, in: r.sessionID, title: r.text)
            return with { $0.session = session; $0.pane = p.pane }
        case .kill:
            if let b = r.id.flatMap({ server.blocks[$0] }) { b.close() }
            // Of one on another machine only the place is here to be ended.
            else if try r.id.map(server.sessions.dropElsewhere) != true { throw noPane(r.id) }
            return Cx.Reply(ok: true)
        case .way:
            let p = try r.id.flatMap { server.panes[$0] }.orThrow(noPane(r.id))
            return with { $0.text = p.way?.address }
        case .new, .tab, .split:
            guard knowsTerminals(again: { [weak self] in try self?.aboutPanes(r) }) else { return nil }
            var beside: (any Block)?
            var session: String? = r.op == .new && r.elsewhere == true ? nil : UUID().uuidString
            if r.op == .split {
                let b = try r.id.flatMap { server.blocks[$0] }.orThrow(noPane(r.id))
                beside = b
                session = try server.home(of: b)
            } else if r.op == .tab {
                session = try known(r.sessionID)
            }
            let p = try server.start(r, in: session, beside: beside)
            return with { $0.pane = p.id; $0.session = session }
        default:
            return with {
                $0.panes = server.panes.map { id, p in
                    var i = p.info
                    let b = server.blocks[id]
                    i.type = b?.listedType
                    i.unsaved = b?.contract.unsaved.flatMap { b?.state[$0.at]?.items.count }
                    i.session = server.sessions.session(of: i.id)
                    return i
                }.sorted { $0.created < $1.created }
                $0.saved = Array(server.store.panes)
            }
        }
    }

    private func attach(_ r: Cx.Request) throws -> Cx.Reply? {
        let id = r.id ?? "", size = r.size ?? Cx.Size(cols: 80, rows: 24)
        guard !id.isEmpty else { throw BlockFailure("attach needs a pane id") }
        if let name = r.stream { return try attach(to: name, of: id, size) }
        if let b = server.blocks[id] {
            // A shell must not take the place of a block of another type.
            guard b.contract.isAttachable else {
                var no = Cx.Reply(ok: false, error: "\(b.contract.type) is no terminal; update Conterm X here to see it")
                no.block = b.contract.type
                return no
            }
            if b.terminal == nil {
                // Its program is on its way.
                withTerminal(of: b) { [weak self] r in
                    guard let self else { return }
                    switch r {
                    case .success(let p):
                        reply(with { $0.created = false })
                        show(p, size)
                    case .failure(let e): reply(.init(ok: false, error: e.description))
                    }
                }
                return nil
            }
        }
        let there = server.pane(id)
        if there == nil, r.existingOnly == true { throw noPane(id) }
        // Nor of one that was closed while this was on its way.
        if there == nil, server.store.isBlock(id) { throw BlockFailure("the block was closed") }
        guard there != nil || knowsTerminals(again: { [weak self] in try self?.attach(r) }) else { return nil }
        let p = try there ?? server.open(id: id, size: size, cwd: r.cwd, env: r.env ?? CxTools.basicEnvironment())
        reply(with { $0.created = there == nil })
        show(p, size)
        return nil
    }

    /// Connects it with the socket of a block's program, once that has one.
    private func attach(to name: String, of id: String, _ size: Cx.Size) throws -> Cx.Reply? {
        let b = try server.blocks[id].orThrow(noPane(id))
        let stream = b.contract.streams.first { $0.name == name }
        let at = try (stream?.at).orThrow("a \(b.contract.type) has no stream “\(name)”")
        var found: (Int32, Pane)?
        let since = Date()
        later({ [weak b] in
            guard let b else { return .failure(.init("the block was closed")) }
            if let p = b.problem { return .failure(.init(p)) }
            guard let t = b.terminal else { return nil }
            // It says where in its own time, and listens there a little later.
            guard t.pid > 0 else { return .failure(.init("its program has ended")) }
            if let stream, b.isWithout(stream) { return .failure(.init("its program can only be shown as a terminal now")) }
            do {
                if let path = b.state[at]?.text, !path.isEmpty, let fd = try CxSocket.connect(path, waits: false) {
                    found = (fd, t)
                    return .success(.null)
                }
            } catch { return .failure(.init("\(error)")) }
            return since.timeIntervalSinceNow > -Self.patience ? nil : .failure(.init("its program doesn't say where it listens"))
        }) { [weak self] r in
            guard let self else { if let found { sysClose(found.0) }; return }
            switch r {
            case .success:
                guard let (fd, t) = found else { return }
                reply(with { $0.created = false })
                show(t, over: fd, size)
            case .failure(let e): reply(.init(ok: false, error: e.description))
            }
        }
        return nil
    }

    /// One that never says where it listens may be too old for it. Who asked can
    /// then do something else.
    private static let patience = Double(ProcessInfo.processInfo.environment["CX_STREAM_PATIENCE"] ?? "") ?? 10

    private func noPane(_ id: String?) -> BlockFailure { .init("no such pane: \(id ?? "")") }

    // MARK: Sessions

    /// `id`, if there is a record of such a session.
    private func known(_ id: String?) throws -> String {
        guard let id, server.sessions.get(id, live: [:]) != nil else { throw BlockFailure("no such session: \(id ?? "")") }
        return id
    }

    private func aboutSessions(_ r: Cx.Request) throws -> Cx.Reply? {
        let id = r.id ?? ""
        switch r.op {
        case .session:
            let s = try server.sessions.get(id, live: server.blocks).orThrow("no such session: \(id)")
            return with { $0.sessions = [s] }
        case .put:
            let s = try r.session.orThrow("put needs a session")
            let t = try server.sessions.put(s, window: r.window, elsewhere: r.elsewhere == true, who: who) { server.blocks[$0] != nil }
            for c in t.made { server.tell(c, in: s.id) }
            return with { $0.revision = t.revision; $0.changes = t.lacks.isEmpty ? nil : t.lacks }
        case .end:
            guard r.id != nil else { throw BlockFailure("end needs a session id") }
            let s = server.sessions.get(id, live: server.blocks)
            if r.onlyIfDead == true, (s?.live ?? 0) > 0 { return Cx.Reply(ok: true) }
            // One on another machine isn't this session's to end, also when that
            // machine is this one.
            for p in Set((s?.panes ?? []).filter { s?.hosts?[$0] == nil } + (r.panes ?? [])) {
                if let live = server.blocks[p] { live.close() } else { server.store.remove(p) }
            }
            server.sessions.remove(id)
            return Cx.Reply(ok: true)
        case .rename:
            var e = Cx.Event(.renamed, session: try known(r.id))
            let name = r.label?.trimmingCharacters(in: .whitespacesAndNewlines)
            e.label = name?.isEmpty == false ? name : nil
            e.change = try server.sessions.rename(id, e.label)
            server.tell(e)
            return Cx.Reply(ok: true)
        case .regroup:
            guard r.id != nil, let change = r.regroup else { throw BlockFailure("regroup needs a session and a change") }
            var e = Cx.Event(.regrouped, session: id)
            e.change = try server.sessions.regroup(id, change)
            e.regroup = e.change?.regroup
            server.tell(e)
            return Cx.Reply(ok: true)
        case .timeline: return try with { $0.timeline = try server.sessions.timeline(id, last: min(max(r.lines ?? 100, 1), History.most)) }
        case .undo: return try with { $0.changes = try server.undo(id, again: r.on == false, who: who) }
        case .branch: return try with { $0.session = try server.branch(id, at: r.number) }
        case .pack: return try with { $0.parcel = try r.known.map { try server.pack(id, known: $0) } ?? server.pack(id) }
        case .unpack: return try with { $0.session = try server.unpack(r.parcel ?? Data(), foreign: r.elsewhere == true) }
        case .mirror: return try mirror(r)
        default: return with { $0.sessions = server.sessions.list(live: server.blocks) }
        }
    }

    private func mirror(_ r: Cx.Request) throws -> Cx.Reply {
        let all = server.mirrors, id = r.id ?? ""
        return try with {
            switch r.text {
            case "start": $0.mirrors = [try all.start(id, to: r.host ?? "")]
            case "stop": $0.mirrors = try all.stop(id, to: r.host)
            case "known": $0.known = try all.known(id)
            case "keep": $0.known = try all.keep(id, r.parcel ?? Data(), from: r.label ?? "another machine")
            case "open": $0.session = try all.open(id)
            case "remove": try all.remove(id)
            default: $0.mirrors = all.all
            }
        }
    }

    // MARK: The app

    /// Without a text in the reply no app was there to act on it.
    private var toldApp: String? { server.hasApp ? "app" : nil }

    private func forTheApp(_ r: Cx.Request) throws -> Cx.Reply? {
        switch r.op {
        case .act: return try act(r)
        case .browse: return browse(r)
        default:
            let isShow = r.op == .show
            // One on another machine is for the app to look up.
            if let host = r.host {
                var e = Cx.Event(isShow ? .show : .focus, pane: isShow ? nil : r.id, session: isShow ? r.id : r.sessionID)
                e.host = host
                server.tell(e)
                return with { $0.text = toldApp }
            }
            guard let id = isShow ? r.id : r.id.flatMap({ server.sessions.session(of: $0) }), server.sessions.get(id, live: [:]) != nil else {
                throw BlockFailure("no such \(isShow ? "session" : "pane"): \(r.id ?? "")")
            }
            // With no app and no Mac to start one on, none will come to close it.
            if server.hasApp || CxTools.isMac { try server.sessions.setOpen(id) }
            server.tell(.init(isShow ? .show : .focus, pane: isShow ? nil : r.id, session: id))
            return with { $0.text = toldApp; $0.session = id }
        }
    }

    private func act(_ r: Cx.Request) throws -> Cx.Reply {
        let session = r.id.flatMap { server.sessions.session(of: $0) }
        if let id = r.id, server.blocks[id] == nil, session == nil { throw noPane(id) }
        var e = Cx.Event(.act, pane: r.id)
        e.command = r.text
        // A pane in no record yet is one that only its window knows.
        guard let id = r.id, let s = session, let c = LayoutChange((r.text ?? "").split(separator: " ").map(String.init), of: id) else {
            server.tell(e)
            return with { $0.text = toldApp }
        }
        e.change = try server.sessions.change(s, c).orThrow(Self.cannot(c))
        e.session = s
        server.tell(e)
        return with { $0.text = "done" }
    }

    private static func cannot(_ c: LayoutChange) -> String {
        switch c.kind {
        case .resize: "there is no divider to move that way"
        case .swap: "only two panes in one tab can trade places"
        case .move where c.other == nil: "it is alone in its tab already"
        default: "that pane is not in the session"
        }
    }

    private func browse(_ r: Cx.Request) -> Cx.Reply {
        var e = Cx.Event(.browse, pane: r.id)
        e.text = r.text
        let to = server.recipient(r.target), said: String?
        switch to {
        case .computer: said = nil
        case .phone: said = "phone"
        case .later: said = "later"
        }
        if let what = r.text, what.hasPrefix("/") {
            var s = stat()
            let isThere = stat(what, &s) == 0
            if said != nil, !isThere || s.st_mode & S_IFMT != S_IFREG {
                var no = Cx.Reply(ok: false, error: "only a file can be sent to the user's phone; pack a folder first")
                no.text = "phone"
                return no
            }
            if isThere { e.bytes = Int64(s.st_size) }
        }
        server.offer(e, to: to)
        return with { $0.text = said ?? toldApp }
    }

    // MARK: Other machines and people

    private func aboutOthers(_ r: Cx.Request) throws -> Cx.Reply? {
        let net = server.tailnet
        switch r.op {
        case .node:
            if let inside = r.insideVPN { try net.set(insideVPN: inside) }
            return with { $0.node = net.nodeInfo }
        case .login:
            try net.login(r.on ?? true)
            server.checkIdle()
            return with { $0.node = net.nodeInfo }
        case .share:
            try onlyHere()
            return try with { $0.shares = try server.share(r) }
        case .logout:
            net.logout { [weak self] why in
                guard let self else { return }
                server.checkIdle()
                reply(with { $0.node = self.server.tailnet.nodeInfo; $0.text = why })
            }
        case .machines:
            net.machines(onlyKnown: r.existingOnly == true) { [weak self] in
                guard let self else { return }
                switch $0 {
                case .success(let all): reply(with { $0.machines = all })
                case .failure(let e): reply(.init(ok: false, error: "\(e)"))
                }
            }
        case .pair, .devices:
            try onlyHere()
            try pair(r)
        default:
            if r.op == .tailnet {
                if let on = r.on {
                    try net.set(on: on, allow: r.allow)
                    server.dropUnused()
                }
                server.checkIdle()
            }
            net.settled { [weak self] in
                guard let self else { return }
                reply(with { $0.server = self.server.info(); $0.server?.kind = ThisMachine.kind })
            }
        }
        return nil
    }

    private func pair(_ r: Cx.Request) throws {
        let pairing = server.pairing
        switch (r.op, r.text) {
        case (.pair, "start"): try pairing.begin(hosts: r.allow ?? [])
        case (.pair, "yes"): try pairing.answer(true)
        case (.pair, "no"): try pairing.answer(false)
        case (.pair, "stop"): pairing.cancel()
        case (.devices, "remove"): try pairing.remove(r.id ?? "")
        default: break
        }
        pairing.settled { [weak self] in
            guard let self else { return }
            reply(with { $0.pairing = pairing.info; $0.devices = pairing.devices })
        }
    }

    /// The text says what is wanted: nothing for the list, `follow`, `tell` from
    /// the `cx` that copies, `job` from one that is to go on with it, or an order.
    private func aboutTransfers(_ r: Cx.Request) throws -> Cx.Reply? {
        let all = server.transfers
        switch r.text {
        case nil: break
        case "follow":
            followsTransfers = true
            all.follow(self)
            server.checkIdle()
        case "tell":
            let t = try r.transfer.orThrow("tell needs a transfer"), by = try r.teller.orThrow("tell needs a teller")
            // Only the first is answered: nobody waits after that.
            return try all.tell(t, by: by, from: self) ? Cx.Reply(ok: true) : nil
        case "job": return with { $0.transfers = all.job(r.id ?? "").map { [$0] } ?? [] }
        case let word?:
            try all.order(Cx.TransferOrder(rawValue: word).orThrow("no such order: \(word)"), r.id)
        }
        return with { $0.transfers = all.list }
    }

    // MARK: Connections given away

    private func stream(_ r: Cx.Request) throws -> Cx.Reply? {
        // An answer is to a connection that was let through already.
        if r.op != .answer, let no = Policy.current.refusal(r.op == .pipe ? .files : .ports) { throw BlockFailure(no) }
        switch r.op {
        case .pipe:
            var env = CxTools.basicEnvironment()
            env["COPYFILE_DISABLE"] = "1"   // no ._ files in what tar packs
            let done = server.began()
            Streams.pipe(handOver(), r.text ?? "", env: env.merging(r.set ?? [:]) { $1 }, then: done)
        case .dial:
            let done = server.began()
            Streams.dial(handOver(), r.text ?? "localhost", r.port ?? 0, then: done)
        case .lend:
            let l = try Lent(port: r.port ?? 0) { [weak self] id in
                var e = Cx.Event(.connection); e.text = id
                if let d = try? JSONEncoder().encode(e) { self?.sendEvent(d) }
            }
            server.lent[ObjectIdentifier(self)] = l
            return with { $0.text = String(l.port) }
        default:
            let c = try r.id.flatMap(server.takeLent).orThrow("that connection is gone")
            let done = server.began(), s = handOver()
            s.send(Cx.Reply(ok: true))
            Thread.detachNewThread { s.join(c); done() }
        }
        return nil
    }

    // MARK: From before there were blocks

    /// As calls of whatever has the method.
    private func call(_ r: Cx.Request) -> Cx.Reply? {
        let name = r.op == .label ? "rename" : r.op.rawValue
        guard let p = r.id.flatMap({ server.blocks[$0] }), p.contract.methods.contains(where: { $0.name == name }) else {
            // It may have been quicker than the question.
            if r.op == .wait, r.until == .exit, let code = r.id.flatMap(server.exitCode) { return with { $0.exitCode = code } }
            if r.op == .read, let b = r.id.flatMap({ server.blocks[$0] }), b.contract.isVisible { return readView(of: b, r) }
            return Cx.Reply(ok: false, error: noPane(r.id).description)
        }
        let text = r.text.map { JSON.text($0) }
        let args: [String: JSON?] = switch r.op {
        case .send: ["text": text ?? .text("")]
        case .run: ["command": text ?? .text("")]
        case .wait: ["until": .text((r.until ?? .idle).rawValue), "text": text]
        case .label: ["name": r.label.map { .text($0) }]
        case .report: ["phase": .text(r.agent?.phase.rawValue ?? "end"), "tool": r.agent.map { .text($0.tool) }]
        default: ["lines": r.lines.map { .integer($0) }, "colors": r.on.map { .flag($0) }, "as_is": r.asIs.map { .flag($0) }]
        }
        call(p, name, .object(some: args)) { [weak self] in
            guard let self else { return }
            switch $0 {
            case .failure(let e): reply(.init(ok: false, error: e.description))
            case .success(let v):
                reply(with {
                    $0.text = v["text"]?.text ?? v["agent"]?.text
                    $0.exitCode = v["status"]?.integer.flatMap(Int32.init(exactly:))
                })
            }
        }
        return nil
    }

    /// Of a block without a terminal: what it shows, in words.
    private func readView(of b: any Block, _ r: Cx.Request) -> Cx.Reply? {
        call(b, BlockView.method.name, .null) { [weak self] in
            guard let self else { return }
            do {
                var lines = try BlockView(BlockView.tidy($0.get()), of: b.contract).words.split(separator: "\n", omittingEmptySubsequences: false)
                if let n = r.lines { lines = Array(lines.prefix(max(n, 0))) }
                reply(with { $0.text = lines.joined(separator: "\n") })
            } catch { reply(.init(ok: false, error: "\(error)")) }
        }
        return nil
    }
}

private extension Optional {
    func orThrow(_ why: @autoclosure () -> String) throws -> Wrapped {
        guard let self else { throw BlockFailure(why()) }
        return self
    }
    func orThrow(_ why: @autoclosure () -> BlockFailure) throws -> Wrapped {
        guard let self else { throw why() }
        return self
    }
}
