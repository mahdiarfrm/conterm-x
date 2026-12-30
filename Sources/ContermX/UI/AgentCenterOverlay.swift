import AppKit
import CoreImage
import SwiftUI

/// Decoded brand-mark images, cached by (asset, template). A view body can
/// re-evaluate every animation frame — the in-pane pill's mark does while an
/// agent works — so loading the PNG inline re-reads and re-decodes it from
/// disk each frame. Decode once, reuse for the process lifetime.
///
/// Absences are cached too: an asset name that resolves to nothing is a normal
/// answer here (a distro mark that ships no art falls back to a drawn one), and
/// without this every frame would re-ask the bundle for a file that isn't there.
@MainActor
enum MarkImage {
    private static var cache: [String: NSImage?] = [:]

    static func load(_ asset: String, template: Bool) -> NSImage? {
        let key = "\(asset)#\(template)"
        if let cached = cache[key] { return cached }
        guard let url = Bundle.main.url(forResource: asset, withExtension: "png"),
              let img = NSImage(contentsOf: url) else {
            cache[key] = NSImage?.none
            return nil
        }
        img.isTemplate = template     // fixed per cache key; safe to share
        cache[key] = img
        return img
    }
}

/// `Image(systemName:)` that also knows `agents`, the sign of agents in general:
/// Claude's logo, as large as a symbol in the same font.
struct NamedSymbol: View {
    static let agents = "agents"
    let name: String

    var body: some View {
        if name != Self.agents { Image(systemName: name) }
        else if let logo = MarkImage.load("claude-mark", template: true) {
            Image(systemName: "circle").hidden()
                .overlay { Image(nsImage: logo).resizable().interpolation(.high).aspectRatio(contentMode: .fit) }
        } else { Image(systemName: "sparkle") }
    }
}

/// Conterm X's agent mark — the bundled `agent-mark.png` robot (template-
/// tinted). Falls back to the primitive `RobotGlyph` if the asset is absent.
struct AgentBrandMark: View {
    var color: Color = Theme.textSecondary
    var size: CGFloat = 16

    var body: some View {
        if let img = MarkImage.load("agent-mark", template: true) {
            Image(nsImage: img)
                .resizable().interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .foregroundStyle(color)
        } else {
            RobotGlyph(color: color, size: size)
        }
    }
}

// MARK: - Overlay (right rail)

/// The agent command center: every live agent, dropping from the bar. Only
/// the header and the row list observe the roster, so the 2-second token
/// refresh re-renders those and leaves the panel alone.
struct AgentCenterView: View {
    static var width: CGFloat { Theme.ui(420) }

    var body: some View {
        BriefingCard(width: Self.width) {
            VStack(spacing: 0) {
                AgentCenterHeader()
                AgentRosterList()
            }
        }
        .onAppear { AgentCenter.shared.beginObserving() }
        .onDisappear { AgentCenter.shared.endObserving() }
    }
}

// MARK: - Header

private struct AgentCenterHeader: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var center = AgentCenter.shared
    @ObservedObject private var background = BackgroundAgents.shared

    var body: some View {
        DropHeader(title: "Agents", onClose: { state.toggleAgentCenter() }) {
            DropContext(summary)
        }
    }

    /// Who is doing what: the phases that have anyone in them.
    private var summary: String {
        let phases: [(AgentStatus.Phase, String)] = [
            (.attention, "waiting for you"), (.working, "working"),
            (.ready, "ready"), (.interrupted, "stopped"),
        ]
        var parts = phases.compactMap { phase, label in
            let n = center.entries.filter { $0.phase == phase }.count
            return n > 0 ? "\(n) \(label)" : nil
        }
        let bg = background.sessions.count
        if bg > 0 { parts.append("\(bg) in the background") }
        return parts.isEmpty ? "None running" : parts.joined(separator: " · ")
    }
}

// MARK: - Live roster

private struct AgentRosterList: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var center = AgentCenter.shared
    @ObservedObject private var background = BackgroundAgents.shared

    var body: some View {
        // Headless background sessions keep the roster alive — a
        // `claude --bg` run with no pane agents is the case that
        // matters most.
        if center.entries.isEmpty && background.sessions.isEmpty {
            EmptyAgents()
        } else {
            DropBody(maxHeight: Theme.ui(520)) {
                GroupedRoster(entries: center.entries) { entry in
                    state.agentCenterOpen = false
                    AgentCenter.shared.jump(to: entry)
                }
            }
        }
    }

}

