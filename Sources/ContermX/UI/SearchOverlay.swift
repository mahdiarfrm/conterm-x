import AppKit
import SwiftUI

/// Find bar (⌘F). Terminal scope drives libghostty's search engine: the
/// renderer highlights every match, navigation scrolls the selection into
/// view, and the bar shows "k of n" from the engine's own counts — real
/// scrollback search, unaffected by line wrapping or new output.
///
/// Panes running Claude Code gain a Conversation scope that searches the
/// session transcript instead. A fullscreen (alternate-screen) session
/// keeps its conversation out of scrollback entirely, so this is the only
/// scope that can see it; results open inline, or hand off to Claude
/// Code's own transcript search.
///
/// The bar is a small panel of glass, presented without a scrim: the match highlights live in the terminal's own
/// renderer, so the pane under the bar stays visible and interactive.
struct SearchOverlay: View {
    @EnvironmentObject var state: AppState
    /// The bar's last laid-out size. Closing clears `searchPane` at once,
    /// and a placeholder of this size gives the panel something to fade from.
    @State private var lastSize: CGSize = .zero

    var body: some View {
        // ActivePaneReader supplies the LIVE focus so the bar can close
        // on a pane switch — observing AppState alone misses intra-tab
        // focus changes entirely.
        ActivePaneReader { active in
            if let pane = state.searchPane {
                SearchBar(pane: pane, activePaneID: active?.id)
                    .background(GeometryReader { geo in
                        Color.clear.onChange(of: geo.size, initial: true) { _, size in
                            lastSize = size
                        }
                    })
            } else {
                Color.clear.frame(width: lastSize.width, height: lastSize.height)
            }
        }
        // Half its height, so a bare bar is a capsule.
        .glassPanel(corner: SearchBar.height / 2)
    }
}

