import AppKit
import Foundation
import SwiftUI

/// What an agent has done to the working tree, per repository.
///
/// The status pill answers "is Claude thinking". This answers the question
/// that actually decides whether you let it keep going: *what has it
/// changed*. A repo is watched while an agent is live in it, and its
/// snapshot is kept after the agent stops so the review outlives the run.
///
/// Everything is measured against a **baseline commit** — the repo's HEAD
/// the first time an agent was seen working there. Working-tree edits are
/// diffed against HEAD; commits the agent made are `baseline..HEAD`. Either
/// alone lies: diffing HEAD only shows nothing once the agent commits, and
/// a commit list alone misses everything still uncommitted.
@MainActor
final class WorktreeWatch: ObservableObject {
    static let shared = WorktreeWatch()

    enum Status: String, Equatable {
        case modified, added, deleted, renamed, untracked

        var glyph: String {
            switch self {
            case .modified:  return "pencil"
            case .added:     return "plus"
            case .deleted:   return "minus"
            case .renamed:   return "arrow.right"
            case .untracked: return "questionmark"
            }
        }
    }

    /// One changed path. Counts are `nil` for binary files, which numstat
    /// reports as `-` rather than a number.
    struct FileChange: Identifiable, Equatable {
        var id: String { path }
        let path: String
        var added: Int?
        var removed: Int?
        var status: Status
        /// Set for renames; the path this file used to have.
        var renamedFrom: String?
        /// Staged in the index. An agent that runs `git add` but not
        /// `git commit` leaves work that `git diff` alone would miss.
        var staged = false

        /// Counts are absent for two different reasons, and the card says
        /// which: numstat reports `-` for a tracked binary, and an untracked
        /// file too large to read is simply not counted.
        var countsUnknown: Bool { added == nil && removed == nil }
        var isBinary: Bool { countsUnknown && status != .untracked }
    }

    /// A commit the agent made since the baseline.
    struct Commit: Identifiable, Equatable {
        let id: String          // short sha
        let subject: String
        let at: Date
        var files: Int
        var added: Int
        var removed: Int
    }

    struct Snapshot: Equatable {
        var root: String
        var branch: String
        /// Baseline commit — HEAD when the agent was first seen here.
        var baseline: String
        var files: [FileChange] = []
        var commits: [Commit] = []
        /// Truncated file list: repos with thousands of changes are a
        /// runaway, not a review, and the card says so rather than
        /// rendering for a minute.
        var truncated = false

        var added: Int { files.reduce(0) { $0 + ($1.added ?? 0) }
                        + commits.reduce(0) { $0 + $1.added } }
        var removed: Int { files.reduce(0) { $0 + ($1.removed ?? 0) }
                          + commits.reduce(0) { $0 + $1.removed } }
        /// Paths touched, counting a path once whether it was committed or
        /// is still dirty.
        var fileCount: Int { files.count }
        var isEmpty: Bool { files.isEmpty && commits.isEmpty }

        /// "7 files · +240 −31", the one line the agent card carries.
        var summary: String {
            var parts: [String] = []
            if fileCount > 0 { parts.append("\(fileCount) file\(fileCount == 1 ? "" : "s")") }
            if !commits.isEmpty {
                parts.append("\(commits.count) commit\(commits.count == 1 ? "" : "s")")
            }
            parts.append("+\(added) −\(removed)")
            return parts.joined(separator: " · ")
        }
    }

    /// Keyed by repository root — two agents in one repo share a working
    /// tree, so they share a snapshot.
    @Published private(set) var snapshots: [String: Snapshot] = [:]

    /// Baseline commit per root, set when the root is first seen with a
    /// live agent and held until the snapshot is cleared.
    private var baselines: [String: String] = [:]
    /// Resolved repo root per pane cwd, cached — `rev-parse` on every tick
    /// for every agent pane is a subprocess we don't need to spawn.
    private var rootCache: [String: String?] = [:]

    private var timer: Timer?
    private var activeObs: NSObjectProtocol?
    private var inactiveObs: NSObjectProtocol?
    private var computing: Set<String> = []

