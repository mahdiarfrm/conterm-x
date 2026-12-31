import AppKit
import CxCore

/// A file or folder that a terminal's text names, with the place in it that
/// compilers and `grep` write after it.
struct PathLink: Equatable {
    var path: String, line: Int?, column: Int?

    /// Nil for an address, and for a path that begins in a folder nobody knows.
    init?(_ raw: String, in folder: String?, home: String?) {
        guard Self.address(raw) == nil, let m = raw.wholeMatch(of: #/(.+?)(?::([0-9]+)(?::([0-9]+))?)?:?/#) else { return nil }
        path = String(m.1)
        line = m.2.flatMap { Int($0) }
        column = m.3.flatMap { Int($0) }
        if path == "~" || path.hasPrefix("~/") {
            guard let home else { return nil }
            path = home + path.dropFirst()
        } else if !path.hasPrefix("/") {
            guard let folder else { return nil }
            path = (folder == "/" ? "" : folder) + "/" + path
        }
        path = Self.tidy(path)
    }

    /// What is an address and no path. `main:40` could be one as well: that is a
    /// place in a file.
    static func address(_ raw: String) -> URL? {
        guard let m = raw.wholeMatch(of: #/([A-Za-z][A-Za-z0-9+.\-]*):(.+)/#) else { return nil }
        let isKnown = ["mailto", "tel", "news", "magnet", "ssh", "file"].contains(m.1.lowercased())
        guard isKnown || m.2.hasPrefix("//") || !m.1.contains(".") && m.2.wholeMatch(of: #/[0-9:]+/#) == nil else { return nil }
        return URL(string: raw)
    }

    /// Whether it is a server on the machine where it is written.
    static func isOfThisMachine(_ u: URL) -> Bool {
        guard ["http", "https"].contains(u.scheme?.lowercased()), let h = u.host(percentEncoded: false)?.lowercased() else { return false }
        return ["localhost", "::1", "0.0.0.0"].contains(h) || h.hasSuffix(".localhost") || h.wholeMatch(of: #/127(\.[0-9]{1,3}){3}/#) != nil
    }

    /// Without `.` and `..`. The home folder stays as it is written: that of
    /// another machine isn't known here, and Foundation would put in this one's.
    private static func tidy(_ path: String) -> String {
        let isHome = path.hasPrefix("~")
        var out: [Substring] = []
        for part in path.split(separator: "/") where part != "." {
            if part == "..", let l = out.last, l != "..", !(isHome && out.count == 1) { out.removeLast() }
            else if part != ".." || isHome { out.append(part) }
        }
        return (isHome ? "" : "/") + out.joined(separator: "/")
    }

    /// The same where it is found on this Mac: without the sign that ends a
    /// sentence, and without the letter that a diff puts before a path.
    func found(in folder: String?) -> PathLink? {
        func there(_ p: String) -> PathLink? { FileManager.default.fileExists(atPath: p) ? .init(path: p, line: line, column: column) : nil }
        if let l = there(path) { return l }
        if let end = path.last, ".,;:)]".contains(end), let l = there(String(path.dropLast())) { return l }
        guard let folder, path.hasPrefix(folder + "/a/") || path.hasPrefix(folder + "/b/") else { return nil }
        return there(folder + path.dropFirst(folder.count + 2))
    }
    /// What the editor is told.
    var asked: [String: JSON] { ["file": .text(path)].merging(line.map { ["line": .integer($0)] } ?? [:]) { $1 } }
    private init(path: String, line: Int?, column: Int?) { self.path = path; self.line = line; self.column = column }

    enum Kind { case folder, text, other }
    /// What there is. A text is known by how it begins: what a name ends with
    /// says little of a script or a log. May wait for a volume that is far away.
    static func kind(of path: String) -> Kind? {
        var i = stat()
        guard stat(path, &i) == 0 else { return nil }
        if i.st_mode & S_IFMT == S_IFDIR { return .folder }
        // To open a pipe would wait for somebody to write to it.
        guard i.st_mode & S_IFMT == S_IFREG, let f = FileHandle(forReadingAtPath: path), let read = try? f.read(upToCount: 4096) ?? Data(),
              case let start = read, !start.contains(0) else { return .other }
        // The last character may be cut in two.
        return (0...min(3, start.count)).contains { String(data: start.dropLast($0), encoding: .utf8) != nil } ? .text : .other
    }
}

/// Whether the user has a Neovim on this Mac, asked of their shell once. The one
/// that comes with the app doesn't count: who never installed one would be
/// surprised by it after a click on a file.
@MainActor enum NeovimHere {
    private static var known: Bool?
    static func ask() async -> Bool {
        if let known { return known }
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let isThere = await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: shell)
            p.arguments = ["-lc", "command -v nvim"]
            p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return false }
            p.waitUntilExit()
            return p.terminationStatus == 0
        }.value
        // One that is installed meanwhile is found the next time.
        if isThere { known = true }
        return isThere
    }
}

extension AppState {
    /// ⌘-click on a path in a pane's text: a folder is shown in the files block,
    /// a text at its line in Neovim. Nothing is started that way: whoever wrote
    /// the text may not be the user.
    func open(path raw: String, on machine: String? = nil, from pane: Pane) {
        whereabouts(of: pane) { [weak self, weak pane] in if let self, let pane { open(path: raw, on: machine, from: pane, $0) } }
    }

