import CxCore
import SwiftUI

/// The palette's non-command modes: sessions, agents (fleet view),
/// tab groups, shell history and SSH hosts.
extension CommandPalette {
    // MARK: - Sessions mode

    /// One row in the sessions list: a single pane somewhere across
    /// all open windows. Sorted so the current pane comes first,
    /// then the rest of the current tab's panes, then other tabs in
    /// this window, then other windows.
    struct SessionRow: Identifiable {
        let id: UUID            // pane.id
        let windowIndex: Int    // 1-based
        let tabIndex: Int       // 1-based within its window
        let paneIndex: Int      // 1-based within its tab (matches ⌥N)
        let paneCount: Int      // total panes in this tab
        let tabLabel: String
        let dirLabel: String    // friendly cwd ("~/Documents/...")
        let remoteHost: String? // non-nil when SSH'd
        let isActive: Bool      // currently active in its window
        let isCurrent: Bool     // current pane in current window
        let session: String?    // the name the user gave its session
        let groupID: UUID?      // tab group membership, nil = ungrouped
        weak var window: NSWindow?
        weak var pane: Pane?
        weak var owningState: AppState?
        weak var owningTab: Tab?
    }


    var allSessions: [SessionRow] {
        guard let appDelegate = NSApp.delegate as? AppDelegate else { return [] }
        var rows: [SessionRow] = []
        let currentState = state
        for (wi, wc) in appDelegate.windows.enumerated() {
            for (ti, tab) in wc.state.tabs.enumerated() {
                let leaves = tab.paneTree.root.leaves()
                for (pi, pane) in leaves.enumerated() {
                    let isActive = (tab.paneTree.activePaneID == pane.id)
                                && (wc.state.selectedID == tab.id || wc.state.isAway(tab))
                    let isCurrent = (wc.state.shower(of: tab) === currentState) && isActive
                    rows.append(SessionRow(
                        id: pane.id,
                        windowIndex: wi + 1,
                        tabIndex: ti + 1,
                        paneIndex: pi + 1,
                        paneCount: leaves.count,
                        tabLabel: TabName(tab, pane: pane).main,
                        dirLabel: friendlyDirLabel(for: pane.cwd),
                        remoteHost: pane.remoteHost,
                        isActive: isActive,
                        isCurrent: isCurrent,
                        session: wc.state.sessionLabel,
                        groupID: tab.groupID,
                        window: wc.window,
                        pane: pane,
                        owningState: wc.state,
                        owningTab: tab
                    ))
                }
            }
        }
        // Sort: group order first (defined-in-store order, ungrouped
        // last), then within a group: current → active → tab/pane
        // order. Section headers in the view are emitted at the
        // boundaries.
        return rows.sorted { a, b in
            let ga = groupSortKey(a.groupID)
            let gb = groupSortKey(b.groupID)
            if ga != gb { return ga < gb }
            if a.isCurrent != b.isCurrent { return a.isCurrent }
            if a.isActive  != b.isActive  { return a.isActive }
            if a.windowIndex != b.windowIndex { return a.windowIndex < b.windowIndex }
            if a.tabIndex    != b.tabIndex    { return a.tabIndex < b.tabIndex }
            return a.paneIndex < b.paneIndex
        }
    }

    /// Stable sort key for a session's group: position in the store's
    /// group order; ungrouped sessions get a large key so they fall
    /// to the bottom of the list.
    func groupSortKey(_ gid: UUID?) -> Int {
        guard let gid else { return Int.max }
        return tabGroups.groups.firstIndex(where: { $0.id == gid }) ?? (Int.max - 1)
    }

    var filteredSessions: [SessionRow] {
        let all = allSessions
        guard !query.isEmpty else { return all }
        let q = query.lowercased()
        return all.filter { row in
            row.tabLabel.lowercased().contains(q) ||
            row.dirLabel.lowercased().contains(q) ||
            (row.session?.lowercased().contains(q) ?? false) ||
            (row.remoteHost?.lowercased().contains(q) ?? false)
        }
    }

