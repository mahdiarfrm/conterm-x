import CxCore
import Foundation
import SwiftUI

/// A leaf in the pane tree: a place on screen, and what is shown there.
@MainActor
final class Pane: ObservableObject, Identifiable {
    /// Stable across launches: it names this pane's shell in the server.
    let id: UUID

    /// What the server calls a shell.
    static let terminal = "terminal"
    /// The type of block it shows; nil is a terminal.
    let type: String?
    /// The machine it runs on, when not the one that keeps its session. What
    /// it is to be asked on is `AppState.host(of:)`.
    let host: String?
    /// Once it is on screen. Not published: nothing observes it, and the
    /// subject behind `@Published` can hold a value longer than the pane lives,
    /// which kept surfaces from being freed.
    var content: (any PaneContent)?
    /// The content, if it is a terminal.
    var controller: Ghostty.SurfaceController? { content as? Ghostty.SurfaceController }
    /// Unless it is known not to have been.
    var wasUsed: Bool { controller?.wasUsed ?? true }
    /// What a block that describes itself says, if it is one.
    var block: BlockModel? { (content as? BlockHost)?.model ?? early }
    /// The same before the pane was ever drawn: one in a tab nobody has gone to
    /// yet has a page that an agent can use.
    private var early: BlockModel?
    func blockModel(on host: String?) -> BlockModel? {
        guard let type else { return nil }
        if let block { return block }
        early = BlockModel(id: id, type: type, host: host)
        return early
    }
    /// What that says it shows, and its symbol.
    @Published var blockTitle: String?
    @Published var blockSymbol: String?
    /// What its program calls itself, shown when it tells of no folder.
    @Published var programTitle: String?

    /// What its program offers beside its terminal, as its server says.
    var streams: [String] = []
    var hasAskedForStreams = false
    /// Its terminal is shown although it could be drawn otherwise: it was asked
    /// for, or the other failed.
    var staysTerminal = false

    init(id: UUID = UUID(), type: String? = nil, host: String? = nil) {
        self.id = id
        self.host = host
        self.type = type == Self.terminal ? nil : type
        // The shell may have had another pane, which was cut off as it closed.
        CutOffPanes.shared.set(id, nil)
    }

    /// Last-known working directory of this pane's shell, kept up to
    /// date by libghostty's OSC 7 pwd callback. Used to seed sibling
    /// panes / tabs with the same cwd when they're spawned, AND
    /// rendered live in each pane's floating title bar — so it must
    /// be @Published or SwiftUI won't re-render the bar on `cd`.
    /// Seeded to the user's home dir at construction so that splits
    /// happening BEFORE the first OSC 7 report still propagate a
    /// sensible directory.
    /// The last change of folder went up, towards the root.
    private(set) var wentUp = false
    @Published var cwd: String? = InstanceState.userHome {
        didSet {
            let depth = { (path: String?) in path?.split(separator: "/").count ?? 0 }
            if cwd != oldValue { wentUp = depth(cwd) < depth(oldValue) }
        }
    }

    /// Set when we detect we're SSH'd into a remote host: the
    /// hostname component of an OSC 7 `kitty-shell-cwd://` URL
    /// differs from our local hostname. The floating title bar
    /// shows this in place of the local cwd while it's set. Cleared
    /// when an OSC 7 comes back with the local hostname (i.e. you
    /// `exit` the ssh session).
    @Published var remoteHost: String?
    /// What its window's machine calls itself at the prompt, when that is
    /// another than this Mac.
    var ownHostname: String?
    /// The machine, where it is another than the window's. What all panes have
    /// in common tells none of them apart.
    var awayHost: String? {
        // Another block doesn't say where it is.
        if type != nil { return host.map(CxRemote.display) }
        guard let remoteHost, !remoteHost.isEmpty else { return nil }
        return host == nil && remoteHost == windowHost ? nil : remoteHost
    }
    /// Its window's machine by the name it is shown with.
    var windowHost: String?
    /// When its shell last came within reach. What an agent is found doing
    /// then is no news.
    var joined = Date()
    /// When its terminal was first given all of what is on its shell's screen.
    var drawn: Date?

    /// How that session was dialled, when the pane saw the `ssh` command
    /// line go by. `remoteHost` follows the far end's self-reported
    /// hostname once a prompt or OSC 7 arrives, and that name is not
    /// necessarily one this Mac can reach — an upload has to reconnect
    /// the way the shell did.
    @Published var remoteDial: SSHDial? {
        didSet { if remoteDial == nil { far = .init() } }
    }
    var far = FarEnd()
    /// Where it is, by its server. An older one doesn't say, and then it is made
    /// out from what the shells report.
    private(set) var site: Cx.Site?
    private var siteHeard = 0.0
    /// The machine its shell was started on, if that is another.
    var machine: String?

