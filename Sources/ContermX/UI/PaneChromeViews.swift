import AppKit
import SwiftUI

/// The pill at the top of a pane: the folder it is in, or the host it is on.
/// Under the pointer it opens into what can be done with the pane. A click
/// keeps it open; a drag swaps the pane with another. The terminal starts
/// below it (`Glass.paneTop`).
struct PanePill: View {
    /// What a block that is no terminal says it shows.
    let block: (title: String, symbol: String)?
    let cwd: String?
    let program: String?
    let remoteHost: String?
    /// The folder's name rolls the way the change went.
    let wentUp: Bool
    let index: Int
    /// The tab's only pane: nothing to close or choose between.
    let alone: Bool
    let zoomed: Bool
    let isActive: Bool
    let open: Bool
    /// Only the mark, in a pane too narrow for the name.
    let compact: Bool
    let dragPayload: String
    let onToggle: () -> Void
    let act: (Action) -> Void
    @Namespace private var space

    /// It isn't the files itself.
    let offersFiles: Bool

    enum Action { case split(SplitAxis), files, find, copyPath, zoom, close }

    /// The folder's own name; the whole path is in the tooltip.
    private var label: String {
        if let block { return block.title }
        if let remoteHost { return remoteHost }
        if cwd == nil, let program, !program.isEmpty { return program }
        let path = friendlyDirLabel(for: cwd)
        guard let last = path.split(separator: "/").last else { return path }
        return String(last)
    }

    private var showsShortcut: Bool { open && !alone && !compact && (1...9).contains(index) }

    var body: some View {
        HStack(spacing: Theme.ui(8)) {
            handle
                .frame(height: Glass.chip)
                .paneChip()
                .glassPart("name", in: space)
            if open {
                HStack(spacing: Theme.ui(2)) {
                    if !compact {
                        button("rectangle.split.2x1", "Split right (⌘D)", .split(.horizontal))
                        button("rectangle.split.1x2", "Split down (⇧⌘D)", .split(.vertical))
                    }
                    if offersFiles { button("folder", "Files (⇧⌘E)", .files) }
                    if !compact || !offersFiles { button("magnifyingglass", "Find (⌘F)", .find) }
                    if cwd != nil, !compact { button("doc.on.doc", "Copy the folder's path", .copyPath) }
                }
                .padding(.horizontal, Theme.ui(3))
                .frame(height: Glass.chip)
                .fixedSize()
                .paneChip()
                .glassPart("actions", in: space)
                if !alone {
                    button(zoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                           zoomed ? "Back to its place (⇧⌘↩)" : "Fill the tab (⇧⌘↩)", .zoom)
                        .frame(width: Glass.chip, height: Glass.chip)
                        .paneChip(in: Circle())
                        .glassPart("zoom", in: space)
                    button("xmark", "Close pane (⌘W)", .close)
                        .frame(width: Glass.chip, height: Glass.chip)
                        .paneChip(in: Circle())
                        .glassPart("close", in: space)
                }
            }
        }
    }

    private func button(_ symbol: String, _ help: String, _ action: Action) -> some View {
        GlassButton(symbol: symbol, help: help, size: Glass.chip) { act(action) }
    }

    /// The part that is dragged and clicked. The catcher takes its clicks,
    /// so the buttons stay beside it, never under it.
    private var handle: some View {
        HStack(spacing: Theme.ui(6)) {
            Image(systemName: block?.symbol ?? (remoteHost != nil ? "globe" : cwd == nil && program != nil ? "terminal" : "folder"))
                .font(.system(size: Theme.ui(11.5), weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: label)
                .foregroundStyle(.secondary)
            if !compact {
                Text(label)
                    .font(.system(size: Theme.ui(12), weight: .medium))
                    .foregroundStyle(isActive && !alone ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .contentTransition(.numericText(countsDown: wentUp))
            }
            // The other panes are out of sight, so this stays while it is so.
            if zoomed {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: Theme.ui(10), weight: .semibold))
                    .foregroundStyle(.secondary)
                    .transition(.opacity)
            }
            if showsShortcut {
                Text("⌥\(index)")
                    .font(.system(size: Theme.ui(11)))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, Theme.ui(12))
        .frame(maxHeight: .infinity)
        .overlay {
            ClickCatcher(onSingle: onToggle, onDouble: onToggle,
                         dragPayload: dragPayload,
                         dragType: PaneDrag.pasteboardType,
                         clickOnMouseUp: true,
                         dragCornerRadius: .greatestFiniteMagnitude)
        }
        .help(remoteHost ?? cwd ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pane \(index), \(label)\(zoomed ? ", zoomed" : "")")
        .accessibilityHint(open ? "Hides the pane's actions" : "Shows the pane's actions")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, onToggle)
    }
}

struct PaneNote<Mark: View>: View {
    /// None leaves the mark.
    let text: String?
    /// A symbol after it, for what a click does.
    var end: String?
    var isEndLit = false
    @ViewBuilder let mark: Mark

    var body: some View {
        HStack(spacing: Theme.ui(5)) {
            mark
            if let text {
                Text(text)
                    .font(.system(size: Theme.ui(11), weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .contentTransition(.numericText())
            }
            if let end {
                Image(systemName: end)
                    .font(.system(size: Theme.ui(8.5), weight: .bold))
                    .foregroundStyle(isEndLit ? .primary : .secondary)
            }
        }
        .padding(.horizontal, Theme.ui(9))
        .frame(height: Glass.chip)
        .paneChip()
        .accessibilityElement(children: .combine)
    }
}

/// An scp drop on an ssh pane: running, then briefly how it went.
struct UploadBadge: View {
    let upload: Pane.Upload
    var compact = false
    let cancel: () -> Void
    @State private var hovering = false

    var body: some View {
        switch upload.phase {
        case .uploading:
            Button(action: cancel) {
                PaneNote(text: compact ? nil : "Copying \(upload.label)…", end: "xmark", isEndLit: hovering) { DotMotion(.handover, size: Theme.ui(16)) }
            }
            .buttonStyle(.press)
            .onHover { hovering = $0 }
            .help("Cancel the upload")
            .accessibilityLabel("Copying \(upload.label). Cancel")
        case .done:
            PaneNote(text: compact ? nil : "Copied \(upload.label)") { ResultMark(failed: false) }
        case .failed:
            PaneNote(text: compact ? nil : "Copy failed") { ResultMark(failed: true) }
        }
    }
}

/// How the last command ended, for a few seconds.
struct CommandBadge: View {
    let result: Pane.CommandResult
    var compact = false

    var body: some View {
        let took = formatCommandDuration(result.durationNs)
        PaneNote(text: compact ? nil : result.failed ? "exit \(result.exitCode) · \(took)" : took) {
            // Below zero the shell never said how it ended.
            ResultMark(failed: result.exitCode < 0 ? nil : result.failed)
        }
    }
}

private struct ResultMark: View {
    /// nil when it isn't known.
    let failed: Bool?
    @State private var landed = false

    var body: some View {
        Image(systemName: failed == nil ? "clock" : failed! ? "xmark.circle.fill" : "checkmark.circle.fill")
            .font(.system(size: Theme.ui(11), weight: .medium))
            .foregroundStyle(failed == nil ? Color.secondary : failed! ? .red : .green)
            .symbolEffect(.bounce, value: landed)
            .onAppear { landed = true }
            .accessibilityLabel(failed == nil ? "Finished" : failed! ? "Failed" : "Succeeded")
    }
}
