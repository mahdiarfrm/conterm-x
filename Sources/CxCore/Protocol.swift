import Foundation

/// The wire format between `cxd` and everything that talks to it.
///
/// Every message is one frame: a kind byte, a little-endian UInt32 length,
/// then the payload. Control is JSON; terminal data is raw bytes, so output
/// is never re-encoded on its way to the screen.
public enum Cx {
    /// How `cx attach` stands with another machine. It sets this as the title,
    /// for the app that shows its terminal; any other terminal would show it
    /// to the user, so it is sent only from a pane of the app's.
    public enum Link: String, Sendable {
        case connecting = "cx:connecting", connected = "cx:connected", lost = "cx:lost"
        /// Connected, but it no longer answers.
        case quiet = "cx:quiet"
        /// It couldn't be reached at first, and is tried again and again.
        case waiting = "cx:waiting"
    }
    /// In the same way, before the reason that a machine can't be reached.
    public static let because = "cx:because "
    /// And: the terminal has all of what was on the pane's screen.
    public static let drawn = "cx:drawn"

    /// Bumped only for changes an older peer would misread. New optional
    /// JSON fields do not count: the server outlives app updates, so an old
    /// server and a new client is the normal case, not an edge case.
    /// How `cx -S host attach` exits when the host can't be reached.
    public static let unreachableExit: Int32 = 253
    public static let protocolVersion = 1
    public static let maxFrame = 64 << 20

    public enum Kind: UInt8 {
        case json = 0x4A    // J: request, reply
        case output = 0x4F  // O: server -> client, terminal output
        case input = 0x49   // I: client -> server, keyboard
        case resize = 0x52  // R: client -> server, four UInt16s
        case exit = 0x58    // X: server -> client, Int32 status
        case detach = 0x44  // D: server -> client, another client took over
        case event = 0x45   // E: server -> client, after `watch`
        case viewers = 0x56 // V: server -> client of a program's stream, Int32: how many look at its terminal
        case typed = 0x54   // T: client of a program's stream -> server: some of what it sends was typed by the user
    }

    public struct Size: Codable, Equatable, Sendable {
        public var cols, rows, xpix, ypix: UInt16
        public init(cols: UInt16, rows: UInt16, xpix: UInt16 = 0, ypix: UInt16 = 0) {
            // A zero-sized grid is what a view reports before layout.
            self.cols = max(cols, 1); self.rows = max(rows, 1)
            self.xpix = xpix; self.ypix = ypix
        }
        public var data: Data {
            var d = Data(capacity: 8)
            for v in [cols, rows, xpix, ypix] { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
            return d
        }
        public init?(data: Data) {
            guard data.count == 8 else { return nil }
            let b = [UInt8](data)
            func at(_ i: Int) -> UInt16 { UInt16(b[i]) | UInt16(b[i + 1]) << 8 }
            self.init(cols: at(0), rows: at(2), xpix: at(4), ypix: at(6))
        }
    }

