import SwiftUI

/// Command palette, opened with ⌘K on the command list; some commands
/// switch it to a list of their own (`AppState.PaletteMode`).
///
/// Arrow keys + Enter + Esc throughout. Esc unwinds one level
/// (list → commands → closed).
///
/// The shape Spotlight has since macOS 27 (`PaletteMetrics`): the field is a
/// capsule of its own, and what it finds hangs under it in a second panel
/// that hugs its rows. At rest that panel offers the lists to search in.
struct CommandPalette: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var prefs: Preferences
    @State var query: String = ""
    @FocusState var queryFocused: Bool
    /// Cached SSH rows. Refreshed when the user enters SSH mode in
    /// the palette so scrolling and filtering use an in-memory list
    /// instead of re-parsing the shell-history file on every body
    /// re-eval.
    @State var cachedAllSSHRows: [SSHRow] = []
    /// Omni-search results for the current non-empty query, recomputed
    /// only when `query` changes (see `onChange(of: query)`). The body
    /// re-renders on every focus-index move (arrow keys); reading this
    /// cache instead of calling `omniResults` keeps that navigation off
    /// the fuzzy-match + frecency-sort path.
    @State var cachedOmniResults: [Command] = []
    /// Index range of the "Recently used" top-picks band within
    /// `cachedOmniResults`, so the list can head its sections. nil when no row has been picked before.
    @State var cachedRecentBand: Range<Int>? = nil
    /// The learned picks that lead the list at rest. Taken when the palette
    /// opens and again once the SSH hosts are read, not per render.
    @State var cachedSuggestions: [Command] = []
    /// How tall the current list is, which the panel hugs.
    @State var listHeight: CGFloat = 0
    /// Refreshed each time the palette opens: SSH rows (history +
    /// ~/.ssh/config) and the active pane's directory listing, newest
    /// first. Cached so per-keystroke filtering never touches disk.
    @State var cachedCwdFiles: [CwdFile] = []
    /// Settings match-table, built lazily once per palette open; per
    /// keystroke it is only filtered, and rows materialize per match.
    @State var cachedSettingsItems: [SettingsItem] = []
    /// Every pane and whether it takes a run-in-all command, surveyed when
    /// that mode opens; the run itself surveys again.
    @State var cachedRunAllTargets: [RunAllTerminals.Target] = []
    @ObservedObject var favorites = FavoritesStore.shared
    @ObservedObject var detached = DetachedSessions.shared

    @EnvironmentObject var tabGroups: TabGroupStore

    var body: some View {
        VStack(spacing: PaletteMetrics.gap) {
            topBar
                .frame(width: PaletteMetrics.width)
                .glassPanel(corner: PaletteMetrics.fieldHeight / 2)
            modeContent
                .onPreferenceChange(PaletteListHeight.self) { listHeight = $0 }
                .frame(width: PaletteMetrics.width)
                .glassPanel(corner: PaletteMetrics.corner)
        }
        .onAppear {
            query = ""; state.paletteFocusedIndex = 0
            // Focus the field on the next runloop turn — claiming it
            // synchronously races the field's mount and loses, leaving
            // the bar deaf until clicked. The delayed retry covers the
            // slower first present of the panel.
            DispatchQueue.main.async {
                queryFocused = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                queryFocused = true
            }
            if state.paletteMode == .sshHosts { refreshSSHRowsIfNeeded() }
            if state.paletteMode == .runAll { refreshRunAllTargets() }
            // These search across hosts + cwd files too.
            if [.commands, .actions].contains(state.paletteMode) { refreshOmniSources() }
        }
        .onChange(of: state.paletteMode) { _, mode in
            // Mode change resets query + focus.
            query = ""
            state.paletteFocusedIndex = 0
            DispatchQueue.main.async {
                queryFocused = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                queryFocused = true
            }
            if mode == .sshHosts { refreshSSHRowsIfNeeded() }
            if mode == .runAll { refreshRunAllTargets() }
            if [.commands, .actions].contains(mode) { refreshOmniSources() }
        }
        .onChange(of: query) { _, q in
            // Recompute the omni cache once per keystroke — the only place
            // the query-dependent results change. Sources (cwd files, SSH
            // rows) are refreshed on open / mode-change, before any typing.
            if q.isEmpty {
                cachedOmniResults = []
                cachedRecentBand = nil
            } else {
                let r = omniResults(for: q)
                cachedOmniResults = r.rows
                cachedRecentBand = r.recentBand
            }
            state.paletteFocusedIndex = 0
        }
        .onChange(of: state.paletteFocusedIndex) { _, _ in
            clampFocus()
        }
        .onChange(of: state.paletteRunTick) { _, _ in handleEnter() }
        .onChange(of: state.paletteEscTick) { _, _ in handleEsc() }
        .onChange(of: state.paletteDeleteTick) { _, _ in handleDelete() }
    }

    func handleDelete() {
        switch state.paletteMode {
        case .favorites:
            removeFocusedFavorite()
        default:
            break
        }
    }

    /// The mode's input field, or the groups header.
    @ViewBuilder var topBar: some View {
        switch state.paletteMode {
        case .groups: groupsHeader
        case .commands: searchBar(placeholder: "Search or Run")
        case .actions: searchBar(placeholder: "Search commands")
        case .sessions: searchBar(placeholder: "Search by tab, folder or host")
        case .agents: searchBar(placeholder: "Search by agent, tab or folder")
        case .shellHistory: searchBar(placeholder: "Search shell history")
        case .sshHosts: searchBar(placeholder: state.pickingSessionHost ? "Start a session on…" : "Search hosts")
        case .clipboard: searchBar(placeholder: "Search recent copies")
        case .favorites: searchBar(placeholder: "Run a favorite, or type a command to save")
        case .runAll: searchBar(placeholder: "Command to run in every terminal")
        }
    }

    /// What the mode is called and drawn with in the field's token. Nil for
    /// the command list, which is where Escape leads back to.
    private var modeToken: (title: String, symbol: String)? {
        switch state.paletteMode {
        case .commands: nil
        case .actions: ("Commands", "command")
        case .sessions: ("Sessions", "macwindow")
        case .agents: ("Agents", "sparkles")
        case .shellHistory: ("History", "clock")
        case .sshHosts: ("Hosts", "network")
        case .clipboard: ("Clipboard", "doc.on.clipboard")
        case .groups: ("Tab Groups", "square.stack")
        case .favorites: ("Favorites", "star")
        case .runAll: ("Run in All", "rectangle.split.3x3")
        }
    }

    /// The current mode's list or editor, without its surface.
    var modeContent: some View {
        VStack(spacing: 0) {
            switch state.paletteMode {
            case .commands, .actions:
                commandsView
            case .sessions:
                sessionsView
            case .agents:
                agentsView
            case .shellHistory:
                shellHistoryView
            case .sshHosts:
                sshHostsView
            case .clipboard:
                clipboardView
            case .groups:
                groupsView
            case .favorites:
                favoritesView
            case .runAll:
                runAllView
            }
        }
    }

    // MARK: - Esc / Enter handling

    func handleEsc() {
        switch state.paletteMode {
        case .commands:
            state.togglePalette()
        case .actions, .sessions:
            withAnimation(Theme.Spring.snappy) { state.paletteMode = .commands }
        case .agents:
            withAnimation(Theme.Spring.snappy) { state.paletteMode = .commands }
        case .shellHistory:
            withAnimation(Theme.Spring.snappy) { state.paletteMode = .commands }
        case .sshHosts:
            withAnimation(Theme.Spring.snappy) { state.paletteMode = .commands }
        case .clipboard:
            withAnimation(Theme.Spring.snappy) { state.paletteMode = .commands }
        case .groups, .favorites, .runAll:
            withAnimation(Theme.Spring.snappy) { state.paletteMode = .commands }
        }
    }

    func handleEnter() {
        switch state.paletteMode {
        case .commands, .actions: runFocusedCommand()
        case .sessions:        jumpToFocusedSession()
        case .agents:          jumpToFocusedAgent()
        case .shellHistory:    runFocusedHistoryEntry()
        case .sshHosts:        connectFocusedSSHHost()
        case .clipboard:       pasteFocusedClipboardEntry()
        case .groups:          break  // managed via inline buttons
        case .favorites:       runFocusedFavorite()    
        case .runAll:          runInAllTerminals()     
        }
    }

    func clampFocus() {
        let count: Int
        switch state.paletteMode {
        case .commands, .actions: count = filteredCommands.count
        case .sessions:  count = filteredSessions.count + filteredDetached.count
        case .agents:    count = filteredAgents.count
        case .shellHistory: count = filteredShellHistory.count
        case .sshHosts:     count = filteredSSHRows.count
        case .clipboard:    count = filteredClipboard.count
        case .favorites:    count = favoriteRowCount
        case .runAll:       count = 1
        case .groups:    return
        }
        guard count > 0 else { state.paletteFocusedIndex = 0; return }
        var i = state.paletteFocusedIndex % count
        if i < 0 { i += count }
        if i != state.paletteFocusedIndex { state.paletteFocusedIndex = i }
    }

    // MARK: - Building blocks

    func searchBar(placeholder: String) -> some View {
        HStack(spacing: 12) {
            token
            TextField(placeholder, text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: PaletteMetrics.fieldTextSize))
                .focused($queryFocused)
            if state.paletteMode == .favorites { keyHint("⌘⌫ removes") }
            fieldEnd
        }
        .padding(.leading, modeToken == nil ? PaletteMetrics.fieldInset : PaletteMetrics.tokenInset)
        .padding(.trailing, PaletteMetrics.fieldInset)
        .frame(height: PaletteMetrics.fieldHeight)
    }

    /// What Return would run, as its icon, once there is a search.
    @ViewBuilder private var fieldEnd: some View {
        let rows = query.isEmpty ? [] : cachedOmniResults
        if [.commands, .actions].contains(state.paletteMode), rows.indices.contains(state.paletteFocusedIndex) {
            CommandIcon(command: rows[state.paletteFocusedIndex]).foregroundStyle(.secondary)
        } else {
            Image(systemName: "magnifyingglass")
                .font(.system(size: PaletteMetrics.iconSize))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
    }

    /// The mode, held in the field like a search token; a click goes back to
    /// every command, as Escape does.
    @ViewBuilder var token: some View {
        if let mode = modeToken {
            Button { state.paletteEscTick &+= 1 } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Label(mode.title, systemImage: mode.symbol)
                        .labelStyle(.titleAndIcon)
                        .font(.system(size: 15, weight: .medium))
                }
                .padding(.leading, 13)
                .padding(.trailing, 16)
                .frame(height: 38)
                .glassFill(true)
                .contentShape(Capsule())
                .fixedSize()
            }
            .buttonStyle(.press)
            .help("Back to all commands (esc)")
            .accessibilityLabel("\(mode.title), back to all commands")
        }
    }

    func keyHint(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize()
    }

    /// One line in place of a list that has nothing in it.
    func emptyNote(_ atRest: String) -> some View {
        Text(query.isEmpty ? atRest : "No results for “\(query)”")
            .font(.system(size: 15))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.vertical, 22)
    }

    // MARK: - Metrics

    /// Inset of a mode's list inside its panel.
    var panelPadding: CGFloat { PaletteMetrics.panelPadding }
    /// Height a mode's list may reach before it scrolls: its own, up to a
    /// limit. A scroll view otherwise takes all it is offered.
    var listMaxHeight: CGFloat { min(listHeight, PaletteMetrics.listMaxHeight) }
}
