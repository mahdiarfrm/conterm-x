import CxCore
import Darwin
import Foundation

/// What is going on in a pane: the command its shell is running and what an
/// agent in it says it is doing. Learned from the output as it passes, so it
/// is known with the app closed too.
final class Activity {
    private(set) var command: String?
    private(set) var exitCode: Int32?
    private(set) var agent: Cx.Agent?
    /// How many commands have finished; `run` tells its own by it.
    private(set) var finished = 0
    /// Set once the shell has reported anything. One that never does is
    /// judged by who holds the terminal.
    private(set) var reports = false
    private(set) var atInput = false
    private var busy = false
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
            if agent != nil { agent = nil; onChange?(.agent) }
        }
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
