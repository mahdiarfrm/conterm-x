import CxCore
import SwiftUI

/// What is picked and opened in the record of an agent's calls, where the
/// keyboard reaches it too.
@MainActor
final class AgentToolBrowser: ObservableObject {
    enum Filter: Hashable { case all, failed, kind(AgentToolKind) }

    @Published var filter = Filter.all { didSet { if filter != oldValue { picked = nil } } }
    /// Finished calls opened to their output.
    @Published var opened: Set<String> = []
    /// The one the arrows are on.
    @Published var picked: String?

    /// `run` was clicked to get here, and starts open.
    func begin(at run: String?) {
        filter = .all
        opened = run.map { [$0] } ?? []
        picked = run
    }

    func running(_ runs: [AgentToolRun]) -> [AgentToolRun] {
        runs.filter { $0.isRunning && shows($0) }.sorted { $0.startedAt < $1.startedAt }
    }
    func finished(_ runs: [AgentToolRun]) -> [AgentToolRun] {
        runs.filter { !$0.isRunning && shows($0) }.sorted { $0.startedAt > $1.startedAt }
    }
    private func shows(_ run: AgentToolRun) -> Bool {
        switch filter {
        case .all: true
        case .failed: run.failed
        case .kind(let kind): run.kind == kind
        }
    }

    func toggle(_ id: String) {
        picked = id
        withAnimation(Theme.Spring.snappy) { if opened.remove(id) == nil { opened.insert(id) } }
    }

    /// The arrows go through the finished calls, Return and Space open one.
    func key(_ code: UInt16, in runs: [AgentToolRun]) -> Bool {
        let ids = finished(runs).map(\.id), at = picked.flatMap(ids.firstIndex)
        switch code {
        case 125: picked = at.map { ids[min($0 + 1, ids.count - 1)] } ?? ids.first
        case 126: picked = at.map { ids[max($0 - 1, 0)] } ?? ids.last
        case 36, 76, 49: if let at { toggle(ids[at]) }
        default: return false
        }
        return true
    }
}

/// What the agent in a pane does and has done, as a record rather than
/// scrollback. The calls in flight come first, each with its clock; under them
/// the finished ones, a line each, with the whole command and its output when
/// opened.
///
/// Colour is for a call that failed. A clean finish stays quiet.
struct AgentToolOverlay: View {
    @EnvironmentObject var state: AppState
    let target: AppState.AgentToolsTarget

    var body: some View {
        BriefingCard(width: Theme.ui(660)) {
            if let pane = state.pane(id: target.paneID) {
                AgentToolPanel(pane: pane, browser: state.toolBrowser)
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
    @ObservedObject var browser: AgentToolBrowser
    @EnvironmentObject var state: AppState

    var body: some View {
        let running = browser.running(pane.toolRuns), finished = browser.finished(pane.toolRuns)
        VStack(spacing: 0) {
            header
            if filters.count > 2 { chips }
            if pane.toolRuns.isEmpty {
                DropStatement(symbol: "list.bullet.rectangle",
                              title: "Nothing yet",
                              message: "Calls appear here as an agent works: shell, files, search, the web, sub-agents, and the tools it reaches for.")
            } else {
                ScrollViewReader { scroll in
                    DropBody(maxHeight: 540) {
                        if !running.isEmpty {
                            DropSection(label: "Now", order: 0) {
                                VStack(spacing: 6) { ForEach(running) { RunningCall(run: $0, folder: pane.cwd) } }
                            }
                            .transition(.opacity)
                        }
                        if !finished.isEmpty {
                            DropSection(label: "Finished", count: finished.count, order: 1) {
                                DropWell {
                                    ForEach(finished) { run in
                                        FinishedCall(run: run, folder: pane.cwd, machine: machine,
                                                     isOpen: browser.opened.contains(run.id),
                                                     isPicked: browser.picked == run.id) { browser.toggle(run.id) }
                                            .id(run.id)
                                    }
                                }
                            }
                        }
                    }
                    .animation(Theme.Spring.snappy, value: running.map(\.id))
                    .onChange(of: browser.picked) { _, id in
                        if let id { withAnimation(Theme.Spring.snappy) { scroll.scrollTo(id) } }
                    }
                }
                // A filter is a different list, back at its top.
                .id(browser.filter)
            }
        }
        .onAppear {
            // The transcript fills in commands and output while this shows.
            AgentCenter.shared.beginObserving()
        }
        .onDisappear { AgentCenter.shared.endObserving() }
    }

    /// Where the agent runs, when its transcript can't be read from here.
    private var machine: String? { pane.host.map(CxRemote.display) ?? pane.awayHost }

    // MARK: Header

    private var header: some View {
        let working = pane.agent.phase == .working
        return HStack(alignment: .top, spacing: 0) {
            ZStack {
                if working { DotSphere(size: Theme.ui(30)).transition(.opacity) }
                else { AgentMark(tool: pane.agent.tool, size: Theme.ui(22)).transition(.opacity) }
            }
            .animation(Theme.Spring.snappy, value: working)
            .frame(width: Theme.ui(32), height: Theme.ui(36))
            .padding(.leading, Drop.inset)
            .padding(.top, 18)
            .padding(.trailing, 12 - Drop.inset)
            DropHeader(title: title, onClose: { state.closeAgentTools() }) {
                DropContext(subtitle)
            }
        }
    }

    /// Without an agent there is nothing yet to call it by.
    private var title: String {
        pane.agent.phase == .idle && pane.toolRuns.isEmpty ? "Agent Calls" : pane.agentTopic ?? pane.agent.tool.displayName
    }

    private var subtitle: String {
        let folder = (friendlyDirLabel(for: pane.cwd) as NSString).lastPathComponent
        let n = pane.toolRuns.count
        return [folder, machine, n == 0 ? nil : n == 1 ? "1 call" : "\(n) calls"].compactMap { $0 }.joined(separator: "  ·  ")
    }

    // MARK: Filters

    /// What there is to filter by, with counts. All alone, or with the one
    /// kind there is, is no choice.
    private var filters: [(filter: AgentToolBrowser.Filter, title: String, count: Int)] {
        let runs = pane.toolRuns, failed = runs.count(where: \.failed)
        var all: [(AgentToolBrowser.Filter, String, Int)] = [(.all, "All", runs.count)]
        if failed > 0 { all.append((.failed, "Failed", failed)) }
        for kind in AgentToolKind.allCases {
            let n = runs.count { $0.kind == kind }
            if n > 0 { all.append((.kind(kind), kind.displayName, n)) }
        }
        return all
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(filters, id: \.filter) { f in
                    DropFilterChip(title: f.title, count: f.count, selected: browser.filter == f.filter) { browser.filter = f.filter }
                }
            }
            .padding(.horizontal, Drop.inset - 4)
        }
        .padding(.bottom, 12)
    }
}

/// A call in flight: what it does, and for how long already.
private struct RunningCall: View {
    let run: AgentToolRun
    let folder: String?

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            DotMotion(run.kind.figure, size: Theme.ui(22)).frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                if let line = run.headline(in: folder) {
                    Text(line)
                        .font(Drop.mono(12.5, .medium))
                        .lineLimit(3)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                    kind.font(Drop.display(11, .regular)).foregroundStyle(.secondary)
                } else {
                    kind.font(Drop.display(13, .medium))
                }
            }
            Spacer(minLength: 8)
            TimelineView(.periodic(from: run.startedAt, by: 1)) { now in
                Text(CallTime.text(now.date.timeIntervalSince(run.startedAt), whole: true))
                    .font(Drop.display(15, .medium))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dropWell()
        .help(run.command ?? "")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(run.kind.displayName), running: \(run.headline(in: folder) ?? "")")
    }