    public struct Request: Codable, Sendable {
        public enum Op: String, Codable, CaseIterable, Sendable { case attach, list, kill, send, read, ping, sessions, session, put, end,
                                                      new, tab, split, run, wait, report, show, focus, watch, rename, act,
                                                      // The server itself.
                                                      server, stop, tailnet, machines, clients,
                                                      // The Tailscale built in here.
                                                      node, login, logout, access,
                                                      // A pane's name; a page or file for whoever is looking.
                                                      label, browse,
                                                      // Which groups a session's tabs are in.
                                                      regroup,
                                                      // Devices that come in by a key of their own.
                                                      pair, devices,
                                                      // Blocks of every type.
                                                      block,
                                                      // Puts what runs on another machine in a session here.
                                                      place,
                                                      // The connection becomes a CxStream.
                                                      pipe, dial, lend, answer,
                                                      // A session others may see; one to take to another machine.
                                                      share, pack, unpack,
                                                      // What happened in a session, and going back in it.
                                                      timeline, undo, branch,
                                                      // A copy kept up to date on another machine.
                                                      mirror,
                                                      // Files on their way to or from another machine.
                                                      transfers,
                                                      // Where an `ssh` in a pane leads.
                                                      way,
                                                      // On the connection of an attached terminal: whether (`on`)
                                                      // its window is out of sight, and its `size` once it is back.
                                                      rest }
        public var v = Cx.protocolVersion
        public var op: Op
        public var id: String?
        public var size: Size?
        /// Used only when attaching starts a new shell.
        public var cwd: String?
        public var env: [String: String]?
        /// `attach`: only if the pane is already running.
        /// `machines`: what is known of them, without trying each.
        public var existingOnly: Bool?
        /// `attach`: not to the terminal but to this other stream of the block's
        /// contract. Only what has said that there is one can be asked for it: an
        /// older server gives the terminal.
        public var stream: String?
        public var text: String?
        /// The record `put` stores.
        public var session: SessionInfo?
        /// `end`: shells to end besides those on record.
        public var panes: [String]?
        /// `end`: forget the session only if none of its shells is running.
        public var onlyIfDead: Bool?
        /// `new`: the session's name. `tab`: the session to add to.
        public var label: String?
        public var sessionID: String?
        /// Variables for the new shell, over what it would have had.
        public var set: [String: String]?
        /// `split`: beside the pane, or under it.
        public var axis: Axis?
        public var until: Until?
        /// `show`, `focus`: the machine it is on, when not this one.
        public var host: String?
        public var agent: Agent?
        /// `dial`, `lend`: a TCP port, on `text`'s machine as the server sees it.
        public var port: UInt16?
        /// `read`: only the screen, without its history, and at most so many
        /// lines from its end. An older server sends everything.
        public var lines: Int?
        /// `tailnet`: who else may come in.
        public var allow: [String]?
        /// `tailnet`: turn it on or off. `stop`: even with shells running.
        /// `login`: false to give up on one that waits. `undo`: false to do
        /// again what was undone. `watch`: `output`
        /// events too. `read`: with its colours, which an older server leaves
        /// out.
        public var on: Bool?
        /// `node`: whether the Tailscale built in has to stay inside a VPN.
        public var insideVPN: Bool?
        /// `read`: what the terminal has as it is, at once. Otherwise a program
        /// that an app draws itself first draws its terminal again, and that app
        /// shows this for a moment.
        public var asIs: Bool?
        /// `attach`, `send`, `watch`: the phone or tablet that asks, by an ID it
        /// made up. Files for the user go to the one they typed on last.
        public var device: String?
        /// `browse`: `phone` or `mac`, when it is for one of them and not for
        /// where the user is. The answer's text is `phone`, or `later` when it
        /// waits for one that isn't connected.
        public var target: String?
        /// `regroup`: the change, to the session `id`.
        public var regroup: Regroup?
        public var block: BlockRequest?
        /// `share`: with `on`, a new one. Without, `sessionID` and `text`, who it
        /// was, say which to end.
        public var share: Share?
        /// `unpack`: what `pack` gave on another machine.
        public var parcel: Data?
        /// `place`: where, beside a pane or else in the session `sessionID`.
        public var placement: Placement?
        /// `new`: its session is kept on another machine, so it gets none here.
        /// `unpack`: it was fetched from one, which may not say what to run here.
        /// `put`: the window is on another machine.
        public var elsewhere: Bool?
        /// `pack`, `mirror`: what the other side has already, by what `known`
        /// of a reply called it.
        public var known: [String: String]?
        /// `branch`: the number of the layout to begin with, or nil for now's.
        public var number: UInt64?
        /// `put`: which window sends it, by an ID it made up. The answer then has
        /// what makes the layout that was sent into the server's.
        public var window: String?
        /// `watch`: tells of blocks of every type, by `block` events, instead of
        /// panes.
        public var blocks: Bool?
        /// `watch`: a `ping` follows each `browse` event that arrives. What got
        /// none is offered again to the phone that was falling asleep.
        public var confirms: Bool?
        /// `watch`: tells of blocks that are no terminals too, besides panes.
        public var others: Bool?
        /// `watch`: `work` events too.
        public var work: Bool?
        /// `watch`: `tool` events too.
        public var tools: Bool?
        /// `watch`: first what happened after this number in this journal.
        public var after: UInt64?
        public var journal: String?
        /// `transfers`: what `cx` tells of one, and which end it tells.
        public var transfer: Transfer?
        public var teller: TransferTeller?
        public init(op: Op, id: String? = nil) { self.op = op; self.id = id }
    }

