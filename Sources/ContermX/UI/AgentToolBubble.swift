import AppKit
import SwiftUI

/// A kind's mark at a given size, in one colour — drawn, bundled as a
/// template, or an SF Symbol, never a bitmap with its own palette, so a
/// row of them reads as one set.
struct AgentToolGlyph: View {
    let kind: AgentToolKind
    var color: Color
    var size: CGFloat

    var body: some View {
        switch kind {
        case .terraform:  TerraformGlyph(color: color, size: size)
        case .ansible:    AnsibleMark(color: color, size: size)
        case .helm:       bundled("helm-mark", fallback: "sailboat.fill")
        case .docker:     bundled("docker-mark", fallback: "shippingbox.fill")
        case .github:     bundled("github-mark", fallback: "cat.fill")
        case .agent:      AgentBrandMark(color: color, size: size)
        case .kubernetes: symbol("helm")
        case .ssh:        symbol("network")
        case .git:        symbol("arrow.triangle.branch")
        case .shell:      bundled("shell-mark", fallback: "terminal")
        case .read:       symbol("doc.text")
        case .edit:       symbol("square.and.pencil")
        case .search:     symbol("text.magnifyingglass")
        case .webSearch:  symbol("sparkle.magnifyingglass")
        case .webFetch:   symbol("globe")
        case .todo:       symbol("checklist")
        case .skill:      symbol("wand.and.stars")
        case .mcp:        symbol("puzzlepiece.extension")
        }
    }

    @ViewBuilder
    private func bundled(_ asset: String, fallback: String) -> some View {
        if let img = MarkImage.load(asset, template: true) {
            Image(nsImage: img)
                .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .foregroundStyle(color)
        } else {
            symbol(fallback)
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: size * 0.88, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: size, height: size)
    }
}

extension AgentToolKind {
    /// How a call of it moves while it runs.
    var figure: DotFigure {
        switch self {
        case .agent: .sphere
        case .read, .todo: .columns
        case .search, .webSearch: .scan
        case .edit, .skill, .docker, .kubernetes, .helm: .build
        case .webFetch, .ssh, .github, .mcp: .twist
        case .shell, .git, .terraform, .ansible: .path
        }
    }
}

/// One kind of call in flight, as a round chip: its mark, how many of them
/// run at once, and a red dot when the last one failed.
struct AgentToolBubble: View {
    let run: AgentToolRun
    var count: Int = 1
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.ui(4)) {
                AgentToolGlyph(kind: run.kind,
                               color: .primary.opacity(run.isRunning || hovering ? 0.85 : 0.5),
                               size: Theme.ui(12))
                if count > 1 {
                    Text("\(count)")
                        .font(.system(size: Theme.ui(11), weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                } else if !run.isRunning, run.failed {
                    Circle().fill(.red).frame(width: Theme.ui(5), height: Theme.ui(5))
                }
            }
            .padding(.horizontal, Theme.ui(6))
            .frame(minWidth: Glass.chip)
            .frame(height: Glass.chip)
            .paneChip()
            .contentShape(Capsule())
        }
        .buttonStyle(.press)
        .onHover { hovering = $0 }
        .help("\(run.kind.displayName) · \(state)\n\(run.headline(in: nil) ?? run.title)")
        .accessibilityLabel("\(run.kind.displayName), \(state)")
    }

    private var state: String {
        if run.isRunning { return count > 1 ? "\(count) running" : "running" }
        return run.failed ? "failed" : "done"
    }
}

/// Calls in flight as the chrome shows them: one bubble per kind, in order
/// of first appearance, each held on screen at least `minimumShow` so a
/// call that returns in milliseconds still registers as a pop rather than
/// a flicker.
@MainActor
final class LiveToolBubbles: ObservableObject {
    struct Item: Identifiable, Equatable {
        let kind: AgentToolKind
        var count: Int
        /// The call the bubble stands for: the earliest one running, or
        /// the last one that ran while the bubble is held.
        var run: AgentToolRun
        var id: String { kind.rawValue }
    }

    @Published private(set) var items: [Item] = []
    static let minimumShow: TimeInterval = 1.2

    private var shownAt: [AgentToolKind: Date] = [:]
    private var latest: [AgentToolRun] = []
    private var generation = 0

    func sync(_ runs: [AgentToolRun]) {
        latest = runs
        let now = Date()
        var byKind: [AgentToolKind: [AgentToolRun]] = [:]
        for r in runs where r.isRunning { byKind[r.kind, default: []].append(r) }

        var next: [Item] = []
        var soonest: TimeInterval?
        for item in items {
            if let live = byKind[item.kind] {
                next.append(Item(kind: item.kind, count: live.count, run: live[0]))
                byKind[item.kind] = nil
            } else if let at = shownAt[item.kind], now.timeIntervalSince(at) < Self.minimumShow {
                // Ended before its time: keep it, showing how it ended.
                var held = item
                held.count = 1
                if let done = runs.first(where: { $0.id == item.run.id }) { held.run = done }
                next.append(held)
                let remaining = Self.minimumShow - now.timeIntervalSince(at)
                soonest = min(soonest ?? remaining, remaining)
            } else {
                shownAt[item.kind] = nil
            }
        }
        for (kind, live) in byKind.sorted(by: { $0.value[0].startedAt < $1.value[0].startedAt }) {
            next.append(Item(kind: kind, count: live.count, run: live[0]))
            shownAt[kind] = now
        }
        if next != items { items = next }
        if let soonest { resync(after: soonest + 0.05) }
    }

    private func resync(after delay: TimeInterval) {
        generation &+= 1
        let gen = generation
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, self.generation == gen else { return }
            self.sync(self.latest)
        }
    }
}
