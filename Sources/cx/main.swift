import CxCore
import CxSys
import Foundation

func fail(_ s: String, _ code: Int32 = 1) -> Never {
    // It can have the words of a page or of another machine in it.
    CxSocket.complain(Data("cx: \(s.withoutControls)\n".utf8))
    exit(code)
}

let usage = """
usage: cx [-S host] <command>

Look
  ls                              running panes, with what each is doing
  sessions                        sessions, open and detached
  read [pane] [--lines N]         a pane's screen and history as text
  commands [pane]                 what its shell ran, with how it ended
  output [pane] [--at NUMBER] [--lines N] [--colors]
                                  what one of those printed: the last that ended,
                                  or the one with that number
  events [--blocks] [--after JOURNAL:NUMBER]
                                  follow what happens, one JSON object a line;
                                  with --blocks for blocks of every type, and
                                  first what is new since an earlier line

Start
  new [name] [-- command]         a new session, detached
  tab [-s session] [-- command]   a new tab in a session
  split [pane] [--down] [-- command]
                                  split a pane: right, or down
                                  --on HOST, for a tab or split: it runs on that
                                  machine, in a session kept on this one
    each also takes --cwd DIR and -e NAME=VALUE

Drive
  run <pane> <command>            run a command, print its output, exit with
                                  its status, or 125 if the shell can't tell
                                  (--timeout S)
  send <pane> <text> [--enter]    type text
  key <pane> <key>...             press keys: enter tab esc space backspace
                                  up down left right ctrl-c ctrl-d ...
  wait <pane> [--idle | --agent | --exit | --text TEXT] [--timeout S]
                                  wait for the prompt (the default), for an
                                  agent to stop working, for the pane to end,
                                  or for text to appear. --exit ends with the
                                  shell's status, --status with the command's
  report working|attention|ready|end [pane] [--tool NAME]
                                  show a status on a pane, as agents do

Script
  do <file.lua> [argument]...     run a Lua script; its global `cx` does what
                                  the commands here do
  do -e <code>                    run a line of Lua
  do --action <name>              run an action from init.lua
  config check                    say what is wrong in init.lua, if anything
  plugin run <name or file.lua> [argument]...
                                  a plugin, which draws its own screen here;
                                  experimental
  plugin list                     yours and those that came with Conterm X
  plugin new <name>               start one of your own, in a folder here
  plugin look <address or name>   what it is and what it asks for, before you
                                  install or update it
  plugin install <address> [--ref TAG] [--path FOLDER] [--allow NEEDS]
                                  fetch one with git; asks before it may do
                                  more than draw
  plugin update [name]...         fetch what is new; asks if it needs more
  plugin remove <name>
  plugin show [name]              where it is from and what it may do

Files and editor
  files [folder or file]          the files block of this tab, or a new one beside
                                  this pane; it goes there, or selects the file
  files <method> [value]...       use it: list, selected, select, go, make, rename,
                                  take, trash, undo, edit, terminal, hidden
  edit [file[:LINE]]...           open in Neovim: in the one of this tab, or beside
                                  this pane. --wait until it is closed again, for
                                  programs that want an EDITOR
  nvim <method> [value]...        use it: open, lines, replace, selected, files,
                                  save, command, quit
    a new one goes where --down, --beside PANE, -s SESSION or --on HOST say;
    --new opens another. With a method, --on HOST uses the one there

Blocks
  <type> [value]...               open one of that type beside this pane, or go
                                  there in the one of this tab
  <type> <method> [value]...      use that one; block inspect <type> lists what it
                                  can do
  block types                     what can be opened: terminal, and your files
  block list                      all that are there, terminals too
  block inspect <type or block>   what it can do, what it tells, how it is now
  block open <type> [name=value]... [--cwd DIR] [--beside PANE [--down] | -s SESSION] [--on HOST]
                                  open one and print its ID; beside a pane or
                                  in a new tab it is shown there
  block call <block> <method> [name=value]... [--timeout S]
                                  use it; the values can also be a JSON object, or
                                  stand by themselves in their order
  block close <block>             end it
  block new <name>                write a file to begin a type of your own with
  block check <type or file> [name=value]...
                                  try one out, away from your sessions, and say
                                  where it doesn't keep to the block contract

Manage
  open <session>                  show a session in the app
  focus <pane>                    bring a pane to the front in the app
  attach <pane> [--existing]      attach this terminal (--retry keeps trying a
                                  host that can't be reached)
  rename <session> <name>         name a session
  undo [session]                  take back the last change to its layout, also
                                  the closing of a pane; redo makes it again
  timeline [session] [--lines N]  what happened in it, with a number for each
                                  layout it had
  branch [session] [--at N|10m]   another session that begins as it is, or as it
                                  was at a number or some time ago
  clone <session> --to HOST       have it on another machine too, as it is now;
                                  with -S HOST and no --to, here
  mirror <session> --to HOST      keep a copy on another machine up to date;
                                  --stop ends it, and --open there goes on with it
  mirror                          what is kept elsewhere, and what others keep here
  share <session> --with LOGIN [--type] [--for 2h]
                                  let somebody in your tailnet watch it, or
                                  type in it too
  share [--stop [session] [--with LOGIN] [--all]]
                                  what is shared, or no longer
  label <pane> [name]             name a pane, to use instead of its ID
  zoom <pane> [--off]             let a pane fill its tab
  resize <pane> left|right|up|down [percent]
                                  move the divider beside it
  swap <pane> <pane>              let two panes trade places
  move <pane> [<pane> [--down]]   put a pane beside another, or in a tab of its own
  layout <session>                its tabs and how each is split, as JSON
  kill <pane>                     end a pane's shell
  end <session>                   end a session and its shells

Machines
  cp [-r] FROM... TO              copy files; either side can be HOST:PATH.
                                  --wait: when the connection is lost, wait to be
                                  resumed and don't fail
  transfers                       files on their way to or from other machines
  transfers pause|resume|stop|remove [ID]
                                  hold one, go on, or give it up; clear takes all
                                  that are over off the list
  -S HOST forward [NAME:]PORT [--to PORT] [--open]
                                  use a port of that machine here
  -S HOST forward PORT --share [--to PORT]
                                  let that machine use a port of this one
  open [--on phone | mac] <page or file>
                                  open it where the user is looking, or there;
                                  for a phone that is away it waits
  link [pane | session]           a link to it, for your own devices; this pane
                                  if none is named. open follows one
  tailscale [status]              your machines, and whether they are open
  tailscale on [--allow WHO] | off
                                  let your other machines in over Tailscale
  tailscale inside-vpn [on | off] keep the Tailscale built in from going
                                  around a VPN
  tailscale qr                    a code that adds this machine to a phone
  tailscale login [--no-open] | logout
                                  sign in to Tailscale here, without its app
  pair [--host ADDRESS]...        let a phone in without Tailscale: shows a code
                                  for it, on the same network or at ADDRESS
  devices [remove NAME]           the paired ones
  server [status | start | stop [--force] | logs | install | uninstall]
                                  the server here; installed, it starts at login
  clients                         who is connected
  api <json>                      any request, as the server takes it
  mcp [--read-only]               these commands for apps that speak MCP, such as
                                  Claude Desktop; the app starts it
  -S HOST install [archive]       put Conterm X on a Linux machine, or a newer
                                  version; shells running there keep running
  skill [--install | --remove]    the guide for AI agents: print it, or add it
                                  to Claude Code and Codex, whose sessions here
                                  then start with a summary (--brief) of it and
                                  of your machines
  doctor [file]                   what is installed here and what answers, for a
                                  report: printed, or written to the file. It has
                                  no names, addresses or paths in it

A pane or session is its full ID or the start of it, four characters at
least; a session is also its name. A pane left out is the one cx runs in.
-S HOST does it on another machine that has Conterm X: a name your own ssh
knows, or ts://NAME for one on your tailnet.
cx help COMMAND, or cx COMMAND --help, prints only what is said of that one.
--json prints any answer as JSON; { "ok": true } from what only does something.
A wait that times out exits with 124.
"""