    public enum Axis: String, Codable, Sendable { case horizontal, vertical }

    /// What `wait` waits for.
    public enum Until: String, Codable, Sendable {
        /// The shell is back at its prompt.
        case idle
        /// The pane is gone.
        case exit
        /// The pane's agent stopped working: finished, or needs an answer.
        case agent
        /// `text` appears on the screen or in the history.
        case text
    }

    /// What an AI agent in a pane last said it was doing.
    public struct Agent: Codable, Sendable, Equatable {
        public enum Phase: String, Codable, Sendable { case ready, working, attention }
        public var tool: String
        public var phase: Phase
        public var transcript: String?
        /// It is ready because its turn was broken off, not because it is done.
        public var stopped: Bool?
        public init(tool: String, phase: Phase, transcript: String? = nil) {
            self.tool = tool; self.phase = phase; self.transcript = transcript
        }
    }

    /// Where a pane started from the command line goes in its session:
    /// split off `beside`, or a tab of its own.
    public struct Placement: Codable, Sendable, Equatable {
        public var pane: String
        public var beside: String?
        public var axis: Axis?
        public var cwd: String?
        /// The type of block, when it is no terminal.
        public var type: String?
        /// The machine it runs on, when not the one that keeps the session. As
        /// `cx -S` takes it, from where the session is looked at.
        public var host: String?
        /// What a terminal has besides, for an app that can draw its program.
        public var streams: [String]?
        public init(pane: String, beside: String? = nil, axis: Axis? = nil, cwd: String? = nil, type: String? = nil, host: String? = nil, streams: [String]? = nil) {
            self.pane = pane; self.beside = beside; self.axis = axis; self.cwd = cwd; self.type = type; self.host = host; self.streams = streams
        }
    }

    /// A change to the groups of a session's tabs that was made away from the
    /// app: tabs go into a group, or out of theirs, or a group gets a new name.
    public struct Regroup: Codable, Sendable, Equatable {
        /// Given by the server.
        public var id: String
        /// A pane of each tab to move. Nil when the group is renamed.
        public var panes: [String]?
        /// A UUID; one nobody has used makes a new group. Nil takes the tabs out.
        public var group: String?
        public var name: String?
        public init(panes: [String]? = nil, group: String?, name: String?) {
            id = ""; self.panes = panes; self.group = group; self.name = name
        }
    }

    /// A session that is kept up to date on another machine, as either of the
    /// two knows it.
    public struct Mirror: Codable, Sendable, Equatable {
        /// The copy's, the same on both.
        public var id: String
        public var name: String
        /// Where this machine sends it, and which session it is.
        public var to: String?
        public var session: String?
        /// Which machine it came from.
        public var from: String?
        /// When it was last as the session is, in seconds since 1970.
        public var at: Double?
        public var problem: String?
        /// Somebody opened it over there, and it goes its own way since.
        public var taken: Bool?
        public init(id: String, name: String) { self.id = id; self.name = name }
    }
    /// What `cx mirror --run` tells the server that started it.
    public struct MirrorNews: Codable, Sendable {
        public var at: Double?
        public var problem: String?
        public var taken: Bool?
        /// The session has ended, and so has the copy.
        public var over: Bool?
        public init(at: Double? = nil, problem: String? = nil, taken: Bool? = nil, over: Bool? = nil) {
            self.at = at; self.problem = problem; self.taken = taken; self.over = over
        }
    }

