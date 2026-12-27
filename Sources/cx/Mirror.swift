import CxCore
import Foundation

/// `cx mirror`: a session kept up to date on another machine.
func mirrorCommand(_ a: Arguments) throws {
    var r = Cx.Request(op: .mirror)
    if a.flags.contains("--run") { try mirror(a.word(0), to: a.word(1), as: a.word(2)) }
    if a.flags.contains("--open") {
        r.id = try copy(a.word(0)); r.text = "open"
        guard let s = try ask(r, timeout: 60).session else { fail("the server gave nothing") }
        if json { try printJSON(["session": s]) } else { print(s) }
        return
    }
    if a.flags.contains("--remove") { r.id = try copy(a.word(0)); r.text = "remove"; return try done(ask(r)) }
    if a.flags.contains("--stop") {
        r.id = try resolveSession(a.word(0)); r.host = a.values["--to"]?.last; r.text = "stop"
        let gone = try ask(r).mirrors ?? []
        // What is over there is of no use to anyone any more.
        for m in gone where m.taken != true {
            guard let to = m.to else { continue }
            var d = Cx.Request(op: .mirror, id: m.id)
            d.text = "remove"
            let why = Result { let fd = try CxRemote.connect(to); defer { close(fd) }; return try CxSocket.call(fd, d, timeoutMS: 10_000) }
            if case .failure(let e) = why { FileHandle.standardError.write(Data("cx: the copy on \(CxRemote.display(to)) is still there: \(e)\n".utf8)) }
        }
        return try finished()
    }
    if let to = a.values["--to"]?.last {
        guard to != host else { fail("it is there already", 64) }
        r.id = try resolveSession(a.word(0)); r.host = to; r.text = "start"
    } else if !a.words.isEmpty { fail("say where to: cx mirror SESSION --to HOST", 64) }
    let all = try ask(r).mirrors ?? []
    if json { return try printJSON(all) }
    if all.isEmpty { print("no session is kept on another machine, and none of another here") }
    for m in all {
        let when = m.at.map { Date(timeIntervalSince1970: $0).formatted(date: .abbreviated, time: .standard) }
        let what = m.taken == true ? "opened there, so no longer sent" : m.problem ?? when.map { "as of \($0)" } ?? "being sent"
        print("\(m.id.prefix(8))  \(m.name)  \(m.to.map { "to " + CxRemote.display($0) } ?? "from " + (m.from ?? ""))  \(what)")
    }
}

/// One that another machine keeps here, by its ID or name.
private func copy(_ word: String) throws -> String {
    let all = (try ask(.init(op: .mirror)).mirrors ?? []).filter { $0.from != nil }
    let named = all.filter { $0.name == word || word.count >= 4 && $0.id.lowercased().hasPrefix(word.lowercased()) }
    guard let one = named.first else { fail("no session of another machine is kept here as \(word)", 3) }
    guard named.count == 1 else { fail("\(named.count) sessions kept here are \(word); use the ID", 3) }
    return one.id
}

/// Started by the server for each: sends what is new every few seconds, over a
/// connection it keeps, until the server closes its own to it.
private func mirror(_ session: String, to host: String, as copy: String) throws -> Never {
    let every = Int32((Double(ProcessInfo.processInfo.environment["CX_MIRROR_EVERY"] ?? "") ?? 15) * 1000)
    func say(_ n: Cx.MirrorNews) { if let d = try? Cx.frame(json: n) { _ = CxSocket.writeAll(1, d) } }
    func here(_ r: Cx.Request) throws -> Cx.Reply {
        guard let fd = try CxSocket.connect(CxSocket.path) else { exit(0) }
        defer { close(fd) }
        return try CxSocket.call(fd, r, timeoutMS: 30_000)
    }
    do {
        let there = try CxRemote.connect(host, unattended: true)
        func far(_ what: String, _ parcel: Data? = nil) throws -> Cx.Reply {
            var r = Cx.Request(op: .mirror, id: copy)
            r.text = what; r.parcel = parcel
            r.label = SessionLink.here(tailnet: nil)
            let reply = try CxSocket.call(there, r, timeoutMS: 60_000)
            guard !reply.ok else { return reply }
            if reply.error == "it was opened there" { say(.init(taken: true)); exit(0) }
            throw CxSocket.Failure(reply.error == "unreadable request" ? "the Conterm X there is too old for it; update it" : reply.error ?? "refused")
        }
        var known = try far("known").known ?? [:]
        while true {
            var p = Cx.Request(op: .pack, id: session)
            p.known = known
            let new = try here(p)
            if !new.ok {
                guard new.error?.hasPrefix("no such session") == true else { throw CxSocket.Failure(new.error ?? "refused") }
                _ = try far("remove")
                say(.init(over: true))
                exit(0)
            }
            // Asked even with nothing to send, or its being opened would go
            // unnoticed.
            known = try (new.parcel.map { try far("keep", $0) } ?? far("known")).known ?? [:]
            say(.init(at: Date().timeIntervalSince1970))
            var server = pollfd(fd: 0, events: Int16(POLLIN), revents: 0)
            if poll(&server, 1, every) > 0 { exit(0) }
        }
    } catch {
        say(.init(problem: "\(error)"))
        exit(1)
    }
}
