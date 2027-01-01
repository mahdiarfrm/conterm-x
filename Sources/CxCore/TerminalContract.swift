/// What a terminal can be asked and tells. It is a type of its own, and the part
/// that every type with a program on a screen has in common.
extension BlockContract {
    public static let terminalStream = Stream("terminal", "What it prints and what is typed, with `attach`")

    public static let terminal = BlockContract(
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
                  takes: [.init("lines", .integer, "Only the screen, and at most so many lines from its end"),
                          .init("colors", .flag, "With `lines`: with the sequences that colour it"),
                          .init("as_is", .flag, "Leaves a program that an app draws itself in peace; what it last drew here may be old")],
                  gives: [.init("text", .text, "What it shows", required: true)]),
            .init("commands", "The commands its shell reported, the oldest first. Not those that open another shell, agents, or programs that left nothing on the screen they had to themselves", .look,
                  gives: [.init("commands", .list, "Of each its number, the command, its folder, when it began in seconds since 1970, how many seconds it took, whether it is running, and its status", required: true)]),
            .init("output", "What a command printed, as it reads on the screen. Nothing if none has ended", .look,
                  takes: [.init("number", .integer, "Which, by its number in commands; the last one that ended, unless given"),
                          .init("lines", .integer, "At most so many lines from its end"),
                          .init("colors", .flag, "With the sequences that colour it")],
                  gives: [.init("text", .text, "Its output"), .init("cut", .flag, "The beginning has left the history"),
                          .init("number", .integer, "Which command it was"), .init("command", .text, "The line"),
                          .init("folder", .text, "Where it ran"), .init("began", .number, "When, in seconds since 1970"),
                          .init("seconds", .number, "How long it took, or has taken so far"),
                          .init("running", .flag, "Whether it still runs"), .init("status", .integer, "How it ended")]),
            .init("wait", "Waits until something happens", .look, takes: [
                .init("until", .text, "The prompt is back (idle, unless given), an agent stops working, the shell ends, or text appears",
                      options: ["idle", "agent", "exit", "text"]),
                .init("text", .text, "What is to appear, with until text"),
            ], gives: [.init("status", .integer, "How the command or the shell ended"), .init("agent", .text, "What the agent's phase is now")]),
            .init("send", "Types text, as the keyboard would", .act, takes: [
                .init("text", .text, "What to type", required: true), .init("enter", .flag, "Press Return after it"),
            ]),
            .init("say", "Gives the agent in it a message, and sends it. Refused where that could be taken for something else: with no agent there, or one that has asked something", .act, takes: [
                .init("text", .text, "The message", required: true),
                .init("gently", .flag, "Refused too while something is typed there that wasn't sent, which it would become a part of"),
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
            .init("command", "A command began or ended", gives: [
                .init("command", .text, "Which"), .init("status", .integer, "How it ended"),
                .init("number", .integer, "Its number in commands, if it is there"), .init("seconds", .number, "How long it took"),
            ]),
            .init("agent", "An agent does something else, or is gone", gives: [.init("tool", .text, "Which"), .init("phase", .text, "What it does now")]),
        ],
        streams: [terminalStream])

    /// Whether it has a screen that `attach` shows and types into.
    public var isAttachable: Bool { streams.contains { $0.name == Self.terminalStream.name } }

    /// Told of a type that decides itself what follows; a plain terminal is gone
    /// with its shell.
    public static let ended = Event("ended", "The program in it ended", gives: [Field("status", .integer, "How it ended", required: true)])

    /// With what comes with the terminal, for a type that says only what it adds.
    /// Its own methods go before the terminal's of the same name.
    public var completed: BlockContract {
        guard isAttachable, type != Self.terminal.type else { return self }
        var c = self
        c.state += Self.terminal.state
        c.methods += Self.terminal.methods.filter { m in !methods.contains { $0.name == m.name } }
        c.events += Self.terminal.events + [Self.ended]
        return c
    }

    /// What its file names that the terminal has already.
    var clash: String? {
        guard isAttachable, type != Self.terminal.type else { return nil }
        if let f = state.first(where: { f in Self.terminal.state.contains { $0.name == f.name } }) { return "the terminal has the state “\(f.name)” already" }
        if let e = events.first(where: { e in (Self.terminal.events + [Self.ended]).contains { $0.name == e.name } }) { return "the terminal has the event “\(e.name)” already" }
        return nil
    }
}