    /// Something that happened in a session, from `timeline`.
    public struct Moment: Codable, Sendable, Equatable {
        /// In seconds since 1970.
        public var at: Double
        /// The number of the layout from then on.
        public var number: UInt64
        /// What was changed in the layout. Otherwise `event` says what it was:
        /// `command`, a command that finished; `agent`, one that is done or
        /// waits; `exited`, a program that ended.
        public var change: LayoutChange?
        public var event: String?
        public var pane: String?
        public var text: String?
        public var status: Int32?
        /// How long a command took.
        public var seconds: Double?
        public init(at: Double = Date().timeIntervalSince1970, number: UInt64 = 0, change: LayoutChange? = nil, event: String? = nil, pane: String? = nil,
                    text: String? = nil, status: Int32? = nil, seconds: Double? = nil) {
            self.at = at; self.number = number; self.change = change; self.event = event; self.pane = pane
            self.text = text; self.status = status; self.seconds = seconds
        }
    }

    /// Sent to `watch` as things happen.
    public struct Event: Codable, Sendable {
        public enum Kind: String, Codable, Sendable {
            case opened, exited, command, agent, placed, show, focus, renamed,
                 /// A page or file to open; a connection to a lent port.
                 browse, connection,
                 /// A `regroup` for the app to apply.
                 regrouped,
                 /// A `change` to a session's layout that no other event tells of.
                 arranged,
                 /// Something about a block, to a `watch` with `blocks` set.
                 block,
                 /// A block asks something of the page it shows. The first app
                 /// that has it takes the ask, `text`, and only that is told what.
                 asked
            /// `command`: something the app is to do, by its name in `CxActions`.
            case act
            /// A pane printed something. At most one every two seconds for each
            /// pane, and only to a `watch` with `on` set.
            case output
            /// A command goes on for longer than a moment, or one that did is
            /// over. Only to a `watch` with `work` set.
            case work
            /// An agent calls a tool, or a call is over: `text` is what its hook
            /// said. Only to a `watch` with `tools` set.
            case tool
        }
        public var event: Kind
        /// Its place in the server's journal; higher than any before, not always
        /// by one. What only asks the app to do something has none.
        public var number: UInt64?
        public var pane: String?
        public var session: String?
        public var agent: Agent?
        /// `show`, `focus`: the machine it is on, when not this one.
        public var host: String?
        public var command: String?
        /// `command`: what is now the last thing done in it; see `PaneInfo`.
        public var did: String?
        public var exitCode: Int32?
        /// `command`: which of the pane's it is, by the same number when it begins
        /// and ends. Missing for what isn't recorded.
        public var ran: Ran?
        public var placement: Placement?
        public var regroup: Regroup?
        /// The change to the session's layout that this is about.
        public var change: LayoutChange?
        public var label: String?
        public var text: String?
        /// `output`: `line`, `changed` and `title` of the pane. An older server
        /// leaves out the title.
        public var line: String?
        public var title: String?
        public var changed: Double?
        /// `browse`: how large the file is.
        public var bytes: Int64?
        public var work: Work?
        /// `block`: which one, what its contract calls the event, and what that
        /// gives.
        public var block: String?
        public var name: String?
        public var data: JSON?
        public init(_ event: Kind, pane: String? = nil, session: String? = nil) {
            self.event = event; self.pane = pane; self.session = session
        }
    }

