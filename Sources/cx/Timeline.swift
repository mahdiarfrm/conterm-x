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
    if json { try printJSON(made) } else { for c in made { print(c.words(Timeline.short)) } }
}

/// `cx timeline`: what happened in a session.
func timelineCommand(_ a: Arguments) throws {
    var r = Cx.Request(op: .timeline, id: try session(a.words.first))
    r.lines = try a.number("--lines").map { Int($0) } ?? 50
    let all = try ask(r).timeline ?? []
    if json { return try printJSON(all) }
    let time = DateFormatter()
    time.dateFormat = "MMM d HH:mm"
    for m in all { print("\(String(m.number).leftPadded(5))  \(time.string(from: Date(timeIntervalSince1970: m.at)))  \(m.words(Timeline.short))") }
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
    static func short(_ id: String) -> String { String(id.prefix(8)) }
    static func seconds(_ s: String) -> Double? {
        guard let unit = s.last, let each = ["s": 1.0, "m": 60, "h": 3600, "d": 86400][unit], let n = Double(s.dropLast()), n >= 0, n.isFinite else { return nil }
        return n * each
    }
}

private extension String {
    func leftPadded(_ n: Int) -> String { String(repeating: " ", count: max(0, n - count)) + self }
}