private struct SearchBar: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var pane: Pane
    /// Live focus from ActivePaneReader (nil when no pane is focused).
    var activePaneID: UUID?
    @StateObject private var transcript = TranscriptSearchModel()
    @FocusState private var queryFocused: Bool
    @State private var selectedHit: Int?
    @State private var expandedHit: Int?
    /// Debounce for short terminal needles: a 1–2 character needle
    /// matches nearly everything and is the engine's most expensive
    /// case, so it waits 300 ms; three chars and up (or clearing the
    /// field) go straight through.
    @State private var pendingNeedle: DispatchWorkItem?

    static var height: CGFloat { Theme.ui(44) }

    private var scope: AppState.SearchScope { state.searchScope }
    private var transcriptAvailable: Bool { pane.agentTranscriptPath != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            bar
            if scope == .conversation, !state.searchQuery.isEmpty {
                conversationResults
            }
        }
        .frame(width: Theme.ui(transcriptAvailable ? 480 : 380))
        .panelStops(state.searchStops)
        .onAppear {
            state.searchStops.reset()
            // Defer + re-assert: a synchronous @FocusState set in
            // onAppear is unreliable — the field may not be mounted and
            // the window may not be key yet (⌘F clears first responder
            // right before this).
            DispatchQueue.main.async { queryFocused = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                queryFocused = true
            }
            // A seeded needle (search_selection, reopened bar) must fire
            // the initial search itself — onChange only sees edits.
            if !state.searchQuery.isEmpty { queryChanged(state.searchQuery) }
        }
        .onChange(of: state.searchQuery) { _, q in queryChanged(q) }
        .onChange(of: state.searchScope) { old, new in scopeChanged(old, new) }
        .onChange(of: activePaneID) { _, newID in
            // The session is welded to its pane; a pane/tab switch ends
            // it rather than silently retargeting.
            if newID != pane.id { state.closeSearch() }
        }
        .onDisappear {
            pendingNeedle?.cancel()
        }
    }

    // MARK: - Bar

    private var bar: some View {
        HStack(spacing: 8) {
            if transcriptAvailable { scopePicker }
            Group {
                if transcript.searching { DotMotion(.scan, size: 18) }
                else { Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.system(size: 13, weight: .medium)) }
            }
            .frame(width: 18, height: 18)
            TextField(scope == .terminal ? "Find in scrollback"
                                         : "Find in conversation",
                      text: Binding(
                        get: { state.searchQuery },
                        set: { state.searchQuery = $0 }
                      ))
            .textFieldStyle(.plain)
            .focused($queryFocused)
            .font(Drop.display(13, .regular))
            .onSubmit { submit() }
            .background(ArrowKeyCatcher(
                onUp: { arrow(up: true) },
                onDown: { arrow(up: false) }
            ))

            countBadge

            HStack(spacing: 0) {
                if scope == .terminal {
                    navButton("chevron.up", help: "Previous match (⌘⇧G)") {
                        state.navigateSearch(next: false)
                    }
                    navButton("chevron.down", help: "Next match (⌘G)") {
                        state.navigateSearch(next: true)
                    }
                }
                navButton("xmark", help: "Close (esc)") { state.closeSearch() }
            }
        }
        .padding(.leading, transcriptAvailable ? 8 : 16)
        .padding(.trailing, 8)
        .frame(height: Self.height)
    }

    private var scopePicker: some View {
        HStack(spacing: 0) {
            scopeChip("Terminal", .terminal)
            scopeChip("Claude", .conversation)
        }
        .padding(2)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }

    private func scopeChip(_ label: String, _ value: AppState.SearchScope) -> some View {
        Button {
            guard state.searchScope != value else { return }
            state.searchScope = value
        } label: {
            Text(label)
                .font(Drop.display(11, .medium))
                .foregroundStyle(scope == value ? .primary : .secondary)
                .padding(.horizontal, 9)
                .frame(height: Theme.ui(24))
                .glassFill(scope == value)
                .contentShape(Capsule())
        }
        .buttonStyle(.press)
        .accessibilityAddTraits(scope == value ? .isSelected : [])
        .panelStop("in " + label, "Search in \(label)", in: Capsule()) { state.searchScope = value }
    }

    @ViewBuilder
    private var countBadge: some View {
        if !state.searchQuery.isEmpty {
            Text(countText)
                .font(Drop.display(12, .regular))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .fixedSize()
        }
    }

    private var countText: String {
        switch scope {
        case .terminal:
            guard let total = pane.searchTotal else { return "…" }
            if let sel = pane.searchSelected, total > 0 { return "\(sel) of \(total)" }
            return total == 0 ? "None" : "\(total)"
        case .conversation:
            if transcript.searching { return "…" }
            return "\(transcript.hits.count)"
        }
    }

    private func navButton(_ symbol: String, help: String,
                           action: @escaping () -> Void) -> some View {
        GlassButton(symbol: symbol, help: help, size: 28, action: action)
    }

    // MARK: - Behavior

    private func queryChanged(_ q: String) {
        selectedHit = nil
        expandedHit = nil
        switch scope {
        case .terminal:
            pendingNeedle?.cancel()
            let ctrl = pane.controller
            if q.isEmpty || q.count >= 3 {
                ctrl?.search(q)
            } else {
                let work = DispatchWorkItem { ctrl?.search(q) }
                pendingNeedle = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
            }
        case .conversation:
            transcript.update(path: pane.agentTranscriptPath, query: q)
        }
    }

    private func scopeChanged(_ old: AppState.SearchScope,
                              _ new: AppState.SearchScope) {
        selectedHit = nil
        expandedHit = nil
        switch new {
        case .terminal:
            transcript.update(path: nil, query: "")
            queryChanged(state.searchQuery)
        case .conversation:
            // Leave terminal scope cleanly: drop the engine session so
            // stale highlights don't sit behind the transcript results.
            pendingNeedle?.cancel()
            pane.controller?.endSearch()
            transcript.update(path: pane.agentTranscriptPath,
                              query: state.searchQuery)
        }
    }

    private func submit() {
        switch scope {
        case .terminal:
            state.navigateSearch(next: true)
        case .conversation:
            if let sel = effectiveHit {
                expandedHit = expandedHit == sel ? nil : sel
            }
        }
    }

    private func arrow(up: Bool) {
        switch scope {
        case .terminal:
            state.navigateSearch(next: !up)
        case .conversation:
            moveHitSelection(by: up ? -1 : +1)
        }
    }

    // MARK: - Conversation results

    private var effectiveHit: Int? {
        if let s = selectedHit, transcript.hits.contains(where: { $0.id == s }) {
            return s
        }
        return transcript.hits.first?.id
    }

    private func moveHitSelection(by delta: Int) {
        let hits = transcript.hits
        guard !hits.isEmpty else { return }
        let current = effectiveHit ?? hits.first!.id
        guard let idx = hits.firstIndex(where: { $0.id == current }) else {
            selectedHit = hits.first?.id
            return
        }
        selectedHit = hits[max(0, min(hits.count - 1, idx + delta))].id
    }

    @ViewBuilder
    private var conversationResults: some View {
        if transcript.hits.isEmpty {
            Text(transcript.searching ? "Searching…" : "No results in this conversation")
                .font(Drop.display(12, .regular))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 6)
                .padding(.bottom, 20)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(transcript.hits) { hit in
                            TranscriptHitRow(
                                hit: hit, tool: pane.agent.tool,
                                query: state.searchQuery,
                                isSelected: hit.id == effectiveHit,
                                isExpanded: hit.id == expandedHit,
                                onTap: {
                                    selectedHit = hit.id
                                    expandedHit = expandedHit == hit.id ? nil : hit.id
                                })
                            .id(hit.id)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, canRevealInClaude ? 4 : 8)
                }
                .scrollIndicators(.never)
                .frame(maxHeight: 340)
                .onChange(of: effectiveHit) { _, new in
                    if let n = new {
                        proxy.scrollTo(n)
                    }
                }
            }
            if canRevealInClaude { revealFooter }
        }
    }

    /// The handoff only makes sense while the session is live on the
    /// alternate screen — that's when Claude Code's own transcript mode
    /// (^O, /) can take over navigation.
    private var canRevealInClaude: Bool {
        pane.agent.phase != .idle && pane.noScrollback
    }

    private var revealFooter: some View {
        Button(action: revealInClaude) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.right.circle")
                    .font(.system(size: 12, weight: .medium))
                Text("Search inside Claude Code")
                    .font(Drop.display(12, .medium))
                Spacer()
                Text("^O /")
                    .font(Drop.mono(11))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .help("Open Claude Code's transcript mode and run this search there (n/N step matches)")
        .panelStop("reveal", "Search inside Claude Code", in: Capsule().inset(by: 6), press: revealInClaude)
    }

    /// Drive Claude Code's own transcript search: ^O enters transcript
    /// mode, "/" opens its search, then the needle and Return. The
    /// delays give the TUI time to swap modes before input lands; after
    /// the jump, n/N step matches inside Claude Code itself.
    private func revealInClaude() {
        guard let ctrl = pane.controller else { return }
        let needle = state.searchQuery
        state.closeSearch()
        ctrl.performBindingAction("text:\\x0f")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            ctrl.typeText("/")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.60) {
            ctrl.typeText(needle)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) {
            ctrl.sendReturn()
        }
    }
}

