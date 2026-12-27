import CxCore
import AppKit

/// "Run in All Terminals": one command typed into every pane of every tab,
/// grouped or not, in every window. Only panes whose shell is at its
/// prompt, or that hold an ssh session, take it. Any other foreground
/// program (an agent, an editor, a pager) would read the text as its own
/// input, so those panes are skipped and named in the preview.
enum RunAllTerminals {
    enum Disposition: Equatable {
        case run
        /// This program holds the terminal.
        case busy(String)
        /// No live shell: the tab hasn't been shown yet, or its process exited.
        case noShell
    }

    nonisolated static let shells: Set<String> = [
        "zsh", "bash", "sh", "fish", "dash", "ksh", "tcsh", "csh",
        "nu", "xonsh", "elvish", "pwsh",
    ]
    /// Remote sessions, whose far end is taken to be at its prompt.
    nonisolated static let remoteClients: Set<String> = ["ssh", "mosh-client", "et"]

    /// `live`: the pane has a running process. `foreground` is the
    /// terminal's foreground process name, `agent` the agent Conterm X sees
    /// running in the pane. A pane whose foreground can't be read is
    /// skipped rather than guessed at.
    nonisolated static func disposition(live: Bool, foreground: String?,
                                        agent: String?) -> Disposition {
        guard live else { return .noShell }
        if let agent { return .busy(agent) }
        guard var name = foreground else { return .busy("an unknown program") }
        // A login shell's name can carry argv[0]'s leading dash.
        if name.hasPrefix("-") { name.removeFirst() }
        if shells.contains(name) || remoteClients.contains(name) { return .run }
        return .busy(name)
    }

    /// What the server says of a pane it keeps: the program in front there is
    /// not the one the app sees, which is only the line to it.
    nonisolated static func disposition(_ info: Cx.PaneInfo, agent: String?) -> Disposition {
        if let agent { return .busy(agent) }
        if let agent = info.agent { return .busy((AgentTool(rawValue: agent.tool) ?? .generic).displayName) }
        guard info.type == nil else { return .noShell }
        switch info.running {
        case false?: return .run
        case true?:
            let name = info.command.flatMap(Running.name(of:))
            return name.map(remoteClients.contains) == true ? .run : .busy(name ?? "a program")
        case nil: return .busy("an unknown program")
        }
    }

    struct Target: Identifiable {
        let id: UUID
        weak var pane: Pane?
        /// Tab title, with the pane's number when the tab is split.
        let label: String
        let windowIndex: Int
        let tabID: UUID
        let disposition: Disposition
    }

    /// Every pane in every window, in window → tab → pane order.
    @MainActor
    static func survey() -> [Target] {
        guard let app = NSApp.delegate as? AppDelegate else { return [] }
        let known = CxServer.panes() ?? []
        var targets: [Target] = []
        for (wi, wc) in app.windows.enumerated() {
            for tab in wc.state.tabs {
                let leaves = tab.paneTree.root.leaves()
                for (pi, pane) in leaves.enumerated() {
                    let ctrl = pane.controller
                    let agent = pane.agent.phase == .idle
                        ? nil : pane.agent.tool.displayName
                    let info = pane.host == nil ? known.first { $0.id == pane.id.uuidString }
                        : DetachedSessions.shared.pane(pane.id.uuidString, on: pane.host)
                    let name = TabName(tab).main
                    targets.append(Target(
                        id: pane.id, pane: pane,
                        label: leaves.count > 1 ? "\(name) · pane \(pi + 1)" : name,
                        windowIndex: wi, tabID: tab.id,
                        disposition: info.map { disposition($0, agent: agent) }
                            ?? disposition(live: ctrl?.hasLiveProcess == true,
                                           foreground: ctrl?.foregroundProcessName, agent: agent)))
                }
            }
        }
        return targets
    }

    /// Types `command` and Return into each pane that takes it. Asked afresh, on
    /// other machines too, so a program started since the preview is left alone.
    @MainActor
    static func run(_ command: String) {
        let line = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        func type(into pane: Pane?) {
            guard let ctrl = pane?.controller else { return }
            ctrl.typeText(line)
            ctrl.sendReturn()
        }
        var away: [String: [Pane]] = [:]
        for target in survey() where target.disposition == .run {
            guard let pane = target.pane else { continue }
            if let host = pane.host { away[host, default: []].append(pane) } else { type(into: pane) }
        }
        for (host, panes) in away {
            RemoteHosts.shared.ask(host, { try CxSocket.call($0, .init(op: .list)).panes ?? [] }) { reply in
                guard case .success(let now) = reply else { return Sounds.play(.error) }
                for pane in panes where now.contains(where: { $0.id == pane.id.uuidString && disposition($0, agent: nil) == .run }) {
                    type(into: pane)
                }
            }
        }
    }
}
