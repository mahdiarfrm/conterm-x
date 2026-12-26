import CxCore
import Foundation

/// The terminal as a type of block: a pane, and what can be done with it.
extension Pane: Block {
    static let contract = BlockContract(
        type: "terminal", about: "A shell and its screen.",
        takes: [
            .init("name", .text, "A name for its session"),
            .init("command", .text, "Typed once the shell is ready"),
        ],
        state: [
            .init("name", .text, "The name it was given"),
            .init("title", .text, "As the program in it set it"),
            .init("folder", .text, "Where the shell is"),
            .init("running", .flag, "Whether a command runs rather than the prompt waiting", required: true),
            .init("command", .text, "The last command the shell reported"),
            .init("status", .integer, "How that ended"),
            .init("agent", .object, "The AI agent in it: tool, and phase, which is working, attention or ready"),
            .init("size", .object, "cols and rows", required: true),
            .init("viewers", .integer, "How many terminals show it", required: true),
            .init("pid", .integer, "The shell's process", required: true),
        ],
        methods: [
            .init("read", "Its screen and history as text", .look,
                  takes: [.init("lines", .integer, "Only the screen, and at most so many lines from its end")],
                  gives: [.init("text", .text, "What it shows", required: true)]),
            .init("wait", "Waits until something happens", .look, takes: [
                .init("until", .text, "The prompt is back (idle, unless given), an agent stops working, the shell ends, or text appears",
                      options: ["idle", "agent", "exit", "text"]),
                .init("text", .text, "What is to appear, with until text"),
            ], gives: [.init("status", .integer, "How the command or the shell ended"), .init("agent", .text, "What the agent's phase is now")]),
            .init("send", "Types text, as the keyboard would", .act, takes: [
                .init("text", .text, "What to type", required: true), .init("enter", .flag, "Press Return after it"),
            ]),
            .init("keys", "Presses keys", .act, takes: [
                .init("keys", .list, "Their names in order: enter, tab, esc, up, ctrl-c and so on", required: true),
            ]),
            .init("run", "Runs a command at the prompt and waits for it", .act,
                  takes: [.init("command", .text, "The command line", required: true)],
                  gives: [.init("text", .text, "Its output, where the shell reports it"), .init("status", .integer, "How it ended, where the shell reports it")]),
            .init("resize", "Sets its size while no terminal shows it", .act, takes: [
                .init("cols", .integer, "Columns", required: true), .init("rows", .integer, "Rows", required: true),
            ]),
            .init("rename", "Gives it a name to use instead of its ID", .act, takes: [.init("name", .text, "None takes the name away")]),
            .init("report", "Shows what an agent in it does, as agents do themselves", .act, takes: [
                .init("phase", .text, "What it does now", required: true, options: ["working", "attention", "ready", "end"]),
                .init("tool", .text, "Which agent it is"),
            ]),
        ],
        events: [
            .init("command", "A command began or ended", gives: [.init("command", .text, "Which"), .init("status", .integer, "How it ended")]),
            .init("agent", "An agent does something else, or is gone", gives: [.init("tool", .text, "Which"), .init("phase", .text, "What it does now")]),
        ],
        streams: [.init("terminal", "What it prints and what is typed, with `attach`")])

    var contract: BlockContract { Self.contract }
    var agent: Cx.Agent? { activity.agent }
    var isShown: Bool { client != nil }
    func close() { kill() }
    func save(to server: Server) { if let s = changesToSave() { server.saved.save(s) } }

    var state: JSON {
        .object(some: [
            "name": label.map { .text($0) }, "title": title.map { .text($0) }, "folder": cwd.map { .text($0) },
            "running": .flag(running), "command": activity.command.map { .text($0) },
            "status": activity.exitCode.map { .integer(Int($0)) }, "agent": agent.map(Self.json),
            "size": .object(["cols": .integer(Int(size.cols)), "rows": .integer(Int(size.rows))]),
            "viewers": .integer(clients.count), "pid": .integer(Int(pid)),
        ])
    }
    static func json(_ a: Cx.Agent) -> JSON { .object(["tool": .text(a.tool), "phase": .text(a.phase.rawValue)]) }

