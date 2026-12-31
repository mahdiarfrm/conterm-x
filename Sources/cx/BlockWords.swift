import CxCore
import Foundation

// A type of block as a command: `cx files src` opens one, or goes there in the
// one that is in this tab, and `cx files list` calls a method of it.

/// The folder that a path typed here is meant from. On another machine only the
/// block itself can say.
private var typedIn: String? { host == nil ? FileManager.default.currentDirectoryPath : nil }

/// What is typed after a type or a method: `name=value`, values by themselves in
/// the order of the fields, or all as one JSON object. `literal`: what followed
/// `--`, which is only ever a value. `folder`: where a path is meant from;
/// without it that is left to the block. `machine`: the one the block is on, when
/// that is another than the paths are typed on.
func arguments(_ words: [String], literal: [String] = [], _ fields: [BlockContract.Field], _ what: String,
               from folder: String? = nil, on machine: String? = nil) -> JSON {
    let its = fields.isEmpty ? "" : "; it has \(fields.map(\.name).joined(separator: ", "))"
    func isFree(_ f: BlockContract.Field) -> Bool { f.kind == .text && f.path != true && f.options == nil }
    var out: [String: JSON] = [:]
    /// The one that takes what follows: a list, or a text of several words.
    var last: BlockContract.Field?
    var hasPlain = false
    func take(_ w: String, asIs: Bool) {
        // A flag is meant only by its name, or by a yes or no. So is a pane, and
        // a list that may follow a text: that goes on to its end.
        let next = fields.first {
            out[$0.name] == nil && $0.pane != true && !($0.kind == .list && $0.required != true && last.map(isFree) == true)
                && ($0.kind != .flag || !asIs && $0.read(w) != nil)
        }
        if !asIs, let e = w.firstIndex(of: "=") {
            let name = String(w[..<e])
            if let f = fields.first(where: { $0.name == name }) {
                if out[name] == nil || f.kind == .flag {
                    guard let v = f.read(String(w[w.index(after: e)...])) else { fail("\(name) must be \(f.wants)", 64) }
                    out[name] = v
                    return
                }
                guard next.map(isFree) == true || last.map(isFree) == true else { fail("\(name) is given twice", 64) }
            } else if BlockContract.isName(name), last?.kind != .text, !(w.contains(" ") && next.map(isFree) == true), !(hasPlain && next?.required == true && next.map(isFree) == true),
                      !FileManager.default.fileExists(atPath: w) {
                // A slip of the pen, unless it is a part of a text or a file's name.
                fail("\(what) has no \(name)\(its)", 64)
            }
        }
        if !asIs, let f = fields.first(where: { $0.kind == .flag && $0.name == w && out[w] == nil }),
           last?.kind != .list || last?.path == true && !FileManager.default.fileExists(atPath: w) { out[f.name] = .flag(true); return }
        if let f = last, f.kind == .list { out[f.name] = .list((out[f.name]?.items ?? []) + [.text(w)]); return }
        guard let f = next else {
            guard let f = last, let s = out[f.name]?.text else { fail("\(what) takes no “\(w)”\(its)", 64) }
            out[f.name] = .text(s + " " + w)
            return
        }
        hasPlain = true
        if f.kind == .list, asIs || !w.hasPrefix("[") { out[f.name] = .list([.text(w)]); last = f; return }
        guard let v = f.read(w) else { fail("\(f.name) must be \(f.wants)", 64) }
        out[f.name] = v
        last = isFree(f) ? f : nil
    }
    if literal.isEmpty, words.count == 1, words[0].hasPrefix("{"), words[0].hasSuffix("}") {
        guard case .object(let o)? = try? JSONDecoder().decode(JSON.self, from: Data(words[0].utf8)) else { fail("that is not JSON", 64) }
        out = o
    } else {
        words.forEach { take($0, asIs: false) }
        literal.forEach { take($0, asIs: true) }
    }
    func whole(_ v: JSON) -> JSON {
        guard case .text(let s) = v, !s.isEmpty, !s.hasPrefix("/"), s != "~", !s.hasPrefix("~/") else { return v }
        if let machine { fail("the block is on \(CxRemote.display(machine)), and “\(s)” is of this machine; name a full path of that one", 64) }
        return folder.map { .text($0 + "/" + s) } ?? v
    }
    for f in fields where f.path == true {
        if case .list(let l) = out[f.name] { out[f.name] = .list(l.map(whole)) } else if let v = out[f.name] { out[f.name] = whole(v) }
    }
    for f in fields where f.page == true {
        guard let folder, let s = out[f.name]?.text, !s.isEmpty, !s.contains("://"), !s.hasPrefix("/") else { continue }
        let file = URL(fileURLWithPath: (s as NSString).expandingTildeInPath, relativeTo: URL(fileURLWithPath: folder, isDirectory: true)).standardizedFileURL.path
        if FileManager.default.fileExists(atPath: file) { out[f.name] = .text(file) }
    }
    return .object(out)
}

