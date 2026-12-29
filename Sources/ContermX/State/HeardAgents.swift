import CxCore

/// What agents said last, and when, to tell a change from a repeat. A server
/// tells of each change as it happens, and what all do in its lists. Either can
/// be the older one by the time it is here.
struct HeardAgents {
    private var last: [String: (phase: Cx.Agent.Phase?, at: Double)] = [:]
    private static func key(_ pane: String, _ host: String?) -> String { "\(host ?? "")/\(pane)" }

    mutating func hear(_ pane: String, on host: String?, _ phase: Cx.Agent.Phase?, at now: Double = Pulse.now) {
        // The IDs are the other machine's to make up. Starting over costs a
        // second word of an agent at most.
        if last.count > 2000 { last = [:] }
        last[Self.key(pane, host)] = (phase, now)
    }
    mutating func forget(_ pane: String, on host: String?) { last[Self.key(pane, host)] = nil }

    /// Whether a list asked for at `listed` has what the agent said last.
    func isIn(_ listed: Double?, _ pane: String, on host: String?) -> Bool {
        guard let listed else { return false }
        return last[Self.key(pane, host)].map { $0.at < listed } ?? true
    }
    /// What it did so far, by whichever told last; `inList` is what the list says.
    /// Nil if nobody has told anything.
    func known(_ pane: String, on host: String?, _ listed: Double?, inList: Cx.Agent.Phase?) -> Cx.Agent.Phase?? {
        isIn(listed, pane, on: host) ? .some(inList) : last[Self.key(pane, host)].map { $0.phase }
    }
}