    /// A command that has gone on for longer than a moment.
    public struct Work: Codable, Sendable, Equatable {
        /// The line it was started with. One typed in an `ssh` is read from the
        /// screen; it isn't known then how it ends.
        public var command: String
        /// For how many seconds, by the clock of its own machine.
        public var ran: Double
        public var isOver: Bool?
        public var exitCode: Int32?
        /// It was typed in a shell that the pane's own is not aware of.
        public var isFar: Bool?
        public init(command: String, ran: Double) { self.command = command; self.ran = ran }
    }

    /// A command that a pane's shell ran, as the shell reported it.
    public struct Ran: Codable, Sendable, Equatable {
        /// Which one it is in its pane: higher than that of any before, not always
        /// by one.
        public var number: UInt64
        /// The line that was typed. Missing if the shell doesn't say, and it can't be
        /// read at the prompt either.
        public var command: String?
        /// Where the shell was, if that is a folder on its pane's machine.
        public var folder: String?
        /// When it was started, in seconds since 1970.
        public var began: Double
        /// How long it took or, while it runs, has taken so far.
        public var seconds: Double
        public var running: Bool
        public var status: Int32?
        public init(number: UInt64, command: String?, folder: String?, began: Double) {
            self.number = number; self.command = command; self.folder = folder; self.began = began
            seconds = 0; running = true
        }
    }

    public struct PaneInfo: Codable, Sendable {
        public var id: String
        public var pid: Int32
        public var size: Size
        public var attached: Bool
        public var cwd: String?
        public var title: String?
        public var created: Date
        public var session: String?
        /// Whether a command is running rather than the prompt waiting.
        public var running: Bool?
        /// The last command the shell reported, and how it ended.
        public var command: String?
        public var exitCode: Int32?
        /// When that was started, if it still runs, in seconds since 1970.
        public var began: Double?
        /// What was last done in it that says what it is for: `swift build`, or
        /// what an agent was asked for. An older server leaves it out.
        public var did: String?
        /// The folder it was opened in.
        public var from: String?
        /// What it is at, unless somebody sits at that.
        public var work: Work?
        public var agent: Agent?
        /// When that came to the phase it is in, in seconds since 1970.
        public var agentSince: Double?
        /// The name it was given.
        public var label: String?
        /// The type of its block, when that is another than the terminal.
        public var type: String?
        /// How many terminals show it.
        public var viewers: Int?
        /// The last line of output on its screen, without the waiting prompt.
        public var line: String?
        /// When it last printed something, in seconds since 1970.
        public var changed: Double?
        /// How many things in it aren't saved, for a block that says so.
        public var unsaved: Int?
        public init(id: String, pid: Int32, size: Size, attached: Bool,
                    cwd: String?, title: String?, created: Date) {
            self.id = id; self.pid = pid; self.size = size; self.attached = attached
            self.cwd = cwd; self.title = title; self.created = created
        }
    }