/// `main.go:40`, as compilers and `grep` write it, for what takes a path and a
/// line. A file that is really called that goes first.
private func withLine(_ words: [String], _ takes: [BlockContract.Field], isFile: Bool) -> [String] {
    guard let p = takes.first, isFile || p.path == true, takes.contains(where: { $0.name == "line" && $0.kind == .integer }), words.count == 1,
          let m = words[0].wholeMatch(of: #/(.+?):([0-9]+)(:[0-9]+)?:?/#), !FileManager.default.fileExists(atPath: words[0]) else { return words }
    return [String(m.1), "line=\(m.2)"]
}

/// What `cx edit` was given: each file by itself, with the line that `+40` before
/// it says, as programs tell an editor.
private func eachFile(_ a: Arguments, _ takes: [BlockContract.Field]) -> [(words: [String], literal: [String])] {
    var out: [(words: [String], literal: [String])] = [], line: String?
    for (i, w) in (a.words + a.rest).enumerated() {
        if i < a.words.count, let m = w.wholeMatch(of: #/\+([0-9]*)/#) { line = m.1.isEmpty ? "999999999" : String(m.1); continue }
        if let l = line { out.append((["line=\(l)"], [w])) }
        else if i < a.words.count {
            let read = withLine([w], takes, isFile: true)
            out.append((Array(read.dropFirst()), [read[0]]))
        } else { out.append(([], [w])) }
        line = nil
    }
    return out.isEmpty ? [([], [])] : out
}

/// The blocks that are in the same tab as this pane, by the ID of each, and the
/// machine of those that are on another. Nil when no session here has it.
private func tabHere() throws -> [String: String?]? {
    guard host == nil, let me = ProcessInfo.processInfo.environment["CX_PANE"], !me.isEmpty else { return nil }
    for s in try request(.init(op: .sessions)).sessions ?? [] {
        guard let kept = try request(.init(op: .session, id: s.id)).sessions?.first, let all = kept.layout.flatMap(Arrangement.init),
              let tab = all.tabs.first(where: { $0.panes.contains(me) }) else { continue }
        return Dictionary(uniqueKeysWithValues: Set(tab.panes).map { ($0, s.host == nil ? s.hosts?[$0] : nil) })
    }
    return nil
}

/// The block of a type that is meant without naming one: this pane, or the one
/// that came last in its tab, also of another machine. That one becomes the
/// `host`.
private func beside(_ type: String, of all: [BlockInfo], in tab: [String: String?]) throws -> BlockInfo? {
    func latest(_ all: [BlockInfo]) -> BlockInfo? {
        let fits = all.filter { $0.type == type && tab[$0.id] != nil }
        return fits.first { $0.id == ProcessInfo.processInfo.environment["CX_PANE"] } ?? fits.max { $0.created < $1.created }
    }
    if let b = latest(all) { return b }
    for there in Set(tab.values.compactMap { $0 }).sorted() {
        guard let b = latest((try? on(there, { try blockRequest(.init(.list)).blocks })) ?? []) else { continue }
        host = there
        return b
    }
    return nil
}

/// The same, or else the only one there is.
func nearest(_ type: String, of all: [BlockInfo]) throws -> BlockInfo? {
    if let b = try beside(type, of: all, in: tabHere() ?? [:]) { return b }
    let fits = all.filter { $0.type == type }
    guard fits.count > 1 else { return fits.first }
    fail("there are \(fits.count) blocks of the type \(type) and none in this tab; name one:\n" + fits.map { "  \($0.id)" }.joined(separator: "\n"), 3)
}

/// Beside this pane, or where the user is when it is typed anywhere else. False
/// when that isn't known.
private func place(_ a: inout Arguments) throws -> Bool {
    if host == nil, let me = ProcessInfo.processInfo.environment["CX_PANE"], !me.isEmpty {
        guard try tabHere() != nil else { return false }
        a.values["--beside"] = [me]
        return true
    }
    let open = (try request(.init(op: .sessions)).sessions ?? []).filter(\.open)
    guard open.count == 1 else { return false }
    a.values["-s"] = [open[0].id]
    return true
}

/// The editor in this terminal, for a program that waits for one where no pane
/// can be opened: over ssh, or in a pane that another machine has the session of.
private func editHere(_ files: [(words: [String], literal: [String])]) -> Never {
    var argv = ["nvim"]
    if let line = files.first?.words.first?.dropFirst("line=".count) { argv.append("+\(line)") }
    argv += ["--"] + files.flatMap(\.literal)
    var c = argv.map { strdup($0) } + [nil]
    execvp("nvim", &c)
    if let ours = CxTools.bundled("nvim") { execv(ours, &c) }
    fail("there is no nvim on this machine", 127)
}

let typeOptions: Set = ["--new", "--down", "--beside", "--cwd", "-s", "--on", "--timeout", "--wait"]

/// `cx TYPE …`. `files`: each word is what to open one with, and none a method.
func typeCommand(_ type: String, _ a: Arguments, files: Bool = false, json: Bool) throws {
    let there = a.values["--on"]?.last
    guard let c = try on(there ?? host, { try blockRequest(.init(.inspect, type: type)).contract }) else { fail("the server gave no contract") }
    if !files, c.kept == true, let name = a.words.first, c.methods.contains(where: { $0.name == name }) {
        return try useKept(type, c, name, a, on: there, json: json)
    }
    if !files, let name = a.words.first, name == "close" || c.methods.contains(where: { $0.name == name }) {
        // They say where a new one goes, and must not seem to choose one.
        if let o = ["--new", "--down", "--wait"].first(where: a.flags.contains) ?? ["-s", "--beside", "--cwd"].first(where: { a.values[$0] != nil }) {
            fail("\(o) is for opening one; to use a certain one: cx block call ID \(name)", 64)
        }
        if let there { host = there }
        return try use(type, c, name, a, json: json)
    }
    let all = try blockRequest(.init(.list)).blocks ?? []
    let waits = a.flags.contains("--wait")
    let isPlaced = waits || a.flags.contains("--new") || ["--beside", "-s", "--on"].contains { a.values[$0] != nil }
    let each = files ? eachFile(a, c.takes) : [(withLine(a.words, c.takes, isFile: false), a.rest)]
    if each.count > 1, c.again == nil { fail("this \(type) opens one file at a time: your own \(type).lua is for an older version of Conterm X", 64) }
    let from = there == nil ? typedIn : nil
    func again(_ b: String, _ one: (words: [String], literal: [String])) throws {
        guard let name = c.again, !one.words.isEmpty || !one.literal.isEmpty else { return }
        _ = try blockRequest(.init(.call, id: b, method: name, args: arguments(one.words, literal: one.literal, c.takes, type, from: from)))
    }
    var id = "", isNew = false
    // One that has nothing to show is in no tab.
    let isShown = c.isVisible || c.isAttachable
    if !isPlaced, c.again != nil, let b = try isShown ? beside(type, of: all, in: tabHere() ?? [:]) : nearest(type, of: all) {
        // It is on another machine, where a path of this one says nothing.
        if host != nil, from != nil, !(a.words + a.rest).isEmpty { host = nil } else { id = b.id }
    }
    if id.isEmpty {
        var a = a
        if isShown, a.values["--beside"] == nil, a.values["-s"] == nil, try !place(&a) {
            if files, waits, there == nil, host == nil, isatty(STDIN_FILENO) == 1, isatty(STDOUT_FILENO) == 1 { editHere(each) }
            fail("no session of this machine has this pane; say where: --beside PANE, or -s SESSION for a new tab in it", 64)
        }
        if a.values["--cwd"] == nil, let from { a.values["--cwd"] = [from] }
        id = try openedBlock(a, type, each[0].0, literal: each[0].1, from: from)
        isNew = true
    }
    // The first of several is the one to be left at.
    for one in each.dropFirst() + (isNew && each.count == 1 ? [] : [each[0]]) { try again(id, one) }
    // Who typed it goes there, as with any program that is started. A script or
    // an agent doesn't take the keyboard from whoever uses it.
    if waits || isShown && isatty(STDIN_FILENO) == 1 && isatty(STDOUT_FILENO) == 1 { _ = try? request(.init(op: .focus, id: id)) }
    if waits {
        var r = Cx.Request(op: .wait, id: id)
        r.until = .exit
        exit(try ask(r, timeout: a.number("--timeout")).exitCode ?? 0)
    }
    if json { try printJSON(["block": id]) } else if isatty(STDOUT_FILENO) != 1 { print(id) }
}

/// A method of a type that keeps what it has: for the folder this is typed in,
/// whether any block of it is open or not.
private func useKept(_ type: String, _ c: BlockContract, _ name: String, _ a: Arguments, on there: String?, json: Bool) throws {
    if let o = ["--new", "--down", "--wait"].first(where: a.flags.contains) ?? ["-s", "--beside"].first(where: { a.values[$0] != nil }) {
        fail("\(o) is for opening one", 64)
    }
    let typed = there == nil ? typedIn : nil
    let folder = a.values["--cwd"]?.last.map { typed == nil ? $0 : URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).standardizedFileURL.path } ?? typed
    let m = try c.method(name)
    var q = BlockRequest(.call, type: type, method: name, args: arguments(Array(a.words.dropFirst()), literal: a.rest, m.takes, name, from: typed), folder: folder)
    // A pane of this machine says nothing on another.
    if there == nil, host == nil, let me = ProcessInfo.processInfo.environment["CX_PANE"], !me.isEmpty, var args = q.args?.fields {
        for f in m.takes where f.pane == true && args[f.name] == nil { args[f.name] = .text(me) }
        q.args = .object(args)
    }
    let most = a.number("--timeout") ?? (m.long == true ? nil : 60)
    try printResult(on(there ?? host) { try blockRequest(q, timeout: most) }.result ?? .object([:]), json: json, byLine: true)
}

/// A method of the block that is meant, or its end.
private func use(_ type: String, _ c: BlockContract, _ name: String, _ a: Arguments, json: Bool) throws {
    let typed = typedIn, before = host
    guard let b = try nearest(type, of: blockRequest(.init(.list)).blocks ?? []) else { fail("no block of the type \(type) is open; cx \(type) opens one") }
    guard name == "close" else {
        return try callBlock(b, name, Array(a.words.dropFirst()), literal: a.rest, a, json: json, from: typed, on: host == before ? nil : host, byLine: true)
    }
    // Whoever typed in it may not be who closes it.
    if let at = c.unsaved?.at, let lost = b.state[at]?.items, !lost.isEmpty {
        let names = lost.map { $0.text.flatMap { $0.isEmpty ? nil : $0 } ?? "one without a name" }
        fail("there are changes that aren't saved: \(names.joined(separator: ", ")); save them first, or use cx block close \(b.id.prefix(8)) to lose them")
    }
    _ = try blockRequest(.init(.close, id: b.id))
    try finished()
}

/// Whether there is a type of that name, on the machine it is wanted from.
func isType(_ name: String, on there: String?) throws -> Bool {
    guard BlockContract.isName(name), name != BlockContract.terminal.type else { return false }
    return try on(there ?? host) {
        let fd = try connectOrStart()
        defer { close(fd) }
        var r = Cx.Request(op: .block)
        r.block = .init(.types)
        return try CxSocket.call(fd, r).types?.contains { $0.type == name } == true
    }
}