/// What `usage` says of one command: what is there under its name, or of that only
/// what begins with all of `words`, and the remarks on all of its section.
func usage(of words: [String]) -> String? {
    guard let name = words.first else { return nil }
    var found: [(entry: String, isExact: Bool, notes: String)] = []
    for section in usage.components(separatedBy: "\n\n") {
        var entries: [[Substring]] = [], notes: [Substring] = []
        for line in section.split(separator: "\n").dropFirst() {
            switch line.prefix { $0 == " " }.count {
            case 0: break
            case 2: entries.append([line])
            // An option of its own stands where the explanations do.
            case 4: notes.append(line)
            default: if notes.isEmpty { entries[entries.count - 1].append(line) } else { notes.append(line) }
            }
        }
        for e in entries {
            let its = e[0].split(separator: " ").drop { $0 == "-S" || $0 == "HOST" }.map(String.init)
            guard its.first == name else { continue }
            found.append((e.joined(separator: "\n"), its.starts(with: words), notes.joined(separator: "\n")))
        }
    }
    let exact = found.filter(\.isExact), all = exact.isEmpty ? found : exact
    guard let last = all.last else { return nil }
    return "usage: cx [-S host] <command>\n\n" + (all.map(\.entry) + (last.notes.isEmpty ? [] : [last.notes])).joined(separator: "\n")
}

/// `cx help COMMAND`.
func help(_ words: [String]) throws {
    // It has no line of its own.
    let words = words.first == "redo" ? ["undo"] : words
    if words.isEmpty { return print(usage) }
    if let text = usage(of: words) { return print(text) }
    // Not worth a server that isn't there.
    var r = Cx.Request(op: .block)
    r.block = .init(.types)
    guard try request(r).types?.contains(where: { $0.type == words[0] }) == true else { fail("unknown command \(words[0]); cx help lists them", 64) }
    print((usage(of: ["<type>"]) ?? "") + "\n\ncx block inspect \(words[0]) lists what it can do.")
}

func serverPath() -> String {
    if let p = ProcessInfo.processInfo.environment["CX_SERVER"], !p.isEmpty { return p }
    return CxTools.directory + "/cxd"
}

/// The machine named with `-S`, if any.
nonisolated(unsafe) var host: String?

/// Our server, started if it isn't running, or the one on `host`.
func connectOrStart() throws -> Int32 {
    if let host { return try CxRemote.connect(host) }
    return try CxSocket.connectOrStart(server: serverPath())
}

func connect() throws -> Int32? {
    if let host { return try CxRemote.connect(host) }
    return try CxSocket.connect()
}

func currentSize() -> Cx.Size {
    var c: UInt16 = 80, r: UInt16 = 24, x: UInt16 = 0, y: UInt16 = 0
    _ = cx_get_winsize(STDIN_FILENO, &c, &r, &x, &y)
    // A terminal nobody has sized yet reports zero.
    return Cx.Size(cols: c == 0 ? 80 : c, rows: r == 0 ? 24 : r, xpix: x, ypix: y)
}

func request(_ r: Cx.Request, timeout: Double? = 5) throws -> Cx.Reply {
    guard let fd = try connect() else { return Cx.Reply(ok: false, error: "no server is running") }
    defer { close(fd) }
    return try CxSocket.call(fd, r, timeoutMS: timeout.map { Int32(min($0 * 1000, 2e9)) } ?? -1)
}

/// The answer, or the refusal as an error.
func ask(_ r: Cx.Request, timeout: Double? = 5) throws -> Cx.Reply {
    let reply = try request(r, timeout: timeout)
    if !reply.ok { fail(reply.error ?? "refused") }
    return reply
}

func pick(_ arg: String, from ids: [String], _ what: String) -> String {
    if ids.contains(arg) { return arg }
    let hits = arg.count >= 4 ? ids.filter { $0.lowercased().hasPrefix(arg.lowercased()) } : []
    if hits.count > 1 { fail("\(arg) matches \(hits.count) \(what)s", 3) }
    guard let hit = hits.first else { fail("no such \(what): \(arg)", 2) }
    return hit
}

/// The ID of a pane, wherever it runs: from then on that machine is asked.
func resolve(_ arg: String) throws -> String {
    let (id, there) = try find(arg)
    if let there { host = there }
    return id
}

/// What to attach to. One that isn't there is opened under the ID given, which
/// is how the app starts its panes, so only a whole ID or no match stays as it is.
func paneToAttach(_ arg: String) throws -> String {
    guard UUID(uuidString: arg) == nil else { return arg }
    // A machine that can't be reached is told of, or waited for, by attaching.
    guard let all = (try? request(.init(op: .list)))?.panes else { return arg }
    let fits = arg.count >= 4 && all.contains { $0.id.lowercased().hasPrefix(arg.lowercased()) }
    return try fits || all.contains { $0.label == arg } ? resolve(arg) : arg
}

/// The ID of a pane to be arranged, which is up to the machine that keeps its
/// session.
func resolvePlace(_ arg: String) throws -> String { try find(arg).id }

private func find(_ arg: String) throws -> (id: String, machine: String?) {
    let all = try request(.init(op: .list)).panes ?? []
    if let p = all.first(where: { $0.label == arg }) { return (p.id, nil) }
    var ids = all.map(\.id)
    if !ids.contains(where: { $0.lowercased().hasPrefix(arg.lowercased()) }) {
        // Shown like a pane, a block of another type can be moved like one.
        var r = Cx.Request(op: .block)
        r.block = .init(.list)
        ids += (try? request(r).blocks)?.map(\.id) ?? []
        let far = try elsewhere()
        ids += far.keys
        let id = pick(arg, from: ids, "pane")
        return (id, far[id])
    }
    return (pick(arg, from: ids, "pane"), nil)
}

