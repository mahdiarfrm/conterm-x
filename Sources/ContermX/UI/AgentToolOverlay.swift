import SwiftUI

/// What the agent in a pane has done, as a record rather than scrollback:
/// every call with what it was about, how long it took, how it ended, and
/// its output when opened. Calls in flight sit on top and keep counting;
/// the rest are newest first.
///
/// Colour is for state: a call in flight and a failed one. A clean finish
/// stays quiet.
struct AgentToolOverlay: View {
    @EnvironmentObject var state: AppState
    let target: AppState.AgentToolsTarget

    var body: some View {
        BriefingCard(width: Theme.ui(660)) {
            if let pane = state.pane(id: target.paneID) {
                AgentToolPanel(pane: pane, focus: target.runID)
            } else {
                VStack(spacing: 0) {
                    DropHeader(title: "Agent Calls", onClose: { state.closeAgentTools() }) {
                        EmptyView()
                    }
                    DropStatement(symbol: "macwindow", title: "That pane is closed",
                                  message: "Its record went with it.")
                }
            }
        }
    }
}

private struct AgentToolPanel: View {
    @ObservedObject var pane: Pane
    let focus: String?
    @EnvironmentObject var state: AppState

    @State private var filter: AgentToolKind?
    /// Runs opened to their output. The one clicked to get here starts open.
    @State private var expanded: Set<String> = []
    @State private var hovered: String?

    private var runs: [AgentToolRun] {
        pane.toolRuns
            .filter { filter == nil || $0.kind == filter }
            .sorted { a, b in
                if a.isRunning != b.isRunning { return a.isRunning }
                return a.startedAt > b.startedAt
            }
    }

    /// Kinds present, in the enum's order, with counts.
    private var kinds: [(kind: AgentToolKind, count: Int)] {
        AgentToolKind.allCases.compactMap { k in
            let n = pane.toolRuns.filter { $0.kind == k }.count
            return n > 0 ? (k, n) : nil
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if kinds.count > 1 { filters }
            content
        }
        .onAppear {
            if let focus { expanded.insert(focus) }
            // The transcript fills in commands and output while this shows.
            AgentCenter.shared.beginObserving()
        }
        .onDisappear { AgentCenter.shared.endObserving() }
        .onChange(of: focus) { _, new in
            if let new { expanded.insert(new) }
        }
    }

    // MARK: Header

    private var header: some View {
        let running = pane.toolRuns.filter(\.isRunning).count
        return DropHeader(title: friendlyDirLabel(for: pane.cwd),
                          gem: running > 0 ? .primary : nil,
                          gemHelp: running == 1 ? "1 call running" : "\(running) calls running",
                          onClose: { state.closeAgentTools() }) {
            HStack(spacing: 7) {
                if let asset = pane.agent.tool.markAsset,
                   let img = MarkImage.load(asset, template: pane.agent.tool.markIsTemplate) {
                    Image(nsImage: img)
                        .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        .frame(width: 13, height: 13)
                        .foregroundStyle(Color.secondary)
                }
                DropContext(subtitle(running: running))
            }
        }
    }

    private func subtitle(running: Int) -> String {
        var parts: [String] = []
        if let host = pane.remoteHost { parts.append(host) }
        let n = pane.toolRuns.count
        parts.append(n == 1 ? "1 call" : "\(n) calls")
        if running > 0 { parts.append("\(running) running") }
        return parts.joined(separator: "  ·  ")
    }

