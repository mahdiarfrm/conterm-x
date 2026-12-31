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
        fileprivate(set) var began: Date?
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
        /// The agent's turn is over, and agents of its own go on in the
        /// background. They wake it when they are done.
        fileprivate var waits: Bool?
        fileprivate var phased: Date?
        fileprivate var deed: Deed?
        /// What the agent in it was asked for, once its title has said so.
        fileprivate var chat: String?
    }
    private(set) var state: State
    init(_ state: State = State()) {
        self.state = state
        // The server before may not have kept it.
        if state.deed == nil, let c = state.command { self.state.deed = Deed(Deed.name(of: c)) }
    }

    /// What was last done in it; see `Deed`.
    var did: String? { state.deed?.name() }
    /// From before the machine went down.
    func recall(did: String?) { if let did { state.deed = Deed(did) } }

    private(set) var command: String? { get { state.command } set { state.command = newValue } }
    private(set) var exitCode: Int32? { get { state.exitCode } set { state.exitCode = newValue } }
    private(set) var agent: Cx.Agent? {
        get { state.agent }
        set {
            if newValue?.phase != state.agent?.phase || newValue?.tool != state.agent?.tool { state.phased = newValue.map { _ in Date() } }
            state.agent = newValue
        }
    }
    /// When the agent came to what it does now. A turn can be over before anybody
    /// has looked twice.
    var phased: Date? { state.phased }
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
    /// Where the agents in it have their files. The server before may have taken
    /// any name for a conversation.
    var home = "" {
        didSet { if let a = state.agent, let t = a.transcript, !AgentConversation.accepts(t, of: a.tool, home: home) { state.agent?.transcript = nil } }
    }
    /// What is on its screen now.
    var screen: (() -> String)?

    func running(foreground: Bool) -> Bool {
        settling > Date() || (reports ? busy : foreground)
    }
    var agentWorking: Bool { agent.map { $0.phase == .working || settling > Date() } ?? false }

    /// When the command in it was started.
    private(set) var began: Date? { get { state.began } set { state.began = newValue } }

    /// What runs may be another shell, which this one knows nothing of.
    var isShell: Bool { command.map(ShellLine.opensShell) ?? true }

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
                if let c, c != command { command = c; state.deed = named(c); onChange?(.command) }
                return
            }
            busy = true
            began = Date()
            // The last program's "done" has been seen.
            if !status.records.isEmpty { status.reset(); if agent != nil { agent = nil; onChange?(.agent) } }
            command = c ?? typed
            typed = nil
            exitCode = nil
            state.chat = nil
            state.deed = named(command)
            onChange?(.command)
        case .finished(let code):
            // Shells also report an end with nothing run, at an empty line.
            guard busy else { return }
            busy = false
            settling = .distantPast
            exitCode = code
            finished += 1
            var deed = state.deed ?? Deed()
            deed.ended(code.map(Int.init), chat: state.chat)
            state.deed = deed
            state.chat = nil
            onChange?(.command)
            // The agent was that command; killed, it never said goodbye.
            // One that said it was done before it left is there to be seen.
            _ = status.programEnded()
            let left = Self.agent(status)
            if agent != nil || left != nil { agent = left; onChange?(.agent) }
        }
    }

    private func named(_ line: String?) -> Deed {
        var deed = state.deed ?? Deed()
        deed.began(line, at: began ?? Date())
        return deed
    }

    /// Takes a report; the agent it makes, to be passed on, if that changed.
    func reported(_ body: Substring) -> Bool {
        guard status.take(body) else { return false }
        let old = agent
        agent = Self.agent(status)
        isWaiting = false
        // Only hooks name the conversation.
        if agent?.tool == old?.tool { agent?.transcript = old?.transcript }
        if agent?.phase == .working || agent?.phase == .attention { settling = .distantPast }
        // Idle, where a turn that ran to its end is done: a question was refused, or
        // the turn broken off. A conversation that was shortened ends so, too.
        if agent?.phase == .ready, status.foremost?.state == .idle {
            agent?.stopped = old?.phase == .attention || old?.phase == .working && -escape.timeIntervalSinceNow < 3 ? true : old?.phase == .ready ? old?.stopped : nil
        }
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
        let named = parts.count > 2 && AgentConversation.accepts(parts[2], of: parts[0], home: home) ? parts[2] : nil
        // One that reports by itself (OSC 7501) says more, and says it in order: a
        // hook is a program of its own and may be late. It only names the
        // conversation.
        if Self.agent(status)?.tool == parts[0] {
            guard var a = agent, a.tool == parts[0], let named, a.transcript != named else { return }
            a.transcript = named
            agent = a
            onChange?(.agent)
            return
        }
        let phase: Cx.Agent.Phase?
        switch parts[1] {
        // It starts anew after it has shortened its conversation, also in the
        // middle of a turn.
        case "start" where mark == .works && agent?.phase == .working: return isEnding = true
        case "start", "idle", "stop": phase = .ready
        case "prompt", "working", "waiting": phase = .working
        case "attention", "notify": phase = .attention
        // It is about to ask. Another hook may answer, and then its title goes on
        // as before.
        case "ask":
            if mark == .works { return isAsking = true }
            phase = .attention
        // A tool call starting means it is at work, whatever it said before. But
        // agents of its own may work while it asks.
        case "tool" where parts.count > 2 && (parts[2].hasPrefix("start") || agent?.phase == .attention):
            if agent?.phase == .attention, mark == .rests { return }
            phase = .working
        case "end", "exit": phase = nil
        default: return
        }
        let old = agent
        (isAsking, isEnding, isGone) = (false, false, false)
        isWaiting = parts[1] == "waiting"
        said = Date()
        if phase != .attention { asked = nil }
        defer { if phase == .attention { lookSoon() } }
        if let phase {
            var a = Cx.Agent(tool: parts[0], phase: phase)
            a.transcript = named ?? (old?.tool == parts[0] ? old?.transcript : nil)
            agent = a
            if phase == .working || phase == .attention { settling = .distantPast }
        } else { agent = nil }
        if agent != old { onChange?(.agent) }
    }

    // MARK: What can be seen of an agent

    /// Hooks tell when a turn begins and ends, and when something is asked. That
    /// it was answered, or that the turn was broken off, shows in the title and
    /// on the screen only.
    private var mark: AgentTitle.Mark?
    /// When its title came to rest, or a hook last spoke.
    private var said = Date.distantPast
    /// A hook announced a question, and the title has yet to stop turning.
    private var isAsking = false
    /// Whether the agent has a question up, or is about to: what is typed then
    /// answers it.
    var asks: Bool { isAsking || agent?.phase == .attention }
    /// It said that it is ready while its title still turned.
    private var isEnding = false
    private var isWaiting: Bool { get { state.waits == true } set { state.waits = newValue ? true : nil } }
    /// Its question, once it has been on the screen.
    private var asked: AgentQuestion?
    /// The question wasn't there at the last look. Once can be in the middle of
    /// drawing it again.
    private var isGone = false
    private var isLooking = false

    /// How long the hook for the end of a turn may take to come after the title
    /// has come to rest.
    private static let patience = 1.0

    /// Esc or ⌃C was pressed in it: what stops now was stopped.
    func escaped() {
        guard let phase = agent?.phase, phase != .ready else { return }
        escape = Date()
        // One whose question can't be read is asked no longer either.
        if phase == .attention { DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in self?.lookSoon() } }
    }
    private var escape = Date.distantPast

    /// Called with all that is printed.
    func printed(title: @autoclosure () -> String?) {
        // What reports by itself needs no guessing.
        guard let phase = agent?.phase, status.records.isEmpty else { return }
        let was = mark, title = title()
        mark = title.flatMap(AgentTitle.mark)
        if let title, case .some(.some(let chat)) = AgentTitle.chat(in: title), chat != state.chat { state.chat = chat }
        if mark != was {
            switch mark {
            case .works:
                (isAsking, isWaiting, isEnding, isGone, asked) = (false, false, false, false, nil)
                turn(to: .working)
            case .rests:
                said = Date()
                if isAsking { isAsking = false; turn(to: .attention) }
                lookSoon()
            case nil: break
            }
        }
        if phase == .attention || agent?.stopped == true { lookSoon() }
    }

    /// Taken over from the last server, which may have known less. What it says is
    /// looked at once, as an agent that waits may print nothing for hours.
    func resumed(title: String?) {
        guard let phase = agent?.phase else { return }
        if let own = Self.agent(status), own.tool == agent?.tool {
            if own.phase != phase { turn(to: own.phase) }
            return
        }
        mark = title.flatMap(AgentTitle.mark)
        switch mark {
        case .works: turn(to: .working)
        case .rests:
            asked = question(in: screen?() ?? "")
            if asked != nil { turn(to: .attention) } else if phase != .ready, !isWaiting { turn(to: .ready) }
        case nil: break
        }
    }

    private func question(in text: String) -> AgentQuestion? {
        AgentQuestion(screen: text).flatMap { $0.isAsked ? $0 : nil }
    }

    private func turn(to phase: Cx.Agent.Phase, stopped: Bool = false) {
        guard var a = agent else { return }
        a.phase = phase
        a.stopped = stopped ? true : nil
        if phase != .ready { settling = .distantPast }
        guard a != agent else { return }
        agent = a
        onChange?(.agent)
    }

    /// Not at every line it prints, and only once the picture is whole.
    private func lookSoon() {
        guard !isLooking else { return }
        isLooking = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.isLooking = false
            self?.look()
        }
    }
    private func look() {
        guard let agent, status.records.isEmpty, let text = screen?() else { return }
        let question = question(in: text)
        switch agent.phase {
        case .working:
            guard mark == .rests, !isWaiting else { return }
            if question != nil { asked = question; turn(to: .attention) }
            else if -said.timeIntervalSinceNow >= (escape > said - 3 ? 0.2 : Self.patience) { turn(to: .ready, stopped: !isEnding) }
            else { lookSoon() }
        case .attention:
            if question != nil { return (asked, isGone) = (question, false) }
            guard asked != nil || escape > said else { return }
            guard isGone || escape > said else { isGone = true; return lookSoon() }
            isGone = false
            // The title of some turns while they ask, too. One without a mark says
            // how to stop it while it works.
            if mark == .works || mark == nil && text.contains("esc to ") { asked = nil; return turn(to: .working) }
            turn(to: .ready, stopped: true)
        case .ready:
            // Out of sight for a while, as under the agent's own list of all it did.
            guard agent.stopped == true, mark != .works, let asked, let question, question.isSame(as: asked) else { return }
            turn(to: .attention)
        }
    }
}