    /// By an event, or by a list that was asked for at `listed`, which may be from
    /// before the last event. True if it is elsewhere than before.
    func hear(_ new: Cx.Site?, on machine: String?, listed: Double? = nil) -> Bool {
        guard let new, type == nil, listed.map({ $0 > siteHeard }) ?? true else { return false }
        if listed == nil { siteHeard = Pulse.now }
        guard new != site || machine != self.machine else { return false }
        (site, self.machine) = (new, machine)
        settle()
        return true
    }
    /// Shows it to be where its server says.
    func settle() {
        guard let site else { return }
        let dial = site.dial ?? machine.flatMap(SSHDial.init(machine:)), name = site.machine ?? machine.map(CxRemote.display)
        let isFar = site.away != nil, folder = isFar ? site.farFolder : nil
        if remoteDial != dial { remoteDial = dial }
        if isFar { far = .init(first: site.dial?.host, now: site.machine, reports: true) }
        if remoteHost != name { remoteHost = name }
        home = site.folder
        if let now = folder ?? site.folder, cwd != now { cwd = now }
        let isRemote = isFar ? folder != nil : machine != nil
        if cwdIsRemote != isRemote { cwdIsRemote = isRemote }
    }
    /// The folder here, while `cwd` is the one over there by its prompt.
    var home: String?
    @Published var reaching: Reaching?

    /// Whether `cwd` was reported by the machine on the far end. An ssh session
    /// is often recognised from the window title alone, with no OSC 7 coming
    /// back — and then `cwd` is still the *local* directory the tab started in.
    /// Showing that as the session's location says `~/Documents` about a shell
    /// sitting in the remote user's home.
    @Published var cwdIsRemote = false

    /// How it stands with the machine its shell is on, if that is another.
    @Published var link: Cx.Link? {
        didSet {
            CutOffPanes.shared.set(id, isCutOff ? link : nil)
            if link == .lost, oldValue != .lost { Sounds.play(.disconnect) }
            else if link == .connected, oldValue != .connected, oldValue != .quiet {
                joined = Date()
                if oldValue == .lost { Sounds.play(.connect) }
            }
        }
    }
    /// It was there and no longer answers: what is on its screen is from before,
    /// and so is what is known of its agent.
    var isCutOff: Bool { link == .waiting || drawn != nil && [.quiet, .connecting, .lost].contains(link) }
    /// It is tried again, and what is typed goes nowhere.
    var isWaiting: Bool { isCutOff && CutOffPanes.isWaiting(link) }

    /// Live scp state for a file dropped on this (SSH) pane, rendered
    /// as a pane badge. Set by AppState.uploadDropped; cleared
    /// shortly after the transfer settles.
    struct Upload: Equatable {
        enum Phase: Equatable { case uploading, done, failed }
        var label: String
        var phase: Phase
    }
    /// Those that run, the latest last. `upload` is about that one.
    var transfers: [(copy: Transfer, label: String)] = []
    func cancelUpload() {
        transfers.forEach { $0.copy.cancel() }
        transfers = []
        upload = nil
    }
    @Published var upload: Upload? {
        didSet {
            guard let phase = upload?.phase, phase != oldValue?.phase else { return }
            Sounds.play(phase == .uploading ? .send : phase == .done ? .arrive : .error)
        }
    }

    /// Initial working directory to pass to libghostty when this
    /// pane's surface is created. Set when the pane is born from a
    /// split or a "new tab" inheriting from another active pane.
    /// libghostty config: `working_directory`. Left nil when the
    /// matching `*-inherit-working-directory` key is off, which hands
    /// the choice back to libghostty's own `working-directory`.
    var startingDir: String?

    /// What this pane is to libghostty — a window's first pane, a new
    /// tab's, or a split. Selects the inherit key that applies to it.
    var surfaceContext: Ghostty.SurfaceContext = .window

    /// Set when an agent was launched into a directory Claude has not been run
    /// in before. That first run stops on "do you trust the files in this
    /// folder", and until it is answered nothing is running and no transcript
    /// exists — so without this the session reads as idle when it is in fact
    /// waiting on a person. Cleared the moment its agent shows any sign of
    /// life.
    @Published var awaitingTrust = false

    /// Saved scrollback text from the previous session, set when this pane is
    /// restored; replayed once via a typed `cat`, then cleared. nil for fresh
    /// panes and for panes that resume an agent instead.
    var pendingScrollback: String?

    /// Claude session id to resume on restore (the pane had a running Claude
    /// agent). Drives a typed `claude --resume <id>` once the shell is up.
    var pendingAgentResume: String?