    /// Tabs and panes that belong together: one window's worth.
    public struct SessionInfo: Codable, Sendable, Identifiable, Equatable {
        public var id: String
        /// Among those on its machine, for as long as it exists: the lowest that
        /// was free when it was made. Given by the server.
        public var number: Int?
        /// The name the user gave it, if any.
        public var label: String?
        /// What to call it otherwise.
        public var title: String
        public var cwd: String?
        public var tabs: Int
        public var panes: [String]
        /// The machines of those that run elsewhere. The server knows only
        /// their places, and counts them as running.
        public var hosts: [String: String]?
        /// Shown in a window, or was when the app last went away; such a
        /// session reopens with the app. False once detached.
        public var open: Bool
        /// The same of a window on another machine. It makes no difference to
        /// the app here until this machine restarts: then the session is to be
        /// found where its shells are. Left out by what shows no windows.
        public var openElsewhere: Bool?
        public var updated: Date
        /// The app's own description of tabs, splits and history.
        public var layout: Data?
        /// How many changes others have made to the layout. It has them all, as
        /// the server answers; with `put`, it has those up to this one. A
        /// server or app from before there was a number leaves it out.
        public var revision: UInt64?
        /// The last of them. Servers now keep them beside the record.
        public var changes: [LayoutChange]?
        /// The last of them that a window has, for the server's own record.
        public var shown: UInt64?
        /// Panes started from the command line that the layout doesn't have
        /// yet. Only from a server that gives no `revision`.
        public var added: [Placement]?
        /// Changes to the groups that no window has taken over yet, oldest
        /// first. Where there is a `revision`, the layout has them.
        public var regroups: [Regroup]?
        /// With `put`: the IDs of the `regroups` that the layout now has.
        public var settled: [String]?
        /// Filled in by the server when it answers.
        public var live: Int?
        public var attached: Int?
        /// The machine it is on, when not this one. This is then only the app's
        /// note of a window it had open; the session itself is over there.
        public var host: String?
        /// The agent in it that most wants the user, if there is one.
        public var agent: Agent?
        /// The streams that panes of it have besides their terminal, for an app
        /// that can draw the program itself. Filled in by the server too.
        public var streams: [String: [String]]?
        public init(id: String, label: String?, title: String, cwd: String?, tabs: Int,
                    panes: [String], open: Bool, updated: Date = Date(), layout: Data? = nil) {
            self.id = id; self.label = label; self.title = title; self.cwd = cwd
            self.tabs = tabs; self.panes = panes; self.open = open
            self.updated = updated; self.layout = layout
        }
        public var name: String { label ?? title }

        /// Those that a word typed for a session can mean: the ones with that
        /// name, or the one with that number, also as "#2".
        public static func called(_ word: String, in all: [SessionInfo]) -> [SessionInfo] {
            let named = all.filter { $0.label == word }
            guard named.isEmpty, let n = Int(word.hasPrefix("#") ? String(word.dropFirst()) : word) else { return named }
            return all.filter { $0.number == n }
        }
    }