/// The kit's quiet statement, with the agent mark where its symbol goes.
private struct EmptyAgents: View {
    var body: some View {
        VStack(spacing: 6) {
            AgentBrandMark(color: .secondary, size: 28)
                .padding(.bottom, 4)
            Text("No agents running")
                .font(Drop.display(13))
            Text("Start Claude Code, Codex, Gemini CLI or opencode in a pane.")
                .font(Drop.display(12, .regular))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Drop.inset)
        .padding(.top, 20)
        .padding(.bottom, 36)
    }
}

/// Starts an agent in a folder.
struct AddAgentMenu: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Menu {
            Button { open("claude") } label: {
                if let mark = AgentTool.claude.menuMark {
                    Label { Text("New Claude agent…") } icon: { Image(nsImage: mark) }
                } else {
                    Label("New Claude agent…", systemImage: "sparkle")
                }
            }
            Button { open("opencode") } label: {
                if let mark = Self.menuMark("opencode-mark", luminanceMask: true) {
                    Label { Text("New opencode agent…") } icon: { Image(nsImage: mark) }
                } else {
                    Label("New opencode agent…",
                          systemImage: "chevron.left.forwardslash.chevron.right")
                }
            }
            Button { open("codex") } label: {
                if let mark = Self.menuMark("codex-mark") {
                    Label { Text("New Codex agent…") } icon: { Image(nsImage: mark) }
                } else {
                    Label("New Codex agent…", systemImage: AgentTool.codex.fallbackSymbol)
                }
            }
            Button { open("gemini") } label: {
                if let mark = Self.menuMark("gemini-mark") {
                    Label { Text("New Gemini agent…") } icon: { Image(nsImage: mark) }
                } else {
                    Label("New Gemini agent…", systemImage: AgentTool.gemini.fallbackSymbol)
                }
            }
            // Where you have run Claude before. Read from disk on open, which
            // is what a menu is for — a picker every time makes starting an
            // agent in a project you use daily a four-click errand.
            let recents = ClaudeProjects.recent(limit: 8)
            if !recents.isEmpty {
                Divider()
                Section("Claude, in a recent project") {
                    ForEach(recents, id: \.self) { dir in
                        Button(ClaudeProjects.shortLabel(dir)) {
                            state.openAgent(command: "claude", in: dir)
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: Theme.ui(12.5), weight: .bold))
                .foregroundStyle(Theme.accent)
                .frame(width: Theme.ui(26), height: Theme.ui(26))
                .background(Circle().fill(Theme.selectionFill))
        }
        .menuStyle(.button)
        .buttonStyle(.press)
        .menuIndicator(.hidden)
        .fixedSize()
        .named("Open Claude Code, Codex or opencode in a directory")
    }

    /// Bundled agent mark scaled for a menu row and template-rendered:
    /// menu glyphs are monochrome by convention, and templating keeps
    /// both marks legible on light and dark menus. Pre-sizing matters —
    /// the bridged NSMenuItem draws the NSImage at its point size.
    /// `luminanceMask` handles artwork with an opaque background (the
    /// opencode mark is a white glyph on a solid dark tile, so its alpha
    /// is a full square): the glyph's brightness becomes the alpha the
    /// template renders.
    fileprivate static func menuMark(_ asset: String,
                                     luminanceMask: Bool = false) -> NSImage? {
        guard var src = MarkImage.load(asset, template: !luminanceMask),
              src.size.height > 0 else { return nil }
        if luminanceMask, let masked = luminanceGlyph(src) { src = masked }
        let h: CGFloat = 15
        let w = src.size.width / src.size.height * h
        let sized = NSImage(size: NSSize(width: w, height: h), flipped: false) { rect in
            src.draw(in: rect)
            return true
        }
        sized.isTemplate = true
        return sized
    }