// MARK: - Rows

private struct TranscriptHitRow: View {
    let hit: TranscriptHit
    let tool: AgentTool
    let query: String
    let isSelected: Bool
    let isExpanded: Bool
    let onTap: () -> Void

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                Group {
                    if hit.message.role == .user { Image(systemName: "person").font(.system(size: 11, weight: .medium)) }
                    else { AgentMark(tool: tool, size: 12).opacity(0.6) }
                }
                .foregroundStyle(.secondary)
                .frame(width: 14)
                highlighted(hit.snippet, query: query)
                    .font(Drop.display(12, .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                if let d = hit.message.date {
                    Text(Self.relative.localizedString(for: d, relativeTo: Date()))
                        .font(Drop.display(11, .regular))
                        .foregroundStyle(.secondary)
                }
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .opacity(hovering || isSelected ? 1 : 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(hit.message.role == .user ? "You" : "Reply"): \(hit.snippet)"
                + (hit.message.date.map { ", " + Self.relative.localizedString(for: $0, relativeTo: Date()) } ?? ""))
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, onTap)
            if isExpanded {
                ScrollView {
                    highlighted(hit.message.text, query: query)
                        .font(Drop.mono(11))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 180)
                .padding(8)
                .dropWell(8)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .glassFill(isSelected, hovering: hovering,
                   in: RoundedRectangle(cornerRadius: SearchBar.height / 2 - 8, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .onHover { hovering = $0 }
    }

    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    private func highlighted(_ s: String, query: String) -> Text {
        guard !query.isEmpty else { return Text(s) }
        var attributed = AttributedString(s)
        var searchStart = attributed.startIndex
        while searchStart < attributed.endIndex,
              let range = attributed[searchStart...]
                .range(of: query, options: .caseInsensitive) {
            attributed[range].foregroundColor = .black
            attributed[range].backgroundColor = .yellow
            searchStart = range.upperBound
        }
        return Text(attributed)
    }
}

/// Catches ↑/↓ key presses inside a SwiftUI view. SwiftUI's onKeyPress
/// only catches arrow keys on macOS 14+ when the view has focus we
/// don't own (the TextField does), so we install a local event monitor
/// scoped to the window the view is in.
private struct ArrowKeyCatcher: NSViewRepresentable {
    let onUp: () -> Void
    let onDown: () -> Void

    func makeNSView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.onUp = onUp
        v.onDown = onDown
        return v
    }
    func updateNSView(_ nsView: CatcherView, context: Context) {
        nsView.onUp = onUp
        nsView.onDown = onDown
    }

    final class CatcherView: NSView {
        var onUp: (() -> Void)?
        var onDown: (() -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = monitor {
                NSEvent.removeMonitor(m)
                monitor = nil
            }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                guard let self, let win = self.window, event.window === win else {
                    return event
                }
                switch event.keyCode {
                case 126: self.onUp?();   return nil   // ↑
                case 125: self.onDown?(); return nil   // ↓
                default:  return event
                }
            }
        }

        isolated deinit {
            if let m = monitor { NSEvent.removeMonitor(m) }
        }
    }
}