/// Without an argument, to the pane this runs in.
func link(to what: String?) throws -> String {
    let panes = try ask(.init(op: .list)).panes ?? []
    let name = try host ?? SessionLink.here(tailnet: ask(.init(op: .server), timeout: 8).server?.tailnet.name)
    if let what, let s = try sessionsNow().first(where: { $0.label == what || $0.id == what }) {
        return SessionLink(machine: name, session: s.id).text
    }
    let id = try what.map { w in panes.contains { $0.id.hasPrefix(w.uppercased()) } ? try resolve(w) : try resolveSession(w) } ?? here()
    guard let p = panes.first(where: { $0.id == id }) else { return SessionLink(machine: name, session: id).text }
    return SessionLink(machine: name, session: p.session ?? p.id, pane: p.id).text
}

/// Shows what a link names, here or on the machine `-S` gave.
func follow(_ l: SessionLink) throws {
    let there = try sessionsNow()
    guard there.contains(where: { $0.id == l.session }) else {
        fail(host == nil ? "that session is on \(l.machine); use cx -S with its host" : "that session is not on \(host ?? "")", 3)
    }
    // One that is gone still leaves the session to show.
    if let p = l.pane, try ask(.init(op: .list)).panes?.contains(where: { $0.id == p }) == true { try show(.focus, p) } else { try show(.show, l.session) }
}

private func sessionsNow() throws -> [Cx.SessionInfo] { try ask(.init(op: .sessions)).sessions ?? [] }

func resolveSession(_ arg: String) throws -> String {
    let all = try sessionsNow(), meant = Cx.SessionInfo.called(arg, in: all)
    if meant.count > 1 { fail("\(meant.count) sessions are named \(arg)", 3) }
    return meant.first?.id ?? pick(arg, from: all.map(\.id), "session")
}

/// A session, or the one that the given pane is in.
private func sessionToOpenIn(_ arg: String) throws -> String {
    let all = try sessionsNow()
    let fits = { (id: String) in arg.count >= 4 && id.lowercased().hasPrefix(arg.lowercased()) }
    if Cx.SessionInfo.called(arg, in: all).isEmpty, !all.contains(where: { fits($0.id) }) {
        let panes = try ask(.init(op: .list)).panes ?? []
        let inside = Set(panes.filter { $0.label == arg || fits($0.id) }.compactMap(\.session)
            + all.filter { $0.hosts?.keys.contains(where: fits) == true }.map(\.id))
        if inside.count == 1 { return inside.first! }
    }
    return try resolveSession(arg)
}

/// The pane this runs in.
func here() -> String {
    if let host { fail("name a pane on \(host)", 64) }
    guard let p = ProcessInfo.processInfo.environment["CX_PANE"], !p.isEmpty else {
        fail("not inside a pane; name one", 64)
    }
    return p
}

/// Arguments after the command: words, options, and what follows `--`.
struct Arguments {
    var words: [String] = []
    var flags: Set<String> = []
    var values: [String: [String]] = [:]
    var command: String?
    /// The words after `--`, as they are.
    var rest: [String] = []

