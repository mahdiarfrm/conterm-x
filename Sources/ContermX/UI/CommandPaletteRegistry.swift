import SwiftUI
import CxCore

/// The ⌘K registry + omni search: the command list, its user
/// ordering, run dispatch, and the unified query across commands,
/// SSH hosts, cwd files and shell history.
extension CommandPalette {
    // MARK: - Commands mode

    @ViewBuilder var commandsView: some View {
        let rows = filteredCommands
        if rows.isEmpty {
            emptyNote("No commands")
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: PaletteMetrics.rowGap) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, command in
                            // Headings take no focus index, so keyboard
                            // moves over the rows are unaffected.
                            if let heading = heading(at: index) {
                                PaletteSectionCaption(text: heading)
                            }
                            CommandRow(command: command,
                                       isFocused: !state.palette.inSuggestions && index == state.palette.focused)
                                .id("cmd-\(index)")
                                .onTapGesture { runCommand(command) }
                                .onHover { hovering in
                                    if hovering && state.palette.hoverArmed {
                                        state.palette.inSuggestions = false
                                        state.palette.focused = index
                                    }
                                }
                        }
                    }
                    .paletteList()
                }
                .frame(maxHeight: listMaxHeight)
                .onChange(of: state.palette.focused) { _, i in
                    withAnimation(still ? nil : .easeOut(duration: 0.12)) {
                        // In the middle, so that what comes next is in sight.
                        proxy.scrollTo("cmd-\(i)", anchor: .center)
                    }
                }
            }
        }
    }

    /// What you use most, in a row of its own between the field and the list.
    var suggestionStrip: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Suggestions")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            WrappingRow {
                ForEach(Array(cachedSuggestions.enumerated()), id: \.element.id) { i, command in
                    PaletteSuggestion(command: command,
                                      isFocused: state.palette.inSuggestions && state.palette.suggestion == i) { runCommand(command) }
                        .onHover { hovering in
                            if hovering && state.palette.hoverArmed {
                                state.palette.suggestion = i
                                state.palette.inSuggestions = true
                            }
                        }
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    var showsSuggestions: Bool {
        state.paletteMode == .commands && query.isEmpty && !cachedSuggestions.isEmpty
    }

    /// Tells the keys what there is to go along. `enter`: start there.
    func syncSuggestions(enter: Bool) {
        state.palette.suggested = showsSuggestions ? cachedSuggestions.count : 0
        if state.palette.suggested == 0 { state.palette.inSuggestions = false }
        else if enter { state.palette.suggestion = 0; state.palette.inSuggestions = true }
        if state.palette.suggestion >= max(state.palette.suggested, 1) { state.palette.suggestion = 0 }
    }

    /// At rest: who waits, where you may want to go, then every command.
    /// Searching: the matches you have picked before, then the rest.
    private func heading(at index: Int) -> String? {
        if query.isEmpty {
            let waiting = waitingRows.count, places = placeRows.count
            if waiting > 0, index == 0 { return "Needs you" }
            if places > 0, index == waiting { return "Go to" }
            return waiting + places > 0 && index == waiting + places ? "Commands" : nil
        }
        let lead = cachedRecentBand?.count ?? 0
        guard lead > 0 else { return nil }
        return index == 0 ? "Recently used" : index == lead ? "Results" : nil
    }

    private var waitingRows: [Command] {
        NeedsYou.shared.waiting.prefix(3).map { a in
            Command(id: "waiting.\(a.id)", icon: "bell.badge", title: a.about, subtitle: a.whereabouts, shortcut: "") { [weak state] in
                guard let state else { return }
                (NSApp.delegate as? AppDelegate)?.show(a.place, instead: state)
            }
        }
    }

    private var placeRows: [Command] {
        let asking = Set(NeedsYou.shared.waiting.prefix(3).compactMap(\.place.session))
        return otherSessions.filter { !asking.contains($0.id) }.prefix(4).map(placeRow)
    }

    /// Every session that runs but this window's, the most recent first.
    var otherSessions: [Cx.SessionInfo] {
        detached.machines.filter { $0.error == nil }.flatMap(\.sessions)
            .filter { $0.isRunning && !($0.id == state.sessionID.uuidString && $0.host == state.host) }
            .sorted { SessionNews.order($0, $1) { News.shared.word(of: $0.panes) } }
    }

    func placeRow(_ s: Cx.SessionInfo) -> Command {
        Command(id: "place.\(s.id)", icon: MachineIcons.shared.symbol(s.host), title: s.name,
                subtitle: DetachedSessions.summary(s), shortcut: "") { [weak state] in
            guard let state else { return }
            (NSApp.delegate as? AppDelegate)?.openSession(s, instead: state)
        }
    }

    var filteredCommands: [Command] {
        query.isEmpty ? waitingRows + placeRows + commands : cachedOmniResults
    }

    // MARK: - Omni search

    struct CwdFile {
        let name: String
        let path: String
        let mtime: Date
    }


    func refreshOmniSources() {
        refreshSuggestions()
        refreshSSHRowsIfNeeded()
        // The cwd scan stats and sorts every directory entry — kept off
        // the open path so a huge directory can't stall the palette
        // mount; results land in the cache a beat later.
        let cwd = state.selectedTab?.paneTree.activePane?.cwd
        Task.detached(priority: .userInitiated) {
            let files = Self.loadRecentFiles(in: cwd)
            await MainActor.run {
                cachedCwdFiles = files
                refreshSuggestions()
            }
        }
    }

    nonisolated static func loadRecentFiles(in cwd: String?) -> [CwdFile] {
        guard let cwd, !cwd.isEmpty else { return [] }
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: cwd),
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]) else { return [] }
        return items
            .compactMap { url -> CwdFile? in
                guard let m = (try? url.resourceValues(
                    forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate else { return nil }
                return CwdFile(name: url.lastPathComponent,
                               path: url.path, mtime: m)
            }
            .sorted { $0.mtime > $1.mtime }
            .prefix(200)
            .map { $0 }
    }

    /// What the default ⌘K view shows. Empty query: learned top picks
    /// first, then the command list. Any query: a unified search
    /// across commands, SSH hosts, recent files in the pane's cwd,
    /// and shell history. Everything is synthesized into `Command`
    /// rows so focus, Enter, and rendering need no special cases.
    func omniResults(for q: String) -> (rows: [Command], recentBand: Range<Int>?) {
        let ql = q.lowercased()
        let frec = FrecencyStore.shared
        // Each row carries a "last used" date for recency ordering: shell
        // history timestamps, file mtimes, and the frecency table's last-pick
        // date for everything else. nil when unknown (trails the dated rows).
        var rows: [(cmd: Command, recency: Date?)] = []

        rows += commands
            .filter { $0.matches(ql) }
            .map { (cmd: $0, recency: frec.entries[$0.id]?.last) }

        rows += otherSessions
            .filter { $0.name.lowercased().contains(ql) || CxRemote.display($0.host ?? "").lowercased().contains(ql) }
            .map { (cmd: placeRow($0), recency: nil) }

        // SSH hosts are a small set — show every match. History and
        // files can be huge, so those stay capped (the list scrolls,
        // but a thousand-row dump would bury the other sources).
        rows += cachedAllSSHRows
            .filter {
                $0.host.alias.lowercased().contains(ql)
                || ($0.host.hostname?.lowercased().contains(ql) ?? false)
            }
            .map { row -> (cmd: Command, recency: Date?) in
                let c = sshResultRow(row.host)
                return (cmd: c, recency: frec.entries[c.id]?.last)
            }

        rows += cachedCwdFiles
            .filter { $0.name.lowercased().contains(ql) }
            .prefix(8)
            .map { (cmd: fileResultRow($0), recency: $0.mtime) }

        rows += Self.history
            .filter { $0.command.lowercased().contains(ql) }
            .prefix(8)
            .map { (cmd: historyResultRow($0), recency: $0.date) }

        // App settings: a bool flips inline, a richer control opens
        // Settings to its section. Capped so a broad query can't bury
        // the other sources under the whole preference list.
        rows += settingsResults(matching: ql).prefix(8)
            .map { (cmd: $0, recency: frec.entries[$0.id]?.last) }

        // Two-tier ordering. Top picks: up to 3 most-used-recently matches by
        // frecency, from ANY source — habitual choices lead. The rest follow
        // newest→oldest by last-used (history timestamp, file mtime, last
        // pick), undated rows trailing in source order. Score once up front;
        // scoring inside the comparator would call score() (Date + pow)
        // O(n·log n) times per keystroke.
        let now = Date()
        let scored = rows.enumerated().map {
            (offset: $0.offset, cmd: $0.element.cmd, recency: $0.element.recency,
             score: frec.score($0.element.cmd.id, now: now))
        }
        let topPicks = scored
            .filter { $0.score > 0 }
            .sorted { $0.score > $1.score }
            .prefix(3)
        let topIDs = Set(topPicks.map { $0.cmd.id })
        let rest = scored
            .filter { !topIDs.contains($0.cmd.id) }
            .sorted { a, b in
                let da = a.recency ?? .distantPast
                let db = b.recency ?? .distantPast
                if da != db { return da > db }
                return a.offset < b.offset
            }
        let ranked = topPicks.map(\.cmd) + rest.map(\.cmd)
        let band: Range<Int>? = topPicks.isEmpty ? nil : 0 ..< topPicks.count

        return (rows: ranked + (toDoRow(q).map { [$0] } ?? []), recentBand: band)
    }

    /// Several words can be something to do, and nothing has to be opened to
    /// write it down. It is the last one: whoever looks for something meant that.
    private func toDoRow(_ q: String) -> Command? {
        let text = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.contains(" "), text.count > 5 else { return nil }
        return Command(id: "todo.add", icon: "plus.circle", title: "Add “\(text)” to To Do",
                       subtitle: "Onto the list of this folder", shortcut: "", run: { [weak state] in state?.addToDo(text) })
    }

    func sshResultRow(_ host: SSHHost) -> Command {
        Command(id: "ssh.\(host.alias)", icon: "globe",
                title: host.alias,
                subtitle: "SSH · \(host.hostname ?? "connect in a new tab")",
                shortcut: "",
                run: { connectToSSHHost(host) })
    }

    func fileResultRow(_ f: CwdFile) -> Command {
        let editor = state.selectedTab?.paneTree.activePane?.content as? EditorHost
        return Command(id: "file.\(f.path)", icon: "doc",
                title: f.name,
                subtitle: "File · \(Self.ageFormatter.localizedString(for: f.mtime, relativeTo: Date())) · \(editor == nil ? "types its path" : "opens it here")",
                shortcut: "",
                run: { [weak state, weak editor] in
                    guard let state else { return }
                    if let editor { _ = editor.take(files: [f.path]); return }
                    Self.insertInActivePane(state: state,
                                            text: shellQuote(f.path))
                })
    }

    func historyResultRow(_ entry: HistoryEntry) -> Command {
        Command(id: "hist.\(entry.command)", icon: "clock.arrow.circlepath",
                title: entry.command,
                subtitle: "Shell history · run in this pane",
                shortcut: "",
                run: { runHistory(entry) })
    }

    static let ageFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    /// The seven strongest frecency keys, resolved back into rows; keys whose
    /// target no longer exists drop out. Until there are seven, the core
    /// destinations fill in.
    func refreshSuggestions() {
        // Not under the user's hands: a late source must not move one they
        // are about to pick.
        guard state.palette.focused == 0, state.palette.suggestion == 0 else { return }
        var rows: [Command] = []
        var seen = Set<String>()
        for key in FrecencyStore.shared.top(20) where rows.count < 7 {
            if let row = resolveSuggestion(key), seen.insert(row.id).inserted { rows.append(row) }
        }
        let all = commands
        for id in ["go_to_session", "agents", "sessions", "ssh_hosts", "shell_history", "settings", "new_tab"] where rows.count < 7 {
            if let c = all.first(where: { $0.id == id }), seen.insert(id).inserted { rows.append(c) }
        }
        cachedSuggestions = rows
        syncSuggestions(enter: false)
    }

    func resolveSuggestion(_ key: String) -> Command? {
        if key.hasPrefix("ssh.") {
            let alias = String(key.dropFirst(4))
            let host = cachedAllSSHRows.first { $0.host.alias == alias }?.host
                ?? SSHHost(alias: alias, hostname: nil)
            return sshResultRow(host)
        }
        if key.hasPrefix("hist.") {
            let cmd = String(key.dropFirst(5))
            return historyResultRow(HistoryEntry(command: cmd))
        }
        if key.hasPrefix("file.") {
            let path = String(key.dropFirst(5))
            guard let f = cachedCwdFiles.first(where: { $0.path == path })
            else { return nil }   // only suggest files from the current cwd
            return fileResultRow(f)
        }
        return commands.first { $0.id == key }
    }

    /// Those of init.lua.
    private var scripted: [Command] {
        LuaActions.shared.listed.map { a, keys in
            let icon = a.icon.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil ? nil : $0 }
            return Command(id: "lua.\(a.name)", icon: icon ?? "scroll", title: a.name, subtitle: a.detail, shortcut: keys,
                           run: { LuaActions.shared.run(action: a.name) })
        }
    }

    var commands: [Command] {
        let folderProblem = state.folderProblem
        let list: [Command] = scripted + [
            // Pinned-at-top quick actions for the current pane's cwd.
            // These are the two most frequent "I want to look at this
            // directory in another tool" operations, so they shouldn't
            // be buried under the section navigators.
            Command(id: "reveal_finder", icon: "folder",
                    assetName: "finder",
                    title: "Open in Finder",
                    subtitle: "Open this pane's directory in Finder", unavailable: folderProblem,
                    shortcut: "",
                    run: { state.openCurrentDir(in: .finder) }),
            Command(id: "open_cursor", icon: "cursorarrow",
                    assetName: "cursor-mark",
                    title: "Open in Cursor",
                    subtitle: "Open this pane's directory in Cursor", unavailable: folderProblem,
                    shortcut: "",
                    run: { state.openCurrentDir(in: .cursor) }),
            Command(id: "open_vscode", icon: "chevron.left.forwardslash.chevron.right",
                    assetName: "vscode-mark",
                    title: "Open in VS Code",
                    subtitle: "Open this pane's directory in VS Code", unavailable: folderProblem,
                    shortcut: "",
                    run: { state.openCurrentDir(in: .vscode) }),
            Command(id: "go_to_session", icon: "arrow.left.arrow.right",
                    title: "Go to Session…",
                    subtitle: "Every session by its machine, and what goes on in it",
                    shortcut: "⇧⌘O",
                    run: { state.openSessions() }),
            Command(id: "sessions", icon: "rectangle.split.2x1",
                    title: "Panes",
                    subtitle: "Jump to a pane that is open in any window",
                    shortcut: "⌘2",
                    run: {
                        withAnimation(Theme.Spring.soft) {
                            state.paletteMode = .panes
                        }
                    }),
            Command(id: "ssh_hosts", icon: "desktopcomputer",
                    title: "Machines",
                    subtitle: "Go to the sessions of another machine, or connect over SSH",
                    shortcut: "⌘5",
                    run: {
                        withAnimation(Theme.Spring.soft) {
                            state.paletteMode = .sshHosts
                        }
                    }),
            Command(id: "run_all", icon: "rectangle.split.3x3",
                    title: "Run in All Terminals",
                    subtitle: "Type one command into every terminal at a prompt",
                    shortcut: "⇧⌘I",
                    run: {
                        withAnimation(Theme.Spring.soft) {
                            state.paletteMode = .runAll
                        }
                    }),
            Command(id: "favorites", icon: "star",
                    title: "Favorites",
                    subtitle: "Saved commands: run one in this pane",
                    shortcut: "⇧⌘K",
                    run: {
                        withAnimation(Theme.Spring.soft) {
                            state.paletteMode = .favorites
                        }
                    }),
            Command(id: "clipboard_history", icon: "doc.on.clipboard",
                    title: "Clipboard History",
                    subtitle: "Recent copies from panes — paste one back",
                    shortcut: "⌘6",
                    run: {
                        withAnimation(Theme.Spring.soft) {
                            state.paletteMode = .clipboard
                        }
                    }),
            Command(id: "agent_next", icon: "bell.badge",
                    title: "Next Agent That Needs You",
                    subtitle: "Jump to the next agent waiting on you; repeat to cycle",
                    shortcut: "",
                    run: { AgentCenter.shared.jumpToNextAttention() }),
            Command(id: "agent_changes", icon: "plusminus",
                    title: "Review Changes",
                    subtitle: "What an agent changed in this repository, and comments for it",
                    also: "diff git block", shortcut: "⇧⌘R",
                    run: { state.showBlock("review") }),
            Command(id: "todo", icon: "checklist",
                    title: "To Do",
                    subtitle: "What there is to do in this folder, for you and its agents",
                    also: "list tasks queue block", shortcut: "⇧⌘L",
                    run: { state.showBlock("todo") }),
            Command(id: "checks", icon: "checkmark.seal",
                    title: "Checks",
                    subtitle: "Runs the tests when an agent is done, and shows what fails",
                    also: "tests build run ci block", shortcut: "⇧⌘U",
                    run: { state.showBlock("checks") }),
            Command(id: "browser", icon: "globe",
                    title: "Browser",
                    subtitle: "A page or a document beside this pane, which its agent can use too",
                    also: "web page preview localhost server url html markdown pdf block", shortcut: "⇧⌘B",
                    run: { state.showBlock("browser") }),
            Command(id: "agent_tools", icon: "list.bullet.rectangle",
                    title: "Agent Calls",
                    subtitle: "What the agent in this pane ran: terraform, kubectl, docker, ssh…",
                    shortcut: "",
                    run: { state.openAgentToolsForActivePane() }),
            Command(id: "briefing", icon: "sun.horizon",
                    title: "While You Were Away",
                    subtitle: "What happened while you were away",
                    shortcut: "",
                    run: { state.openBriefing() }),
            Command(id: "tab_groups", icon: "square.stack.3d.up",
                    title: "Tab Groups",
                    subtitle: "Create, rename, recolor & reorder groups",
                    shortcut: "",
                    run: {
                        withAnimation(Theme.Spring.soft) {
                            state.paletteMode = .groups
                        }
                    }),
            Command(id: "shell_history", icon: "clock.arrow.circlepath",
                    title: "Shell History",
                    subtitle: "Re-run a recent command in this pane",
                    shortcut: "⌘4",
                    run: {
                        withAnimation(Theme.Spring.soft) {
                            state.paletteMode = .shellHistory
                        }
                    }),
            Command(id: "agents", icon: RobotGlyph.iconName,
                    title: "Agents",
                    subtitle: "Open the agent command center",
                    shortcut: "⇧⌘A",
                    run: {
                        state.togglePalette()
                        state.openAgentCenter()
                    }),
            Command(id: "new_tab", icon: "plus.square.on.square",
                    title: "New Tab", shortcut: "⌘T",
                    run: { state.newTab() }),
            Command(id: "close_tab", icon: "xmark.square",
                    title: "Close Tab or Pane", shortcut: "⌘W",
                    run: { state.closeActivePaneOrTab() }),
            Command(id: "undo_close", icon: "arrow.uturn.backward",
                    title: "Undo Close",
                    subtitle: "Bring back the tab or pane closed a moment ago",
                    shortcut: "⇧⌘T",
                    run: { state.reopenClosed() }),
            Command(id: "zoom_pane", icon: "arrow.up.left.and.arrow.down.right",
                    title: "Zoom Pane",
                    subtitle: "Let this pane fill the tab, or put it back",
                    shortcut: "⇧⌘↩",
                    run: { state.toggleZoom() }),
            Command(id: "quick_terminal", icon: "rectangle.topthird.inset.filled",
                    title: "Quick Terminal",
                    subtitle: "Slide a terminal down over any app",
                    shortcut: QuickTerminal.shared.keyState == .on ? prefs.quickTerminalKey.label : "",
                    run: { QuickTerminal.shared.toggle() }),
            // Kept under its former id: users have ordered and hidden it.
            Command(id: "detach_session", icon: "xmark.rectangle",
                    title: "Close Window",
                    subtitle: "Its shells run on",
                    also: "detach session",
                    shortcut: "⇧⌘W",
                    run: { (NSApp.delegate as? AppDelegate)?.closeWindow(nil) }),
            Command(id: "rename_session", icon: "character.cursor.ibeam",
                    title: "Rename Session", shortcut: "",
                    run: { state.beginRenameSession() }),
            Command(id: "session_history", icon: "calendar.day.timeline.left",
                    title: "Session Timeline", subtitle: "What happened here. Undo, redo or branch from any moment",
                    shortcut: "",
                    run: { state.openSessionPanel(.timeline) }),
            Command(id: "share_session", icon: "person.2",
                    title: "Share Session", subtitle: "Let somebody on your Tailscale network watch or type",
                    shortcut: "",
                    run: { state.openSessionPanel(.sharing) }),
            Command(id: "copy_session", icon: "macbook.and.iphone",
                    title: "Copy Session to Another Machine", subtitle: "Once, or kept up to date from now on",
                    shortcut: "",
                    run: { state.openSessionPanel(.copies) }),
            Command(id: "copy_session_link", icon: "link",
                    title: "Copy Session Link",
                    subtitle: "Opens this session on your other devices",
                    shortcut: "",
                    run: { (NSApp.delegate as? AppDelegate)?.copyLink(to: state) }),
            Command(id: "copy_tab_link", icon: "link",
                    title: "Copy Tab Link", shortcut: "",
                    run: { (NSApp.delegate as? AppDelegate)?.copyLink(to: state, tab: state.chosenTab) }),
            Command(id: "rename_tab", icon: "pencil",
                    title: "Rename Tab", shortcut: "",
                    run: {
                        if let t = state.chosenTab {
                            state.beginRename(t)
                        }
                    }),
            Command(id: "tab_window", icon: "macwindow.on.rectangle",
                    title: state.isOut ? "Bring Tab Back" : "Move Tab to New Window",
                    subtitle: state.isOut ? "Into the window it belongs to" : "It keeps its place in this one", shortcut: "",
                    run: { (NSApp.delegate as? AppDelegate)?.moveTabToWindow(nil) }),
            Command(id: "split_v", icon: "rectangle.split.2x1",
                    title: "Split Right", shortcut: "⌘D",
                    run: { state.splitSelected(direction: .horizontal) }),
            Command(id: "split_h", icon: "rectangle.split.1x2",
                    title: "Split Down", shortcut: "⇧⌘D",
                    run: { state.splitSelected(direction: .vertical) }),
            Command(id: "files", icon: "folder",
                    title: "Files", subtitle: "The folder of this pane, beside it",
                    also: "show file manager browser finder explorer", shortcut: "⇧⌘E",
                    run: { state.showBlock("files") }),
            Command(id: "settings", icon: "slider.horizontal.3",
                    title: "Settings", shortcut: "⌘,",
                    run: { state.toggleSettings() }),
            Command(id: "tabs_orientation", icon: "rectangle.lefthalf.inset.filled",
                    title: "Next Layout", subtitle: "Tabs on top, tabs in sidebar, agents in sidebar",
                    also: "cycle layout horizontal vertical", shortcut: "",
                    run: {
                        withAnimation(Theme.Spring.soft) {
                            state.prefs.cycleTabOrientation()
                        }
                    }),
            Command(id: "permissions", icon: "hand.raised",
                    title: "Permissions…", shortcut: "",
                    run: { PermissionsPanel.shared.show() }),
            Command(id: "quit", icon: "power",
                    title: "Quit Conterm X", shortcut: "",
                    run: { NSApp.terminate(nil) }),
            Command(id: "quit_completely", icon: "power",
                    title: "Quit Completely", shortcut: "⌥⌘Q",
                    run: { (NSApp.delegate as? AppDelegate)?.quitCompletely(nil) }),
            Command(id: "quit_and_end_all", icon: "power",
                    title: "Quit and End All Sessions…", shortcut: "",
                    run: { (NSApp.delegate as? AppDelegate)?.quitAndEndAll(nil) }),
        ]
        // One that is missing there could be neither moved nor hidden.
        assert(Set(list.map(\.id)).subtracting(scripted.map(\.id)) == Set(Self.catalog.map(\.id)))
        // Hidden commands (Settings → Palette) drop out of the ⌘K list;
        // their keyboard shortcuts / menu items still work.
        return reordered(list + editor + placedBeside).filter { !prefs.hiddenPaletteCommands.contains($0.id) }
    }

    private var editor: [Command] {
        guard let (_, isDrawn) = state.editorInFront else { return [] }
        return [Command(id: "editor", icon: isDrawn ? "terminal" : "doc.text",
                        title: isDrawn ? "Show Neovim as a Terminal" : "Show Neovim as an Editor",
                        subtitle: "This pane; what is open stays open", also: "native nvim vim", shortcut: "",
                        run: { state.toggleEditor() })]
    }

    /// A shell on each other machine, and a block of each type there is.
    private var placedBeside: [Command] {
        let here = state.selectedTab?.paneTree.activePane.flatMap(state.host(of:))
        // Nil is this Mac, which a session kept elsewhere has no name for.
        var machines: [String?] = state.host == nil ? [nil] : []
        machines += RemoteHosts.shared.hosts.filter { $0.value.error == nil }.keys.sorted()
        let shells = machines.filter { $0 != here }.map { host in
            Command(id: "split_on.\(host ?? "")", icon: MachineIcons.shared.symbol(host),
                    title: "Split Right on \(host.map { CxRemote.display($0) } ?? "This Mac")",
                    subtitle: "Beside this pane, in the same session", shortcut: "",
                    run: { state.splitSelected(direction: .horizontal, on: host) })
        }
        return shells + BlockModel.choices(on: here).filter { !["files", "review", "todo", "checks", "browser"].contains($0) }.map { type in
            Command(id: "block.\(type)", icon: BlockModel.symbol(of: type), title: BlockModel.name(of: type),
                    subtitle: type == "nvim" ? "Edit files beside this pane" : "A block, beside this pane",
                    also: type == "nvim" ? "show nvim vim editor edit" : "show block \(type)", shortcut: type == "nvim" ? "⌥⌘E" : "",
                    run: { state.showBlock(type) })
        }
    }

    /// Apply `prefs.paletteCommandOrder` to the built-in command list:
    /// IDs the user has explicitly ordered come first (in their
    /// chosen order); everything else follows in built-in order. New
    /// commands shipped in later releases stay visible automatically.
    func reordered(_ all: [Command]) -> [Command] {
        let order = prefs.paletteCommandOrder
        guard !order.isEmpty else { return all }
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        var result: [Command] = []
        var seen = Set<String>()
        for id in order {
            if let c = byID[id] {
                result.append(c)
                seen.insert(id)
            }
        }
        for c in all where !seen.contains(c.id) { result.append(c) }
        return result
    }

    /// Static metadata (id + display title + icon) for every built-in
    /// command, used by the Settings → Palette reorder UI. Kept in
    /// sync with the live `commands` array above by being the same
    /// list of IDs in the same default order.
    static let catalog: [(id: String, title: String, icon: String)] = [
        ("reveal_finder",    "Open in Finder",              "folder"),
        ("open_cursor",      "Open in Cursor",              "cursorarrow"),
        ("open_vscode",      "Open in VS Code",             "chevron.left.forwardslash.chevron.right"),
        ("go_to_session",    "Go to Session",               "arrow.left.arrow.right"),
        ("sessions",         "Sessions",                    "macwindow"),
        ("ssh_hosts",        "Machines",                    "desktopcomputer"),
        ("run_all",          "Run in All Terminals",        "rectangle.split.3x3"),
        ("favorites",        "Favorites",                   "star"),
        ("tab_groups",       "Tab Groups",                  "square.stack.3d.up"),
        ("shell_history",    "Shell History",               "clock.arrow.circlepath"),
        ("clipboard_history", "Clipboard History",          "doc.on.clipboard"),
        ("agents",           "Agents",                      RobotGlyph.iconName),
        ("agent_next",       "Next Agent That Needs You",          "bell.badge"),
        ("agent_changes",    "Review Changes",              "plusminus"),
        ("todo",             "To Do",                       "checklist"),
        ("checks",           "Checks",                      "checkmark.seal"),
        ("browser",          "Browser",                     "globe"),
        ("agent_tools",      "Agent Calls",                 "list.bullet.rectangle"),
        ("briefing",         "While You Were Away",         "sun.horizon"),
        ("new_tab",          "New Tab",                     "plus.square.on.square"),
        ("close_tab",        "Close Tab or Pane",           "xmark.square"),
        ("undo_close",       "Undo Close",                  "arrow.uturn.backward"),
        ("zoom_pane",        "Zoom Pane",                   "arrow.up.left.and.arrow.down.right"),
        ("quick_terminal",   "Quick Terminal",              "rectangle.topthird.inset.filled"),
        ("detach_session",   "Close Window",                "xmark.rectangle"),
        ("rename_session",   "Rename Session",              "character.cursor.ibeam"),
        ("session_history",  "Session Timeline",            "calendar.day.timeline.left"),
        ("share_session",    "Share Session",               "person.2"),
        ("copy_session",     "Copy Session to Another Machine", "macbook.and.iphone"),
        ("rename_tab",       "Rename Tab",                  "pencil"),
        ("tab_window",       "Move Tab to New Window",      "macwindow.on.rectangle"),
        ("copy_session_link", "Copy Session Link",          "link"),
        ("copy_tab_link",    "Copy Tab Link",               "link"),
        ("split_v",          "Split Right",                 "rectangle.split.2x1"),
        ("split_h",          "Split Down",                  "rectangle.split.1x2"),
        ("files",            "Files",                       "folder"),
        ("settings",         "Settings",                    "slider.horizontal.3"),
        ("tabs_orientation", "Next Layout",                 "rectangle.lefthalf.inset.filled"),
        ("permissions",      "Permissions",                 "hand.raised"),
        ("quit",             "Quit",                        "power"),
        ("quit_completely",  "Quit Completely",             "power"),
        ("quit_and_end_all", "Quit and End All Sessions",   "power"),
    ]

    func runCommand(_ command: Command) {
        // Who waits and what runs are led to, and are no picks to learn from.
        if command.id.hasPrefix("waiting.") || command.id.hasPrefix("place.") { state.togglePalette(); command.run(); return }
        guard command.unavailable == nil else { return Sounds.play(.error) }
        // Commands that switch palette mode shouldn't close the
        // palette; omni rows whose run manages palette state itself
        // (ssh/history close it via runInNewTab/runHistory) must not be double-toggled.
        let staysOpen = ["sessions", "agents",
                         "shell_history", "ssh_hosts", "tab_groups",
                         "clipboard_history", "favorites", "run_all"]
        let managesPalette = command.id.hasPrefix("ssh.")
            || command.id.hasPrefix("hist.")
        if !staysOpen.contains(command.id) && !managesPalette {
            state.togglePalette()
        }
        // Selection feeds the frecency ranking.
        FrecencyStore.shared.bump(command.id)
        command.run()
    }

    func runFocusedCommand() {
        if state.palette.inSuggestions, cachedSuggestions.indices.contains(state.palette.suggestion) {
            return runCommand(cachedSuggestions[state.palette.suggestion])
        }
        let list = filteredCommands
        guard !list.isEmpty else { return }
        var i = state.palette.focused % list.count
        if i < 0 { i += list.count }
        runCommand(list[i])
    }

}