    // MARK: Filters

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                chip("All", nil, pane.toolRuns.count)
                ForEach(kinds, id: \.kind) { entry in
                    chip(entry.kind.displayName, entry.kind, entry.count)
                }
            }
            .padding(.horizontal, Drop.inset - 4)
        }
        .padding(.bottom, 12)
    }

    private func chip(_ title: String, _ kind: AgentToolKind?, _ count: Int) -> some View {
        DropFilterChip(title: title, count: count, selected: filter == kind) {
            filter = kind
        }
    }

    // MARK: Rows

    private var content: some View {
        Group {
            if runs.isEmpty {
                DropStatement(symbol: "list.bullet.rectangle",
                              title: "Nothing yet",
                              message: "Calls appear here as an agent works: shell, files, search, the web, sub-agents, and the tools it reaches for.")
            } else {
                DropBody(maxHeight: 540) {
                    DropWell {
                        ForEach(runs) { row($0) }
                    }
                }
            }
        }
        // A filter is a different list, back at its top.
        .id(filter)
    }

    private func toggle(_ run: AgentToolRun) {
        withAnimation(Theme.Spring.snappy) {
            if expanded.contains(run.id) { expanded.remove(run.id) } else { expanded.insert(run.id) }
        }
    }

    private func row(_ run: AgentToolRun) -> some View {
        let isOpen = expanded.contains(run.id)
        let isHover = hovered == run.id
        return VStack(alignment: .leading, spacing: 10) {
            Button { toggle(run) } label: {
                HStack(alignment: .top, spacing: 12) {
                    AgentToolGlyph(kind: run.kind,
                                   color: Color.primary.opacity(run.isRunning || isOpen ? 1 : 0.8),
                                   size: 20)
                        .frame(width: 24, height: 24)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(run.kind.displayName)
                                .font(Drop.display(13, .medium))
                                .foregroundStyle(Color.primary)
                            Text(Self.relative.localizedString(for: run.startedAt, relativeTo: Date()))
                                .font(Drop.display(11, .regular))
                                .foregroundStyle(Color.secondary)
                            Spacer(minLength: 4)
                            verdict(run)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.secondary)
                                .rotationEffect(.degrees(isOpen ? 90 : 0))
                        }
                        Text(run.command ?? run.kind.displayName)
                            .font(Drop.mono(11.5))
                            .foregroundStyle(Color.primary.opacity(0.72))
                            .lineLimit(isOpen ? 6 : 2)
                            .truncationMode(.tail)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            if isOpen { outputBox(run).transition(.opacity) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassFill(false, hovering: isOpen || isHover,
                   in: RoundedRectangle(cornerRadius: Drop.wellRadius - 4, style: .continuous))
        .onHover { hovered = $0 ? run.id : (hovered == run.id ? nil : hovered) }
    }

    /// Elapsed while running, duration and outcome once done.
    @ViewBuilder
    private func verdict(_ run: AgentToolRun) -> some View {
        if run.isRunning {
            TimelineView(.periodic(from: .now, by: 1)) { tl in
                HStack(spacing: 5) {
                    DropGem(color: .primary)
                    Text(Self.duration(tl.date.timeIntervalSince(run.startedAt)))
                        .font(Drop.display(11, .medium))
                        .monospacedDigit()
                }
            }
        } else {
            HStack(spacing: 7) {
                if let d = run.duration {
                    Text(Self.duration(d))
                        .font(Drop.display(11, .regular))
                        .monospacedDigit()
                        .foregroundStyle(Color.secondary)
                }
                if run.failed {
                    DropChip(text: "Failed", tint: Drop.bad)
                } else {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.secondary)
                }
            }
        }
    }

    private func outputBox(_ run: AgentToolRun) -> some View {
        let text: String
        let dim: Bool
        if run.isRunning {
            text = "Running… output lands when the call returns."; dim = true
        } else if let out = run.output, !out.isEmpty {
            text = out; dim = false
        } else if run.resultSeen {
            text = "No output."; dim = true
        } else {
            text = "Reading the transcript…"; dim = true
        }
        return ScrollView {
            Text(text)
                .font(Drop.mono(11))
                .lineSpacing(2)
                .foregroundStyle(dim ? Color.secondary : Color.primary.opacity(0.88))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
        .frame(maxHeight: 190)
        .dropWell(8)
        .padding(.leading, 36)
    }

    private static func duration(_ s: TimeInterval) -> String {
        if s < 10 { return String(format: "%.1fs", s) }
        if s < 60 { return "\(Int(s))s" }
        let m = Int(s) / 60, r = Int(s) % 60
        if m < 60 { return String(format: "%dm %02ds", m, r) }
        return String(format: "%dh %02dm", m / 60, m % 60)
    }

    private static let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()
}

