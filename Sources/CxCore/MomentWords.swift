import Foundation

extension Cx.Moment {
    /// What happened, in words. `name` is what a pane is called by its ID.
    public func words(_ name: (String) -> String) -> String {
        if let change { return change.words(name) }
        let pane = name(pane ?? "")
        switch event {
        case "command":
            let how = [status == 0 ? "done" : "status \(status ?? -1)", took].compactMap { $0 }.joined(separator: ", ")
            return "\(pane)  $ \(command)  (\(how))"
        case "agent": return "\(pane)  \(text ?? "agent")"
        case "exited": return "\(pane)  ended\(status.map { $0 == 0 ? "" : ", status \($0)" } ?? "")"
        default: return "\(pane)  \(event ?? "")"
        }
    }

    /// The first line of what was run.
    public var command: String { (text ?? "").split(separator: "\n").first.map(String.init) ?? "" }

    /// How long a command took.
    public var took: String? { seconds.map(Cx.duration) }
}

extension Cx {
    public static func duration(_ s: Double) -> String {
        if s < 10 { return String(format: "%.1fs", max(s, 0)) }
        // A clock that was set could make this any number.
        let n = Int(min(max(s, 0), 1e9))
        return n < 3600 ? "\(n / 60)m\(n % 60)s" : "\(n / 3600)h\(n % 3600 / 60)m"
    }
}

extension Cx.Ran {
    /// On one line, as a moment of the timeline says it.
    public var words: String {
        let line = (command ?? "").split(separator: "\n").first.map(String.init) ?? "?"
        let how = running ? "running" : status.map { $0 == 0 ? "done" : "status \($0)" } ?? "ended"
        return "$ \(line.withoutControls)  (\(how), \(Cx.duration(seconds)))"
    }
}

extension LayoutChange {
    public func words(_ name: (String) -> String) -> String {
        let pane = name(pane ?? ""), beside = name(other ?? "")
        let what = switch kind {
        case .place: other == nil ? "opened \(pane) in a tab" : "opened \(pane) beside \(beside)"
        case .move: other == nil ? "moved \(pane) to a tab" : "moved \(pane) beside \(beside)"
        case .swap: "swapped \(pane) and \(beside)"
        case .resize, .divide: "resized \(pane)"
        case .remove: "closed \(pane)"
        case .group: regroup?.group == nil ? "took tabs out of their group" : "grouped tabs as “\(regroup?.name ?? "")”"
        case .arrange: "arranged the tab of \(pane)"
        case .title: title.map { "named the tab of \(pane) “\($0)”" } ?? "took the name off the tab of \(pane)"
        case .order: "moved the tab of \(pane) to place \((index ?? 0) + 1)"
        case .name: title.map { "named the session “\($0)”" } ?? "took the name off the session"
        case .other: "changed something this version can't name"
        }
        return (undoes == nil ? what : "undo: " + what) + (who.map { ", by \($0)" } ?? "")
    }
}
