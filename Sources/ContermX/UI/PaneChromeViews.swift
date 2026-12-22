import AppKit
import SwiftUI

/// The chip at a pane's top right: the folder it is in, or the host it is
/// on, and in the focused or hovered pane the buttons that act on it.
/// A click folds it to its mark; a drag swaps the pane with another.
struct PaneTitleChip: View {
    let cwd: String?
    let remoteHost: String?
    let index: Int
    /// The tab's only pane: nothing to choose between, so only the folder.
    let alone: Bool
    let isActive: Bool
    let hovering: Bool
    @Binding var collapsed: Bool
    let dragPayload: String
    let onSplit: (SplitAxis) -> Void
    let onClose: () -> Void

    /// The folder's own name; the whole path is in the tooltip.
    private var label: String {
        if let remoteHost { return remoteHost }
        let path = friendlyDirLabel(for: cwd)
        guard let last = path.split(separator: "/").last else { return path }
        return String(last)
    }

    private var showsButtons: Bool { !alone && !collapsed && (isActive || hovering) }
    private var showsShortcut: Bool { !alone && hovering && (1...9).contains(index) }

    var body: some View {
        HStack(spacing: 0) {
            handle
            if showsButtons {
                HStack(spacing: 0) {
                    GlassButton(symbol: "rectangle.split.2x1", help: "Split right (⌘D)",
                                size: Glass.chip) { onSplit(.horizontal) }
                    GlassButton(symbol: "rectangle.split.1x2", help: "Split down (⇧⌘D)",
                                size: Glass.chip) { onSplit(.vertical) }
                    GlassButton(symbol: "xmark", help: "Close pane (⌘W)",
                                size: Glass.chip, action: onClose)
                }
                .fixedSize()
                .transition(.opacity)
            }
        }
        .frame(height: Glass.chip)
        .paneChip()
    }

    /// The part that is dragged and clicked. The catcher takes its clicks,
    /// so the buttons stay beside it, never under it.
    private var handle: some View {
        HStack(spacing: Theme.ui(5)) {
            Image(systemName: remoteHost == nil ? "folder" : "network")
                .font(.system(size: Theme.ui(10.5), weight: .medium))
                .foregroundStyle(.secondary)
            if !collapsed {
                Text(label)
                    .font(.system(size: Theme.ui(12), weight: .medium))
                    .foregroundStyle(isActive && !alone ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if showsShortcut {
                Text("⌥\(index)")
                    .font(.system(size: Theme.ui(11)))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .transition(.opacity)
            }
        }
        .padding(.leading, Theme.ui(9))
        .padding(.trailing, Theme.ui(showsButtons ? 4 : 9))
        .frame(maxHeight: .infinity)
        .overlay {
            ClickCatcher(onSingle: toggle, onDouble: toggle,
                         dragPayload: dragPayload,
                         dragType: PaneDrag.pasteboardType,
                         clickOnMouseUp: true,
                         dragCornerRadius: .greatestFiniteMagnitude)
        }
        .help(remoteHost ?? cwd ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pane \(index), \(label)")
        .accessibilityHint(collapsed ? "Shows the label" : "Hides the label")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, toggle)
    }

    private func toggle() { collapsed.toggle() }
}

/// A symbol and a few words in a chip: how a command or an upload ended.
private struct PaneNote<Mark: View>: View {
    let text: String
    @ViewBuilder let mark: Mark

    var body: some View {
        HStack(spacing: Theme.ui(5)) {
            mark
            Text(text)
                .font(.system(size: Theme.ui(11), weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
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

    var body: some View {
        switch upload.phase {
        case .uploading:
            PaneNote(text: "Uploading \(upload.label)…") { ProgressMark(color: .secondary) }
        case .done:
            PaneNote(text: "Uploaded \(upload.label)") { ResultMark(failed: false) }
        case .failed:
            PaneNote(text: "Upload failed") { ResultMark(failed: true) }
        }
    }
}

/// How the last command ended, for a few seconds.
struct CommandBadge: View {
    let result: Pane.CommandResult

    var body: some View {
        let took = formatCommandDuration(result.durationNs)
        PaneNote(text: result.failed ? "exit \(result.exitCode) · \(took)" : took) {
            // Below zero the shell never said how it ended.
            ResultMark(failed: result.exitCode < 0 ? nil : result.failed)
        }
    }
}

private struct ResultMark: View {
    /// nil when it isn't known.
    let failed: Bool?

    var body: some View {
        Image(systemName: failed == nil ? "clock" : failed! ? "xmark.circle.fill" : "checkmark.circle.fill")
            .font(.system(size: Theme.ui(11), weight: .medium))
            .foregroundStyle(failed == nil ? Color.secondary : failed! ? .red : .green)
            .accessibilityLabel(failed == nil ? "Finished" : failed! ? "Failed" : "Succeeded")
    }
}