    /// Luminance → alpha: bright pixels become opaque, the dark tile
    /// becomes transparent, leaving just the glyph for templating.
    private static func luminanceGlyph(_ src: NSImage) -> NSImage? {
        var rect = CGRect(origin: .zero, size: src.size)
        guard let cg = src.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        else { return nil }
        let ci = CIImage(cgImage: cg)
        guard let mono = CIFilter(name: "CIColorControls") else { return nil }
        mono.setValue(ci, forKey: kCIInputImageKey)
        mono.setValue(0, forKey: kCIInputSaturationKey)
        guard let gray = mono.outputImage,
              let toAlpha = CIFilter(name: "CIMaskToAlpha") else { return nil }
        toAlpha.setValue(gray, forKey: kCIInputImageKey)
        guard let out = toAlpha.outputImage,
              let result = CIContext().createCGImage(out, from: out.extent)
        else { return nil }
        return NSImage(cgImage: result, size: src.size)
    }

    private func open(_ tool: String) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Open Agent"
        panel.message = "Choose a directory to run \(tool) in"
        if let cwd = state.selectedTab?.paneTree.activePane?.cwd {
            panel.directoryURL = URL(fileURLWithPath: cwd)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        state.openAgent(command: tool, in: url.path)
    }
}

// MARK: - Grouped roster

/// Entries grouped by worktree/branch. Headers appear only when more than
/// one group is present (a single repo reads as a flat list).
struct GroupedRoster: View {
    let entries: [AgentCenterEntry]
    var onJump: (AgentCenterEntry) -> Void
    @ObservedObject private var background = BackgroundAgents.shared
    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        let groups = groupedByWorktree(entries)
        VStack(spacing: Theme.ui(10)) {
            ForEach(groups, id: \.key) { group in
                if groups.count > 1 {
                    AgentGroupHeader(key: group.key, count: group.items.count)
                }
                ForEach(group.items) { entry in
                    let number = (entries.firstIndex { $0.id == entry.id } ?? 0) + 1
                    AgentRowView(entry: entry,
                                 number: number,
                                 total: entries.count) { onJump(entry) }
                }
            }
            // Sessions running outside any pane (`claude --bg`); a
            // session already visible as a pane is filtered by its
            // transcript path carrying the sessionId.
            let headless = background.sessions.filter { s in
                !entries.contains { $0.transcriptPath?.contains(s.id) == true }
            }
            if !headless.isEmpty {
                BackgroundSessionsBand(sessions: headless)
            }
        }
    }
}

/// Headless `claude --bg` sessions with resume and stop affordances.
/// Resuming opens a pane running `claude --resume <id>` in the
/// session's cwd; stopping runs `claude stop <id>` — the session's
/// process ends but its conversation stays resumable.
private struct BackgroundSessionsBand: View {
    @EnvironmentObject private var prefs: Preferences
    let sessions: [BackgroundAgents.Session]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.ui(9)) {
            DropEyebrow(sessions.count == 1 ? "1 background session" : "\(sessions.count) background sessions")
            ForEach(sessions) { session in row(session) }
        }
        .padding(.horizontal, Theme.ui(14))
        .padding(.vertical, Theme.ui(11))
        .background {
            let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
            shape.fill(Theme.selectionFill.opacity(0.45)).overlay(shape.strokeBorder(Theme.stroke, lineWidth: 0.75))
        }
    }

    private func row(_ session: BackgroundAgents.Session) -> some View {
        HStack(spacing: Theme.ui(8)) {
            Circle()
                .fill(stateColor(session.state))
                .frame(width: Theme.ui(6), height: Theme.ui(6))
            VStack(alignment: .leading, spacing: 1) {
                Text(session.name)
                    .font(.system(size: Theme.ui(12.5), weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text("\(friendlyDirLabel(for: session.cwd)) · \(session.state)")
                    .font(.system(size: Theme.ui(11)))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Button {
                BackgroundAgents.shared.remove(session)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: Theme.ui(9), weight: .bold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: Theme.ui(22), height: Theme.ui(22))
                    .background(Circle().fill(Theme.selectionFill))
            }
            .buttonStyle(.press)
            .named("Stop the session (stays resumable via claude --resume)")
            Button {
                guard let wc = (NSApp.delegate as? AppDelegate)?.windows
                    .first(where: { $0.window.isKeyWindow })
                    ?? (NSApp.delegate as? AppDelegate)?.shownWindows.first
                else { return }
                BackgroundAgents.shared.resume(session, in: wc.state)
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: Theme.ui(10), weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: Theme.ui(22), height: Theme.ui(22))
                    .background(Circle().fill(Theme.selectionFill))
            }
            .buttonStyle(.press)
            .named("Resume in a new tab")
        }
    }

    private func stateColor(_ state: String) -> Color {
        switch state {
        case "blocked": return Theme.warning
        case "busy":    return Color(red: 0.45, green: 0.85, blue: 0.55)
        default:        return Theme.textSecondary.opacity(0.6)
        }
    }
}