    @ViewBuilder var sessionsView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    let rows = filteredSessions
                    // Only emit section headers when there's actually
                    // more than one bucket to look at — a window with
                    // zero groups + only ungrouped panes shouldn't get
                    // a redundant "Ungrouped" header.
                    let showSections = anyGroupsPresent(rows)
                    if !showSections, !rows.isEmpty { PaletteSectionCaption(text: "Open") }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if showSections,
                           index == 0
                           || rows[index - 1].groupID != row.groupID {
                            sessionSectionHeader(
                                groupID: row.groupID,
                                count: rows[index..<rows.count]
                                    .prefix(while: { $0.groupID == row.groupID })
                                    .count
                            )
                            .id("ses-header-\(row.groupID?.uuidString ?? "none")")
                        }
                        SessionRowView(
                            row: row,
                            groupColor: row.groupID.flatMap { gid in
                                tabGroups.group(id: gid).map {
                                    TabGroup.color(forKey: $0.colorKey)
                                }
                            },
                            isFocused: index == state.palette.focused
                        )
                        .id("ses-\(index)")
                        .onTapGesture { jump(to: row) }
                        .onHover { hovering in
                            if hovering && state.palette.hoverArmed {
                                state.palette.focused = index
                            }
                        }
                        .contextMenu { sessionGroupMenu(for: row) }
                    }
                    if rows.isEmpty {
                        emptyNote("No open panes")
                    }
                }
                .paletteList()
            }
            .frame(maxHeight: listMaxHeight)
            .onChange(of: state.palette.focused) { _, i in
                proxy.scrollTo("ses-\(i)")
            }
        }
    }

    func anyGroupsPresent(_ rows: [SessionRow]) -> Bool {
        // Show section headers if at least one row has a group.
        // A single-section "Ungrouped" header is just noise.
        rows.contains { $0.groupID != nil }
    }

    // MARK: - Agents mode (fleet view)

    /// Every pane with a live agent, across all windows. Sorted so
    /// the agents that need a human come first, then the ones still
    /// working, then the ones sitting ready; within a phase, stable
    /// window → tab → pane order.
    var allAgents: [SessionRow] {
        allSessions
            .filter { ($0.pane?.agent.phase ?? .idle) != .idle }
            .sorted { a, b in
                let pa = phaseRank(a.pane?.agent.phase ?? .idle)
                let pb = phaseRank(b.pane?.agent.phase ?? .idle)
                if pa != pb { return pa < pb }
                if a.windowIndex != b.windowIndex { return a.windowIndex < b.windowIndex }
                if a.tabIndex    != b.tabIndex    { return a.tabIndex < b.tabIndex }
                return a.paneIndex < b.paneIndex
            }
    }

    func phaseRank(_ p: AgentStatus.Phase) -> Int {
        switch p {
        case .attention:   return 0
        case .working:     return 1
        case .interrupted: return 2
        case .ready:       return 3
        case .idle:        return 4
        }
    }

    var filteredAgents: [SessionRow] {
        let rows = allAgents
        guard !query.isEmpty else { return rows }
        let q = query.lowercased()
        return rows.filter { row in
            row.tabLabel.lowercased().contains(q)
            || row.dirLabel.lowercased().contains(q)
            || (row.remoteHost?.lowercased().contains(q) ?? false)
            || (row.pane?.agent.tool.displayName.lowercased().contains(q) ?? false)
        }
    }

    @ViewBuilder var agentsView: some View {
        let rows = filteredAgents
        if rows.isEmpty {
            emptyNote("No agents running")
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            if let pane = row.pane {
                                PaletteAgentRow(
                                    pane: pane,
                                    row: row,
                                    isFocused: index == state.palette.focused
                                )
                                .id("agent-\(index)")
                                .onTapGesture { jump(to: row) }
                                .onHover { hovering in
                                    if hovering && state.palette.hoverArmed {
                                        state.palette.focused = index
                                    }
                                }
                            }
                        }
                    }
                    .paletteList()
                }
                .frame(maxHeight: listMaxHeight)
                .onChange(of: state.palette.focused) { _, i in
                    proxy.scrollTo("agent-\(i)")
                }
            }
        }
    }

    func jumpToFocusedAgent() {
        let rows = filteredAgents
        guard !rows.isEmpty else { return }
        var i = state.palette.focused % rows.count
        if i < 0 { i += rows.count }
        jump(to: rows[i])
    }

    // MARK: - Groups mode (manage tab groups)

    var groupsHeader: some View {
        HStack(spacing: 10) {
            token
            Spacer()
            DropButton(title: "New Group", symbol: "plus") { _ = tabGroups.create() }
        }
        .padding(.horizontal, PaletteMetrics.fieldInset)
        .frame(height: PaletteMetrics.fieldHeight)
    }

    @ViewBuilder var groupsView: some View {
        ScrollView {
            VStack(spacing: 0) {
                if tabGroups.groups.isEmpty {
                    emptyNote("No groups yet. Make one here, or right-click a tab.")
                } else {
                    ForEach(Array(tabGroups.groups.enumerated()), id: \.element.id) { index, group in
                        GroupManageRow(
                            group: group,
                            tabs: tabs(inGroup: group.id),
                            isFirst: index == 0,
                            isLast: index == tabGroups.groups.count - 1,
                            onRecolor: { tabGroups.cycleColor(group.id) },
                            onRename:  { newName in tabGroups.rename(group.id, to: newName) },
                            onMoveUp:  { withAnimation(Theme.Spring.snappy) { tabGroups.move(group.id, by: -1) } },
                            onMoveDown:{ withAnimation(Theme.Spring.snappy) { tabGroups.move(group.id, by: 1) } },
                            onDelete:  { withAnimation(Theme.Spring.snappy) { tabGroups.delete(group.id) } },
                            onRemoveTab: { tab in
                                withAnimation(Theme.Spring.snappy) {
                                    tabGroups.assign(tab, to: nil)
                                }
                            }
                        )
                    }
                }
            }
            .paletteList()
        }
        .frame(maxHeight: listMaxHeight)
    }

    /// Tabs (across all windows) assigned to a group, in window/tab order.
    func tabs(inGroup id: UUID) -> [Tab] {
        guard let appDelegate = NSApp.delegate as? AppDelegate else { return [] }
        var result: [Tab] = []
        for wc in appDelegate.windows {
            for tab in wc.state.tabs where tab.groupID == id { result.append(tab) }
        }
        return result
    }

    /// Right-click menu on a session row: move the row's TAB into a
    /// group, spin off a new group, or remove it from its group. Group
    /// membership lives on `Tab.groupID`; changes go through
    /// `TabGroupStore.assign`, which republishes the store so the
    /// palette (which observes it) recomputes immediately.
    @ViewBuilder
    func sessionGroupMenu(for row: SessionRow) -> some View {
        if let tab = row.owningTab {
            // Tab groups are TAB-level, not pane-level: every pane in
            // this tab moves together. The menu says "tab" + names the
            // tab so it's clear you're grouping the whole tab, even
            // though you right-clicked one of its panes.
            Menu("Tab “\(tab.title)”") {
                Text(row.paneCount > 1
                     ? "Grouping moves all \(row.paneCount) panes in this tab"
                     : "Add this tab to a group")
                Divider()
                if !tabGroups.groups.isEmpty {
                    ForEach(tabGroups.groups) { g in
                        Button {
                            tabGroups.assign(tab, to: g.id)
                        } label: {
                            Label("Move to “\(g.name)”", systemImage: "circle.fill")
                        }
                    }
                    Divider()
                }
                Button("New Group from This Tab") {
                    let g = tabGroups.create()
                    tabGroups.assign(tab, to: g.id)
                }
                if let gid = tab.groupID, tabGroups.group(id: gid) != nil {
                    Divider()
                    Button("Edit Group…") {
                        beginGroupEdit(gid)
                    }
                    Button("Remove from Group") {
                        tabGroups.assign(tab, to: nil)
                    }
                }
            }
        }
    }

    /// Close the palette, then open the group rename/color/delete
    /// overlay. Deferred so the palette's dismissal doesn't fight the
    /// overlay for first responder.
    func beginGroupEdit(_ gid: UUID) {
        if state.paletteOpen { state.togglePalette() }
        DispatchQueue.main.async { state.beginRenameGroup(gid) }
    }

    @ViewBuilder
    func sessionSectionHeader(groupID: UUID?, count: Int) -> some View {
        let group = groupID.flatMap { tabGroups.group(id: $0) }
        HStack(spacing: 6) {
            if let group { DropGem(color: TabGroup.color(forKey: group.colorKey)) }
            Text(group?.name ?? "Ungrouped")
                .font(.system(size: 11, weight: .semibold))
            Text("\(count)")
                .font(.system(size: 11))
                .monospacedDigit()
            Spacer()
            // Edit affordance — only on real groups. Opens the
            // rename / color / delete overlay. Discoverable click
            // target alongside the right-click menu below.
            if let gid = groupID, group != nil {
                Button {
                    beginGroupEdit(gid)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 24, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .help("Rename, recolor, or delete this group")
                .accessibilityLabel("Edit group")
                .panelStop("edit " + gid.uuidString, "Edit group \(group?.name ?? "")", in: Capsule()) { beginGroupEdit(gid) }
            }
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, PaletteMetrics.rowInset)
        .padding(.top, 9)
        .padding(.bottom, 4)
        .contentShape(Rectangle())
        .contextMenu {
            if let gid = groupID, group != nil {
                Button("Edit Group…") { beginGroupEdit(gid) }
            }
        }
    }

    func jumpToFocusedSession() {
        let rows = filteredSessions
        let count = rows.count
        guard count > 0 else { return }
        var i = state.palette.focused % count
        if i < 0 { i += count }
        jump(to: rows[i])
    }

    func jump(to row: SessionRow) {
        // Close palette FIRST so focus can land on the pane.
        state.togglePalette()
        if let s = row.owningState, let tab = row.owningTab, let pane = row.pane {
            s.reveal(tab, pane)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: - Shell history mode

    /// Loaded once at palette open from `~/.zsh_history` / `~/.bash_history`.
    /// Static so the parse cost happens at most once per process.
    static let history: [HistoryEntry] = ShellHistory.loadAll()

    var filteredShellHistory: [HistoryEntry] {
        guard !query.isEmpty else { return Self.history }
        let q = query.lowercased()
        return Self.history.filter { $0.command.lowercased().contains(q) }
    }

    @ViewBuilder var shellHistoryView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    let rows = filteredShellHistory
                    ForEach(Array(rows.prefix(500).enumerated()), id: \.element.id) { index, entry in
                        historyRow(entry: entry,
                                    isFocused: index == state.palette.focused)
                            .id("hist-\(index)")
                            .onTapGesture { runHistory(entry) }
                            .onHover { hovering in
                                if hovering && state.palette.hoverArmed {
                                state.palette.focused = index
                            }
                            }
                    }
                    if rows.isEmpty {
                        emptyNote("No shell history found in ~/.zsh_history or ~/.bash_history")
                    }
                }
                .paletteList()
            }
            .frame(maxHeight: listMaxHeight)
            .onChange(of: state.palette.focused) { _, i in
                proxy.scrollTo("hist-\(i)")
            }
        }
    }

    @ViewBuilder
    func historyRow(entry: HistoryEntry, isFocused: Bool) -> some View {
        PaletteLine(symbol: "clock.arrow.circlepath", title: entry.command, code: true) {}
            .paletteRow(isFocused: isFocused)
    }

    func runFocusedHistoryEntry() {
        let rows = filteredShellHistory
        guard !rows.isEmpty else { return }
        var i = state.palette.focused % rows.count
        if i < 0 { i += rows.count }
        runHistory(rows[i])
    }

    func runHistory(_ entry: HistoryEntry) {
        state.togglePalette()
        Self.runInActivePane(state: state, command: entry.command)
    }

    // MARK: - Clipboard mode

    var filteredClipboard: [ClipboardHistory.Entry] {
        let all = ClipboardHistory.shared.entries
        guard !query.isEmpty else { return all }
        let q = query.lowercased()
        return all.filter { $0.text.lowercased().contains(q) }
    }

    @ViewBuilder var clipboardView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    let rows = filteredClipboard
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, entry in
                        clipboardRow(entry: entry,
                                     isFocused: index == state.palette.focused)
                            .id("clip-\(index)")
                            .onTapGesture { pasteClipboard(entry) }
                            .onHover { hovering in
                                if hovering && state.palette.hoverArmed {
                                    state.palette.focused = index
                                }
                            }
                    }
                    if rows.isEmpty {
                        emptyNote("Nothing copied from a pane yet")
                    } else if query.isEmpty {
                        Button {
                            ClipboardHistory.shared.clear()
                        } label: {
                            PaletteLine(symbol: "trash", title: "Clear History") {}
                                .paletteRow(isFocused: false)
                        }
                        .buttonStyle(.press)
                        .panelStop("clear", "Clear History", in: RoundedRectangle(cornerRadius: PaletteMetrics.rowRadius, style: .continuous)
                            .inset(by: 6)) { ClipboardHistory.shared.clear() }
                        .id("clear")
                    }
                }
                .paletteList()
            }
            .frame(maxHeight: listMaxHeight)
            .onChange(of: state.palette.focused) { _, i in
                proxy.scrollTo("clip-\(i)")
            }
            .onChange(of: state.palette.stops.at) { _, at in if let at { proxy.scrollTo(at) } }
        }
    }

    @ViewBuilder
    func clipboardRow(entry: ClipboardHistory.Entry,
                      isFocused: Bool) -> some View {
        PaletteLine(symbol: "doc.on.clipboard", title: entry.preview, code: true) {
            HStack(spacing: 12) {
                if entry.lineCount > 1 { Text("\(entry.lineCount) lines") }
                Text(Self.clipRelative.localizedString(for: entry.at, relativeTo: Date()))
            }
        }
        .paletteRow(isFocused: isFocused)
    }

    static let clipRelative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    func pasteFocusedClipboardEntry() {
        let rows = filteredClipboard
        guard !rows.isEmpty else { return }
        var i = state.palette.focused % rows.count
        if i < 0 { i += rows.count }
        pasteClipboard(rows[i])
    }

    /// Re-arm the system clipboard with the entry and paste it into
    /// the focused pane (bracketed, no trailing newline — nothing runs
    /// until the user hits Return).
    func pasteClipboard(_ entry: ClipboardHistory.Entry) {
        state.togglePalette()
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(entry.text, forType: .string)
        _ = state.selectedTab?.paneTree.activePane?.content?.insert(entry.text)
    }

    // MARK: - SSH hosts mode

    /// Parsed once per process from ~/.ssh/config (and any Include
    /// files). If the user edits ssh config, a Conterm X restart picks
    /// up the change.
    static let sshHosts: [SSHHost] = SSHHosts.loadAll()

    struct SSHRow: Identifiable, Hashable {
        enum Way { case session, ssh, signIn }
        let host: SSHHost
        let isRecent: Bool
        /// To its sessions, to a shell of its own in a new tab, or not a
        /// machine yet but the way to some.
        var way = Way.ssh
        var id: String { "\(way)-" + (isRecent ? "r-" : "a-") + host.alias }
        var section: String {
            switch way {
            case .signIn: "Tailscale"
            case .session: "With Conterm X"
            case .ssh: isRecent ? "Recent, over SSH" : "Over SSH"
            }
        }
    }
    /// The row for this Mac, which has no name to connect to.
    private static let thisMac = "This Mac"

    /// Last computed rows, held across palette opens so a reopen shows
    /// the list immediately while the refresh runs behind it.
    nonisolated(unsafe) static var lastSSHRows: [SSHRow] = []

    /// Builds the full SSH row list: recents from shell history and
    /// palette clicks, followed by the remaining `~/.ssh/config`
    /// hosts. Reads several history files, so it never runs on the main
    /// thread — see `refreshSSHRowsIfNeeded()`.
    nonisolated static func computeAllSSHRows() -> [SSHRow] {
        let hostByAlias = Dictionary(uniqueKeysWithValues:
            Self.sshHosts.map { ($0.alias, $0) })
        var seen = Set<String>()
        var recents: [String] = []
        // A history has what was typed, such as a variable in place of a name.
        for alias in SSHHistory.recentTargets() + SSHRecents.load() where CxRemote.isValid(alias) {
            if seen.insert(alias).inserted { recents.append(alias) }
        }
        let recentRows = recents.map { alias -> SSHRow in
            let host = hostByAlias[alias] ?? SSHHost(alias: alias, hostname: nil)
            return SSHRow(host: host, isRecent: true)
        }
        let recentSet = Set(recents)
        let restRows = Self.sshHosts
            .filter { !recentSet.contains($0.alias) && CxRemote.isValid($0.alias) }
            .map { SSHRow(host: $0, isRecent: false) }
        return recentRows + restRows
    }

    /// Rebuilds `cachedAllSSHRows` from the latest shell history and
    /// `~/.ssh/config`. Called each time the palette opens, so the work
    /// happens off the main thread: parsing a long shell history is the
    /// difference between the palette appearing this frame or two frames
    /// from now. The previous rows show meanwhile.
    /// Those whose sessions can be gone to: this Mac from a window that shows
    /// another, the ones on the tailnet, and those used before.
    var sessionRows: [SSHRow] {
        func row(_ name: String, _ detail: String?) -> SSHRow { SSHRow(host: SSHHost(alias: name, hostname: detail), isRecent: true, way: .session) }
        var rows = state.host == nil ? [] : [row(Self.thisMac, nil)]
        let near = TailnetModel.shared.machines.filter { $0.state == .ready && $0.host != state.host }
        rows += near.map { row($0.host, $0.os == "macOS" ? "Mac" : $0.os.capitalized) }
        let listed = Set(near.map(\.host))
        rows += RemoteHosts.shared.hosts.filter { !listed.contains($0.key) && $0.key != state.host }.sorted { $0.key < $1.key }
            .map { row($0.key, $0.value.error == nil ? nil : "Couldn't be reached") }
        if TailnetModel.shared.offersSignIn {
            rows.append(SSHRow(host: SSHHost(alias: "Sign in with Tailscale", hostname: "Reach your other machines, with nothing else to install"),
                               isRecent: false, way: .signIn))
        }
        return rows
    }

    func refreshSSHRowsIfNeeded() {
        TailnetModel.shared.refresh()
        if cachedAllSSHRows.isEmpty { cachedAllSSHRows = Self.lastSSHRows }
        Task.detached(priority: .userInitiated) {
            let rows = Self.computeAllSSHRows()
            await MainActor.run {
                Self.lastSSHRows = rows
                cachedAllSSHRows = rows
                // The suggestions can hold ssh rows.
                refreshSuggestions()
            }
        }
    }

    var filteredSSHRows: [SSHRow] {
        let all = sessionRows + cachedAllSSHRows
        guard !query.isEmpty else { return all }
        let q = query.lowercased()
        let found = all.filter { row in
            row.host.alias.lowercased().contains(q) ||
            (row.host.hostname?.lowercased().contains(q) ?? false)
        }
        guard found.isEmpty, let way = Self.way(toTyped: query) else { return found }
        return [SSHRow(host: SSHHost(alias: query, hostname: nil), isRecent: false, way: way)]
    }

    /// How to reach a host that no list has. Its name becomes part of a
    /// command, so it is held to what names and addresses are made of.
    nonisolated static func way(toTyped name: String) -> SSHRow.Way? {
        if CxRemote.tailnetName(name) != nil { return CxRemote.isValid(name) ? .session : nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_@:%")
        return CxRemote.isValid(name) && name.unicodeScalars.allSatisfy(allowed.contains) ? .ssh : nil
    }

    @ViewBuilder var sshHostsView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    let rows = filteredSSHRows
                    if rows.isEmpty {
                        emptyNote(query.isEmpty ? "No machines yet. Type the name of one to connect over SSH" : "Nothing matches")
                    } else {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            // A header where the section changes.
                            if index == 0 || row.section != rows[index - 1].section {
                                sshSectionHeader(row.section)
                            }
                            sshHostRow(row: row,
                                       isFocused: index == state.palette.focused)
                                .id("ssh-\(index)")
                                .onTapGesture {
                                    state.palette.withOption = NSEvent.modifierFlags.contains(.option)
                                    choose(row)
                                }
                                .contextMenu {
                                    if row.way == .ssh { Button("Open Its Sessions") { goTo(row.host.alias) } }
                                    if row.way != .signIn, row.host.alias != Self.thisMac {
                                        Button("New Session There") { startSession(on: row.host.alias) }
                                    }
                                }
                                .onHover { hovering in
                                    if hovering && state.palette.hoverArmed {
                                state.palette.focused = index
                            }
                                }
                        }
                    }
                }
                .paletteList()
            }
            .frame(maxHeight: listMaxHeight)
            .onChange(of: state.palette.focused) { _, i in
                proxy.scrollTo("ssh-\(i)")
            }
        }
    }

    func sshSectionHeader(_ label: String) -> some View {
        PaletteSectionCaption(text: label)
    }

    @ViewBuilder
    func sshHostRow(row: SSHRow, isFocused: Bool) -> some View {
        Group {
            let detail = row.host.hostname == row.host.alias ? nil : row.host.hostname
            switch row.way {
            case .signIn: PaletteLine(title: row.host.alias, detail: detail) { TailscaleMark(size: 14) } trailing: {}
            case .session: PaletteLine(symbol: MachineIcons.shared.symbol(row.host.alias), title: CxRemote.display(row.host.alias), detail: detail) {}
            case .ssh:
                PaletteLine(symbol: "globe", title: row.host.alias, detail: detail) {
                    if isFocused {
                        Button("⌥↩ Its sessions") { goTo(row.host.alias) }
                            .buttonStyle(.press)
                            .help("Keep the shells there in sessions, with Conterm X on that machine")
                    }
                }
            }
        }
            .paletteRow(isFocused: isFocused)
    }

    func connectFocusedSSHHost() {
        let rows = filteredSSHRows
        guard !rows.isEmpty else { return }
        var i = state.palette.focused % rows.count
        if i < 0 { i += rows.count }
        choose(rows[i])
    }

    private func choose(_ row: SSHRow) {
        switch row.way {
        case .signIn:
            // Settings shows how it goes, and is where it can be stopped.
            state.togglePalette()
            SettingsModel.shared.show(at: .entry(.tailscaleAccount))
            TailnetModel.shared.startSignIn()
        case .session where row.host.alias == Self.thisMac:
            state.togglePalette()
            (NSApp.delegate as? AppDelegate)?.connect(to: nil, instead: state)
        case .session: goTo(row.host.alias)
        case .ssh: state.palette.withOption ? goTo(row.host.alias) : connectToSSHHost(row.host)
        }
    }

    func connectToSSHHost(_ host: SSHHost) {
        // Over Tailscale there is no ssh to run; it is a session there.
        if CxRemote.tailnetName(host.alias) != nil { return goTo(host.alias) }
        guard CxRemote.isValid(host.alias) else { return Sounds.play(.error) }
        SSHRecents.push(host.alias)
        Self.runInNewTab(state: state, command: "ssh \(Upload.quoted(host.alias))")
    }

    // MARK: - Sending shell commands into a pane

    /// Open a new tab and run `command` in its shell once the surface has
    /// mounted and its shell is ready. Mounting is a few runloop ticks; shell
    /// readiness is not observable, so `launchCommandDelay` waits it out.
    @MainActor
    static func runInNewTab(state: AppState, command: String) {
        state.togglePalette()
        openTab(in: state, running: command)
    }
    @MainActor
    private static func openTab(in state: AppState, running command: String) {
        let tab = state.addTab()
        // Pane controller mounts via SwiftUI's NSViewRepresentable
        // lifecycle; retry every 50ms until it's there.
        var attempts = 0
        @MainActor func attempt() {
            attempts += 1
            if let pane = tab.paneTree.activePane,
               let ctrl = pane.controller {
                // Surface-mounted ≠ shell-ready: a heavy rc may still be
                // loading. Wait out the launch delay, then paste the whole
                // line atomically — char-by-char typeText races libghostty's
                // input and drops characters.
                let delay = state.prefs.launchCommandDelay
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    ctrl.sendText(command)
                    ctrl.sendReturn()
                }
                return
            }
            if attempts < 30 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    Task { @MainActor in attempt() }
                }
            }
        }
        attempt()
    }

    /// Run `command` in the currently-active pane of the selected tab.
    /// Newline appended so the shell executes it. A pane without a shell leaves
    /// it to a new tab.
    @MainActor
    static func runInActivePane(state: AppState, command: String) {
        guard let pane = state.selectedTab?.paneTree.activePane, pane.content != nil else { return }
        guard let ctrl = pane.controller else { return openTab(in: state, running: command) }
        ctrl.typeText(command)
        ctrl.sendReturn()
    }

    /// Type `text` into the active pane WITHOUT a newline — used by
    /// results that compose into the prompt (calculator answers,
    /// file paths) rather than execute.
    @MainActor
    static func insertInActivePane(state: AppState, text: String) {
        guard let content = state.selectedTab?.paneTree.activePane?.content else { return }
        if let terminal = content as? Ghostty.SurfaceController { terminal.typeText(text) } else { _ = content.insert(text) }
    }
}
