import CxCore
import Foundation

/// What is kept of a pane so it can come back after a restart of the Mac:
/// its folder, its history and the agent that was in it.
struct SavedPane: Codable {
    var id: String
    var cwd: String?
    var history: Data
    var agent: Cx.Agent?
    /// What a program in it said would bring it back.
    var resume: ResumeReport?
    var label: String?
    /// What its history was laid out for.
    var size: Cx.Size?
    /// See `Cx.PaneInfo`.
    var did: String?, from: String?
    /// The number of the last command in it. The commands themselves aren't kept:
    /// a new shell begins, and its history is only text by then.
    var commands: UInt64?

    /// The conversation that was in it goes on somewhere else too, so this one
    /// takes a copy of it where the agent can.
    var forks: Bool?

    /// What takes up again the program that was in it, whose home is `home`.
    func resumeLine(home: String) -> String? { resume?.line ?? AgentResume.line(agent, forks: forks == true, home: home) }
}

/// What is kept of every block, whatever its type: the record of one that comes
/// from a file, and what a terminal showed. Each is a file, apart from each
/// other because the second can be large while the first changes often. There
/// is one rule for when both go: with the block, and not before a while.
final class BlockStore {
    private let base = (CxSocket.path as NSString).deletingPathExtension
    private var panesDir: String { base + "-panes" }
    private var blocksDir: String { base + "-blocks" }
    /// Those of blocks that ended, for a while.
    private var endedDir: String { base + "-ended" }
    private let disk = Disk.shared
    private static let keepsEnded = (count: 100, days: 1.0)

    /// The terminals there is something of.
    private(set) var panes: Set<String> = []
    private(set) var records: [String: FileBlock.Record] = [:]
    /// Of blocks whose record can't be read. What runs in them is not ended for
    /// it, and the file is left for whoever can.
    private(set) var unreadable: Set<String> = []

    /// `sessions` are the panes that have a place in one, or nil when that
    /// can't be told.
    func load(sessions: Set<String>?) {
        for name in disk.names(in: blocksDir) where name.hasSuffix(".json") {
            let id = String(name.dropLast(5))
            if let r = disk.contents(blocksDir + "/" + name).flatMap({ try? JSONDecoder().decode(FileBlock.Record.self, from: $0) }) { records[r.id] = r }
            else { log("unreadable block \(name), left in place"); unreadable.insert(id) }
        }
        panes = Set(disk.names(in: panesDir).filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) })
        if let sessions {
            for id in panes where !sessions.contains(id) && records[id] == nil && !unreadable.contains(id) { setAside(id) }
        }
        clean()
    }

    func pane(_ id: String) -> SavedPane? {
        guard panes.contains(id) else { return nil }
        return disk.contents(file(panesDir, id)).flatMap { try? JSONDecoder().decode(SavedPane.self, from: $0) }
    }
    func save(_ p: SavedPane) {
        // The ID becomes a file name; a pane named by hand isn't kept.
        guard UUID(uuidString: p.id) != nil else { return }
        panes.insert(p.id)
        disk.write(file(panesDir, p.id), json: p)
    }
    func save(_ r: FileBlock.Record) {
        records[r.id] = r
        disk.write(file(blocksDir, r.id), json: r)
    }

    /// For good.
    func remove(_ id: String) {
        if panes.remove(id) != nil { disk.remove(file(panesDir, id)) }
        if records.removeValue(forKey: id) != nil { disk.remove(file(blocksDir, id)) }
    }

    // MARK: Ended

    struct Ended: Codable { var at: Date, pane: SavedPane?, block: FileBlock.Record?, session: String? }

    /// It has ended. For a while it can be taken back.
    func setAside(_ id: String, from session: String? = nil) {
        let e = Ended(at: Date(), pane: pane(id), block: records[id], session: session)
        guard e.pane != nil || e.block != nil else { return }
        disk.write(file(endedDir, id), json: e)
        remove(id)
        clean()
    }
    /// What `setAside` put away is there again. False if there is no such thing.
    func takeBack(_ id: String) -> Bool {
        guard let e = ended(id) else { return false }
        disk.remove(file(endedDir, id))
        if let p = e.pane { save(p) }
        if let b = e.block { save(b) }
        return true
    }
    func ended(_ id: String) -> Ended? {
        guard UUID(uuidString: id) != nil else { return nil }
        return disk.contents(file(endedDir, id)).flatMap { try? JSONDecoder().decode(Ended.self, from: $0) }
    }
    /// Whether it is, or was until lately, one that comes from a file.
    func isBlock(_ id: String) -> Bool { records[id] != nil || ended(id)?.block != nil }
    /// Another has begun in its place.
    func dropEnded(_ id: String) { if UUID(uuidString: id) != nil { disk.remove(file(endedDir, id)) } }
    /// Of a session that is gone nothing can be taken back.
    func forgetEnded(of session: String) {
        for name in disk.names(in: endedDir) where name.hasSuffix(".json") && ended(String(name.dropLast(5)))?.session == session { disk.remove(endedDir + "/" + name) }
    }
    /// Now and then.
    func clean() {
        let files = disk.names(in: endedDir).map { name in
            let path = endedDir + "/" + name
            return (path, (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date ?? Date())
        }.sorted { $0.1 > $1.1 }
        for (i, f) in files.enumerated() where i >= Self.keepsEnded.count || f.1.timeIntervalSinceNow < -Self.keepsEnded.days * 86400 { disk.remove(f.0) }
    }

    // MARK: What runs

    private var runningPath: String { base + "-running.json" }
    /// The terminals that ran when the last server wrote them down: at the end
    /// of the machine a few seconds before, so without what was closed earlier.
    /// Nil if it wrote no list, as those before 0.25.0 did.
    func ran() -> Set<String>? {
        disk.contents(runningPath).flatMap { try? JSONDecoder().decode(Set<String>.self, from: $0) }
    }
    private var noted: Set<String>?
    func note(running: Set<String>) {
        guard running != noted else { return }
        noted = running
        disk.write(runningPath, json: running.sorted())
    }

    private func file(_ dir: String, _ id: String) -> String { dir + "/" + id + ".json" }
}