    public struct TailnetInfo: Codable, Sendable, Equatable {
        public var on: Bool
        public var listening: Bool
        public var name: String?
        public var addresses: [String]
        public var port: UInt16
        public var allow: [String]
        public var problem: String?
        /// Which Tailscale this machine is on: `built-in`, `installed` or none.
        public var uses: String?
        public init(on: Bool, listening: Bool, name: String?, addresses: [String], port: UInt16, allow: [String], problem: String?, uses: String? = nil) {
            self.on = on; self.listening = listening; self.name = name; self.addresses = addresses
            self.port = port; self.allow = allow; self.problem = problem; self.uses = uses
        }
    }
    /// The Tailscale built in here, and how far signing in to it has come.
    public struct NodeInfo: Codable, Sendable, Equatable {
        /// This copy came with it.
        public var available: Bool
        public var signedIn: Bool
        /// A login is under way.
        public var signingIn: Bool
        public var state: TailNode.State
        public var loginURL: String?
        public var name: String?
        public var account: String?
        public var problem: String?
        /// It doesn't go around a VPN. Nil from a server too old to have the
        /// choice.
        public var insideVPN: Bool?
        public init(available: Bool, signedIn: Bool, signingIn: Bool, state: TailNode.State, loginURL: String? = nil,
                    name: String? = nil, account: String? = nil, problem: String? = nil, insideVPN: Bool? = false) {
            self.available = available; self.signedIn = signedIn; self.signingIn = signingIn; self.state = state
            self.loginURL = loginURL; self.name = name; self.account = account; self.problem = problem
            self.insideVPN = insideVPN
        }
    }
    /// Another of the user's machines, for one that can't ask Tailscale itself.
    public struct MachineInfo: Codable, Sendable, Equatable {
        public var name: String
        public var os: String
        public var online: Bool
        /// It listens for us.
        public var open: Bool
        public init(name: String, os: String, online: Bool, open: Bool) { self.name = name; self.os = os; self.online = online; self.open = open }
    }
    public struct ServerInfo: Codable, Sendable {
        public var pid: Int32
        public var started: Date
        public var program: String
        /// The program on disk is another one by now.
        public var outdated: Bool
        public var stays: Bool
        public var panes: Int
        public var sessions: Int
        public var clients: Int
        public var tailnet: TailnetInfo
        /// What it runs on. Servers before 0.22 leave it out.
        public var kind: MachineKind?
        /// Its release. Servers up to 0.32.0 leave it out.
        public var version: String?
        public init(pid: Int32, started: Date, program: String, outdated: Bool, stays: Bool, panes: Int, sessions: Int, clients: Int, tailnet: TailnetInfo) {
            self.pid = pid; self.started = started; self.program = program; self.outdated = outdated; self.stays = stays
            self.panes = panes; self.sessions = sessions; self.clients = clients; self.tailnet = tailnet
        }
    }
    /// What macOS lets the shells of a server do. It holds the server
    /// responsible for them, whichever app shows them.
    public struct Access: Codable, Sendable, Equatable {
        /// Full Disk Access.
        public var files: Bool
        public var screen: Bool
        /// Whom to allow.
        public var program: String
        public init(files: Bool, screen: Bool, program: String) { self.files = files; self.screen = screen; self.program = program }
    }
    /// A session that somebody else may see over the tailnet.
    public struct Share: Codable, Sendable, Equatable {
        public var session: String
        /// Their login in Tailscale.
        public var who: String
        /// They may type in it too, and so do all that its shells can.
        public var typing: Bool
        public var until: Date?
        /// Told only: they look at a pane of it now.
        public var here: Bool?
        public init(session: String, who: String, typing: Bool, until: Date? = nil) {
            self.session = session; self.who = who; self.typing = typing; self.until = until
        }
    }
    public struct ClientInfo: Codable, Sendable {
        /// Who it is, for one that came over the tailnet.
        public var who: String?
        public var app: Bool
        /// The one it shows, unless its window is out of sight.
        public var pane: String?
        public var since: Date
        public var phone, guest: Bool?
        public init(who: String?, app: Bool, pane: String?, since: Date, phone: Bool? = nil, guest: Bool? = nil) {
            self.who = who; self.app = app; self.pane = pane; self.since = since; self.phone = phone; self.guest = guest
        }
    }

    /// A device that was paired. Its ID is the hash of its public key.
    public struct DeviceInfo: Codable, Sendable, Equatable {
        public var id: String
        public var name: String
        public var added: Date
        public var seen: Date?
        public init(id: String, name: String, added: Date, seen: Date? = nil) { self.id = id; self.name = name; self.added = added; self.seen = seen }
    }
    /// How pairing goes. `asking`: a device shows `digits`, and waits for a yes.
    public struct PairInfo: Codable, Sendable, Equatable {
        public enum State: String, Codable, Sendable { case off, waiting, asking, paired, refused, left, expired, cancelled }
        public var state: State
        public var port: UInt16
        public var listening: Bool
        public var link: String?
        public var until: Date?
        public var name: String?
        public var digits: String?
        public var address: String?
        public var problem: String?
        public init(state: State, port: UInt16, listening: Bool) { self.state = state; self.port = port; self.listening = listening }
    }
    public struct Reply: Codable, Sendable {
        public var v = Cx.protocolVersion
        public var ok: Bool
        public var error: String?
        public var created: Bool?
        public var panes: [PaneInfo]?
        public var sessions: [SessionInfo]?
        /// `list`: panes not running that would come back as they were.
        public var saved: [String]?
        public var text: String?
        public var serverPID: Int32?
        public var pane: String?
        public var session: String?
        public var exitCode: Int32?
        public var server: ServerInfo?
        public var access: Access?
        public var clients: [ClientInfo]?
        public var shares: [Share]?
        public var parcel: Data?
        /// `mirror`: what is there of each pane, to be sent only what is new.
        public var known: [String: String]?
        public var mirrors: [Mirror]?
        public var machines: [MachineInfo]?
        public var node: NodeInfo?
        public var pairing: PairInfo?
        public var devices: [DeviceInfo]?
        /// `timeline`: the oldest first.
        public var timeline: [Moment]?
        /// `undo`: what was done to the layout.
        /// `put`: changes that the layout sent didn't have. The server has added
        /// them; the window has yet to.
        public var changes: [LayoutChange]?
        public var revision: UInt64?
        public var types: [BlockTypeInfo]?
        public var contract: BlockContract?
        public var blocks: [BlockInfo]?
        /// `block`: the one opened, and what a method gave.
        public var block: String?
        public var result: JSON?
        /// `watch`: the journal's name and its last number. Another name is that
        /// of another server, which knows nothing of the numbers before.
        public var journal: String?
        public var number: UInt64?
        /// `watch`: not everything since `after` is known any more, so look anew.
        public var missed: Bool?
        /// The oldest first.
        public var transfers: [Transfer]?
        public init(ok: Bool, error: String? = nil) { self.ok = ok; self.error = error }
    }

