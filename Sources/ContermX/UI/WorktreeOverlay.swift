import SwiftUI

/// Review card for what an agent changed: commits it made, files it
/// touched, and the diff of whichever file you pick. Fed by
/// `WorktreeWatch` — read-only, so opening it can never disturb a run.
struct WorktreeOverlay: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var watch = WorktreeWatch.shared
    let root: String

    @State private var selected: String?
    @State private var diffText: String = ""
    @State private var loadingDiff = false

    private var snap: WorktreeWatch.Snapshot? { watch.snapshots[root] }

    private static let addColor = Drop.good
    private static let delColor = Drop.bad

    var body: some View {
        BriefingCard(width: 820) {
            VStack(spacing: 0) {
                header
                if let snap {
                    content(snap)
                } else {
                    DropStatement(symbol: "tray", title: "Nothing to review yet")
                }
            }
        }
        .onAppear { watch.refreshNow() }
        .onChange(of: snap?.files.map(\.path), initial: true) { keepAFileOpen() }
    }

    /// The first one to begin with, and again when the open one is gone from
    /// the list, as after a commit.
    private func keepAFileOpen() {
        guard let files = snap?.files, !files.contains(where: { $0.path == selected }) else { return }
        selected = files.first?.path
        diffText = ""
        files.first.map(loadDiff)
    }

    // MARK: Header

    private var header: some View {
        DropHeader(title: (root as NSString).lastPathComponent,
                   onClose: { state.closeWorktreeReview() }) {
            DropContext(snap.map(headerLine) ?? root)
        } controls: {
            if snap != nil {
                // Re-baselines at the current HEAD: the next look starts from
                // what you just read rather than repeating it.
                DropButton(title: "Mark Reviewed") {
                    watch.acknowledge(root: root)
                    state.closeWorktreeReview()
                }
                .help("Measure the next changes from here")
            }
        }
    }

    private func headerLine(_ snap: WorktreeWatch.Snapshot) -> String {
        var parts = [snap.branch]
        if snap.isEmpty {
            parts.append("no changes since the agent started")
        } else {
            parts.append(snap.summary)
            if snap.truncated { parts.append("list truncated") }
        }
        return parts.joined(separator: "  ·  ")
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ snap: WorktreeWatch.Snapshot) -> some View {
        if snap.isEmpty {
            DropStatement(symbol: "checkmark",
                          title: "Nothing changed",
                          message: "The working tree matches the commit the agent started from.")
        } else {
            HStack(alignment: .top, spacing: 10) {
                well { fileList(snap) }
                    .frame(width: 280)
                well { diffPane }
            }
            .frame(height: 420)
            .padding([.horizontal, .bottom], Drop.inset)
        }
    }

    private func well<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .dropWell()
            .clipShape(RoundedRectangle(cornerRadius: Drop.wellRadius, style: .continuous))
    }

    private func fileList(_ snap: WorktreeWatch.Snapshot) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !snap.commits.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        DropEyebrow("Committed")
                            .padding(.horizontal, 10)
                        ForEach(snap.commits) { commitRow($0) }
                    }
                }
                if !snap.files.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        DropEyebrow("Working tree")
                            .padding(.horizontal, 10)
                            .padding(.bottom, 2)
                        ForEach(snap.files) { fileRow($0) }
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 12)
        }
        .scrollIndicators(.never)
    }

    private func commitRow(_ c: WorktreeWatch.Commit) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Text(c.id)
                .font(Drop.mono(11))
                .foregroundStyle(Color.secondary)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(c.subject)
                    .font(Drop.display(12, .medium))
                    .foregroundStyle(Color.primary.opacity(0.92))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: "\(c.files) file\(c.files == 1 ? "" : "s") · +\(c.added) −\(c.removed)")
                    .font(Drop.mono(10.5))
                    .foregroundStyle(Color.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }

    private func fileRow(_ f: WorktreeWatch.FileChange) -> some View {
        ReviewFileRow(selected: selected == f.path) {
            selected = f.path
            loadDiff(f)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: f.status.glyph)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(statusColor(f.status))
                    .frame(width: 13)
                VStack(alignment: .leading, spacing: 2) {
                    Text(shortPath(f.path))
                        .font(Drop.mono(11.5))
                        .foregroundStyle(Color.primary.opacity(0.92))
                        .lineLimit(1)
                        .truncationMode(.head)
                    if let from = f.renamedFrom {
                        Text("was \(shortPath(from))")
                            .font(Drop.mono(10.5))
                            .foregroundStyle(Color.secondary.opacity(0.8))
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
                Spacer(minLength: 4)
                if f.staged {
                    Text("Staged")
                        .font(Drop.display(10.5, .regular))
                        .foregroundStyle(Color.secondary)
                }
                if f.countsUnknown {
                    Text(f.isBinary ? "bin" : "—")
                        .font(Drop.mono(10.5))
                        .foregroundStyle(Color.secondary)
                } else {
                    HStack(spacing: 4) {
                        Text(verbatim: "+\(f.added ?? 0)").foregroundStyle(Self.addColor)
                        Text(verbatim: "−\(f.removed ?? 0)").foregroundStyle(Self.delColor)
                    }
                    .font(Drop.mono(10.5, .medium))
                }
            }
        }
    }

    private func statusColor(_ s: WorktreeWatch.Status) -> Color {
        switch s {
        case .added, .untracked: return Self.addColor
        case .deleted:           return Self.delColor
        default:                 return Color.secondary
        }
    }

    /// Keeps the filename and its immediate parent — a full repo-relative
    /// path in the list column truncates to nothing useful.
    private func shortPath(_ p: String) -> String {
        let parts = p.split(separator: "/")
        guard parts.count > 2 else { return p }
        return "…/" + parts.suffix(2).joined(separator: "/")
    }

    private var diffPane: some View {
        Group {
            if let selected {
                ScrollView([.vertical, .horizontal]) {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(diffLines.enumerated()), id: \.offset) { _, line in
                            Text(line.isEmpty ? " " : line)
                                .font(Drop.mono(11))
                                .foregroundStyle(diffColor(line))
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .opacity(loadingDiff ? 0.4 : 1)
                // Each file is its own view, so another one starts at its top.
                .id(selected)
            } else {
                Text("Everything is committed")
                    .font(Drop.display(12, .regular))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var diffLines: [String] {
        // A very large diff is a scroll nobody reads; the file list already
        // reported its true size.
        Array(diffText.split(separator: "\n", omittingEmptySubsequences: false)
            .prefix(3000)).map(String.init)
    }

    private func diffColor(_ line: String) -> Color {
        if line.hasPrefix("+++") || line.hasPrefix("---") {
            return Color.secondary.opacity(0.7)
        }
        if line.hasPrefix("@@") { return Color.secondary }
        if line.hasPrefix("+") { return Self.addColor }
        if line.hasPrefix("-") { return Self.delColor }
        if line.hasPrefix("diff ") || line.hasPrefix("index ")
            || line.hasPrefix("new file") || line.hasPrefix("deleted file") {
            return Color.secondary.opacity(0.6)
        }
        return Color.primary.opacity(0.8)
    }

    private func loadDiff(_ f: WorktreeWatch.FileChange) {
        loadingDiff = true
        let root = root
        let path = f.path
        let untracked = f.status == .untracked
        Task.detached(priority: .userInitiated) {
            let text = WorktreeWatch.diff(root: root, path: path, untracked: untracked)
            await MainActor.run {
                guard selected == path else { return }
                diffText = text
                loadingDiff = false
            }
        }
    }
}

private struct ReviewFileRow<Label: View>: View {
    let selected: Bool
    let action: () -> Void
    @ViewBuilder var label: Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassFill(selected, hovering: hovering,
                           in: RoundedRectangle(cornerRadius: Drop.wellRadius - 6, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .onHover { hovering = $0 }
    }
}
