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
    private(set) var isApp = false
    /// The phone or tablet it is.
    private(set) var device: String?
    private var buffer = [UInt8](repeating: 0, count: 65536)

    /// Who it is, when it came over the tailnet.
    private let who: String?
    private let since = Date()
    var info: Cx.ClientInfo { .init(who: who, app: isApp, pane: pane?.id, since: since) }
    /// The socket now belongs to a stream.
    private final class Fate { var givenAway = false }
    /// Apart from the client, which may be gone when its reader ends.
    private let fate = Fate()

    init(fd: Int32, server: Server, who: String?) {
        self.fd = fd
        self.who = who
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

    func send(_ kind: Cx.Kind, _ data: Data) { writer.write(Cx.frame(kind, data)) }

    func reply(_ r: Cx.Reply) { if let d = try? Cx.frame(json: r) { writer.write(d) } }

    private func readable() {
        let n = read(fd, &buffer, buffer.count)
        if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
        guard n > 0 else { close(); return }
        parser.push(Data(buffer[0..<n]))
        do {
            while !closing, let (kind, payload) = try parser.next() { handle(kind, payload) }
        } catch { close() }
    }

    private func handle(_ kind: Cx.Kind, _ payload: Data) {
        switch kind {
        case .input:
            if !Pane.isAnswer(payload), !Pane.isMotion(payload) { server.typedOn = device }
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

    private func handle(_ r: Cx.Request) {
        var ok = Cx.Reply(ok: true)
        if let d = r.device { device = d }
        switch r.op {
        case .ping: ok.serverPID = getpid()
        case .list: ok.panes = server.panes.values.map {
                var i = $0.info
                i.session = server.sessions.session(of: i.id)
                return i
            }.sorted { $0.created < $1.created }
            ok.saved = Array(server.saved.ids)
        case .attach:
            guard let id = r.id, !id.isEmpty else { return reply(.init(ok: false, error: "attach needs a pane id")) }
            let size = r.size ?? Cx.Size(cols: 80, rows: 24)
            do {
                let existing = server.panes[id]
                if existing == nil, r.existingOnly == true { return reply(.init(ok: false, error: "no such pane: \(id)")) }
                let p = try existing ?? server.open(id: id, size: size, cwd: r.cwd, env: r.env ?? CxTools.basicEnvironment())
                ok.created = existing == nil
                reply(ok)
                pane = p
                p.attach(self, size: size)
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
        case .label:
            guard let p = r.id.flatMap({ server.panes[$0] }) else { return reply(.init(ok: false, error: "no such pane: \(r.id ?? "")")) }
            let name = r.label?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let name, let other = server.panes.values.first(where: { $0.label == name && $0 !== p }) {
                return reply(.init(ok: false, error: "\(other.id) has that name"))
            }
            p.label = name?.isEmpty == false ? name : nil
            p.changed = true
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
        case .sessions: ok.sessions = server.sessions.list(live: server.panes)
        case .session:
            guard let s = r.id.flatMap({ server.sessions.get($0, live: server.panes) }) else {
                return reply(.init(ok: false, error: "no such session: \(r.id ?? "")"))
            }
            ok.sessions = [s]
        case .put:
            guard let s = r.session else { return reply(.init(ok: false, error: "put needs a session")) }
            do { try server.sessions.put(s) } catch { return reply(.init(ok: false, error: "\(error)")) }
        case .end:
            guard let id = r.id else { return reply(.init(ok: false, error: "end needs a session id")) }
            let s = server.sessions.get(id, live: server.panes)
            if r.onlyIfDead == true, (s?.live ?? 0) > 0 { break }
            for p in Set((s?.panes ?? []) + (r.panes ?? [])) {
                if let live = server.panes[p] { live.kill() } else { server.saved.remove(p) }
            }
            server.sessions.remove(id)
        case .watch:
            watching = true
            watchesOutput = r.on == true
            isApp = r.label == "app"
            server.checkIdle()
        case .new, .tab, .split:
            do {
                var beside: Pane?
                var session = UUID().uuidString
                if r.op == .split {
                    guard let p = r.id.flatMap({ server.panes[$0] }) else {
                        return reply(.init(ok: false, error: "no such pane: \(r.id ?? "")"))
                    }
                    beside = p
                    if let s = server.sessions.session(of: p.id) { session = s }
                    else if p.client != nil { return reply(.init(ok: false, error: "that pane is not in a session")) }
                    else {
                        // A shell on its own becomes a session to be split.
                        try server.sessions.add(.init(pane: p.id, cwd: p.cwd), to: session, label: nil, title: p.screen.title ?? "Shell")
                    }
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
            if let id = r.id, server.panes[id] == nil { return reply(.init(ok: false, error: "no such pane: \(id)")) }
            var e = Cx.Event(.act, pane: r.id)
            e.command = r.text
            ok.text = server.hasApp ? "app" : nil
            server.tell(e)
        case .regroup:
            guard let id = r.id, let change = r.regroup else { return reply(.init(ok: false, error: "regroup needs a session and a change")) }
            var e = Cx.Event(.regrouped, session: id)
            do { e.regroup = try server.sessions.regroup(id, change) } catch { return reply(.init(ok: false, error: "\(error)")) }
            server.tell(e)
        case .rename:
            guard let id = r.id, server.sessions.get(id, live: [:]) != nil else {
                return reply(.init(ok: false, error: "no such session: \(r.id ?? "")"))
            }
            let name = r.label?.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = name?.isEmpty == false ? name : nil
            do { try server.sessions.rename(id, label) } catch { return reply(.init(ok: false, error: "\(error)")) }
            var e = Cx.Event(.renamed, session: id)
            e.label = label
            server.tell(e)
        case .wait:
            guard let id = r.id, let p = server.panes[id] else {
                // It may have been quicker than the question.
                if r.until == .exit, let code = r.id.flatMap(server.exitCode) { ok.exitCode = code; break }
                return reply(.init(ok: false, error: "no such pane: \(r.id ?? "")"))
            }
            return wait(for: p, r)
        case .kill, .send, .read, .report, .run:
            guard let p = r.id.flatMap({ server.panes[$0] }) else {
                return reply(.init(ok: false, error: "no such pane: \(r.id ?? "")"))
            }
            switch r.op {
            case .kill: p.kill()
            case .send:
                if device != nil { server.typedOn = device }
                p.input(Data((r.text ?? "").utf8))
            case .report:
                // It becomes part of an escape sequence; nothing in it may end one.
                let tool = (r.agent?.tool ?? "generic").filter { $0.isLetter || $0.isNumber || $0 == "-" }
                p.inject("\u{1b}]9;conterm-agent:\(tool):\(r.agent.map { Self.word($0.phase) } ?? "end"):\u{07}")
            case .run: return run(p, r.text ?? "")
            default: ok.text = r.lines.map(p.screen.visibleText) ?? p.screen.plainText
            }
        }
        reply(ok)
    }

    private static func word(_ p: Cx.Agent.Phase) -> String {
        switch p { case .ready: "idle"; case .working: "prompt"; case .attention: "attention" }
    }

    private func wait(for p: Pane, _ r: Cx.Request) {
        let id = p.id, until = r.until ?? .idle, text = r.text ?? ""
        var seen = -1
        server.waiters.add(self) { [weak p, unowned server] in
            var ok = Cx.Reply(ok: true)
            guard let p, server.panes[id] === p else {
                if until == .exit { ok.exitCode = server.exitCode(of: id); return ok }
                return .init(ok: false, error: "the pane ended")
            }
            switch until {
            case .exit: return nil
            case .idle:
                guard p.pendingCommand == nil, !p.running else { return nil }
                ok.exitCode = p.activity.exitCode
            case .agent:
                // One that has yet to report is still starting.
                guard p.pendingCommand == nil, !p.activity.agentWorking,
                      p.activity.agent != nil || !p.running else { return nil }
                ok.text = p.activity.agent?.phase.rawValue
            case .text:
                guard p.outputs != seen else { return nil }
                seen = p.outputs
                guard p.screen.plainText.contains(text) else { return nil }
            }
            return ok
        }
    }

    /// Types a command and answers when it is done, with its output.
    private func run(_ p: Pane, _ command: String) {
        // A shell runs programs of its own while it starts; the command waits
        // for the first prompt.
        guard p.pendingCommand == nil, !p.running || p.isStarting else {
            return reply(.init(ok: false, error: "the pane is busy\(p.activity.command.map { ": \($0)" } ?? "")"))
        }
        let id = p.id, before = p.activity.finished
        p.captureNext()
        p.typeWhenReady(command)
        server.waiters.add(self) { [weak p, unowned server] in
            guard let p, server.panes[id] === p else { return .init(ok: false, error: "the shell ended") }
            guard p.pendingCommand == nil else { return nil }
            var ok = Cx.Reply(ok: true)
            if p.activity.reports {
                guard p.activity.finished > before else { return nil }
                ok.exitCode = p.activity.exitCode
                ok.text = p.output
            } else if p.running { return nil }
            return ok
        }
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
        writer.cancel()
        reader?.cancel()
        reader = nil
        server.drop(self)
    }
}
