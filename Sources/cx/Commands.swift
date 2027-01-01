import CxCore
import Foundation

/// `cx commands`: what a pane's shell ran.
func commandsCommand(_ a: Arguments) throws {
    let all = try ofCommands("commands", of: a, .object([:]))["commands"]
    if json { return try printJSON(all ?? .list([])) }
    let time = DateFormatter()
    time.dateFormat = "MMM d HH:mm"
    for c in try JSONDecoder().decode([Cx.Ran].self, from: JSONEncoder().encode(all)) {
        print("\(String(c.number).leftPadded(5))  \(time.string(from: Date(timeIntervalSince1970: c.began)))  \(c.words)")
    }
}

/// `cx output`: what one of them printed.
func outputCommand(_ a: Arguments) throws {
    func whole(_ k: String) -> JSON? {
        guard let n = a.number(k) else { return nil }
        guard let whole = Int(exactly: n) else { fail("\(k) needs a whole number", 64) }
        return .integer(whole)
    }
    let r = try ofCommands("output", of: a, .object(some: ["number": whole("--at"), "lines": whole("--lines"), "colors": a.flags.contains("--colors") ? .flag(true) : nil]))
    guard r["number"] != nil else { fail("no command that ended is known there; zsh, fish and bash 4 or later report theirs") }
    if json { return try printJSON(r) }
    if let text = r["text"]?.text, !text.isEmpty { print(text) }
    if r["cut"]?.flag == true { CxSocket.complain(Data("cx: the beginning is no longer in the pane's history\n".utf8)) }
}

private func ofCommands(_ method: String, of a: Arguments, _ args: JSON) throws -> JSON {
    let id = try a.words.isEmpty ? here() : resolve(a.word(0))
    var r = Cx.Request(op: .block)
    r.block = .init(.call, id: id, method: method, args: args)
    let reply = try request(r, timeout: 15)
    if reply.ok { return reply.result ?? .null }
    let why = reply.error ?? "refused"
    // A server from before these methods says that a terminal doesn't have them, or
    // can't read the request. Of a block without a terminal it is simply true.
    let isOld = try why == "unreadable request" || why.contains("has no method “\(method)”") && ask(.init(op: .list)).panes?.contains { $0.id == id } == true
    fail(isOld ? "not supported by that machine's version of Conterm X; update it" : why)
}
