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

    /// For this machine.
    func unpacked(home here: String) throws -> Parcel {
        guard version == 1 else { throw BlockFailure("it was packed by another version of Conterm X; update both") }
        let away = Set((session.hosts ?? [:]).keys)
        let own = [session.id] + session.panes.filter { !away.contains($0) }
        // Each becomes a file name and is looked for in the rest.
        guard own.allSatisfy({ UUID(uuidString: $0)?.uuidString == $0 }), Set(own).count == own.count,
              Set(panes.map(\.id)).isSubset(of: own), Set(blocks.map(\.id)).isSubset(of: own) else { throw BlockFailure("its panes have no proper IDs") }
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

    private func pack(_ record: Cx.SessionInfo) throws -> Data {
        var s = record
        s.live = nil; s.attached = nil; s.agent = nil
        var out = Parcel(home: Self.home, session: s, panes: [], blocks: [])
        for p in s.panes where s.hosts?[p] == nil {
            blocks[p]?.save(to: self)
            if let f = blocks[p] as? FileBlock { out.blocks.append(f.record) } else if let r = store.records[p] ?? store.ended(p)?.block { out.blocks.append(r) }
            if let t = store.pane(p) ?? store.ended(p)?.pane { out.panes.append(t) }
        }
        let d = try JSONEncoder().encode(out)
        // It goes in one frame, as text.
        guard d.count < Cx.maxFrame / 2 else { throw BlockFailure("what its panes have on record is too much to send, \(d.count >> 20) MB") }
        return d
    }

    /// `foreign`: fetched from another machine, whose word for what to run here
    /// isn't taken. An agent is still brought back, by a line made here.
    func unpack(_ d: Data, foreign: Bool, forks: Bool = false) throws -> String {
        let sent: Parcel
        do { sent = try JSONDecoder().decode(Parcel.self, from: d) } catch { throw BlockFailure("it can't be read; update Conterm X on both machines") }
        let p = try sent.unpacked(home: Self.home)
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
