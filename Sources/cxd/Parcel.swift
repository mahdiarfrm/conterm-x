import CxCore
import Foundation

/// A session as another machine can take it up: what is kept of it for a
/// restart, under new IDs. What runs in it stays where it is, since a process
/// can't be moved, and starts anew there as after a restart.
struct Parcel: Codable {
    /// Another version is refused rather than half understood.
    var version = 1
    var home: String
    var session: Cx.SessionInfo
    var panes: [SavedPane]
    var blocks: [FileBlock.Record]
    /// What tells one state of a pane from another, for each it has, also for
    /// those left out because they are known; under "" that of the rest.
    var known: [String: String]?

    /// Every ID and the home folder, in the text of what it is encoded as:
    /// both are in places that only the app or a block knows of.
    private static func put<T: Codable>(_ v: T, _ swaps: [(String, String)]) throws -> T {
        let e = JSONEncoder()
        e.outputFormatting = .withoutEscapingSlashes
        return try JSONDecoder().decode(T.self, from: swap(e.encode(v), swaps))
    }
    private static func swap(_ d: Data, _ swaps: [(String, String)]) -> Data {
        var s = String(decoding: d, as: UTF8.self)
        for (a, b) in swaps { s = s.replacingOccurrences(of: a, with: b) }
        return Data(s.utf8)
    }

    /// See `known`. Not to be relied on against anyone: it only saves sending.
    func marks() -> [String: String] {
        func mark(_ v: some Encodable) -> String {
            let e = JSONEncoder()
            e.outputFormatting = .sortedKeys
            var h: UInt64 = 0xcbf2_9ce4_8422_2325
            for b in (try? e.encode(v)) ?? Data() { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
            return String(h, radix: 36)
        }
        var s = session
        s.updated = .distantPast
        s.shown = nil
        s.open = false
        var all = Dictionary(uniqueKeysWithValues: panes.map { ($0.id, mark($0)) })
        all[""] = mark(s) + "." + mark(blocks.sorted { $0.id < $1.id })
        return all
    }

    /// For this machine.
    func unpacked(home here: String) throws -> Parcel {
        guard version == 1 else { throw BlockFailure("it was packed by another version of Conterm X; update both") }
        let away = Set((session.hosts ?? [:]).keys)
        let own = [session.id] + session.panes.filter { !away.contains($0) }
        // Each becomes a file name and is looked for in the rest.
        guard own.allSatisfy({ UUID(uuidString: $0)?.uuidString == $0 }), Set(own).count == own.count,
              Set(panes.map(\.id)).isSubset(of: own), Set(blocks.map(\.id)).isSubset(of: own) else { throw BlockFailure("its panes have no proper IDs") }
        // What the layout names is what the session has from then on, so a pane
        // named only there could be one of this machine's own.
        if let data = session.layout {
            guard let all = Arrangement(data), all.panes.count == session.panes.count, Set(all.panes) == Set(session.panes),
                  all.hosts == session.hosts ?? [:] else { throw BlockFailure("its layout doesn't fit its panes") }
        }
        guard (session.hosts ?? [:]).allSatisfy({ UUID(uuidString: $0)?.uuidString == $0 && CxRemote.isValid($1) }) else {
            throw BlockFailure("it names a machine that can't be one")
        }
        var swaps = own.map { ($0, UUID().uuidString) }
        // Not a folder that only begins the same.
        if home.hasPrefix("/"), home.count > 1, home != here {
            func text(_ s: String, slashes: Bool) -> String {
                let e = JSONEncoder()
                if !slashes { e.outputFormatting = .withoutEscapingSlashes }
                return String(String(decoding: (try? e.encode(s)) ?? Data(), as: UTF8.self).dropFirst().dropLast())
            }
            for slashes in [false, true] {
                for end in ["/", "\""] {
                    let after = end == "/" && slashes ? "\\/" : end
                    swaps.append((text(home, slashes: slashes) + after, text(here, slashes: slashes) + after))
                }
            }
        }
        var p = self
        p.session = try Self.put(session, swaps)
        p.session.layout = session.layout.map { Self.swap($0, swaps) }
        p.session.open = false
        p.session.host = nil
        p.session.revision = nil
        p.session.changes = nil
        p.session.updated = Date()
        p.panes = try panes.map { try Self.put($0, swaps) }
        p.blocks = try blocks.map { r in
            var r = try Self.put(r, swaps)
            guard BlockContract.isName(r.contract.type) else { throw BlockFailure("“\(r.contract.type)” is no type of block") }
            // Never what the other machine names: only a file that is here. If
            // there is none yet, where the user would put it.
            r.path = (try? BlockFiles.path(r.contract.type)) ?? BlockFiles.own(r.contract.type)
            return r
        }
        return p
    }
}

extension Server {
    /// As the shells have it.
    private static var home: String { CxTools.basicEnvironment()["HOME"] ?? NSHomeDirectory() }