    /// Live status of an AI coding agent (Claude Code / opencode)
    /// running in this pane. Driven by the `conterm-agent:<tool>:<state>`
    /// OSC the agents' hooks emit (see ClaudeIntegration /
    /// OpenCodeIntegration). The pill stays visible the whole time the
    /// agent is running — `.ready` while it waits, `.working` while it
    /// thinks, `.attention` when it needs you — and
    /// only vanishes (`.idle`) when the session ends.
    @Published var agent: AgentStatus = .idle {
        didSet {
            guard agent.phase != oldValue.phase else { return }
            if oldValue.phase == .idle {
                agentSince = Date()
                clog("agent tools: agent appeared (\(agent.phase))")
            }
            switch agent.phase {
            case .idle:
                // The session is over; its history goes with it.
                if !toolRuns.isEmpty { toolRuns = [] }
                toolFeedPath = nil
                toolFeedCursor = 0
                agentSince = nil
            case .ready:
                // A turn that ends closes every tool it ran. `.ready` reached
                // from attention is the chrome's own timeout, not a Stop hook,
                // and the prompted tool may still be pending.
                if oldValue.phase == .working || oldValue.phase == .interrupted {
                    settleToolRuns()
                }
                AgentCenter.shared.scheduleToolEnrichment()
            case .working, .attention, .interrupted:
                break
            }
        }
    }

    /// Infrastructure tool calls the agent has made this session — the
    /// bubbles beside the pill and the history row (see `AgentToolRun`).
    /// Appended by the hook's tool events, filled in from the transcript.
    @Published var toolRuns: [AgentToolRun] = []
    /// Where the transcript read for `toolRuns` left off: the file and how
    /// many of its tool calls have been consumed (see `applyToolFeed`).
    var toolFeedPath: String?
    var toolFeedCursor = 0
    /// When the agent first showed up in this pane. Transcript calls from
    /// before it — a resumed session's earlier life — are not this pane's.
    var agentSince: Date?

    /// Absolute path to the running agent's transcript JSONL, carried in the
    /// agent OSC by the hook. Lets the command center read THIS pane's
    /// session instead of guessing the newest file in the cwd's project dir
    /// (two agents in one directory otherwise share — and mislabel — a
    /// transcript). Plain var: AgentCenter reads it on its refresh tick.
    private(set) var agentTranscriptPath: String?

    /// Takes the conversation that the agent in it names, unless that can't be
    /// one of this Mac: `isFar` is a pane that another machine keeps. Whatever
    /// is printed can name one, so the file is only read where the agent has them.
    func takeConversation(_ path: String?, of tool: String, isFar: Bool = false) {
        guard let path else { return agentTranscriptPath = nil }
        guard !isFar, path.hasPrefix("/"), AgentConversation.accepts(path, of: tool, home: InstanceState.userHome) else { return }
        agentTranscriptPath = path
    }

    /// What the agent's chat is about, while one is open: the title the
    /// agent gives it, or what it was first asked.
    @Published var agentTopic: String?

    /// What was last done in it, which its tab shows beside the name; see `Deed`.
    @Published var did: String?
    /// How many commands were told of, and when the last was.
    var commands = 0, commandHeard = 0.0

    /// Live core-search state for this pane: match count and 1-based
    /// selected index, mirrored from libghostty's search engine. Both
    /// nil while no search session is active — the engine clears them
    /// itself on `end_search`.
    @Published var searchTotal: Int?
    @Published var searchSelected: Int?

    /// True when the terminal has no scrollback rows beyond the
    /// viewport (scrollbar total == len). Alternate-screen TUIs (vim,
    /// Claude Code fullscreen) always look like this, so combined with
    /// an active agent it identifies a fullscreen agent session — a
    /// freshly cleared primary screen matches too, which is why this
    /// is a hint, never a hard gate on its own.
    @Published var noScrollback = false

    /// Result of the most recently finished foreground command in this
    /// pane, from libghostty's OSC 133 command-end mark. Drives the
    /// transient result badge in the pane's bottom corner. Each finished
    /// command produces a fresh value (the timestamp differentiates two
    /// commands with the same exit code) so SwiftUI re-triggers the
    /// badge even on a repeat. nil until the first command finishes.
    @Published var lastCommand: CommandResult?

    /// What goes on in it for longer than a moment; see `PaneWork`.
    @Published var work: PaneWork?
    var lastWork: (work: PaneWork, at: Date)?
    /// When its server last told of that.
    var workHeard = 0.0

    /// The pill at its top stays open.
    @Published var pillPinned = false

    /// It was heard: its edge lights up once, to show where the sound came from.
    @Published var ring: Ring?
    struct Ring: Equatable {
        let tone: News.Word.Tone
        let at = Date()
    }

