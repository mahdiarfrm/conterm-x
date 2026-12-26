import SwiftUI

/// The palette's two run modes: Favorites (saved commands, run one in the
/// active pane) and Run in All Terminals (one command typed into every pane
/// at a prompt).
extension CommandPalette {
    // MARK: - Favorites mode

    var filteredFavorites: [String] { favorites.filtered(query) }

    /// The typed command when it isn't saved yet; the list ends with a row
    /// that saves it, so Return on a query nothing matches saves it.
    var favoriteToSave: String? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !favorites.commands.contains(q) else { return nil }
        return q
    }

    var favoriteRowCount: Int {
        filteredFavorites.count + (favoriteToSave == nil ? 0 : 1)
    }

    @ViewBuilder var favoritesView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    let rows = filteredFavorites
                    ForEach(Array(rows.enumerated()), id: \.element) { index, command in
                        favoriteRow(command: command,
                                    isFocused: index == state.paletteFocusedIndex)
                            .id("fav-\(index)")
                            .onTapGesture { runFavorite(command) }
                            .onHover { hovering in
                                if hovering && state.paletteHoverArmed {
                                    state.paletteFocusedIndex = index
                                }
                            }
                    }
                    if let command = favoriteToSave {
                        let index = rows.count
                        favoriteSaveRow(command: command,
                                        full: favorites.commands.count >= FavoritesStore.limit,
                                        isFocused: index == state.paletteFocusedIndex)
                            .id("fav-\(index)")
                            .onTapGesture { saveFavorite(command) }
                            .onHover { hovering in
                                if hovering && state.paletteHoverArmed {
                                    state.paletteFocusedIndex = index
                                }
                            }
                    } else if rows.isEmpty {
                        emptyNote("No favorites yet. Type a command and press Return to save it.")
                    }
                }
                .paletteList()
            }
            .frame(maxHeight: listMaxHeight)
            .onChange(of: state.paletteFocusedIndex) { _, i in
                proxy.scrollTo("fav-\(i)")
            }
        }
    }

    @ViewBuilder
    func favoriteRow(command: String, isFocused: Bool) -> some View {
        PaletteLine(symbol: "star", title: command, code: true) {}
            .paletteRow(isFocused: isFocused)
    }

    @ViewBuilder
    func favoriteSaveRow(command: String, full: Bool, isFocused: Bool) -> some View {
        Group {
            if full {
                PaletteLine(symbol: "exclamationmark.circle",
                            title: "Favorites are full", detail: "⌘⌫ removes one") { savedCount }
            } else {
                PaletteLine(symbol: "plus", title: "Save “\(command)”") { savedCount }
            }
        }
        .paletteRow(isFocused: isFocused)
    }

    private var savedCount: some View {
        Text("\(favorites.commands.count) of \(FavoritesStore.limit)").monospacedDigit()
    }

    func runFocusedFavorite() {
        let rows = filteredFavorites
        let i = state.paletteFocusedIndex
        if i >= 0, i < rows.count {
            runFavorite(rows[i])
        } else if let command = favoriteToSave {
            saveFavorite(command)
        }
    }

    func runFavorite(_ command: String) {
        state.togglePalette()
        Self.runInActivePane(state: state, command: command)
    }

    /// Saves `command` and clears the query, which shows the whole list
    /// with the new favorite last.
    func saveFavorite(_ command: String) {
        guard favorites.add(command) == .added else {
            Sounds.play(.error)
            return
        }
        query = ""
    }

    func removeFocusedFavorite() {
        let rows = filteredFavorites
        let i = state.paletteFocusedIndex
        guard i >= 0, i < rows.count else { return }
        favorites.remove(rows[i])
        let count = favoriteRowCount
        if i >= count { state.paletteFocusedIndex = max(0, count - 1) }
    }

    // MARK: - Run in all terminals mode

    func refreshRunAllTargets() {
        cachedRunAllTargets = RunAllTerminals.survey()
    }

    @ViewBuilder var runAllView: some View {
        let command = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let runnable = cachedRunAllTargets.filter { $0.disposition == .run }
        let skipped = cachedRunAllTargets.filter { $0.disposition != .run }
        VStack(alignment: .leading, spacing: 2) {
            runAllRow(command: command, count: runnable.count)
                .onTapGesture { runInAllTerminals() }
            Text(Self.runAllScope(runnable))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.horizontal, PaletteMetrics.rowInset)
                .padding(.vertical, 6)
            if !skipped.isEmpty {
                PaletteSectionCaption(text: "Skipped")
                DropScroll(maxHeight: 150) {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(skipped) { target in
                            HStack(spacing: 6) {
                                Text(target.label)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(Self.skipReason(target.disposition))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .font(.system(size: 12))
                        }
                    }
                    .padding(.horizontal, PaletteMetrics.rowInset)
                    .padding(.bottom, 6)
                }
            }
        }
        .paletteList()
    }

    @ViewBuilder
    func runAllRow(command: String, count: Int) -> some View {
        Group {
            if command.isEmpty {
                PaletteLine(symbol: "play", title: "Type a command, then Return runs it everywhere") {
                    Text(Self.terminalCount(count))
                }
            } else {
                PaletteLine(symbol: "play", title: command, code: true) {
                    Text(Self.terminalCount(count))
                }
            }
        }
        .paletteRow(isFocused: true)
    }

    func runInAllTerminals() {
        let command = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty,
              cachedRunAllTargets.contains(where: { $0.disposition == .run })
        else {
            Sounds.play(.error)
            return
        }
        state.togglePalette()
        RunAllTerminals.run(command)
    }

    nonisolated static func terminalCount(_ n: Int) -> String {
        n == 1 ? "1 terminal" : "\(n) terminals"
    }

    /// "5 terminals in 3 tabs", plus the window count when there are several.
    nonisolated static func runAllScope(_ runnable: [RunAllTerminals.Target]) -> String {
        guard !runnable.isEmpty else { return "No terminal is at a prompt." }
        let tabs = Set(runnable.map(\.tabID)).count
        let windows = Set(runnable.map(\.windowIndex)).count
        var s = "\(terminalCount(runnable.count)) in \(tabs == 1 ? "1 tab" : "\(tabs) tabs")"
        if windows > 1 { s += ", \(windows) windows" }
        return s + "."
    }

    nonisolated static func skipReason(_ d: RunAllTerminals.Disposition) -> String {
        switch d {
        case .run: return ""
        case .busy(let name): return "\(name) is running"
        case .noShell: return "no running shell"
        }
    }
}