    /// With `text`, the words from that one on are text: one that begins with a
    /// dash is taken as it is and not for an option nobody knows.
    static let valued: Set = ["--lines", "--at", "--cwd", "-e", "-s", "--timeout", "--text", "--tool", "--to", "--allow", "--label", "--host", "--after", "--beside", "--on", "--with", "--for", "--continue", "--most"]
    init(_ a: [String], flags allowed: Set<String>, text: Int? = nil) {
        var i = 0
        while i < a.count {
            let x = a[i]
            i += 1
            if x == "--" {
                rest = Array(a[i...])
                // One argument is a command line; several are its words.
                command = rest.count == 1 ? rest[0] : rest.map(Self.quoted).joined(separator: " ")
                break
            }
            if x.hasPrefix("-"), x.count > 1, allowed.contains(x) {
                if Self.valued.contains(x) {
                    guard i < a.count else { fail("\(x) needs a value", 64) }
                    values[x, default: []].append(a[i])
                    i += 1
                } else { flags.insert(x) }
            } else if x.hasPrefix("--") || x.hasPrefix("-") && x.count > 1 && words.count < text ?? .max {
                fail("unknown option \(x)" + (x == "-S" ? "; it comes before the command: cx -S HOST …" : ""), 64)
            } else { words.append(x) }
        }
    }
    func word(_ i: Int) -> String {
        guard words.count > i else { fail("missing argument; see cx help", 64) }
        return words[i]
    }
    func number(_ k: String) -> Double? {
        guard let v = values[k]?.last else { return nil }
        guard let n = Double(v), n >= 0, n.isFinite else { fail("\(k) needs a number", 64) }
        return n
    }
    static func quoted(_ s: String) -> String {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-+=./:,@%")
        if !s.isEmpty, s.unicodeScalars.allSatisfy(plain.contains) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

func printJSON<T: Encodable>(_ v: T) throws {
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    e.dateEncodingStrategy = .iso8601
    print(String(decoding: try e.encode(v), as: UTF8.self))
}

nonisolated(unsafe) var winchPipe: [Int32] = [-1, -1]

/// Tells the app how this pane stands with another machine.
func report(_ link: Cx.Link) { if host != nil, isPaneItself { tellApp(link.rawValue) } }
/// Why it can't be reached, for the app to say.
private func explain(_ error: any Error) {
    guard isShownByApp else { return }
    tellApp(Cx.because + String("\(error)".unicodeScalars.lazy.filter { !CharacterSet.controlCharacters.contains($0) }.map(Character.init).prefix(300)))
}
/// Not a command typed in a pane, whose shell is where it was.
private var isPaneItself: Bool {
    let env = ProcessInfo.processInfo.environment
    return env["CX_PANE"] == nil || env["CX_PANE"] != env["CONTERM_PANE_ID"]
}
private var isShownByApp: Bool { isPaneItself && isatty(STDOUT_FILENO) == 1 && ProcessInfo.processInfo.environment["CONTERM_PANE_ID"] != nil }
private func tellApp(_ word: String) {
    guard isatty(STDOUT_FILENO) == 1, ProcessInfo.processInfo.environment["CONTERM_PANE_ID"] != nil else { return }
    guard printed.isWhole else { return untold.append(word) }
    _ = CxSocket.writeAll(STDOUT_FILENO, Data("\u{1b}]2;\(word)\u{7}".utf8))
}
/// What the pane has printed here, and the words for the app that wait for the
/// end of a sequence in it. A picture is one of many pieces, and a connection that
/// is slow or quiet is so in the middle of one.
nonisolated(unsafe) private var printed = Flow()
nonisolated(unsafe) private var untold: [String] = []

/// Passes on what the pane prints. False when the terminal is gone.
private func show(_ output: Data) -> Bool {
    guard CxSocket.writeAll(STDOUT_FILENO, output) else { return false }
    printed.push(output)
    if printed.isWhole { tellRest() }
    return true
}
/// The rest of it never comes: what follows is drawn anew.
private func breakOff() {
    printed = Flow()
    tellRest()
}
private func tellRest() {
    let words = untold
    untold = []
    words.forEach(tellApp)
}

enum Pause { case over, slept, reached, keys([UInt8]) }
/// The time before another try to reach a machine. A key ends it, somebody else
/// who got through, and sleep: the network of before it isn't the one of now.
func pause(_ seconds: Double, _ beat: Beat, _ reached: Reached, _ rest: Rest? = nil) -> Pause {
    let until = Pulse.now + seconds
    var looked = Pulse.now
    while Pulse.now < until {
        var p = [STDIN_FILENO, beat.fd, reached.fd, rest?.fd ?? -1].map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
        _ = poll(&p, 4, Int32(max(0, until - Pulse.now) * 1000) + 1)
        if p[1].revents != 0 { beat.took() }
        if p[0].revents != 0 {
            var b = [UInt8](repeating: 0, count: 256)
            return .keys(Array(b[0..<max(0, read(STDIN_FILENO, &b, b.count))]))
        }
        if p[2].revents != 0 { reached.took(); return .reached }
        // Somebody looks at it again.
        if p[3].revents != 0, let rest { rest.took(); if !rest.isOut { return .reached } }
        if Beat.hasSlept(since: looked) { return .slept }
        looked = Pulse.now
    }
    return .over
}

/// The first connection of an attached terminal. With `retry` a machine that
/// can't be reached is waited for, and the reason stays on screen, or is said by
/// the app.
func connectToAttach(retry: Bool) -> Int32 {
    func say(_ s: String) { _ = CxSocket.writeAll(STDOUT_FILENO, Data(s.utf8)) }
    // What `login` wrote is of this computer. Only ssh has something to say here.
    if host != nil, isShownByApp { say("\u{1b}c") }
    report(.connecting)
    defer { report(.connected) }
    do { return try connectOrStart() } catch {
        guard let host, retry else { report(.lost); fail("\(error)", host == nil ? 1 : Cx.unreachableExit) }
        var saved = termios()
        tcgetattr(STDIN_FILENO, &saved)
        func wait(_ error: any Error) {
            guard isShownByApp else { return }
            // Any key tries again, not only return, and none is echoed.
            var keys = saved
            cfmakeraw(&keys)
            keys.c_oflag = saved.c_oflag
            keys.c_lflag |= tcflag_t(ISIG)
            tcsetattr(STDIN_FILENO, TCSANOW, &keys)
            say("\u{1b}[?25l")
            explain(error)
            report(.waiting)
        }
        if !isShownByApp { CxSocket.complain(Data("cx: \(error)\n[waiting for \(host); return to try now, ctrl-c to close]\n".utf8)) }
        wait(error)
        var failures = 1
        let beat = Beat(), reached = Reached(host)
        while true {
            var asked = false
            switch pause(Double(CxRemote.retryDelay(after: failures, to: host)), beat, reached) {
            case .over: break
            case .slept, .reached: failures = 0
            case .keys(let k): if k.isEmpty { exit(0) } else { asked = true }
            }
            // Only someone who is there can give ssh a password, and has to see it
            // asked for. The tailnet asks for none.
            let mayAsk = asked && CxRemote.tailnetName(host) == nil && isShownByApp
            if mayAsk {
                tcsetattr(STDIN_FILENO, TCSANOW, &saved)
                say("\u{1b}[?25h")
                report(.connecting)
            }
            let fd: Int32
            do { fd = try CxRemote.connect(host, unattended: !asked) } catch {
                failures += 1
                if mayAsk { wait(error) } else { explain(error) }
                continue
            }
            tcsetattr(STDIN_FILENO, TCSANOW, &saved)
            say("\u{1b}c")  // the replay expects an empty terminal
            // As in `again`: a key may be the answer to a question by now.
            if isShownByApp { tcflush(STDIN_FILENO, TCIFLUSH) }
            return fd
        }
    }
}

func attach(_ id: String, existingOnly: Bool, retry: Bool, cwd: String?) throws -> Never {
    guard isatty(STDIN_FILENO) == 1 else { fail("attach needs a terminal") }
    var fd = connectToAttach(retry: retry)
    // Before the size is read, so a resize in between is not missed.
    pipe(&winchPipe)
    for f in winchPipe { _ = fcntl(f, F_SETFL, O_NONBLOCK) }
    signal(SIGWINCH) { _ in var b: UInt8 = 0; write(winchPipe[1], &b, 1) }

    var saved = termios()
    tcgetattr(STDIN_FILENO, &saved)
    var raw = saved
    cfmakeraw(&raw)
    tcsetattr(STDIN_FILENO, TCSANOW, &raw)
    func leave(_ code: Int32, _ message: String? = nil) -> Never {
        breakOff()
        report(code == 0 ? .connected : .lost)
        tcsetattr(STDIN_FILENO, TCSANOW, &saved)
        if let message { fail(message, code) }
        exit(code)
    }

    let rest = ProcessInfo.processInfo.environment[Rest.variable].map(Rest.init)
    unsetenv(Rest.variable)
    var req = Cx.Request(op: .attach, id: id)
    req.size = currentSize()
    req.cwd = cwd ?? (host == nil ? FileManager.default.currentDirectoryPath : nil)
    req.env = host == nil ? CxTools.inheritedEnvironment() : CxTools.travellingEnvironment()
    req.existingOnly = existingOnly
    /// The question tells a server that this wants to hear from it even while
    /// it takes nothing, as a program does that reads slowly.
    func request() -> Data { ((try? Cx.frame(json: req)) ?? Data()) + (host == nil ? Data() : Pulse.question) }
    guard CxSocket.writeAll(fd, request()) else { leave(1, "server closed the connection") }
    CxSocket.unblock(fd)
    let beat = host == nil ? nil : Beat()
    var pulse = Pulse()
    /// What the server has not taken yet. Until then no more is read from the
    /// terminal, but what comes from the server is.
    var unsent = Data()
    func put(_ frame: Data) {
        unsent += frame
        CxSocket.writeSome(fd, &unsent)
    }

    /// The network went, or the Mac slept. The shell is still there, so keep
    /// trying until it is back or ctrl-c says to stop. `wasAway`: nobody was
    /// connected who would have been told of its end.
    func again(_ old: Int32, wasAway: Bool) -> Int32 {
        close(old)
        breakOff()
        func say(_ s: String) { _ = CxSocket.writeAll(STDOUT_FILENO, Data(s.utf8)) }
        // The app says it over the pane, and leaves what is on its screen as it was.
        if !isShownByApp { say("\u{1b}[0m\r\n[lost \(host!), reconnecting; ctrl-c to stop]") }
        report(.connecting)
        var failures = 0
        let reached = Reached(host!)
        while true {
            do {
                let new = try CxRemote.connect(host!, unattended: true, timeout: 5)
                // To attach would start another shell in its place.
                if wasAway {
                    let all: Cx.Reply
                    do { all = try CxSocket.call(new, .init(op: .list)) } catch { close(new); throw error }
                    if let panes = all.panes, !panes.contains(where: { $0.id == id }), all.saved?.contains(id) != true { leave(0) }
                }
                req.size = currentSize()
                if CxSocket.writeAll(new, request()) {
                    // Pressed to see whether anything still happens, a key may be
                    // the answer to a question by now.
                    tcflush(STDIN_FILENO, TCIFLUSH)
                    report(.connected)
                    return new
                }
                close(new)
            } catch { explain(error) }
            // Quick while it may be a blip; any key tries at once.
            failures += 1
            switch pause(failures <= 10 ? 2 : Double(CxRemote.retryDelay(after: failures - 10, to: host!)), beat!, reached, rest) {
            case .over: break
            case .slept, .reached: failures = 0
            case .keys(let k):
                if k.isEmpty { leave(0) }
                if k.contains(3) { leave(Cx.unreachableExit, "stopped; the shell is still running on \(host!)") }
            }
        }
    }

    /// The server crashed or made way for an update. The shell runs on, and
    /// the next server has it.
    func next(_ old: Int32) -> Int32 {
        close(old)
        breakOff()
        req.existingOnly = true
        for _ in 0..<5 {
            if let new = try? connectOrStart() {
                req.size = currentSize()
                if CxSocket.writeAll(new, request()) { return new }
                close(new)
            }
            usleep(200_000)
        }
        leave(1, "lost the server")
    }

    // The server holds the first picture back until it is whole. One from before
    // it did that sends it all in the first piece.
    var isDrawn = false, isHeld = false
    let hold = Data("\u{1b}[?2026h".utf8), release = Data("\u{1b}[?2026l".utf8)

    var parser = Cx.Parser()
    var buf = [UInt8](repeating: 0, count: 65536)
    var fds = [pollfd(fd: fd, events: Int16(POLLIN), revents: 0),
               pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0),
               pollfd(fd: winchPipe[0], events: Int16(POLLIN), revents: 0),
               pollfd(fd: beat?.fd ?? -1, events: Int16(POLLIN), revents: 0),
               pollfd(fd: rest?.fd ?? -1, events: Int16(POLLIN), revents: 0)]
    /// The server has answered that it is attached.
    var isIn = false
    /// Out of sight, as far as the server was told. Then it has no say in the
    /// pane's size and is sent nothing, and the connection is there for when it
    /// is back. `isParked`: the server can't do that, and would count it as one
    /// that looks; there is no connection until then.
    var isOut = false, isParked = false, looksAtRest = true
    /// What is on the terminal is from before, and the replay expects an empty
    /// one. Not emptied before that is here: it would be seen.
    var isStale = false
    func startOver(_ new: Int32) {
        (isIn, isOut, isParked, looksAtRest, isStale) = (false, false, false, true, true)
        fd = new
        CxSocket.unblock(fd)
        fds[0].fd = fd
        parser = Cx.Parser()
        pulse = Pulse()
        unsent = Data()
    }
    func park() {
        isParked = true
        shutdown(fd, Int32(SHUT_RDWR))
        fds[0].fd = -1
        unsent = Data()
    }
    func lost() { startOver(host == nil ? next(fd) : again(fd, wasAway: isParked)) }
    func lookAtRest() {
        looksAtRest = false
        guard let rest, rest.isOut != isOut else { return }
        isOut.toggle()
        guard !isParked else { return lost() }
        var r = Cx.Request(op: .rest)
        r.on = isOut
        r.size = currentSize()
        if let frame = try? Cx.frame(json: r) { put(frame) }
    }
    while true {
        if looksAtRest, isIn || isParked { lookAtRest() }
        fds[0].events = Int16(unsent.isEmpty ? POLLIN : POLLIN | POLLOUT)
        fds[1].fd = unsent.isEmpty ? STDIN_FILENO : -1
        if poll(&fds, 5, host == nil || isParked ? -1 : pulse.rest()) < 0 { if errno == EINTR { continue }; leave(1, "poll failed") }
        if fds[4].revents != 0 { rest?.took(); looksAtRest = true }
        if fds[3].revents != 0 { beat?.took() }
        if fds[2].revents != 0 {
            while read(winchPipe[0], &buf, buf.count) > 0 {}
            if !isParked { put(Cx.frame(.resize, currentSize().data)) }
        }
        if fds[1].revents != 0 {
            let n = read(STDIN_FILENO, &buf, buf.count)
            if n > 0 {
                // A connection that is gone is dealt with below, where it reads as ended.
                if !isParked { put(Cx.frame(.input, Data(buf[0..<n]))) }
                pulse.type()
            } else if n == 0 || (errno != EINTR && errno != EAGAIN) { leave(0) }  // the terminal went away: detach
        }
        if fds[0].revents & Int16(POLLOUT) != 0 { CxSocket.writeSome(fd, &unsent) }
        if fds[0].revents & ~Int16(POLLOUT) != 0 {
            let n = read(fd, &buf, buf.count)
            if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            if n <= 0 {
                lost()
                continue
            }
            if pulse.hear() { report(.connected) }
            parser.push(Data(buf[0..<n]))
            while let (kind, payload) = try parser.next() {
                switch kind {
                case .output:
                    if !show(isStale ? Data("\u{1b}c".utf8) + payload : payload) { leave(0) }
                    isStale = false
                    guard !isDrawn else { break }
                    isHeld = isHeld || payload.starts(with: hold)
                    if !isHeld || payload.range(of: release) != nil {
                        isDrawn = true
                        if isPaneItself { tellApp(Cx.drawn) }
                    }
                case .exit: leave(payload.withUnsafeBytes { Int32(littleEndian: $0.loadUnaligned(as: Int32.self)) })
                case .detach: leave(0, "attached elsewhere")
                case .json:
                    let r = try JSONDecoder().decode(Cx.Reply.self, from: payload)
                    // Of an older server. Nothing else that is sent here is new.
                    if isIn, r.error == "unreadable request" { if isOut { park() }; break }
                    isIn = true
                    if !r.ok, r.block != nil {
                        close(fd)
                        report(.connected)
                        tcsetattr(STDIN_FILENO, TCSANOW, &saved)
                        signal(SIGWINCH, SIG_DFL)
                        drawBlock(id)
                    }
                    if !r.ok { leave(2, r.error ?? "refused") }
                default: break
                }
            }
        }
        guard let host, !isParked else { continue }
        // What ssh can't get rid of it gives up on by itself. An older proxy
        // over there relays nothing for as long as that lasts.
        if !unsent.isEmpty, CxRemote.tailnetName(host) == nil {
            if pulse.hear() { report(.connected) }
            continue
        }
        // After all that had come was read: it may be what was waited for.
        switch pulse.look() {
        case .fine: break
        case .ask: put(Pulse.question)
        case .quiet: report(.quiet)
        case .gone:
            CxSocket.giveUp(fd)
            lost()
        }
    }
}

func status(_ p: Cx.PaneInfo) -> String {
    if let a = p.agent { return "\(a.tool) \(a.phase.rawValue)" }
    if p.running == true { return p.command.map { "running \($0)" } ?? "running" }
    return p.exitCode.map { $0 == 0 ? "idle" : "idle, last exit \($0)" } ?? "idle"
}

/// Asks for a new pane, starting the server if need be, and says which.
func start(_ op: Cx.Request.Op, _ a: Arguments, json: Bool, elsewhere: Elsewhere? = nil, _ fill: (inout Cx.Request) throws -> Void) throws {
    close(try connectOrStart())
    if let there = elsewhere {
        let r = try on(there.machine) {
            var r = try opening(.new, a)
            r.elsewhere = true
            return (reply: try ask(r, timeout: 15), cwd: r.cwd)
        }
        let session = try there.place(r.reply.pane ?? "", cwd: r.cwd, title: a.command)
        return try opened(r.reply.pane, session, json: json)
    }
    var r = try opening(op, a)
    try fill(&r)
    let reply = try ask(r)
    try opened(reply.pane, reply.session, json: json)
}

private func opened(_ pane: String?, _ session: String?, json: Bool) throws {
    if json { try printJSON(["pane": pane, "session": session]) } else { print(pane ?? "") }
}

private func opening(_ op: Cx.Request.Op, _ a: Arguments) throws -> Cx.Request {
    var r = Cx.Request(op: op)
    // A split starts where its neighbour is; the rest where cx was run.
    if let host {
        // A path there is not ours to check, nor is where we are of use.
        r.cwd = a.values["--cwd"]?.last
        guard r.cwd.map({ $0.hasPrefix("/") || $0.hasPrefix("~") }) ?? true else { fail("--cwd needs a full path on \(host)", 64) }
    } else {
    r.cwd = a.values["--cwd"]?.last.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        ?? (op == .split ? nil : FileManager.default.currentDirectoryPath)
    if let d = r.cwd {
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: d, isDirectory: &dir), dir.boolValue else { fail("no such folder: \(d)", 2) }
    }
    }
    r.env = host == nil ? CxTools.basicEnvironment(tools: (serverPath() as NSString).deletingLastPathComponent) : CxTools.travellingEnvironment()
    r.text = a.command
    for pair in a.values["-e"] ?? [] {
        guard let eq = pair.firstIndex(of: "="), eq != pair.startIndex else { fail("-e needs NAME=VALUE", 64) }
        r.set = (r.set ?? [:]).merging([String(pair[..<eq]): String(pair[pair.index(after: eq)...])]) { $1 }
    }
    return r
}