private struct AgentGroupHeader: View {
    let key: String
    let count: Int

    var body: some View {
        HStack(spacing: 8) {
            DropEyebrow(key)
            Text("\(count)")
                .font(Drop.mono(11, .medium))
                .foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .padding(.bottom, 2)
    }
}

// MARK: - Row

private struct AgentRowView: View {
    @EnvironmentObject private var prefs: Preferences
    @EnvironmentObject private var state: AppState
    let entry: AgentCenterEntry
    /// 1-based position in the roster + the roster size, for the number
    /// badge that tells same-named agents apart (shown only when > 1).
    var number: Int = 1
    var total: Int = 1
    var onJump: () -> Void

    @State private var reply = ""
    @State private var hovering = false
    @FocusState private var replyFocused: Bool
    @ObservedObject private var worktree = WorktreeWatch.shared

    private var v: (label: String, color: Color) { agentVisual(entry.phase) }
    /// Where this agent runs — a remote host wins, else the branch, else the
    /// directory. Disambiguates panes without the noisy Win/Tab numbering.
    private var context: String? {
        if let h = entry.remoteHost, !h.isEmpty { return h }
        if let b = entry.usage?.branch, !b.isEmpty { return b }
        return entry.dirLabel == "—" ? nil : entry.dirLabel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.ui(11)) {
            header
            // The hero: what the agent is working on (its own session's
            // latest prompt). Empty until the first prompt lands.
            if let task = entry.usage?.task, !task.isEmpty {
                Text(task)
                    .font(.system(size: Theme.ui(13)))
                    .foregroundStyle(Theme.textPrimary.opacity(0.92))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            footer
            changesRow
            subAgentChildren
            shellFeed
            replyRow
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, Theme.ui(14))
        .padding(.vertical, Theme.ui(13))
        .dropWell()
    }