    func pack(_ id: String) throws -> Data {
        guard let s = sessions.get(id, live: blocks) else { throw BlockFailure("no such session: \(id)") }
        return try pack(s)
    }
    /// Only what is new to who has `known`. Nil if that is nothing.
    func pack(_ id: String, known: [String: String]) throws -> Data? {
        guard let s = sessions.get(id, live: blocks) else { throw BlockFailure("no such session: \(id)") }
        var p = parcel(s)
        let all = p.marks()
        guard all != known else { return nil }
        p.panes.removeAll { known[$0.id] == all[$0.id] }
        p.known = all
        return try encoded(p)
    }
    /// A session of its own that begins as this one was. Its panes have what was
    /// last in them; what they had then isn't kept.
    func branch(_ id: String, at n: UInt64?) throws -> String {
        var (s, was) = try sessions.state(id, at: n)
        s.layout = was.layout.data
        s.panes = was.layout.panes
        s.hosts = was.layout.hosts.isEmpty ? nil : was.layout.hosts
        s.tabs = was.layout.tabs.count
        s.label = "\(was.label ?? s.title), branch"
        return try unpack(pack(s), foreign: false, forks: true)
    }

    private func pack(_ s: Cx.SessionInfo) throws -> Data { try encoded(parcel(s)) }
    private func parcel(_ record: Cx.SessionInfo) -> Parcel {
        var s = record
        s.live = nil; s.attached = nil; s.agent = nil; s.streams = nil
        var out = Parcel(home: Self.home, session: s, panes: [], blocks: [])
        for p in s.panes where s.hosts?[p] == nil {
            blocks[p]?.save(to: self)
            if let f = blocks[p] as? FileBlock { out.blocks.append(f.record) } else if let r = store.records[p] ?? store.ended(p)?.block { out.blocks.append(r) }
            if let t = store.pane(p) ?? store.ended(p)?.pane { out.panes.append(t) }
        }
        return out
    }
    private func encoded(_ p: Parcel) throws -> Data {
        let d = try JSONEncoder().encode(p)
        // It goes in one frame, as text.
        guard d.count < Cx.maxFrame / 2 else { throw BlockFailure("what its panes have on record is too much to send, \(d.count >> 20) MB") }
        return d
    }

    /// `foreign`: fetched from another machine, whose word for what to run here
    /// isn't taken. An agent is still brought back, by a line made here.
    func unpack(_ d: Data, foreign: Bool, forks: Bool = false) throws -> String {
        let sent: Parcel
        do { sent = try JSONDecoder().decode(Parcel.self, from: d) } catch { throw BlockFailure("it can't be read; update Conterm X on both machines") }
        return try take(sent, foreign: foreign, forks: forks)
    }
    func take(_ sent: Parcel, foreign: Bool, forks: Bool = false) throws -> String {
        var p = try sent.unpacked(home: Self.home)
        // The app brings back an agent or what was on screen from the layout, for
        // a pane that has no history.
        if foreign, let data = p.session.layout {
            let all = try JSONDecoder().decode(JSON.self, from: data)
            p.session.layout = try JSONEncoder().encode(all.without(["agentSession", "scrollback"]))
        }
        guard blocks.count + p.blocks.count <= maxBlocks else { throw BlockFailure("\(blocks.count) panes are open here, which is too many to add to") }
        for s in p.panes {
            var s = s
            if foreign { s.resume = nil }
            if forks { s.forks = true }
            store.save(s)
        }
        _ = try sessions.put(p.session) { _ in false }
        for r in p.blocks {
            store.save(r)
            bring(back: r)
        }
        log("took in session \(p.session.id) with \(p.session.panes.count) panes")
        return p.session.id
    }
}

private extension JSON {
    func without(_ keys: Set<String>) -> JSON {
        switch self {
        case .object(let o): .object(o.filter { !keys.contains($0.key) }.mapValues { $0.without(keys) })
        case .list(let l): .list(l.map { $0.without(keys) })
        default: self
        }
    }
}