/// `open` and `focus`: the app acts on the server's word, and is started
/// when it isn't there to hear it.
func show(_ op: Cx.Request.Op, _ id: String) throws {
    var r = Cx.Request(op: op, id: id)
    if let there = host {
        // It is our own app that shows it.
        if op == .focus { r.sessionID = try ask(.init(op: .list)).panes?.first { $0.id == id }?.session }
        r.host = there
        host = nil
        close(try connectOrStart())
    }
    if try ask(r).text != nil { return }
    let app = URL(fileURLWithPath: serverPath()).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard app.pathExtension == "app" else {
        fail(CxTools.isMac ? "the app is not running" : "no app is showing this machine; on your Mac, use cx -S with this host")
    }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    // A copy with a state home of its own is another app to the user.
    let own = ProcessInfo.processInfo.environment["CONTERM_STATE_HOME"].map { ["-n", "--env", "CONTERM_STATE_HOME=\($0)"] }
    p.arguments = (own ?? []) + [app.path]
    try p.run()
    p.waitUntilExit()
    if p.terminationStatus != 0 { fail("cannot open \(app.path)") }
    guard r.host != nil else { return }
    // Nothing here records that one, so say it again once the app listens.
    for _ in 0..<50 {
        usleep(200_000)
        if try ask(r).text != nil { return }
    }
    fail("the app did not answer")
}