    /// The last copy from or paste into this pane, shown for a moment.
    @Published var clip: Clip? {
        didSet {
            guard let clip else { return }
            Sounds.play(clip.failed ? .error : clip.symbol != nil ? .toggle : clip.pasted ? .paste : .copy)
        }
    }

    struct Clip: Equatable {
        let pasted: Bool
        let label: String
        /// For anything else worth a word here: a mark of its own.
        var symbol: String?
        var failed = false
        /// Until something else is said, or it is taken away.
        var stays = false
        let at = Date()

        init(note: String, symbol: String, failed: Bool = false, stays: Bool = false) {
            pasted = false
            label = note
            self.symbol = symbol
            self.failed = failed
            self.stays = stays
        }

        init(pasted: Bool, text: String) {
            self.pasted = pasted
            var lines = text.split(separator: "\n", omittingEmptySubsequences: false).count
            if text.hasSuffix("\n") { lines -= 1 }
            label = (pasted ? "Pasted" : "Copied") + (lines > 1 ? " \(lines) lines" : "")
        }
    }

    /// One OSC 133 command-end mark: how a foreground command exited and
    /// how long it ran.
    struct CommandResult: Equatable {
        /// Shell exit status, or -1 when the shell didn't report one.
        let exitCode: Int
        /// Wall-clock run time in nanoseconds.
        let durationNs: UInt64
        /// When the command finished — also the identity that lets two
        /// otherwise-identical results re-trigger the badge animation.
        let at: Date

        var failed: Bool { exitCode > 0 }
        var durationSeconds: Double { Double(durationNs) / 1_000_000_000 }
    }
}

/// Which agent is running — selects the pill's logo + name.
enum AgentTool: String, Equatable {
    case claude, opencode, codex, gemini, pi, generic
    var displayName: String {
        switch self {
        case .claude:   return "Claude"
        case .opencode: return "opencode"
        case .codex:    return "Codex"
        case .gemini:   return "Gemini"
        case .pi:       return "Pi"
        case .generic:  return "Agent"
        }
    }
    /// Reads a session transcript Conterm X can parse (see
    /// `AgentTranscriptStore`): Claude's project JSONL, Codex's rollout.
    var hasTranscript: Bool { self == .claude || self == .codex }
    /// Bundled monochrome mark (flat Resources png, template-tinted);
    /// nil → SF Symbol fallback.
    var markAsset: String? {
        switch self {
        case .claude:   return "claude-mark"
        case .opencode: return "opencode-mark"
        case .codex:    return "codex-mark"
        case .gemini:   return "gemini-mark"
        case .pi, .generic: return nil
        }
    }
    /// Mark for the floating status pill. Claude shows the Claude Code
    /// mascot there; every other surface keeps `markAsset`.
    var pillMarkAsset: String? {
        self == .claude ? "claude-code-mark" : markAsset
    }
    /// Whether the bundled mark is a single-colour silhouette that
    /// should be tinted (template), or designed artwork to show as-is.
    /// Claude's mark is a one-colour shape → tint it. OpenCode's is a
    /// two-tone block → render its own colours.
    var markIsTemplate: Bool {
        switch self {
        case .claude:   return true
        // The opencode mark is its own two-tone artwork (white over dark) —
        // render it as-is rather than flattening it to a tint.
        case .opencode: return false
        case .codex, .gemini, .pi, .generic: return true
        }
    }
    /// SF Symbol used when the bundled mark isn't present.
    var fallbackSymbol: String {
        switch self {
        case .claude:   return "sparkle"
        case .opencode: return "chevron.left.forwardslash.chevron.right"
        case .codex:    return "asterisk"
        case .gemini:   return "sparkle"
        case .pi:       return "terminal"
        case .generic:  return "circle.dotted"
        }
    }
}

/// What an AI agent is doing in a pane.
struct AgentStatus: Equatable {
    enum Phase: Equatable {
        case idle, ready, working, attention, interrupted
        init(_ agent: Cx.Agent?) {
            self = switch agent?.phase {
            case .working: .working
            case .attention: .attention
            case .ready: .ready
            case nil: .idle
            }
        }
    }
    var phase: Phase = .idle
    var tool: AgentTool = .claude
    /// 0…100 when a determinate progress was reported, else nil.
    var progress: Int? = nil

    init(phase: Phase = .idle, tool: AgentTool = .claude, progress: Int? = nil) { self.phase = phase; self.tool = tool; self.progress = progress }

    static let idle = AgentStatus(phase: .idle)

