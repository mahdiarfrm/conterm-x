import CxCore
import Foundation

/// What is going on in a pane: the command its shell is running and what an
/// agent in it says it is doing. Learned from the output as it passes, so it
/// is known with the app closed too.
final class Activity {
    /// What the next server has to know: the output that told it is gone.
    struct State: Codable, Equatable {
        fileprivate(set) var command: String?
        fileprivate(set) var exitCode: Int32?
        fileprivate(set) var agent: Cx.Agent?
        /// What programs report themselves (OSC 7501); the foremost stands in
        /// for an agent.
        fileprivate(set) var status = ProgramStatus()
        /// How many commands have finished; `run` tells its own by it.
        fileprivate(set) var finished = 0
        /// Set once the shell has reported anything. One that never does is
        /// judged by who holds the terminal.
        fileprivate(set) var reports = false
        fileprivate(set) var atInput = false
        fileprivate var busy = false
    }
    private(set) var state: State
    init(_ state: State = State()) { self.state = state }

    private(set) var command: String? { get { state.command } set { state.command = newValue } }
    private(set) var exitCode: Int32? { get { state.exitCode } set { state.exitCode = newValue } }
    private(set) var agent: Cx.Agent? { get { state.agent } set { state.agent = newValue } }
    private var status: ProgramStatus { get { state.status } set { state.status = newValue } }
    private(set) var finished: Int { get { state.finished } set { state.finished = newValue } }
    private(set) var reports: Bool { get { state.reports } set { state.reports = newValue } }
    private(set) var atInput: Bool { get { state.atInput } set { state.atInput = newValue } }
    private var busy: Bool { get { state.busy } set { state.busy = newValue } }
    /// Input just sent has yet to show an effect: until then "idle" would be
    /// the state from before it.
    private var settling = Date.distantPast
    /// A command `cx` is about to type, for a shell that won't name it.
    var typed: String?
    var onChange: ((Cx.Event.Kind) -> Void)?

    func running(foreground: Bool) -> Bool {
        settling > Date() || (reports ? busy : foreground)
    }
    var agentWorking: Bool { agent.map { $0.phase == .working || settling > Date() } ?? false }

    /// When the command in it was started.
    private(set) var began: Date?

    func submitted() {
        // An agent takes a moment longer to say it has started.
        settling = Date(timeIntervalSinceNow: agent == nil ? 0.7 : 3)
    }

    func mark(_ m: Screen.Mark) {
        reports = true
        switch m {
        case .prompt: atInput = false; busy = false; typed = nil
        case .input: atInput = true; busy = false
        case .output(let c):
            settling = .distantPast
            atInput = false
            // Reported twice when one hook marks the start and another names
            // the command.
            if busy {
                if let c, c != command { command = c; onChange?(.command) }
                return
            }
            busy = true
            began = Date()
            // The last program's "done" has been seen.
            if !status.records.isEmpty { status.reset(); if agent != nil { agent = nil; onChange?(.agent) } }
            command = c ?? typed
            typed = nil
            exitCode = nil
            onChange?(.command)
        case .finished(let code):
            // Shells also report an end with nothing run, at an empty line.
            guard busy else { return }
            busy = false
            settling = .distantPast
            exitCode = code
            finished += 1
            onChange?(.command)
            // The agent was that command; killed, it never said goodbye.
            // One that said it was done before it left is there to be seen.
            _ = status.programEnded()
            let left = Self.agent(status)
            if agent != nil || left != nil { agent = left; onChange?(.agent) }
        }
    }

    /// Takes a report; the agent it makes, to be passed on, if that changed.
    func reported(_ body: Substring) -> Bool {
        guard status.take(body) else { return false }
        let old = agent
        agent = Self.agent(status)
        // Only hooks name the conversation.
        if agent?.tool == old?.tool { agent?.transcript = old?.transcript }
        if agent?.phase == .working || agent?.phase == .attention { settling = .distantPast }
        guard agent != old else { return false }
        onChange?(.agent)
        return true
    }
    private static func agent(_ s: ProgramStatus) -> Cx.Agent? {
        guard let r = s.foremost else { return nil }
        // Hooks and programs may both speak for one agent: the same name.
        let tool = ["claude-code": "claude"][r.app ?? ""] ?? r.app ?? "generic"
        return Cx.Agent(tool: tool, phase: r.state == .working ? .working : r.state == .blocked || r.state == .error ? .attention : .ready)
    }

    /// `conterm-agent:<tool>:<state>[:<transcript>]`, as the hooks write it.
    func notified(_ body: String) {
        guard let r = body.range(of: "conterm-agent:") else { return }
        let parts = body[r.upperBound...].split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count > 1 else { return }
        let phase: Cx.Agent.Phase?
        switch parts[1] {
        case "start", "idle", "stop": phase = .ready
        case "prompt", "working": phase = .working
        case "attention", "notify": phase = .attention
        // A tool call starting means it is at work, whatever it said before.
        case "tool" where parts.count > 2 && parts[2].hasPrefix("start"): phase = .working
        case "end", "exit": phase = nil
        default: return
        }
        let old = agent
        if let phase {
            var a = Cx.Agent(tool: parts[0], phase: phase)
            a.transcript = parts[1] != "tool" && parts.count > 2 ? parts[2] : (old?.tool == parts[0] ? old?.transcript : nil)
            agent = a
            if phase == .working || phase == .attention { settling = .distantPast }
        } else { agent = nil }
        if agent != old { onChange?(.agent) }
    }
}
