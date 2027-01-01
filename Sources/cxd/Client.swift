import CxCore
import Foundation

final class Client {
    let writer: Writer
    private let fd: Int32
    unowned let server: Server
    private var parser = Cx.Parser()
    private var reader: FileWatch?
    private weak var pane: Pane?
    var isAttached: Bool { pane != nil }
    /// What it draws the pane's program from, if it does that itself.
    private var socket: ProgramSocket?
    private var closing = false
    var watching = false
    /// Told of transfers, and of nothing else.
    var followsTransfers = false
    /// The transfers it has told of.
    var toldTransfers: Set<String> = []
    var watchesOutput = false
    var watchesWork = false
    var watchesTools = false
    var watchesSites = false
    /// Told of blocks of every type, and not of panes besides.
    var topics: Set<Topic> = [.pane]
    var isApp = false
    /// The phone or tablet it is.
    var device: String?
    /// Pings once an offer has arrived.
    var confirms = false
    /// It asks now and then whether it is still connected; see `Pulse`.
    var asksForLife = false
    private var buffer = [UInt8](repeating: 0, count: 65536)

    /// Who it is, when it came over the tailnet.
    let who: String?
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
    /// It has asked for something. The node of another machine keeps connections
    /// at hand that nobody uses yet.
    private(set) var hasSpoken = false
    private let since = Date()
    var info: Cx.ClientInfo {
        .init(who: who, app: isApp, pane: pane.flatMap { $0.rests(self) ? nil : $0.id }, since: since,
              phone: device != nil ? true : nil, guest: guest != nil ? true : nil)
    }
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
        let r = watchFile(fd)
        r.setEventHandler { [weak self] in self?.readable() }
        r.setCancelHandler { [fate] in if !fate.givenAway { sysClose(fd) } }
        reader = r
        r.resume()
    }

    /// One that has stopped reading is let go rather than remembered for.
    func sendEvent(_ d: Data) {
        // Counted only while much is on its way, which can be an answer.
        if writer.pending <= 1 << 20 { late = 0 }
        late += d.count
        if late > 1 << 20 { close() } else { send(.event, d) }
    }
    private var late = 0

    /// How much may wait to be read before no more is answered. One of the
    /// user's own is only kept from using up the machine by mistake.
    private var most: Int { guest == nil ? 64 << 20 : 4 << 20 }
    private var isHeld = false
    private func hold() {
        guard !isHeld, !closing else { return }
        let goOn = { [weak self] in self?.release(); self?.goOnSoon() }
        if socket?.isFull({ goOn() }) == true { return stopReading() }
        if let full, full.isFull({ goOn() }) {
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
            if poll(&p, 1, 0) > 0, p.revents & Int16(POLLHUP | POLLERR) != 0 { return close() }
            // What asks whether anyone is here isn't read either.
            if asksForLife, writer.pending == 0 { reply(.init(ok: true)) }
            lookWhetherGone()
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
        hasSpoken = true
        parser.push(Data(buffer[0..<n]))
        goOn()
    }
    /// Whether what a new terminal is to be like has been read. If not it is
    /// now, and only then come the request and all that this client says after it.
    func knowsTerminals(again: @escaping () throws -> Cx.Reply?) -> Bool {
        guard !TerminalFile.shared.isCurrent else { return true }
        if !isHeld { stopReading() }
        TerminalFile.shared.read { [weak self] in
            guard let self, !closing else { return }
            do { if let r = try again() { reply(r) } } catch { reply(.init(ok: false, error: "\(error)")) }
            release()
            goOnSoon()
        }
        return false
    }
    private func goOn() {
        do {
            while !closing, !isHeld, let (kind, payload) = try parser.next() { handle(kind, payload); hold() }
        } catch { close() }
    }

    private func handle(_ kind: Cx.Kind, _ payload: Data) {
        switch kind {
        case .input:
            if let socket {
                pane?.toldByItsOwn()
                return socket.write(payload)
            }
            if let guest {
                // What their terminal says by itself would answer for the user's.
                guard let pane, server.share(guest, of: pane.id)?.typing == true, !Pane.isAnswer(payload) else { return }
                full = pane
                return pane.input(payload, from: self)
            }
            if !Pane.isAnswer(payload), !Pane.isMotion(payload) { server.typedOn = device }
            full = pane
            pane?.input(payload, from: self)
        case .typed: if guest == nil { server.typedOn = device }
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

    /// One at a time: the one before would go on being sent.
    func show(_ p: Pane, _ size: Cx.Size) {
        guard !closing else { return }
        leave(for: p)
        p.attach(self, size: size)
    }
    private func leave(for p: Pane?) {
        socket?.close()
        socket = nil
        if let old = pane, old !== p { old.detach(self) }
        pane = p
    }

    func rest(_ isOut: Bool, _ size: Cx.Size?) { pane?.rest(self, isOut, size) }

    /// Lends it the connection to the program that is in the pane.
    func show(_ p: Pane, over fd: Int32, _ size: Cx.Size) {
        guard !closing else { sysClose(fd); return }
        leave(for: p)
        socket = ProgramSocket(fd, for: self) { [weak self, weak p] in
            // It closes that a moment before it ends, and then the pane says how.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                guard let self, let p, self.pane === p else { return }
                self.closeAfterFlush()
            }
        }
        p.attach(self, size: size, apart: true)
    }

    /// For a type that keeps what it has in a store: a block is opened for this
    /// one call. Nobody else gets to know it, and it leaves nothing behind.
    private func callKept(_ q: BlockRequest, _ answer: @escaping BlockAnswer) throws {
        guard let type = q.type else { throw BlockFailure("name a block, or a type") }
        let path = try BlockFiles.path(type)
        var one: FileBlock?
        one = FileBlock(path: path, args: .null, folder: q.folder) { [weak self] r in
            func done(_ r: Result<JSON, BlockFailure>) {
                if let one { self?.passing[ObjectIdentifier(one)] = nil }
                answer(r); one?.isPassing = true; one?.close(); one = nil
            }
            switch r {
            case .failure(let e): answer(.failure(e)); one = nil
            case .success(let b):
                guard let self, !closing else { return done(.failure(.init("nobody waits for it"))) }
                passing[ObjectIdentifier(b)] = b
                b.onEvent = { [weak server, weak b] in if let b { server?.noticed(b, $0, $1) } }
                guard b.contract.kept == true else { return done(.failure(.init("a \(b.contract.type) has to be open for that; name one"))) }
                call(b, q.method ?? "", q.args ?? .null, done)
            }
        }
        _ = one
    }

    /// The blocks that are there for one call of this client. Without it nobody
    /// waits for them, and what they have begun is to end.
    private var passing: [ObjectIdentifier: FileBlock] = [:]

    /// The one way to a block's methods.
    func call(_ b: any Block, _ method: String, _ args: JSON, _ answer: @escaping BlockAnswer) {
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

    func handle(_ q: BlockRequest) -> Cx.Reply? {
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
            case .types: finish(.success(BlockFiles.types)) { $0.types = $1 }
            case .list: finish(.success(server.blocks.values.map(server.info).sorted { $0.created < $1.created })) { $0.blocks = $1 }
            case .inspect where q.id != nil:
                let b = try block()
                finish(.success(b)) { $0.contract = $1.contract; $0.blocks = [server.info($1)] }
            case .inspect:
                let builtIn = builtInBlock(q.type)?.contract, own = q.type.map(BlockFiles.own) ?? ""
                // The user's file for it may be wrong, and this is how they learn why.
                if let builtIn, access(own, F_OK) != 0 { finish(.success(builtIn)) { $0.contract = $1 }; return nil }
                FileBlock.inspect(path: builtIn != nil ? own : try BlockFiles.path(q.type ?? "")) { [weak self] r in
                    guard self != nil else { return }
                    finish(r.map { builtIn ?? $0.contract }) { $0.contract = $1 }
                }
            case .open:
                guard q.type != TerminalFile.type || knowsTerminals(again: { [weak self] in self?.handle(q) }) else { return nil }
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
            case .call where q.id == nil:
                try callKept(q) { [weak self] r in
                    guard self != nil else { return }
                    finish(r) { $0.result = $1 }
                }
            case .call:
                call(try block(), q.method ?? "", q.args ?? .null) { [weak self] r in
                    guard self != nil else { return }
                    finish(r) { $0.result = $1 }
                }
            case .take: finish(.success(try server.asks.take(q.ask ?? "", of: q.id ?? ""))) { $0.result = $1 }
            case .answer:
                server.asks.settle(q.ask ?? "", of: q.id ?? "", q.error.map { .failure(.init($0)) } ?? .success(q.args ?? .object([:])))
                reply(.init(ok: true))
            case .close:
                try block().close()
                reply(.init(ok: true))
            }
        } catch { return .init(ok: false, error: "\(error)") }
        return nil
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
    func handOver() -> CxStream {
        fate.givenAway = true
        let s = CxStream(fd, parser: parser, server: true)
        close()
        return s
    }

    func close() {
        closing = true
        leave(for: nil)
        let left = passing.values
        passing = [:]
        left.forEach { $0.close() }
        // One that is held can't be let go of.
        release()
        writer.cancel()
        reader?.cancel()
        reader = nil
        server.drop(self)
    }
}