    /// Label shown in the pill, e.g. "Claude is thinking…".
    var label: String {
        let name = tool.displayName
        switch phase {
        case .idle:      return name
        case .ready:     return "\(name) is ready"
        case .working:
            if let p = progress { return "\(name) is thinking… \(p)%" }
            return "\(name) is thinking…"
        case .attention: return "\(name) needs you"
        case .interrupted: return "\(name) interrupted"
        }
    }
}

enum SplitAxis: String, Hashable {
    case horizontal  // panes side-by-side, vertical divider
    case vertical    // panes stacked,    horizontal divider
}

/// Recursive pane tree. A node is either a single leaf or a split with
/// two child nodes and a divider position. Class-based (`indirect enum`
/// would lose reference identity) so SwiftUI can diff stable IDs.
@MainActor
final class PaneNode: ObservableObject, Identifiable {
    let id: UUID = UUID()

    enum Kind {
        case leaf(Pane)
        case split(axis: SplitAxis, first: PaneNode, second: PaneNode)
    }

    @Published var kind: Kind
    @Published var firstFraction: Double = 0.5

    init(kind: Kind) {
        self.kind = kind
    }

    static func leaf() -> PaneNode {
        PaneNode(kind: .leaf(Pane()))
    }

    var isLeaf: Bool {
        if case .leaf = kind { return true } else { return false }
    }

    /// The Claude session id for a pane with a running Claude agent, taken
    /// from its transcript filename — used to `claude --resume` on restore.
    /// nil when no agent is running / it's opencode / the hook gave no path.
    /// The hook's per-pane record decides when there is one; the pane's
    /// agent state, fed by OSC 9 events that can be dropped, is the
    /// fallback for when its hook could write none.
    static func agentSessionID(for p: Pane) -> String? {
        if let record = AgentSessionRecord.read(paneID: p.id) {
            guard record.agent == "claude", record.isAlive else { return nil }
            return record.sessionID
        }
        guard p.agent.phase != .idle, p.agent.tool == .claude,
              let tp = p.agentTranscriptPath, tp.hasSuffix(".jsonl") else { return nil }
        let name = (tp as NSString).lastPathComponent
        return String(name.dropLast(6))   // drop ".jsonl"
    }

    /// Build a Codable snapshot of this subtree. Used by SessionStore
    /// to persist pane splits / fractions / cwds across launches.
    /// Without `scrollback`, whoever keeps the shells keeps that too.
    func toSnapshot(scrollback: Bool = true) -> SessionStore.PaneTreeSnapshot {
        switch kind {
        case .leaf(let p):
            // A running Claude agent restores via `claude --resume`; only
            // capture scrollback for plain panes (the agent redraws its own).
            let session = Self.agentSessionID(for: p)
            return .leaf(cwd: p.cwd,
                         scrollback: scrollback && p.host == nil && session == nil ? p.controller?.captureScrollback() : nil,
                         agentSession: session,
                         paneID: p.id.uuidString,
                         type: p.type,
                         host: p.host)
        case .split(let axis, let a, let b):
            return .split(axis: axis.rawValue,
                          fraction: firstFraction,
                          first: a.toSnapshot(scrollback: scrollback),
                          second: b.toSnapshot(scrollback: scrollback))
        }
    }

    /// Reconstruct a `PaneNode` (and any nested splits/leaves) from
    /// a session-store snapshot.
    static func from(snapshot: SessionStore.PaneTreeSnapshot) -> PaneNode {
        switch snapshot {
        case .leaf(let cwd, let scrollback, let agentSession, let paneID, let type, let host):
            let pane = Pane(id: paneID.flatMap(UUID.init(uuidString:)) ?? UUID(), type: type, host: host)
            // `startingDir` is what libghostty's surface_new uses to
            // spawn the shell in the right place. `cwd` keeps the
            // title bar accurate before the OSC 7 report lands.
            pane.startingDir = cwd
            pane.cwd = cwd
            pane.pendingScrollback = scrollback
            pane.pendingAgentResume = agentSession
            return PaneNode(kind: .leaf(pane))
        case .split(let axisRaw, let frac, let aSnap, let bSnap):
            let axis = SplitAxis(rawValue: axisRaw) ?? .horizontal
            let a = PaneNode.from(snapshot: aSnap)
            let b = PaneNode.from(snapshot: bSnap)
            let node = PaneNode(kind: .split(axis: axis, first: a, second: b))
            node.firstFraction = max(0.12, min(0.88, frac))
            return node
        }
    }

    /// All leaf panes contained in this subtree (depth-first).
    func leaves() -> [Pane] {
        switch kind {
        case .leaf(let p): return [p]
        case .split(_, let a, let b): return a.leaves() + b.leaves()
        }
    }