    private init() {
        let nc = NotificationCenter.default
        activeObs = nc.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                   object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.start() }
        }
        inactiveObs = nc.addObserver(forName: NSApplication.didResignActiveNotification,
                                     object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
        if AppState.isAlwaysSeen || NSApp?.isActive ?? true { start() }
    }

    isolated deinit {
        timer?.invalidate()
        if let activeObs { NotificationCenter.default.removeObserver(activeObs) }
        if let inactiveObs { NotificationCenter.default.removeObserver(inactiveObs) }
    }

    private func start() {
        guard timer == nil else { return }
        // 4 s: fast enough that a review opened right after a turn is
        // current, slow enough that a repo the size of a monorepo isn't
        // being statted continuously.
        let t = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        t.tolerance = 1
        timer = t
        refresh()
    }

    private func stop() { timer?.invalidate(); timer = nil }

    /// Snapshot for a pane, by its working directory.
    func snapshot(forCwd cwd: String?) -> Snapshot? {
        guard let cwd, let root = rootCache[cwd] ?? nil else { return nil }
        return snapshots[root]
    }

    /// Drop a repo's snapshot and re-baseline it at the current HEAD —
    /// "I have reviewed up to here", so the next look starts clean.
    func acknowledge(root: String) {
        snapshots.removeValue(forKey: root)
        baselines.removeValue(forKey: root)
        // The next refresh re-baselines at whatever HEAD is by then.
        refresh()
    }

    // MARK: - Roster

    /// Working directories of every pane currently running an agent. A
    /// small walk, same shape as `AgentCenter.noteAgentActivity`.
    private static func agentCwds() -> [String] {
        guard let delegate = NSApp.delegate as? AppDelegate else { return [] }
        var out: [String] = []
        for wc in delegate.windows {
            for tab in wc.state.tabs {
                for pane in tab.paneTree.root.leaves()
                where pane.agent.phase != .idle && pane.remoteHost == nil {
                    if let cwd = pane.cwd, !cwd.isEmpty { out.append(cwd) }
                }
            }
        }
        return out
    }

    private func refresh() {
        let cwds = Set(Self.agentCwds())
        // Resolve unknown directories to repo roots off the main thread;
        // the result is cached, including the negative (not a repo).
        let unresolved = cwds.filter { rootCache[$0] == nil }
        if !unresolved.isEmpty {
            Task.detached(priority: .utility) {
                var found: [String: String?] = [:]
                for cwd in unresolved { found[cwd] = Self.repoRoot(cwd) }
                await MainActor.run {
                    for (k, v) in found { self.rootCache[k] = v }
                    self.refresh()
                }
            }
        }
        let roots = Set(cwds.compactMap { rootCache[$0] ?? nil })
        for root in roots {
            guard !computing.contains(root) else { continue }
            let baseline = baselines[root]
            computing.insert(root)
            Task.detached(priority: .utility) {
                let result = Self.compute(root: root, baseline: baseline)
                await MainActor.run {
                    self.computing.remove(root)
                    guard let result else { return }
                    // First sight of this repo fixes the baseline; the
                    // snapshot it produced measured against HEAD, so it is
                    // empty of commits by construction and correct.
                    if self.baselines[root] == nil {
                        self.baselines[root] = result.baseline
                    }
                    if self.snapshots[root] != result { self.snapshots[root] = result }
                }
            }
        }
    }

    // MARK: - git

    /// `git -C <dir> …`, off the main thread. nil on any non-zero exit.
    ///
    /// `--no-optional-locks` matters here: an agent runs git constantly,
    /// and a status that takes `index.lock` to refresh the index can fail
    /// its command. Read-only inspection must never contend for that lock.
    ///
    /// The folder is the one that the pane's output names, not one that somebody
    /// chose to work in, and the config of a repository can name programs that
    /// git then starts: a file watcher, hooks, the program that checks a
    /// signature, and whatever fetches what a partial clone lacks, which the
    /// arguments and the environment here turn off. `own` does the same for its
    /// filters, for the calls that read the files.
    nonisolated private static func git(_ dir: String, _ args: [String], own: [String] = [],
                                        limit: Int = 4_000_000) -> String? {
        run(dir, args, own: own, limit: limit).flatMap { $0.status == 0 ? $0.out : nil }
    }

    nonisolated private static func run(_ dir: String, _ args: [String], own: [String] = [],
                                        limit: Int = 4_000_000) -> (status: Int32, out: String?)? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["git", "--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null",
                       "-c", "log.showSignature=false", "-C", dir] + args
        // A repo mid-rebase or with a pager configured must not stall us.
        var env = ProcessInfo.processInfo.environment
        env["GIT_PAGER"] = "cat"
        env["GIT_OPTIONAL_LOCKS"] = "0"
        env["GIT_NO_LAZY_FETCH"] = "1"
        // For a git that doesn't know the one above: no transport at all.
        env["GIT_ALLOW_PROTOCOL"] = ""
        // In the environment, where a name with `=` in it stays in one piece.
        var n = Int(env["GIT_CONFIG_COUNT"] ?? "") ?? 0
        for name in own {
            for (key, value) in [("clean", ""), ("process", ""), ("required", "false")] {
                env["GIT_CONFIG_KEY_\(n)"] = "filter.\(name).\(key)"
                env["GIT_CONFIG_VALUE_\(n)"] = value
                n += 1
            }
        }
        if n > 0 { env["GIT_CONFIG_COUNT"] = String(n) }
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(data: data.prefix(limit), encoding: .utf8))
    }

    /// The filters that the repository's own config has a program for, which
    /// git would start for every file it reads. Those of the user's config
    /// stay. Nil if that can't be told: then no file is read.
    ///
    /// Without them a file that such a filter of an honest repository rewrites
    /// counts as changed once it was touched.
    nonisolated static func ownFilters(_ dir: String) -> [String]? {
        guard let found = run(dir, ["config", "--show-scope", "--name-only", "-z", "--get-regexp", #"^filter\..*\.(clean|process)$"#])
        else { return nil }
        // 1 is for no match.
        guard found.status == 0, let out = found.out else { return found.status == 1 ? [] : nil }
        let parts = out.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        var names: Set<String> = []
        for i in stride(from: 0, to: parts.count - 1, by: 2) where parts[i] == "local" || parts[i] == "worktree" {
            let key = parts[i + 1]
            guard key.hasPrefix("filter."), let dot = key.lastIndex(of: ".") else { return nil }
            names.insert(String(key[key.index(key.startIndex, offsetBy: 7)..<dot]))
        }
        return names.sorted()
    }

    nonisolated private static func repoRoot(_ cwd: String) -> String? {
        git(cwd, ["rev-parse", "--show-toplevel"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty
    }

    nonisolated private static let maxFiles = 400
    /// Untracked files above this are not line-counted: the number would
    /// cost more to produce than it is worth reading.
    nonisolated private static let maxCountedFileBytes = 1_000_000

    nonisolated static func compute(root: String, baseline: String?) -> Snapshot? {
        guard let head = git(root, ["rev-parse", "HEAD"])?
            .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty else {
            // A repo with no commits yet has no HEAD to diff against.
            return nil
        }
        let base = baseline ?? head
        var snap = Snapshot(
            root: root,
            branch: git(root, ["rev-parse", "--abbrev-ref", "HEAD"])?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "HEAD",
            baseline: base)

        // Working tree vs HEAD: status for the kind of change, numstat for
        // the size of it. Merged by path.
        var byPath: [String: FileChange] = [:]
        var order: [String] = []
        guard let own = ownFilters(root) else { return nil }
        for entry in statusEntries(root: root, own: own) {
            byPath[entry.path] = entry
            order.append(entry.path)
        }
        for (path, add, del) in numstat(root: root, args: ["diff", "--numstat", "-M"] + plain + [inside, "HEAD"], own: own) {
            if byPath[path] != nil {
                byPath[path]?.added = add
                byPath[path]?.removed = del
            }
        }
        // Truncate before counting anything: a repo with an unignored
        // dependency directory lists tens of thousands of untracked files,
        // and reading them all every tick is the difference between a
        // background watch and a background job.
        if order.count > maxFiles {
            snap.truncated = true
            order = Array(order.prefix(maxFiles))
        }
        // Untracked files carry no numstat; count their lines directly, and
        // only for files small enough that reading them is free. The rest
        // keep nil counts, which the card renders as "not counted" rather
        // than as a misleading zero.
        for path in order where byPath[path]?.status == .untracked {
            let url = URL(fileURLWithPath: root).appendingPathComponent(path)
            guard let size = (try? FileManager.default
                .attributesOfItem(atPath: url.path)[.size]) as? Int,
                  size <= maxCountedFileBytes else { continue }
            if let data = try? Data(contentsOf: url, options: .mappedIfSafe),
               let text = String(data: data, encoding: .utf8) {
                // As git counts them: what follows the last newline is a
                // line only if there is something.
                byPath[path]?.added = text.utf8.count { $0 == 10 } + (text.isEmpty || text.utf8.last == 10 ? 0 : 1)
                byPath[path]?.removed = 0
            }
        }
        snap.files = order.compactMap { byPath[$0] }

        // Commits the agent made since the baseline. Empty on the tick
        // that sets the baseline, which is the correct answer then.
        if base != head {
            snap.commits = commits(root: root, range: "\(base)..\(head)")
        }
        return snap
    }

    /// A submodule is a repository with a config of its own, in which git would
    /// look for changes with another git. Only another commit of it shows.
    nonisolated private static let inside = "--ignore-submodules=dirty"
    /// No program of the config to compare or to show a file.
    nonisolated private static let plain = ["--no-ext-diff", "--no-textconv"]

    nonisolated private static func statusEntries(root: String, own: [String]) -> [FileChange] {
        guard let raw = git(root, ["status", "--porcelain=v1", "-z",
                                   "--untracked-files=all", inside], own: own) else { return [] }
        return parseStatus(raw)
    }

    /// `git status --porcelain=v1 -z`, NUL-separated so paths needing
    /// quotes survive intact. Rename records carry the old path as an
    /// extra NUL-separated field.
    nonisolated static func parseStatus(_ raw: String) -> [FileChange] {
        var out: [FileChange] = []
        var fields = raw.split(separator: "\0", omittingEmptySubsequences: false)
            .map(String.init)
        if fields.last?.isEmpty == true { fields.removeLast() }
        var i = 0
        while i < fields.count {
            let record = fields[i]
            i += 1
            guard record.count > 3 else { continue }
            let x = record[record.startIndex]
            let y = record[record.index(after: record.startIndex)]
            let path = String(record.dropFirst(3))
            var change = FileChange(path: path, status: .modified)
            change.staged = x != " " && x != "?"
            // A rename or copy always carries its origin as the next
            // NUL-separated field. Consume it before anything else: a
            // record like `RD` classifies as deleted, and skipping the
            // consume there would read the origin path as the next record
            // and desynchronise the whole listing.
            if x == "R" || x == "C", i < fields.count {
                change.renamedFrom = fields[i]
                i += 1
            }
            switch (x, y) {
            case ("?", _):           change.status = .untracked
            case ("A", _), (_, "A"): change.status = .added
            case ("D", _), (_, "D"): change.status = .deleted
            case ("R", _), ("C", _): change.status = .renamed
            default:                 change.status = .modified
            }
            out.append(change)
        }
        return out
    }

    nonisolated private static func numstat(root: String, args: [String],
                                            own: [String]) -> [(String, Int?, Int?)] {
        guard let raw = git(root, args, own: own) else { return [] }
        return parseNumstat(raw)
    }

    /// numstat rows as (path, added, removed). Binary files report `-`,
    /// which stays nil so the card can say "binary" instead of "+0 −0".
    nonisolated static func parseNumstat(_ raw: String) -> [(String, Int?, Int?)] {
        var out: [(String, Int?, Int?)] = []
        for line in raw.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 2,
                                   omittingEmptySubsequences: false)
            guard parts.count == 3 else { continue }
            out.append((renameTarget(String(parts[2])), Int(parts[0]), Int(parts[1])))
        }
        return out
    }

    /// The path a numstat row ends at. Renames arrive either whole
    /// (`old.txt => dir/old.txt`) or with the unchanged part factored out
    /// (`src/{a.txt => b.txt}`); both must resolve to the path `git status`
    /// reports, or the row won't merge and the rename shows no counts.
    nonisolated static func renameTarget(_ raw: String) -> String {
        guard let arrow = raw.range(of: " => ") else { return raw }
        guard let open = raw.range(of: "{"), let close = raw.range(of: "}"),
              open.upperBound <= arrow.lowerBound,
              arrow.upperBound <= close.lowerBound else {
            return String(raw[arrow.upperBound...])
        }
        return String(raw[raw.startIndex..<open.lowerBound])
            + String(raw[arrow.upperBound..<close.lowerBound])
            + String(raw[close.upperBound...])
    }

    nonisolated private static func commits(root: String, range: String) -> [Commit] {
        // Unit separator between fields, record separator *leading* each
        // commit: a subject can contain anything a delimiter might be, and
        // numstat rows follow their header, so a trailing separator would
        // file every commit's stats under the next one.
        guard let raw = git(root, ["log", "--no-merges",
                                   "--pretty=format:\u{1e}%h\u{1f}%at\u{1f}%s",
                                   "--numstat"] + plain + [range]) else { return [] }
        return parseCommits(raw)
    }

    nonisolated static func parseCommits(_ raw: String) -> [Commit] {
        var out: [Commit] = []
        for block in raw.split(separator: "\u{1e}") {
            let text = block.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            var lines = text.split(separator: "\n", omittingEmptySubsequences: false)
                .map(String.init)
            let head = lines.removeFirst()
            let f = head.split(separator: "\u{1f}", omittingEmptySubsequences: false)
            guard f.count >= 3, let ts = Double(f[1]) else { continue }
            var c = Commit(id: String(f[0]),
                           subject: String(f[2]),
                           at: Date(timeIntervalSince1970: ts),
                           files: 0, added: 0, removed: 0)
            for line in lines where !line.isEmpty {
                let parts = line.split(separator: "\t", maxSplits: 2,
                                       omittingEmptySubsequences: false)
                guard parts.count == 3 else { continue }
                c.files += 1
                c.added += Int(parts[0]) ?? 0
                c.removed += Int(parts[1]) ?? 0
            }
            out.append(c)
        }
        return out
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