func events(_ a: Arguments) throws -> Never {
    guard let fd = try connect() else { fail("no server is running") }
    var r = Cx.Request(op: .watch)
    r.blocks = a.flags.contains("--blocks")
    if let after = a.values["--after"]?.last {
        let parts = after.split(separator: ":")
        guard parts.count == 2, let n = UInt64(parts[1]) else { fail("--after needs JOURNAL:NUMBER, as the first line gives them", 64) }
        r.journal = String(parts[0]); r.after = n
    }
    guard CxSocket.writeAll(fd, try Cx.frame(json: r)) else { fail("server closed the connection") }
    setvbuf(stdout, nil, _IOLBF, 0)
    var parser = Cx.Parser()
    var buf = [UInt8](repeating: 0, count: 65536)
    while true {
        let n = read(fd, &buf, buf.count)
        if n < 0 && errno == EINTR { continue }
        guard n > 0 else { exit(0) }
        parser.push(Data(buf[0..<n]))
        while let (kind, payload) = try parser.next() {
            if kind == .event { print(String(decoding: payload, as: UTF8.self)) }
            // Without these options the output is as it always was.
            else if kind == .json, r.blocks == true || r.after != nil {
                let all = try JSONDecoder().decode(JSON.self, from: payload)
                let first = JSON.object(all.fields.filter { ["journal", "number", "missed", "error"].contains($0.key) })
                print(String(decoding: try JSONEncoder().encode(first), as: UTF8.self))
            }
        }
    }
}