    /// Find the node that directly contains the given pane as a leaf.
    func findLeaf(of paneID: UUID) -> PaneNode? {
        switch kind {
        case .leaf(let p):
            return p.id == paneID ? self : nil
        case .split(_, let a, let b):
            return a.findLeaf(of: paneID) ?? b.findLeaf(of: paneID)
        }
    }

    /// Find the parent of `child` in this tree (or nil if it's the root).
    func findParent(of child: PaneNode) -> PaneNode? {
        switch kind {
        case .leaf: return nil
        case .split(_, let a, let b):
            if a === child || b === child { return self }
            return a.findParent(of: child) ?? b.findParent(of: child)
        }
    }
}

/// One tab's pane tree + active-pane focus tracking.
@MainActor
final class PaneTree: ObservableObject {
    @Published var root: PaneNode
    @Published var activePaneID: UUID {
        didSet {
            if zoomed != nil, zoomed != activePaneID { zoomed = nil }
            guard activePaneID != oldValue else { return }
            before = oldValue
            // The session opens there next time, wherever that is.
            CxServer.layoutChanged()
        }
    }
    /// The one that was active before it, which may be gone.
    private(set) var before: UUID?
    /// The pane that fills the tab. The others keep their places under it,
    /// and moving to one of them brings them back.
    @Published private(set) var zoomed: UUID? { didSet { if zoomed != oldValue { News.shared.look() } } }
    /// Bumped on every structural change (split/close) so the AppKit
    /// PaneTreeView — which subscribes to objectWillChange — re-applies even
    /// when only a nested PaneNode (not this object) was mutated.
    @Published var revision: Int = 0

    init() {
        let initial = PaneNode.leaf()
        self.root = initial
        self.activePaneID = (initial.leaves().first?.id) ?? UUID()
    }

    init(root: PaneNode, active: UUID) {
        self.root = root
        self.activePaneID = active
    }

    var activePane: Pane? {
        root.leaves().first(where: { $0.id == activePaneID })
    }

    enum Direction: String { case left, right, up, down }

