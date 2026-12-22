import CxCore
import Darwin
import Foundation

final class Client {
    let writer: Writer
    private let fd: Int32
    private unowned let server: Server
    private var parser = Cx.Parser()
    private var reader: DispatchSourceRead?
    private weak var pane: Pane?
    private var closing = false
    private var buffer = [UInt8](repeating: 0, count: 65536)

    init(fd: Int32, server: Server) {
        self.fd = fd
        self.server = server
        writer = Writer(fd: fd)
        let r = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        r.setEventHandler { [weak self] in self?.readable() }
        r.setCancelHandler { Darwin.close(fd) }
        reader = r
        r.resume()
    }

    func send(_ kind: Cx.Kind, _ data: Data) { writer.write(Cx.frame(kind, data)) }

    private func reply(_ r: Cx.Reply) { if let d = try? Cx.frame(json: r) { writer.write(d) } }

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
        case .input: pane?.input(payload)
        case .resize: if let s = Cx.Size(data: payload) { pane?.resize(s) }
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
        switch r.op {
        case .ping: ok.serverPID = getpid()
        case .list: ok.panes = server.panes.values.map(\.info).sorted { $0.created < $1.created }
        case .attach:
            guard let id = r.id, !id.isEmpty else { return reply(.init(ok: false, error: "attach needs a pane id")) }
            let size = r.size ?? Cx.Size(cols: 80, rows: 24)
            do {
                let existing = server.panes[id]
                if existing == nil, r.existingOnly == true { return reply(.init(ok: false, error: "no such pane: \(id)")) }
                let p = try existing ?? server.open(id: id, size: size, cwd: r.cwd, env: r.env ?? [:])
                ok.created = existing == nil
                reply(ok)
                pane = p
                p.attach(self, size: size)
            } catch { reply(.init(ok: false, error: "\(error)")) }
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
            for p in Set((s?.panes ?? []) + (r.panes ?? [])) { server.panes[p]?.kill() }
            server.sessions.remove(id)
        case .kill, .send, .read:
            guard let p = r.id.flatMap({ server.panes[$0] }) else {
                return reply(.init(ok: false, error: "no such pane: \(r.id ?? "")"))
            }
            switch r.op {
            case .kill: p.kill()
            case .send: p.input(Data((r.text ?? "").utf8))
            default: ok.text = p.screen.plainText
            }
        }
        reply(ok)
    }

    func closeAfterFlush() {
        closing = true
        if writer.pending == 0 { close(); return }
        writer.onDrain = { [weak self] in
            guard let self, self.writer.pending == 0 || self.writer.failed else { return }
            self.close()
        }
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