    private var kind: some View {
        HStack(spacing: 5) {
            AgentToolGlyph(kind: run.kind, color: .secondary, size: Theme.ui(11))
            Text(run.kind.displayName)
        }
    }
}

private struct FinishedCall: View {
    let run: AgentToolRun
    let folder: String?
    let machine: String?
    let isOpen: Bool
    let isPicked: Bool
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: toggle) { line }.buttonStyle(.press)
            if isOpen { details.transition(.opacity) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassFill(isPicked && !isOpen, hovering: isOpen || hovering,
                   in: RoundedRectangle(cornerRadius: Drop.wellRadius - 4, style: .continuous))
        .onHover { hovering = $0 }
    }

    private var line: some View {
        HStack(spacing: 10) {
            AgentToolGlyph(kind: run.kind, color: run.failed ? Drop.bad : .secondary, size: Theme.ui(14))
                .frame(width: 20)
                .help(run.kind.displayName)
            Group {
                if let line = run.headline(in: folder) { Text(line).font(Drop.mono(12)) }
                else { Text(run.kind.displayName).font(Drop.display(12.5, .regular)) }
            }
            .lineLimit(1)
            .truncationMode(.tail)
            Spacer(minLength: 8)
            if run.failed { Text("Failed").font(Drop.display(11, .medium)).foregroundStyle(Drop.bad) }
            if let d = run.duration {
                Text(CallTime.text(d))
                    .font(Drop.display(11, .regular))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(run.kind.displayName), \(run.failed ? "failed" : "done"): \(run.headline(in: folder) ?? "")")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Not for a `cd` alone that the line above leaves out.
            if let command = run.command, let line = run.headline(in: folder), !command.hasSuffix(line) { box(command, height: 110) }
            if let output = run.output, !output.isEmpty { box(output, height: 220) }
            else { Text(noOutput).font(Drop.display(12, .regular)).foregroundStyle(.secondary) }
            HStack(spacing: 6) {
                Text(run.startedAt.formatted(date: .omitted, time: .standard))
                    .font(Drop.display(11, .regular))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer()
                if let command = run.command { CopyButton(title: "Copy Command", text: command) }
                if let output = run.output, !output.isEmpty { CopyButton(title: "Copy Output", text: output) }
            }
        }
        .padding(.leading, 30)
    }

    private var noOutput: String {
        if run.resultSeen { return "It printed nothing." }
        if let machine { return "Its output is in the agent's record on \(machine)." }
        return "Reading the output…"
    }

    private func box(_ text: String, height: CGFloat) -> some View {
        DropScroll(maxHeight: height) {
            Text(text)
                .font(Drop.mono(11))
                .lineSpacing(2)
                .foregroundStyle(Color.primary.opacity(0.88))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
        .dropWell(8)
    }
}

/// Says that it did, as nothing else shows it.
private struct CopyButton: View {
    let title: String
    let text: String
    @State private var copied = false

    var body: some View {
        DropButton(title: copied ? "Copied" : title, symbol: copied ? "checkmark" : "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
        }
        .task(id: copied) {
            guard copied, (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
            copied = false
        }
    }
}

private enum CallTime {
    /// `whole`: for a clock that ticks, where tenths would only flicker.
    static func text(_ s: TimeInterval, whole: Bool = false) -> String {
        if s < 10, !whole { return String(format: "%.1fs", max(0, s)) }
        if s < 60 { return "\(max(0, Int(s)))s" }
        let m = Int(s) / 60, r = Int(s) % 60
        return m < 60 ? String(format: "%dm %02ds", m, r) : String(format: "%dh %02dm", m / 60, m % 60)
    }
}
