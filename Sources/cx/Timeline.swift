import CxCore
import Foundation

/// The session a word names, or without one the session this pane is in.
private func session(_ word: String?) throws -> String {
    if let word { return try resolveSession(word) }
    let me = here()
    guard let s = try ask(.init(op: .list)).panes?.first(where: { $0.id == me })?.session else { fail("this pane is in no session; name one") }
    return s
}

/// `cx undo` and `cx redo`: the last change to a session's layout.
func undoCommand(_ a: Arguments, again: Bool) throws {
    var r = Cx.Request(op: .undo, id: try session(a.words.first))
    r.on = !again
    let made = try ask(r).changes ?? []
    if json { try printJSON(made) } else { for c in made { print(Timeline.words(c)) } }
}

/// `cx timeline`: what happened in a session.
func timelineCommand(_ a: Arguments) throws {
    var r = Cx.Request(op: .timeline, id: try session(a.words.first))
    r.lines = try a.number("--lines").map { Int($0) } ?? 50
    let all = try ask(r).timeline ?? []
    if json { return try printJSON(all) }
    let time = DateFormatter()
    time.dateFormat = "MMM d HH:mm"
    for m in all { print("\(String(m.number).leftPadded(5))  \(time.string(from: Date(timeIntervalSince1970: m.at)))  \(Timeline.words(m))") }
}

/// `cx branch`: another session that begins as this one was.
func branchCommand(_ a: Arguments) throws {
    let id = try session(a.words.first)
    var r = Cx.Request(op: .branch, id: id)
    if let at = a.values["--at"]?.last {
        if let n = UInt64(at) { r.number = n } else {
            guard let ago = Timeline.seconds(at) else { fail("--at takes a number from cx timeline, or how long ago: 10m, 2h, 1d", 64) }
            var t = Cx.Request(op: .timeline, id: id)
            t.lines = 100_000
            let then = Date().timeIntervalSince1970 - ago
            guard let m = try ask(t).timeline?.last(where: { $0.at <= then }) else { fail("nothing is known of what it was like \(at) ago") }
            r.number = m.number
        }
    }
    guard let new = try ask(r, timeout: 30).session else { fail("the server gave nothing") }
    if json { try printJSON(["session": new]) } else { print(new) }
}

enum Timeline {
    static func seconds(_ s: String) -> Double? {
        guard let unit = s.last, let each = ["s": 1.0, "m": 60, "h": 3600, "d": 86400][unit], let n = Double(s.dropLast()), n >= 0, n.isFinite else { return nil }
        return n * each
    }
    static func words(_ m: Cx.Moment) -> String {
        if let c = m.change { return words(c) }
        let pane = short(m.pane)
        switch m.event {
        case "command":
            let took = m.seconds.map { $0 < 10 ? String(format: "%.1fs", $0) : $0 < 3600 ? "\(Int($0) / 60)m\(Int($0) % 60)s" : "\(Int($0) / 3600)h\(Int($0) % 3600 / 60)m" }
            return "\(pane)  $ \((m.text ?? "").split(separator: "\n").first ?? "")  (\(m.status == 0 ? "done" : "status \(m.status ?? -1)")\(took.map { ", " + $0 } ?? ""))"
        case "agent": return "\(pane)  \(m.text ?? "agent")"
        case "exited": return "\(pane)  ended\(m.status.map { $0 == 0 ? "" : ", status \($0)" } ?? "")"
        default: return "\(pane)  \(m.event ?? "")"
        }
    }
    static func words(_ c: LayoutChange) -> String {
        let pane = short(c.pane), other = short(c.other)
        let what = switch c.kind {
        case .place: c.other == nil ? "opened \(pane) in a tab" : "opened \(pane) beside \(other)"
        case .move: c.other == nil ? "moved \(pane) to a tab" : "moved \(pane) beside \(other)"
        case .swap: "swapped \(pane) and \(other)"
        case .resize, .divide: "resized \(pane)"
        case .remove: "closed \(pane)"
        case .group: c.regroup?.group == nil ? "took tabs out of their group" : "grouped tabs as “\(c.regroup?.name ?? "")”"
        case .arrange: "arranged the tab of \(pane)"
        case .title: c.title.map { "named the tab of \(pane) “\($0)”" } ?? "took the name off the tab of \(pane)"
        case .order: "moved the tab of \(pane) to place \((c.index ?? 0) + 1)"
        case .name: c.title.map { "named the session “\($0)”" } ?? "took the name off the session"
        case .other: "changed something this version can't name"
        }
        return (c.undoes == nil ? what : "undo: " + what) + (c.who.map { ", by \($0)" } ?? "")
    }
    private static func short(_ id: String?) -> String { String((id ?? "").prefix(8)) }
}

private extension String {
    func leftPadded(_ n: Int) -> String { String(repeating: " ", count: max(0, n - count)) + self }
}
