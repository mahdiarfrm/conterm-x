import CxCore
import Foundation

/// The command a pane has been at for longer than a moment, as its server tells:
/// also on another machine, and in an `ssh` that was typed there.
struct PaneWork: Equatable {
    let command: String
    /// Nil while somebody sits at it, as at an editor. That is no work to show,
    /// and how it ends is no news.
    let name: WorkName?
    let began: Date
    /// 0…100, if it says how far it is.
    var progress: Int?

    init(_ w: Cx.Work, now: Date = Date()) {
        command = w.command
        name = WorkName(of: w.command)
        began = now - w.ran
    }

    /// The same one, told of twice: by an event, and in a list some time later.
    func isSame(as other: PaneWork?) -> Bool { other.map { $0.command == command && abs($0.began.timeIntervalSince(began)) < 5 } ?? false }
}

extension Pane {
    /// By an event, or by a list that was asked for at `listed`, which may be from
    /// before the last event.
    func hear(_ w: Cx.Work?, listed: Double? = nil) {
        if let listed { guard listed > workHeard else { return } } else { workHeard = Pulse.now }
        let new = w.flatMap { $0.isOver == true ? nil : PaneWork($0) }
        if let new, new.isSame(as: work) { return }
        if let work { lastWork = (work, Date()) }
        if work != new { work = new }
    }

    /// Whether the command that has just ended was one somebody sat at. The word
    /// that it is over may have been faster than this.
    var satAtLast: Bool {
        if let work { return work.name == nil }
        return lastWork.map { -$0.at.timeIntervalSinceNow < 2 && $0.work.name == nil } ?? false
    }
}

extension Pane {
    /// A command has begun in its shell, or ended with `code`. `now` is what its server calls
    /// it by, unless that is older. `then` is told when it is called otherwise.
    func hear(command line: String?, exit code: Int32?, did now: String?, then: @escaping @MainActor () -> Void) {
        commands += 1
        commandHeard = Pulse.now
        let name = line.flatMap(Deed.name(of:)), this = commands
        func call(_ new: String?) {
            guard new != did else { return }
            did = new
            then()
        }
        // A server before 0.35 still calls it by the machine it was on.
        if code != nil, let it = now ?? name, Deed.isVisit(it) { return call(did.flatMap { Deed.isVisit($0) ? nil : $0 }) }
        // What is no command can be a password, typed too early.
        if code == 127 { return call(now ?? (did == name ? nil : did)) }
        call(now ?? (code != nil ? name ?? did : did ?? name))
        guard code == nil, let name, name != did else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Deed.moment) { [weak self] in if self?.commands == this { call(name) } }
    }

    /// The same in a list that was asked for at `listed`. True if it changes what
    /// the pane is called.
    func hear(deedIn info: Cx.PaneInfo, listed: Double) -> Bool {
        isNew = false
        guard listed > commandHeard, did != info.deed || from != info.from else { return false }
        did = info.deed
        from = info.from
        return true
    }

    /// See `Cx.PaneInfo.isBlank`.
    var isBlank: Bool {
        type == nil && agent.phase == .idle && did == nil && (from.map { cwd == nil || cwd == $0 } ?? isNew)
    }
}

/// What the pill of a pane tells: the most important of all that goes on in it.
enum PillState: Equatable {
    /// Where it is, and nothing else.
    case place
    /// The machine its shell is on doesn't answer.
    case cutOff(String)
    /// Something is opened on another machine, or put there.
    case reaching(Pane.Reaching)
    case agent(AgentStatus)
    case copies(Pane.Upload)
    case work(PaneWork)
    case ended(Pane.CommandResult)

    /// `isComing`: its first connection takes a while.
    @MainActor static func of(_ pane: Pane, ended: Pane.CommandResult?, machine: String, isComing: Bool = false) -> PillState {
        // Of what goes on there nothing is known now.
        if pane.isCutOff { return .cutOff(pane.link == .quiet ? "No answer from \(machine)" : pane.link == .lost ? "Not connected" : "Reconnecting…") }
        if isComing { return .reaching(.init(name: machine)) }
        if let there = pane.reaching { return .reaching(there) }
        if pane.agent.phase == .attention { return .agent(pane.agent) }
        if let upload = pane.upload { return .copies(upload) }
        if let ended, ended.failed { return .ended(ended) }
        if pane.agent.phase != .idle { return .agent(pane.agent) }
        // The next one goes on already.
        if let work = pane.work, work.name != nil { return .work(work) }
        return ended.map(PillState.ended) ?? .place
    }

    /// States with the same one are told apart by their words alone; from one to
    /// another the content changes places.
    var kind: String {
        switch self {
        case .place: "place"
        case .cutOff: "cutOff"
        case .reaching(let r): r.installs ? "installs" : "reaching"
        case .agent(let a): "agent " + a.tool.rawValue
        case .copies(let u): "copies \(u.phase)"
        case .work(let w): "work \(w.name?.title ?? "")"
        case .ended(let r): "ended \(r.at)"
        }
    }

    /// What is wrong, for as long as it is. A quick command that fails, like a
    /// search without a match, is no alarm.
    var alarm: String? {
        switch self {
        case .cutOff(let words): words
        case .ended(let r) where r.failed && r.durationSeconds >= 2: "\(r.at)"
        case .copies(let u) where u.phase == .failed: u.label
        default: nil
        }
    }
}

extension WorkName.Kind {
    var figure: DotFigure {
        switch self {
        case .build: .build
        case .test: .check
        case .install: .pack
        case .download: .stack
        case .copy: .handover
        case .git: .branch
        case .search: .scan
        case .serve: .ripple
        case .remote: .twist
        case .other: .path
        }
    }
}