    /// The page of a server that a terminal has named, beside it. In one of another
    /// machine that is a server over there, which no other browser would get to.
    func open(page url: URL, from pane: Pane) {
        guard prefs.pagesBeside else { NSWorkspace.shared.open(url); return }
        whereabouts(of: pane) { [weak self, weak pane] at in
            // Beside another pane it would be the server of another machine.
            guard let self, let pane, selectedTab?.paneTree.activePane === pane else { return }
            switch at {
            case .own where host(of: pane) == nil && pane.remoteHost != nil: NSWorkspace.shared.open(url)
            case .outOfReach(let why): pane.clip = .init(note: why, symbol: "network.slash", failed: true)
            default: showBlock("browser", ["address": .text(url.absoluteString)])
            }
        }
    }

    private func open(path raw: String, on machine: String?, from pane: Pane, _ at: Whereabouts) {
        let host = host(of: pane), folder = pane.cwd
        func say(_ why: String) { pane.clip = .init(note: why, symbol: "questionmark.folder", failed: true) }
        switch at {
        case .own:
            // As in a container: the same path may well be here too.
            if let there = pane.remoteHost, there != host.map(CxRemote.display) { return say("That is on \(there)") }
        case .outOfReach(let why): return say(why)
        case .reached(_, let folder):
            guard let link = PathLink(raw, in: folder, home: "~") else { return say("Its folder isn’t known") }
            return link.line != nil ? showBlock("nvim", link.asked) : showBlock("files", ["path": .text(link.path)])
        }
        if let machine, !machine.isEmpty, host == nil, !localHostnames.contains(machine.lowercased()) { return say("That is on \(machine)") }
        guard host != nil || !pane.cwdIsRemote, let link = PathLink(raw, in: folder, home: host == nil ? InstanceState.userHome : "~") else { return say("Its folder isn’t known") }
        func edit(_ l: PathLink) {
            showBlock("nvim", l.asked)
        }
        func list(_ l: PathLink) { showBlock("files", ["path": .text(l.path)]) }
        if host != nil { return link.line != nil ? edit(link) : list(link) }
        Task { [weak self, weak pane] in
            let found = await Task.detached { link.found(in: folder).map { ($0, PathLink.kind(of: $0.path)) } }.value
            guard let found else { return say("There is no \((link.path as NSString).lastPathComponent)") }
            let isEdited = found.1 == .text ? await NeovimHere.ask() : false
            // Who has gone elsewhere meanwhile isn't called back.
            guard let self, let pane, selectedTab?.paneTree.activePane === pane else { return }
            if isEdited { edit(found.0) } else { list(found.0) }
        }
    }
}