    /// Where each pane lies, in a tab one wide and one high.
    private func places() -> [(pane: UUID, at: CGRect)] {
        func walk(_ n: PaneNode, _ r: CGRect) -> [(UUID, CGRect)] {
            switch n.kind {
            case .leaf(let p): return [(p.id, r)]
            case .split(let axis, let a, let b):
                let f = n.firstFraction
                let (x, y) = r.divided(atDistance: (axis == .horizontal ? r.width : r.height) * f, from: axis == .horizontal ? .minXEdge : .minYEdge)
                return walk(a, x) + walk(b, y)
            }
        }
        return walk(root, CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    /// The pane on that side, the one that shares most of the edge.
    func neighbour(of id: UUID, _ d: Direction) -> UUID? {
        let all = places()
        guard let me = all.first(where: { $0.pane == id })?.at else { return nil }
        let near = 0.001
        return all.compactMap { p, r -> (UUID, CGFloat)? in
            let touches = switch d {
            case .left: abs(r.maxX - me.minX) < near
            case .right: abs(r.minX - me.maxX) < near
            case .up: abs(r.maxY - me.minY) < near
            case .down: abs(r.minY - me.maxY) < near
            }
            let shared = d == .left || d == .right ? min(r.maxY, me.maxY) - max(r.minY, me.minY) : min(r.maxX, me.maxX) - max(r.minX, me.minX)
            return touches && p != id && shared > near ? (p, shared) : nil
        }.max { $0.1 < $1.1 }?.0
    }

    /// Moves the nearest divider that way, by a share of the split it is in.
    /// Of a pane's two sides it is the one towards `d`, or the other when the
    /// pane reaches the window's edge there.
    @discardableResult
    func resize(_ id: UUID, _ d: Direction, by step: Double = 0.05) -> Bool {
        guard var node = root.findLeaf(of: id) else { return false }
        let axis: SplitAxis = d == .left || d == .right ? .horizontal : .vertical, forward = d == .right || d == .down
        var other: PaneNode?
        while let parent = root.findParent(of: node) {
            if case .split(axis, let first, _) = parent.kind {
                if (first === node) == forward { other = parent; break }
                other = other ?? parent
            }
            node = parent
        }
        guard let split = other else { return false }
        let f = min(max(split.firstFraction + (forward ? step : -step), 0.1), 0.9)
        guard f != split.firstFraction else { return false }
        zoomed = nil
        split.firstFraction = f
        revision += 1
        return true
    }

    /// Lets two panes trade places; the shells don't notice.
    @discardableResult
    func swap(_ a: UUID, _ b: UUID) -> Bool {
        guard a != b, let x = root.findLeaf(of: a), let y = root.findLeaf(of: b) else { return false }
        zoomed = nil
        (x.kind, y.kind) = (y.kind, x.kind)
        Sounds.play(.zoom)
        revision += 1
        return true
    }

    /// Splits the panes that are here like `outline`; see `LayoutChange.arrange`.
    @discardableResult
    func arrange(_ outline: JSON) -> Bool {
        let all = root.leaves(), named = Set(Arrangement.Node.panes(outline: outline))
        func node(_ o: JSON) -> PaneNode? {
            if let p = o["pane"]?.text { return all.first { $0.id.uuidString == p }.map { PaneNode(kind: .leaf($0)) } }
            let a = o["first"].flatMap(node), b = o["second"].flatMap(node)
            guard let a, let b else { return a ?? b }
            let n = PaneNode(kind: .split(axis: o["split"]?.text == "vertical" ? .vertical : .horizontal, first: a, second: b))
            n.firstFraction = o["fraction"]?.share ?? 0.5
            return n
        }
        guard var new = node(outline) else { return false }
        for p in all where !named.contains(p.id.uuidString) { new = PaneNode(kind: .split(axis: .horizontal, first: new, second: PaneNode(kind: .leaf(p)))) }
        zoomed = nil
        root = new
        revision &+= 1
        return true
    }

    /// Moves the divider that has `a` before it and `b` after it.
    @discardableResult
    func divide(_ a: UUID, _ b: UUID, at share: Double) -> Bool {
        var node = root
        while case .split(_, let one, let two) = node.kind {
            let first = (one.findLeaf(of: a) != nil, one.findLeaf(of: b) != nil)
            if first == (true, true) { node = one; continue }
            guard two.findLeaf(of: b) != nil else { return false }
            guard first.0 else { node = two; continue }
            node.firstFraction = min(max(share, 0.02), 0.98)
            revision &+= 1
            return true
        }
        return false
    }

    /// Returns false if all panes are gone (caller should close the tab).
    /// `firstFraction` sets the surviving pane's share — fleet grids
    /// pass 1/remaining so N sequential splits come out even.
    @discardableResult
    func split(axis: SplitAxis, firstFraction: CGFloat = 0.5) -> Bool {
        split(axis: axis, on: root.findLeaf(of: activePaneID).flatMap { if case .leaf(let p) = $0.kind { p.host } else { nil } }, firstFraction: firstFraction)
    }

    /// `host`: as in `Pane`. The folder of a pane on another machine than that
    /// means nothing there.
    @discardableResult
    func split(axis: SplitAxis, on host: String?, firstFraction: CGFloat = 0.5) -> Bool {
        guard let activeLeafNode = root.findLeaf(of: activePaneID) else { return false }
        guard case .leaf(let existing) = activeLeafNode.kind else { return false }

        let newPane = Pane(host: host)
        if existing.host == host, Ghostty.App.shared?.inheritWorkingDirectory.applies(to: .split) ?? true {
            newPane.startingDir = existing.cwd
        }
        clog("conterm: split newPane.startingDir=\(newPane.startingDir ?? "<nil>")")
        insert(newPane, at: activeLeafNode, axis: axis, firstFraction: firstFraction)
        activePaneID = newPane.id
        return true
    }

    /// Puts an existing pane beside another. Focus stays where it is: this is
    /// for panes the user didn't just ask for.
    @discardableResult
    func insert(_ pane: Pane, beside id: UUID, axis: SplitAxis) -> Bool {
        guard let node = root.findLeaf(of: id) else { return false }
        insert(pane, at: node, axis: axis, firstFraction: 0.5)
        return true
    }

    private func insert(_ newPane: Pane, at leaf: PaneNode, axis: SplitAxis, firstFraction: CGFloat) {
        guard case .leaf(let existing) = leaf.kind else { return }
        newPane.surfaceContext = .split
        // Re-key the leaf node into a split: its place in the tree is taken
        // over by transforming THIS node from a leaf to a split whose
        // children are two fresh leaf nodes (old + new).
        let oldLeafNode = PaneNode(kind: .leaf(existing))
        let newLeafNode = PaneNode(kind: .leaf(newPane))
        // Animate SwiftUI observers of the mutation (tab-bar state, focus
        // scrim); the panes themselves are relaid out instantly by
        // PaneTreeView, off the animation path.
        withAnimation(Theme.Spring.crisp) {
            leaf.kind = .split(axis: axis, first: oldLeafNode, second: newLeafNode)
            leaf.firstFraction = min(max(firstFraction, 0.1), 0.9)
        }
        revision &+= 1
    }

    /// nil toggles. A pane alone in its tab fills it as it is.
    @discardableResult
    func setZoom(_ id: UUID, on: Bool? = nil) -> Bool {
        let on = on ?? (zoomed != id)
        guard on != (zoomed == id), !root.isLeaf, root.findLeaf(of: id) != nil else { return false }
        if on { activePaneID = id }
        zoomed = on ? id : nil
        return true
    }

    /// Where a pane was, for putting it back. The nodes are the tree's own:
    /// closing it leaves `sibling` unused and gives `parent` its content.
    struct Place {
        let leaf: PaneNode
        let parent: PaneNode
        let sibling: PaneNode
        let axis: SplitAxis
        let isFirst: Bool
        let fraction: Double
    }

    func place(of id: UUID) -> Place? {
        guard let leaf = root.findLeaf(of: id), let parent = root.findParent(of: leaf),
              case .split(let axis, let a, let b) = parent.kind else { return nil }
        return Place(leaf: leaf, parent: parent, sibling: a === leaf ? b : a, axis: axis,
                     isFirst: a === leaf, fraction: parent.firstFraction)
    }

    /// Undoes `closePane`, whatever has been split since. False when that
    /// part of the tree is gone.
    func putBack(_ pane: Pane, at place: Place) -> Bool {
        let parent = place.parent
        guard root === parent || root.findParent(of: parent) != nil else { return false }
        pane.surfaceContext = .split
        // The same nodes again, not copies: a pane closed before this one may
        // have to find them.
        place.sibling.kind = parent.kind
        place.sibling.firstFraction = parent.firstFraction
        let leaf = place.leaf
        withAnimation(Theme.Spring.crisp) {
            parent.kind = .split(axis: place.axis, first: place.isFirst ? leaf : place.sibling,
                                 second: place.isFirst ? place.sibling : leaf)
            parent.firstFraction = place.fraction
        }
        activePaneID = pane.id
        revision &+= 1
        return true
    }

    /// Close the pane with the given id. Returns true if a pane survived
    /// (i.e. the tab should keep living); returns false if this was the
    /// last pane and the tab should now close.
    @discardableResult
    func closePane(id: UUID) -> Bool {
        guard let leafNode = root.findLeaf(of: id) else { return false }

        // If we're closing the root leaf, there's nothing left.
        if leafNode === root, root.isLeaf { return false }

        guard let parent = root.findParent(of: leafNode),
              case .split(_, let a, let b) = parent.kind else {
            return false
        }
        let sibling = (a === leafNode) ? b : a
        zoomed = nil

        // Free libghostty's surface IMMEDIATELY. The Pane / Controller
        // Swift objects may take a few runloop ticks to fully deinit
        // (SwiftUI's diff state holds them transiently), but we need
        // libghostty's renderer thread for this surface to stop now —
        // otherwise it competes with the renderers of any new surfaces
        // that get created during a rapid close→re-open cycle, which
        // is what causes the "blank pane" bug.
        if case .leaf(let closingPane) = leafNode.kind {
            closingPane.content?.close()
        }
        // Rapid sequential closes (≥2 within 300ms) skip the animation
        // entirely — stacking several overlapping spring re-layouts of
        // the surviving Metal surfaces spikes energy use. A single
        // deliberate close gets a short ease-out so the layout shift
        // doesn't snap. Animating the collapse is safe because the
        // surface is freed asynchronously (SurfaceController.forceFreeSurface).
        let now = CACurrentMediaTime()
        let rapid = (now - Self.lastCloseAt) < 0.30
        Self.lastCloseAt = now

        let apply = {
            parent.kind = sibling.kind
            parent.firstFraction = sibling.firstFraction
            // Only move focus when the pane that closed was the active one.
            // A background pane exiting (e.g. its shell finished) must not
            // yank focus off the pane the user is actually working in — its
            // id still exists elsewhere in the tree, so leave it be.
            if self.activePaneID == id, let firstSurviving = parent.leaves().first {
                self.activePaneID = firstSurviving.id
            }
        }
        if rapid {
            apply()
        } else {
            withAnimation(.easeOut(duration: 0.16), apply)
        }
        revision &+= 1
        return true
    }

    /// Wall-clock time of the most recent closePane call, across all
    /// PaneTree instances. Used to detect rapid sequential closes so
    /// we can skip the per-close layout animation (see above).
    private static var lastCloseAt: CFTimeInterval = 0

    /// Which one it is, in the order that ⌥1 to ⌥9 have them.
    func index(of pane: UUID) -> Int { root.leaves().firstIndex { $0.id == pane } ?? 0 }

    func focus(_ pane: Pane) {
        if activePaneID != pane.id { Sounds.play(.paneSwitch, at: index(of: pane.id)) }
        activePaneID = pane.id
    }
}