    func call(_ method: String, _ args: JSON, for client: Client, _ answer: @escaping BlockAnswer) {
        func done(_ some: [String: JSON?] = [:]) { answer(.success(.object(some: some))) }
        func refuse(_ s: String) { answer(.failure(.init(s))) }
        switch method {
        case "read": done(["text": .text(args["lines"]?.integer.map(screen.visibleText) ?? screen.plainText)])
        case "wait": wait(args, client, answer)
        case "send":
            input(Data(((args["text"]?.text ?? "") + (args["enter"]?.flag == true ? "\r" : "")).utf8))
            done()
        case "keys":
            var all = ""
            for k in args["keys"]?.items ?? [] {
                guard let b = k.text.flatMap(TerminalKeys.bytes) else { return refuse("unknown key \(k.text ?? "")") }
                all += b
            }
            input(Data(all.utf8))
            done()
        case "run": run(args["command"]?.text ?? "", client, answer)
        case "resize":
            guard let c = args["cols"]?.integer.flatMap(UInt16.init(exactly:)), let r = args["rows"]?.integer.flatMap(UInt16.init(exactly:)),
                  c > 0, r > 0, c <= 2000, r <= 2000 else { return refuse("a size is from 1 to 2000") }
            guard resizeAlone(.init(cols: c, rows: r)) else { return refuse("its size is that of the terminals showing it") }
            done()
        case "rename":
            let name = args["name"]?.text?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let name, let other = sharesName?(name) { return refuse("\(other) has that name") }
            label = name?.isEmpty == false ? name : nil
            changed = true
            done()
        case "report":
            // It becomes part of an escape sequence; nothing in it may end one.
            let tool = (args["tool"]?.text ?? "generic").filter { $0.isLetter || $0.isNumber || $0 == "-" }
            let word = switch args["phase"]?.text { case "ready": "idle"; case "working": "prompt"; case "attention": "attention"; default: "end" }
            inject("\u{1b}]9;conterm-agent:\(tool):\(word):\u{07}")
            done()
        default: refuse("no such method: \(method)")
        }
    }

    private func wait(_ args: JSON, _ client: Client, _ answer: @escaping BlockAnswer) {
        let until = args["until"]?.text.flatMap(Cx.Until.init) ?? .idle, text = args["text"]?.text ?? ""
        var seen = -1
        client.later({ [self] in
            if let exitStatus {
                return until == .exit ? .success(.object(["status": .integer(Int(exitStatus))])) : .failure(.init("the pane ended"))
            }
            var status: JSON?, phase: JSON?
            switch until {
            case .exit: return nil
            case .idle:
                guard pendingCommand == nil, !running else { return nil }
                status = activity.exitCode.map { .integer(Int($0)) }
            case .agent:
                // One that has yet to report is still starting.
                guard pendingCommand == nil, !activity.agentWorking, activity.agent != nil || !running else { return nil }
                phase = activity.agent.map { .text($0.phase.rawValue) }
            case .text:
                guard outputs != seen else { return nil }
                seen = outputs
                guard screen.plainText.contains(text) else { return nil }
            }
            return .success(.object(some: ["status": status, "agent": phase]))
        }, answer)
    }

    /// Types a command and answers when it is done, with its output.
    private func run(_ command: String, _ client: Client, _ answer: @escaping BlockAnswer) {
        // A shell runs programs of its own while it starts; the command waits
        // for the first prompt.
        guard pendingCommand == nil, !running || isStarting else {
            return answer(.failure(.init("the pane is busy\(activity.command.map { ": \($0)" } ?? "")")))
        }
        let before = activity.finished
        captureNext()
        typeWhenReady(command)
        client.later({ [self] in
            guard exitStatus == nil else { return .failure(.init("the shell ended")) }
            guard pendingCommand == nil else { return nil }
            guard activity.reports else { return running ? nil : .success(.object([:])) }
            guard activity.finished > before else { return nil }
            return .success(.object(some: ["text": output.map { .text($0) }, "status": activity.exitCode.map { .integer(Int($0)) }]))
        }, answer)
    }
}
