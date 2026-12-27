import CxCore
import Foundation

/// `cx share`: sessions that somebody else may see.
func shareCommand(_ a: Arguments) throws {
    if let host { fail("at the machine itself: ssh \(host) cx share", 64) }
    let who = a.values["--with"] ?? [], stop = a.flags.contains("--stop"), typing = a.flags.contains("--type")
    guard who.count < 2 else { fail("name one person at a time", 64) }
    var r = Cx.Request(op: .share)
    if stop {
        guard !typing, a.values["--for"] == nil else { fail("--stop ends it; --type and --for are for a new one", 64) }
        r.on = false
        r.sessionID = try a.words.first.map(resolveSession)
        r.text = who.first
        guard r.sessionID != nil || r.text != nil || a.flags.contains("--all") else { fail("share --stop needs a session, --with LOGIN or --all", 64) }
    } else if let s = a.words.first {
        guard let who = who.first else { fail("say with whom: cx share \(s) --with LOGIN, their login in Tailscale", 64) }
        r.on = true
        r.share = try .init(session: resolveSession(s), who: who, typing: typing, until: a.values["--for"]?.last.map { Date() + span($0) })
    } else if !who.isEmpty || typing { fail("name the session to share", 64) }
    let reply = try ask(r), all = reply.shares ?? []
    if json { return try printJSON(all) }
    if let s = r.share {
        let t = try ask(.init(op: .server), timeout: 10).server?.tailnet
        print("\(s.who) may \(typing ? "watch and type in" : "watch") it\(s.until.map { " until \($0.formatted(date: .omitted, time: .shortened))" } ?? ""). They see it with")
        print("  cx -S ts://\(t?.name ?? "NAME") ls")
        if typing { print("Whoever types in a shell can do all that you can on this machine.") }
        if t?.on != true { print("Nobody gets in yet: cx tailscale on") }
        return
    }
    let names = Dictionary((try ask(.init(op: .sessions)).sessions ?? []).map { ($0.id, $0.label ?? $0.title) }) { a, _ in a }
    if all.isEmpty { print("nothing is shared") }
    for s in all {
        print("\(s.session.prefix(8))  \(names[s.session] ?? "")  \(s.who)  \(s.typing ? "types" : "watches")"
            + (s.until.map { "  until \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "") + (s.here == true ? "  here now" : ""))
    }
}

/// `45m`, `2h`, `3d`.
private func span(_ s: String) -> TimeInterval {
    guard let unit = ["m": 60.0, "h": 3600, "d": 86400][String(s.suffix(1))], let n = Double(s.dropLast()), n > 0, n * unit < 366 * 86400 else {
        fail("--for takes 45m, 2h or 3d", 64)
    }
    return n * unit
}