    // [mark+#] name / context ............. status · jump
    private var header: some View {
        HStack(spacing: Theme.ui(9)) {
            // The ordinal rides the mark's corner rather than taking its own
            // column slot, which the narrow sidebar card can't spare without
            // truncating the agent name.
            AgentMark(tool: entry.tool, size: Theme.ui(18))
                .overlay(alignment: .bottomTrailing) {
                    if total > 1 { numberBadge.offset(x: 4, y: 3) }
                }
            VStack(alignment: .leading, spacing: 1) {
                // lineLimit(1): without it the name wraps one char per line
                // when a wide status chip squeezes the column.
                Text(entry.name)
                    .font(.system(size: Theme.ui(14), weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                if let c = context {
                    Text(c)
                        .font(.system(size: Theme.ui(11.5)))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 6)
            statusChip
            jumpButton
        }
    }

    /// Find-in-conversation for THIS agent: jump to its pane, then
    /// open the find bar pinned to the transcript scope. Rides the
    /// reply row beside the phase actions — the header and metrics
    /// lines can't spare the width.
    private var searchButton: some View {
        Button {
            AgentCenter.shared.jump(to: entry)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                if let tab = entry.owningTab { entry.owningState?.shower(of: tab).openConversationSearch() }
            }
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: Theme.ui(11), weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: Theme.ui(28), height: Theme.ui(28))
                .background(Capsule().fill(Theme.selectionFill))
        }
        .buttonStyle(.press)
        .named("Search this agent's conversation")
    }

    /// Metrics + recency on one quiet line: "$0.085 · 12.6k tok · Opus · 2m".
    /// Recency (transcript mtime age) ticks via a gentle TimelineView so it
    /// stays current without a roster refresh — it's the signal for which
    /// agent has been grinding or waiting longest.
    @ViewBuilder
    private var footer: some View {
        if let u = entry.usage {
            let hasMetrics = u.totalTokens > 0
            let hasAge = u.lastActivity != nil
            if hasMetrics || hasAge {
                HStack(spacing: Theme.ui(6)) {
                    if hasMetrics { Text(metricsLine(u)) }
                    if hasMetrics && hasAge {
                        Text("·").foregroundStyle(Theme.textSecondary.opacity(0.6))
                    }
                    if hasAge {
                        TimelineView(.periodic(from: Date(), by: 30)) { _ in
                            Text(recencyString)
                        }
                    }
                }
                .font(.system(size: Theme.ui(11.5)))
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            }
        }
    }

    private var recencyString: String {
        guard let d = entry.usage?.lastActivity else { return "" }
        let s = max(0, Date().timeIntervalSince(d))
        if s < 8 { return "now" }
        if s < 60 { return "\(Int(s))s" }
        if s < 3600 { return "\(Int(s / 60))m" }
        return "\(Int(s / 3600))h"
    }

    /// Monochrome ordinal so identical agents (two "Claude" cards) are
    /// tellable apart at a glance — quiet grey, never a status colour. Rides
    /// the mark's corner as a small app-style badge.
    private var numberBadge: some View {
        Text("\(number)")
            .font(.system(size: Theme.ui(10), weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(Theme.textPrimary)
            .frame(width: Theme.ui(15), height: Theme.ui(15))
            .background(Circle().fill(Theme.panelBed))
            .overlay(Circle().strokeBorder(Theme.strokeStrong, lineWidth: 1))
    }

    private var statusChip: some View {
        HStack(spacing: Theme.ui(5)) {
            DropGem(color: v.color)
            Text(v.label)
                .font(.system(size: Theme.ui(12)))
                .foregroundStyle(entry.phase == .attention ? AnyShapeStyle(v.color) : AnyShapeStyle(.secondary))
        }
        .fixedSize()
    }

    private var jumpButton: some View {
        Button(action: onJump) {
            Image(systemName: "arrow.up.right")
                .font(.system(size: Theme.ui(11.5), weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: Theme.ui(22), height: Theme.ui(22))
                .background(Circle().fill(Theme.selectionFill))
        }
        .buttonStyle(.press)
        .named("Jump to this pane")
    }

    private func metricsLine(_ u: AgentUsage) -> String {
        var parts = [money(u.estCost), compactTokens(u.totalTokens) + " tok"]
        if let rate = burnRate(u) { parts.append(rate + "/h") }
        if let m = shortModel(u.model) { parts.append(m) }
        return parts.joined(separator: "  ·  ")
    }

    /// Spend per hour, once a session is old enough for the division to
    /// mean something (young sessions read as absurd spikes).
    private func burnRate(_ u: AgentUsage) -> String? {
        guard let start = u.firstActivity, u.estCost > 0 else { return nil }
        let hours = Date().timeIntervalSince(start) / 3600
        return hours > 0.25 ? money(u.estCost / hours) : nil
    }

    /// Live sub-agents (Task tool) this session spawned, as quiet child rows
    /// tied to the parent card by a left guide — so a fan-out shows each
    /// branch's task and spend without leaving the parent's row.
    @ViewBuilder
    private var subAgentChildren: some View {
        if let subs = entry.usage?.subAgents, !subs.isEmpty {
            HStack(alignment: .top, spacing: Theme.ui(9)) {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(Theme.strokeStrong)
                    .frame(width: Theme.ui(1.5))
                VStack(alignment: .leading, spacing: Theme.ui(6)) {
                    Text(subs.count == 1 ? "1 SUB-AGENT" : "\(subs.count) SUB-AGENTS")
                        .font(.system(size: Theme.ui(10), weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(Theme.textSecondary)
                    ForEach(subs) { sub in subAgentRow(sub) }
                }
            }
            .padding(.leading, Theme.ui(2))
        }
    }

    /// What this agent has changed in its repo, since it started. The one
    /// number the status pill can't give you — click through for the diff.
    @ViewBuilder
    private var changesRow: some View {
        if let snap = worktree.snapshot(forCwd: entry.cwd), !snap.isEmpty {
            Button { onJump(); entry.owningState?.review(snap.root, by: entry.pane) } label: {
                HStack(spacing: Theme.ui(7)) {
                    Image(systemName: "arrow.triangle.pull")
                        .font(.system(size: Theme.ui(10), weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                    Text(changesLabel(snap))
                        .font(.system(size: Theme.ui(11)))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textPrimary.opacity(0.85))
                        .lineLimit(1)
                    Text(verbatim: "+\(snap.added)")
                        .foregroundStyle(Color(red: 0.42, green: 0.83, blue: 0.52))
                    Text(verbatim: "−\(snap.removed)")
                        .foregroundStyle(Color(red: 0.93, green: 0.42, blue: 0.42))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: Theme.ui(8.5), weight: .bold))
                        .foregroundStyle(Theme.textSecondary.opacity(0.7))
                }
                .font(.system(size: Theme.ui(11), weight: .semibold, design: .rounded))
                .monospacedDigit()
                .padding(.horizontal, Theme.ui(9))
                .padding(.vertical, Theme.ui(6))
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.selectionFill.opacity(0.55))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Theme.stroke, lineWidth: 0.75))
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .help("Review what this agent changed")
        }
    }

    private func changesLabel(_ snap: WorktreeWatch.Snapshot) -> String {
        var parts: [String] = []
        if snap.fileCount > 0 {
            parts.append("\(snap.fileCount) file\(snap.fileCount == 1 ? "" : "s")")
        }
        if !snap.commits.isEmpty {
            parts.append("\(snap.commits.count) commit\(snap.commits.count == 1 ? "" : "s")")
        }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private var shellFeed: some View {
        if let cmds = entry.usage?.shellCommands, !cmds.isEmpty {
            let recent = Array(cmds.suffix(5))
            HStack(alignment: .top, spacing: Theme.ui(9)) {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(Theme.strokeStrong)
                    .frame(width: Theme.ui(1.5))
                VStack(alignment: .leading, spacing: Theme.ui(5)) {
                    Text("SHELL")
                        .font(.system(size: Theme.ui(10), weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(Theme.textSecondary)
                    ForEach(recent) { c in
                        HStack(spacing: Theme.ui(6)) {
                            Text("$")
                                .font(.system(size: Theme.ui(11), design: .monospaced))
                                .foregroundStyle(Theme.textSecondary.opacity(0.55))
                            Text(c.command)
                                .font(.system(size: Theme.ui(11.5), design: .monospaced))
                                .foregroundStyle(Theme.textPrimary.opacity(0.82))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
            }
            .padding(.leading, Theme.ui(2))
        }
    }

    private func subAgentRow(_ s: SubAgentInfo) -> some View {
        HStack(spacing: Theme.ui(7)) {
            Circle().fill(AgentColor.working)
                .frame(width: Theme.ui(5), height: Theme.ui(5))
            Text(s.task ?? "working…")
                .font(.system(size: Theme.ui(12)))
                .foregroundStyle(Theme.textPrimary.opacity(0.82))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            if s.totalTokens > 0 {
                Text(money(s.estCost) + "  ·  " + compactTokens(s.totalTokens))
                    .font(.system(size: Theme.ui(11)))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize()
            }
        }
    }

    private var replyRow: some View {
        HStack(spacing: Theme.ui(7)) {
            TextField("Reply…", text: $reply)
                .textFieldStyle(.plain)
                .font(.system(size: Theme.ui(12.5)))
                .foregroundStyle(Theme.textPrimary)
                .focused($replyFocused)
                .onSubmit(send)
                .padding(.horizontal, Theme.ui(11)).padding(.vertical, Theme.ui(6))
                .background(Capsule().fill(Theme.selectionFill))
                .overlay(Capsule().strokeBorder(Theme.stroke, lineWidth: 0.75))
            if reply.isEmpty {
                if entry.tool == .claude { searchButton }
                phaseActions
            } else {
                Button(action: send) {
                    Text("Send")
                        .font(.system(size: Theme.ui(11.5), weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, Theme.ui(12)).padding(.vertical, Theme.ui(6))
                        .background(Capsule().fill(AgentColor.working))
                }
                .buttonStyle(.press)
            }
        }
    }

    @ViewBuilder
    private var phaseActions: some View {
        switch entry.phase {
        case .attention:
            // Its answers are its own, and stand beside its question.
            iconButton("questionmark.bubble", AgentColor.attention, "Its Question") { state.notificationsOpen = true }
        case .working, .interrupted:
            iconButton("stop.fill", AgentColor.attention, "Interrupt") { AgentCenter.shared.interrupt(entry) }
        default:
            EmptyView()
        }
    }

    private func iconButton(_ symbol: String, _ tint: Color, _ help: String,
                            _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: Theme.ui(11), weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: Theme.ui(28), height: Theme.ui(28))
                .background(Capsule().fill(tint.opacity(0.15)))
        }
        .buttonStyle(.press)
        .named(help)
    }

    private func send() {
        let t = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        AgentCenter.shared.respond(to: entry, text: t)
        reply = ""
    }
}

/// Apple-system-aligned status palette — the single saturated colour each
/// row is allowed, so the roster reads by state, not by decoration. Each
/// is deeper on light glass, so labels like "Ready" keep text contrast.
private enum AgentColor {
    static let ready       = tone(0.30, 0.82, 0.46, light: (0.08, 0.50, 0.24))
    static let working     = tone(0.92, 0.92, 0.94, light: (0.22, 0.22, 0.26))
    static let attention   = tone(1.00, 0.62, 0.18, light: (0.78, 0.40, 0.00))
    static let interrupted = tone(0.66, 0.69, 0.76, light: (0.38, 0.41, 0.48))
    static let danger      = tone(1.00, 0.36, 0.34, light: (0.80, 0.16, 0.16))

    private static func tone(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat,
                             light l: (CGFloat, CGFloat, CGFloat)) -> Color {
        Theme.dynamic(light: NSColor(srgbRed: l.0, green: l.1, blue: l.2, alpha: 1),
                      dark: NSColor(srgbRed: r, green: g, blue: b, alpha: 1))
    }
}

private func agentVisual(_ p: AgentStatus.Phase) -> (label: String, color: Color) {
    switch p {
    case .ready:       return ("Ready", AgentColor.ready)
    case .working:     return ("Working", AgentColor.working)
    case .attention:   return ("Needs you", AgentColor.attention)
    case .interrupted: return ("Stopped", AgentColor.interrupted)
    case .idle:        return ("Idle", Theme.textSecondary)
    }
}

// MARK: - Tool mark (per-agent logo)

/// The agent's own logo — bundled `claude-mark` / `opencode-mark` png,
/// template-tinted.
struct AgentMark: View {
    let tool: AgentTool
    var size: CGFloat = 16

    var body: some View {
        let templated = tool.markIsTemplate
        if let asset = tool.markAsset,
           let img = MarkImage.load(asset, template: templated) {
            Image(nsImage: img)
                .resizable().interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .foregroundStyle(Color.primary)
        } else {
            Image(systemName: tool.fallbackSymbol)
                .font(.system(size: size * 0.85, weight: .semibold))
                .foregroundStyle(Color.primary)
                .frame(width: size, height: size)
        }
    }
}

extension AgentTool {
    /// Its mark for a menu.
    @MainActor var menuMark: NSImage? {
        markAsset.flatMap { AddAgentMenu.menuMark($0, luminanceMask: !markIsTemplate) }
    }
}

// MARK: - Helpers

private func groupedByWorktree(_ entries: [AgentCenterEntry])
    -> [(key: String, items: [AgentCenterEntry])] {
    var order: [String] = []
    var map: [String: [AgentCenterEntry]] = [:]
    for e in entries {
        let branch = e.usage?.branch
        let key = (branch?.isEmpty == false) ? branch! : e.dirLabel
        if map[key] == nil { order.append(key); map[key] = [] }
        map[key]!.append(e)
    }
    return order.map { (key: $0, items: map[$0]!) }
}

private func compactTokens(_ n: Int) -> String {
    if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
    if n >= 1_000 { return String(format: "%.1fk", Double(n) / 1_000) }
    return "\(n)"
}

private func money(_ d: Double) -> String {
    d >= 1 ? String(format: "$%.2f", d) : String(format: "$%.3f", d)
}

private func shortModel(_ model: String?) -> String? {
    guard let model, !model.isEmpty else { return nil }
    let m = model.lowercased()
    if m.contains("opus") { return "Opus" }
    if m.contains("sonnet") { return "Sonnet" }
    if m.contains("haiku") { return "Haiku" }
    return nil
}