cx_unblock_signals()
signal(SIGPIPE, SIG_IGN)
var args = Array(CommandLine.arguments.dropFirst())
if args.first == "-S" {
    guard args.count > 1 else { fail("-S needs a host", 64) }
    guard CxRemote.isValid(args[1]) else { fail("not a host: \(args[1])", 64) }
    host = args[1]
    args.removeFirst(2)
}
var verb = args.isEmpty ? "help" : args.removeFirst()
// Only before `--`: after it the word belongs to the command.
var ownEnd = args.firstIndex(of: "--") ?? args.count
// A script and a plugin have options of their own.
if args.first == "-h" || args[..<(verb == "do" || verb == "plugin" && args.first == "run" ? min(1, ownEnd) : ownEnd)].contains("--help") {
    args = [verb] + args.prefix { !$0.hasPrefix("-") }
    verb = "help"
    ownEnd = args.count
}
let json = args[..<ownEnd].contains("--json")
if json { args = args[..<ownEnd].filter { $0 != "--json" } + args[ownEnd...] }
func parse(_ flags: Set<String> = [], text: Int? = nil) -> Arguments { Arguments(args, flags: flags, text: text) }
func done(_ r: Cx.Reply) throws { if json { try printJSON(r) } }
/// For a command that only does something: a line for who reads it, or none.
func finished(_ line: String? = nil) throws { if json { try printJSON(Cx.Reply(ok: true)) } else if let line { print(line) } }
if json, ["attach", "proxy", "mcp", "forward", "pair", "help"].contains(verb) { fail("\(verb) has no --json", 64) }