    public static func frame(_ kind: Kind, _ payload: Data) -> Data {
        var d = Data(capacity: payload.count + 5)
        d.append(kind.rawValue)
        withUnsafeBytes(of: UInt32(payload.count).littleEndian) { d.append(contentsOf: $0) }
        d.append(payload)
        return d
    }

    public static func frame<T: Encodable>(json value: T) throws -> Data {
        frame(.json, try JSONEncoder().encode(value))
    }

    /// Reassembles frames from arbitrarily split reads.
    public struct Parser {
        public struct Malformed: Error {}
        private var buffer = Data()
        public init() {}
        public mutating func push(_ data: Data) { buffer.append(data) }
        public mutating func next() throws -> (Kind, Data)? {
            guard buffer.count >= 5 else { return nil }
            let s = buffer.startIndex
            let n = (0..<4).reduce(0) { $0 | Int(buffer[s + 1 + $1]) << (8 * $1) }
            guard let kind = Kind(rawValue: buffer[s]), n <= Cx.maxFrame else { throw Malformed() }
            guard buffer.count >= 5 + n else { return nil }
            let payload = Data(buffer[(s + 5)..<(s + 5 + n)])
            buffer = buffer.count == 5 + n ? Data() : Data(buffer[(s + 5 + n)...])
            return (kind, payload)
        }
    }
}

/// Where a machine is found on the tailnet, as a link a phone can scan. It
/// holds no secret: the server asks Tailscale who calls, whoever has the link.
public struct MachineLink: Equatable, Sendable {
    public static let scheme = "conterm-x"
    public var name: String
    public var host: String
    public var port: UInt16
    public init(name: String, host: String, port: UInt16) { self.name = name; self.host = host; self.port = port }

    public init?(_ text: String) {
        guard let c = URLComponents(string: text), c.scheme?.lowercased() == Self.scheme, c.host == "machine" else { return nil }
        func value(_ n: String) -> String? { c.queryItems?.first { $0.name == n }?.value }
        guard let host = value("host"), !host.isEmpty, host.utf8.count <= 253,
              host.unicodeScalars.allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil || "-.:".unicodeScalars.contains($0)) }),
              let port = value("port").flatMap(UInt16.init), port > 0 else { return nil }
        // It is shown to the user, so it can't be long or break the line.
        let name = String((value("name") ?? "").filter { !$0.isNewline && !$0.unicodeScalars.contains { $0.properties.generalCategory == .control || $0.properties.generalCategory == .format } }.prefix(64))
        self.init(name: name.isEmpty ? host : name, host: host, port: port)
    }

    public var text: String {
        var c = URLComponents()
        c.scheme = Self.scheme; c.host = "machine"
        c.queryItems = [.init(name: "name", value: name), .init(name: "host", value: host), .init(name: "port", value: "\(port)")]
        return c.string ?? ""
    }
}
