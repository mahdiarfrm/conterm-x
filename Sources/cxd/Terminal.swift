import CxCore
import Foundation

/// The terminal as a type of block: a pane that is there for its own sake, and
/// what can be done with it.
extension Pane: BuiltInBlock {
    static let contract = BlockContract.terminal

    var contract: BlockContract { Self.contract }
    var terminal: Pane? { self }
    /// All that is on its screen, and before it.
    var savesChanges: Bool { false }
    var untitled: String { "Shell" }
    var listedType: String? { nil }
    static func open(_ args: JSON, folder: String?, in spot: Server.Spot?, on server: Server) throws -> any Block {
        var r = Cx.Request(op: .new)
        r.cwd = folder; r.text = args["command"]?.text; r.label = args["name"]?.text
        r.axis = spot?.axis
        // Opened by itself it is shown in a session of its own.
        return try server.start(r, in: spot.map(\.session) ?? UUID().uuidString, beside: spot?.beside)
    }
    func close() { kill() }
    func save(to server: Server) { if let s = changesToSave() { server.store.save(s) } }

    var state: JSON {
        .object(some: [
            "name": label.map { .text($0) }, "title": title.map { .text($0) }, "folder": cwd.map { .text($0) },
            "running": .flag(running), "command": activity.command.map { .text($0) },
            "status": activity.exitCode.map { .integer(Int($0)) }, "agent": activity.agent.map(Self.json),
            "size": .object(["cols": .integer(Int(size.cols)), "rows": .integer(Int(size.rows))]),
            "viewers": .integer(viewers.count), "pid": .integer(max(0, Int(pid))),
        ])
    }
    static func json(_ r: Cx.Ran) -> JSON {
        .object(some: ["number": .integer(Int(clamping: r.number)), "command": r.command.map { .text($0) }, "folder": r.folder.map { .text($0) },
                       "began": .number(r.began), "seconds": .number(r.seconds), "running": .flag(r.running), "status": r.status.map { .integer(Int($0)) }])
    }
    static func json(_ a: Cx.Agent) -> JSON { .object(["tool": .text(a.tool), "phase": .text(a.phase.rawValue)]) }

    func call(_ method: String, _ args: JSON, for client: Client, _ answer: @escaping BlockAnswer) {
        func done(_ some: [String: JSON?] = [:]) { answer(.success(.object(some: some))) }
        func refuse(_ s: String) { answer(.failure(.init(s))) }
        if pid <= 0, ["send", "say", "keys", "run", "report"].contains(method) { return refuse("its program has ended") }
        switch method {
        case "read":
            let isColored = args["colors"]?.flag == true
            // Nor does a guest disturb what the user sees.
            let sees = args["as_is"]?.flag == true || client.guest != nil ? { $0() } : look
            sees { [self] in
                done(["text": .text(args["lines"]?.integer.map { isColored ? screen.coloredText(last: $0) : screen.visibleText(last: $0) } ?? screen.plainText)])
            }
        case "commands": done(["commands": .list(commands.list.map(Self.json))])
        case "output":
            let number = args["number"]?.integer
            guard let ran = commands.list.last(where: { c in number.map { c.number == UInt64(exactly: $0) } ?? !c.running }) else {
                return number.map { refuse("command \($0) isn't there, or no longer") } ?? done()
            }
            guard let out = commands.output(of: ran.number, lines: args["lines"]?.integer, colors: args["colors"]?.flag == true) else { return refuse("command \(ran.number) shows a screen of its own now") }
            guard case .object(var all) = Self.json(ran) else { return }
            // As of `cx run`, without the line break it ends with.
            all["text"] = .text(String(out.text.reversed().drop { $0.isNewline }.reversed()))
            all["cut"] = out.isCut ? .flag(true) : nil
            done(all)
        case "wait": wait(args, client, answer)
        case "send":
            input(Data(((args["text"]?.text ?? "") + (args["enter"]?.flag == true ? "\r" : "")).utf8))
            done()
        case "say":
            // Nothing in it may end the paste, and be typed.
            let text = String(String.UnicodeScalarView((args["text"]?.text ?? "").unicodeScalars.filter {
                $0 == "\n" || $0 == "\t" || $0.properties.generalCategory != .control
            })).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return refuse("there is nothing to say") }
            if let why = whyNotTold { return refuse(why) }
            if args["gently"]?.flag == true, !prompted.isEmpty { return refuse("something is typed there that wasn't sent") }
            input(Data("\u{1b}[200~\(text)\u{1b}[201~".utf8))
            // With the paste, Return would be a part of it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [self] in
                if let why = whyNotTold { return refuse(why) }
                input(Data("\r".utf8))
                done()
            }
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

    /// Why no agent can be told something here. A shell would run it, and a
    /// question would be answered with it.
    private var whyNotTold: String? {
        guard let agent = activity.agent, isAgentInFront else { return "no agent runs in it" }
        return agent.phase == .attention ? "\(agent.tool) has asked something, and would take this for the answer" : nil
    }

    private func wait(_ args: JSON, _ client: Client, _ answer: @escaping BlockAnswer) {
        let until = args["until"]?.text.flatMap(Cx.Until.init) ?? .idle, text = args["text"]?.text ?? ""
        var seen = -1
        // Another program may run by the time this is looked at again.
        let before = exitStatus == nil ? endings : -1
        client.later({ [self] in
            if endings != before {
                return until == .exit ? .success(.object(["status": .integer(Int(lastStatus))])) : .failure(.init("the pane ended"))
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
                if client.guest == nil { look {} }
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
        capture.next()
        typeWhenReady(command)
        client.later({ [self] in
            guard exitStatus == nil else { return .failure(.init("the shell ended")) }
            guard pendingCommand == nil else { return nil }
            guard activity.reports else { return running ? nil : .success(.object([:])) }
            guard activity.finished > before else { return nil }
            return .success(.object(some: ["text": capture.output.map { .text($0) }, "status": activity.exitCode.map { .integer(Int($0)) }]))
        }, answer)
    }
}