do {
    switch verb {
    case "attach":
        let a = parse(["--existing", "--retry", "--cwd"])
        let existing = a.flags.contains("--existing")
        try attach(existing ? resolve(a.word(0)) : paneToAttach(a.word(0)), existingOnly: existing, retry: a.flags.contains("--retry"), cwd: a.values["--cwd"]?.last)
    case "proxy": try CxRemote.proxy(server: serverPath())
    case "ls":
        _ = parse()
        let panes = try request(.init(op: .list)).panes ?? []
        if json { try printJSON(panes); break }
        for p in panes {
            print("\(p.id)\(p.label.map { "  \($0)" } ?? "")\(p.type.map { "  \($0)" } ?? "")  \(p.attached ? "attached" : "detached")  \(p.size.cols)x\(p.size.rows)  pid \(p.pid)  [\(status(p))]  \(p.title ?? p.cwd ?? "")")
        }
    case "sessions":
        _ = parse()
        // Nothing running is an answer, not a failure.
        let r = try request(.init(op: .sessions))
        let all = r.sessions ?? []
        if json { try printJSON(all); break }
        for s in all {
            print("\(s.id)  \(s.open ? "open" : "detached")  tabs \(s.tabs)  running \(s.live ?? 0)/\(s.panes.count)  \(s.number.map { "#\($0) " } ?? "")\(s.name)")
        }
    case "events": try events(parse(["--blocks", "--after"]))
    case "block" where args.first == "host":
        guard args.count == 3 else { fail("block host is for the server", 64) }
        BlockPipe.host(args[1], folder: args[2])
    case "block" where args == ["work"]: PluginScreen.workOnFiles()
    case "block": try blockCommand(parse(["--cwd", "--timeout", "--beside", "--down", "-s", "--on"]), json: json)
    case "read":
        let a = parse(["--lines"])
        var r = try ask(.init(op: .read, id: a.words.isEmpty ? here() : resolve(a.word(0))))
        if let n = a.number("--lines") {
            var lines = (r.text ?? "").components(separatedBy: "\n")
            while lines.last?.isEmpty == true { lines.removeLast() }
            r.text = lines.suffix(Int(min(n, 1e9))).joined(separator: "\n")
        }
        if json { try printJSON(r) } else { print(r.text ?? "") }
    case "commands": try commandsCommand(parse([]))
    case "output": try outputCommand(parse(["--at", "--lines", "--colors"]))
    case "new":
        let a = parse(["--cwd", "-e"])
        let name = a.words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        try start(.new, a, json: json) { $0.label = name.isEmpty ? nil : name }
    case "tab":
        let a = parse(["--cwd", "-e", "-s", "--on"])
        let session = try a.values["-s"]?.last.map(sessionToOpenIn) ?? {
            let me = here()
            guard let s = try ask(.init(op: .list)).panes?.first(where: { $0.id == me })?.session else {
                fail("this pane is in no session; use -s")
            }
            return s
        }()
        try start(.tab, a, json: json, elsewhere: .init(a, beside: nil, session: session)) { $0.sessionID = session }
    case "split":
        let a = parse(["--cwd", "-e", "--down", "--right", "--on"])
        let beside = a.words.isEmpty ? here() : try resolvePlace(a.word(0))
        try start(.split, a, json: json, elsewhere: .init(a, beside: beside)) {
            $0.id = beside
            $0.axis = a.flags.contains("--down") ? .vertical : .horizontal
        }
    case "run":
        let a = parse(["--timeout"], text: 1)
        var r = Cx.Request(op: .run, id: try resolve(a.word(0)))
        guard let c = a.command ?? (a.words.count > 1 ? a.words.dropFirst().joined(separator: " ") : nil) else { fail("run needs a command", 64) }
        r.text = c
        let reply = try ask(r, timeout: a.number("--timeout"))
        if json { try printJSON(reply) } else if let t = reply.text, !t.isEmpty { print(t) }
        // Not 0: whoever asked would take it for success.
        guard let code = reply.exitCode else {
            fail("the command has ended, but this shell doesn't report output or status; zsh, fish and bash 4 or later do", 125)
        }
        exit(code)
    case "send":
        let a = parse(["--enter"], text: 1)
        var r = Cx.Request(op: .send, id: try resolve(a.word(0)))
        r.text = (a.command ?? a.word(1)) + (a.flags.contains("--enter") ? "\r" : "")
        try done(ask(r))
    case "key":
        let a = parse()
        var r = Cx.Request(op: .send, id: try resolve(a.word(0)))
        _ = a.word(1)
        r.text = a.words.dropFirst().map { k in TerminalKeys.bytes(k) ?? { fail("unknown key \(k)", 64) }() }.joined()
        try done(ask(r))
    case "wait":
        let a = parse(["--idle", "--agent", "--exit", "--text", "--timeout", "--status"])
        // One that has ended is known by its full ID for a while. Any other is
        // looked for on the machines its session has panes on.
        if a.flags.contains("--exit"), UUID(uuidString: a.word(0)) != nil,
           try request(.init(op: .list)).panes?.contains(where: { $0.id == a.word(0) }) != true {
            var r = Cx.Request(op: .wait, id: a.word(0))
            r.until = .exit
            if let code = try request(r).exitCode { exit(code) }
        }
        var r = Cx.Request(op: .wait, id: try resolve(a.word(0)))
        r.text = a.values["--text"]?.last
        r.until = r.text != nil ? .text : a.flags.contains("--agent") ? .agent : a.flags.contains("--exit") ? .exit : .idle
        let reply = try ask(r, timeout: a.number("--timeout"))
        if json { try printJSON(reply) } else if r.until == .agent { print(reply.text ?? "ended") }
        if r.until == .exit || a.flags.contains("--status") { exit(reply.exitCode ?? 0) }
    case "report":
        let a = parse(["--tool"])
        var r = Cx.Request(op: .report, id: a.words.count > 1 ? try resolve(a.word(1)) : here())
        if a.word(0) != "end" {
            guard let phase = Cx.Agent.Phase(rawValue: a.word(0)) else { fail("report working, attention, ready or end", 64) }
            r.agent = .init(tool: a.values["--tool"]?.last ?? "generic", phase: phase)
        } else { r.agent = nil }
        try done(ask(r))
    case "open":
        let a = parse(["--on"]), what = a.word(0), target = a.values["--on"]?.last
        if let target {
            guard ["phone", "mac"].contains(target) else { fail("--on phone or --on mac", 64) }
            guard host == nil, SessionLink(what) == nil, isPageOrFile(what) else { fail("--on is for a page or a file", 64) }
        }
        if let l = SessionLink(what) { try follow(l); try finished() }
        else if host == nil, isPageOrFile(what) { try browse(what, on: target) }
        else { try show(.show, resolveSession(what)); try finished() }
    case "link":
        let a = parse()
        let link = try link(to: a.words.first)
        if json { try printJSON(["link": link]) } else { print(link) }
    case "label":
        let a = parse(text: 1)
        var r = Cx.Request(op: .label, id: try resolve(a.word(0)))
        r.label = a.words.dropFirst().joined(separator: " ")
        try done(ask(r))
    case "zoom", "resize", "swap", "move":
        let a = parse(["--off", "--down"])
        var r = Cx.Request(op: .act, id: try resolvePlace(a.word(0)))
        switch verb {
        case "zoom": r.text = a.flags.contains("--off") ? "unzoom" : "zoom"
        case "swap": r.text = "swap " + (try resolvePlace(a.word(1)))
        case "move": r.text = "move" + (a.words.count > 1 ? " " + (try resolvePlace(a.word(1))) : "") + (a.flags.contains("--down") ? " down" : "")
        default:
            guard ["left", "right", "up", "down"].contains(a.word(1)) else { fail("say which way: left, right, up or down", 64) }
            guard let n = Double(a.words.count > 2 ? a.words[2] : "10"), n > 0, n < 100 else { fail("not a percentage: \(a.words[2])", 64) }
            r.text = "resize \(a.word(1)) \(n)"
        }
        guard try ask(r).text != nil else { fail("no app is showing this machine") }
        try finished()
    case "cp": try copy(parse(["-r", "--progress", "--wait", "--keep", "--hidden", "--continue", "--most"]))
    case "transfers": try transfersCommand(parse())
    case "forward": try forward(parse(["--to", "--share", "--open", "--pages"]))
    case "server": try serverCommand(parse(["--force", "--lines"]))
    case "pair": try pairCommand(parse(["--host"]))
    case "devices": try devicesCommand(parse())
    case "tailscale": try tailscaleCommand(parse(["--allow", "--no-open"]))
    case "clients": _ = parse(); try clientsCommand()
    case "api": try apiCommand(parse())
    case "mcp":
        let a = parse(["--read-only"])
        guard host == nil else { fail("each tool names its machine; start cx mcp without -S", 64) }
        if let no = Policy.current.refusal(.mcp) { fail(no) }
        MCP(readOnly: a.flags.contains("--read-only")).serve()
    case "focus":
        try show(.focus, resolvePlace(parse().word(0)))
        try finished()
    case "rename":
        let a = parse(text: 1)
        _ = a.word(1)
        var r = Cx.Request(op: .rename, id: try resolveSession(a.word(0)))
        r.label = a.words.dropFirst().joined(separator: " ")
        try done(ask(r))
    case "layout":
        let id = try resolveSession(parse().word(0))
        guard let s = try ask(.init(op: .session, id: id)).sessions?.first, let all = s.layout.flatMap(Arrangement.init) else { fail("cannot read the layout of \(id)") }
        try printJSON(all.outline)
    case "clone": try cloneCommand(parse(["--to"]))
    case "mirror": try mirrorCommand(parse(["--to", "--stop", "--open", "--remove", "--run"]))
    case "timeline": try timelineCommand(parse(["--lines"]))
    case "undo": try undoCommand(parse(), again: false)
    case "redo": try undoCommand(parse(), again: true)
    case "branch": try branchCommand(parse(["--at"]))
    case "share": try shareCommand(parse(["--with", "--for", "--type", "--stop", "--all"]))
    case "kill": try kill(parse().word(0))
    case "end": try end(parse().word(0))
    case "skill":
        let a = parse(["--install", "--remove", "--brief", "--check", "--subagent"])
        // For the hook that install adds: reads the call, answers only to refuse.
        if a.flags.contains("--check") {
            if let no = CxSkill.refusal(of: FileHandle.standardInput.readDataToEndOfFile()) { print(no) }
            break
        }
        if a.flags.contains("--install") || a.flags.contains("--remove") {
            // A test copy's shells have the home of that copy.
            let home = ProcessInfo.processInfo.environment["CONTERM_USER_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? NSHomeDirectory()
            let isNew = a.flags.contains("--install"), all = isNew ? try CxSkill.install(home: home) : CxSkill.remove(home: home)
            if json { try printJSON(all) } else { for p in all { print("\(isNew ? "installed" : "removed") \(p)") } }
        } else {
            // JSON by itself, as the hook for it wants.
            if a.flags.contains("--subagent") { print(CxSkill.helperAnswer(surroundings())); break }
            let text = a.flags.contains("--brief") ? CxSkill.brief + surroundings().text : CxSkill.text
            if json { try printJSON(["text": text]) } else { print(text, terminator: "") }
        }
    case "install":
        let a = parse()
        guard let there = host else { fail("install needs a machine: cx -S HOST install", 64) }
        let said = try CxInstall.install(on: there, archive: a.words.first)
        if json { try printJSON(["text": said]) } else { print(said) }
    // Not `args`: options of a script are the script's.
    case "do": luaDo(Array(CommandLine.arguments.drop { $0 != "do" }.dropFirst()))
    case "config": try luaConfig(parse().word(0))
    case "plugin": try plugin(Array(CommandLine.arguments.drop { $0 != "plugin" }.dropFirst()))
    case "help", "-h", "--help": try help(args)
    case "doctor": try doctor(parse())
    case "--version":
        guard host == nil else { fail("cx -S HOST server says which version runs there", 64) }
        if json { try printJSON(["version": Cx.version]) } else { print("cx \(Cx.version)") }
    case "edit": try typeCommand("nvim", parse(typeOptions, text: 1), files: true, json: json)
    default:
        let on = args.firstIndex(of: "--on").flatMap { args.dropFirst($0 + 1).first }
        // The name that `browser` had, unless a file of the user has it.
        let type = try verb == "preview" && !isType(verb, on: on) ? "browser" : verb
        guard try isType(type, on: on) else { fail("unknown command \(verb)\n\(usage)", 64) }
        try typeCommand(type, parse(typeOptions, text: 1), json: json)
    }
} catch let e as CxSocket.TimedOut { fail(e.description, 124) } catch { fail("\(error)") }
