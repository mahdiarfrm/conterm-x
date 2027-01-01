import AppKit
import SwiftUI

/// The pill at the top of a pane. It says what goes on in it, and where it is
/// while nothing does. Under the pointer it opens into what can be done with the
/// pane. A click keeps it open; a drag swaps the pane with another. The terminal
/// starts below it (`Glass.paneTop`).
struct ActionPill: View {
    let state: PillState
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
    /// The tab's panes, when this one fills it.
    let over: PaneTree?
    let isActive: Bool
    let open: Bool
    let room: Room
    let dragPayload: String
    let onToggle: () -> Void
    let act: (Action) -> Void
    /// The pointer has come to one of the buttons.
    let reached: () -> Void
    /// It isn't the files itself.
    let offersFiles: Bool
    /// An agent is in it, which changes files.
    let offersReview: Bool
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var still

    /// What the pane's width allows. Where the pane is goes first, then the
    /// words for what goes on, and in the end all buttons but one. So no word is
    /// ever cut: where one has no room, a narrower one of these is shown.
    enum Room: CaseIterable {
        case all, words, marks, one
        var isCompact: Bool { self == .marks || self == .one }
    }
    private var compact: Bool { room.isCompact }

    enum Action { case split(SplitAxis), files, review, find, copyPath, zoom, close, stopCopy }

    /// The folder's own name; the whole path is in the tooltip.
    private var label: String {
        if let block { return [block.title, remoteHost].compactMap { $0 }.joined(separator: " · ") }
        if let remoteHost { return remoteHost }
        if cwd == nil, let program, !program.isEmpty { return program }
        let path = friendlyDirLabel(for: cwd)
        guard let last = path.split(separator: "/").last else { return path }
        return String(last)
    }

    private var showsShortcut: Bool { open && !alone && !compact && (1...9).contains(index) }
    private var isAsking: Bool { if case .agent(let a) = state { a.phase == .attention } else { false } }

    var body: some View {
        HStack(spacing: Theme.ui(8)) {
            handle
                .frame(height: Glass.chip)
                .paneChip(tint: isAsking ? Glass.attention : nil)
                .modifier(DimLight(cause: state.alarm, color: Glass.alarm, strength: 0.85, comesBright: true))
                .glassPart("name", in: space)
            // Next to the pill and not at its end, so that it stays under the
            // pointer when that opens the rest.
            if let over {
                ShrinkButton(tree: over, compact: compact) { act(.zoom) }
                    .glassPart("zoom", in: space)
                    .modifier(HeldRow.First(isBack: true, reached: reached))
            }
            if case .copies(let upload) = state, upload.phase == .uploading {
                round("xmark", "Cancel the copy", .stopCopy)
            }
            if open, room != .one || alone {
                HStack(spacing: Theme.ui(2)) {
                    if !compact {
                        button("rectangle.split.2x1", "Split right (⌘D)", .split(.horizontal))
                        button("rectangle.split.1x2", "Split down (⇧⌘D)", .split(.vertical))
                    }
                    if offersFiles { button("folder", "Files (⇧⌘E)", .files) }
                    if offersReview, !compact { button("plusminus", "Review changes (⇧⌘R)", .review) }
                    if !compact || !offersFiles { button("magnifyingglass", "Find (⌘F)", .find) }
                    if cwd != nil, !compact { button("doc.on.doc", "Copy the folder's path", .copyPath) }
                }
                .padding(.horizontal, Theme.ui(3))
                .frame(height: Glass.chip)
                .fixedSize()
                .paneChip()
                .glassPart("actions", in: space)
                .modifier(held)
            }
            if open, !alone {
                if over == nil { round("arrow.up.left.and.arrow.down.right", "Fill the tab (⇧⌘↩)", .zoom, as: "zoom").modifier(first(room == .one)) }
                if room != .one { round("xmark", "Close pane (⌘W)", .close).modifier(first(false)) }
            }
        }
    }

    private var held: HeldRow.First { first(true) }
    private func first(_ isFirst: Bool) -> HeldRow.First { .init(isFirst: isFirst, reached: reached) }

    private func button(_ symbol: String, _ help: String, _ action: Action) -> some View {
        GlassButton(symbol: symbol, help: help, size: Glass.chip) { act(action) }
    }
    private func round(_ symbol: String, _ help: String, _ action: Action, as part: String? = nil) -> some View {
        button(symbol, help, action)
            .frame(width: Glass.chip, height: Glass.chip)
            .paneChip(in: Circle())
            .glassPart(part ?? help, in: space)
    }

    private var change: AnyTransition { still ? .opacity : AnyTransition(.blurReplace) }

    /// The part that is dragged and clicked. The catcher takes its clicks,
    /// so the buttons stay beside it, never under it.
    private var handle: some View {
        HStack(spacing: Theme.ui(10)) {
            if state != .place {
                PillWords(state: state, host: remoteHost, compact: compact)
                    .id(state.kind)
                    .transition(change)
            }
            if state == .place || open && room == .all { place.transition(change) }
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
        .help(tooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["Pane \(index)", PillWords.spoken(state), label, over != nil ? "zoomed" : nil].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint(open ? "Hides the pane's actions" : "Shows the pane's actions")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, onToggle)
    }

    private var tooltip: String {
        if case .work(let work) = state { return work.command }
        return remoteHost ?? cwd ?? ""
    }

    private var place: some View {
        HStack(spacing: Theme.ui(6)) {
            Image(systemName: block?.symbol ?? (remoteHost != nil ? "globe" : cwd == nil && program != nil ? "terminal" : "folder"))
                .font(.system(size: Theme.ui(11.5), weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: label)
                .foregroundStyle(.secondary)
            if !compact {
                Text(label)
                    .font(.system(size: Theme.ui(12), weight: .medium))
                    .foregroundStyle(isActive && !alone && state == .place ? .primary : .secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .contentTransition(.numericText(countsDown: wentUp))
            }
            if showsShortcut {
                Text("⌥\(index)")
                    .font(.system(size: Theme.ui(11)))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .transition(.opacity)
            }
        }
    }
}

/// The row at the top of a pane, in its middle. What stands in it changes its
/// width as an agent works, which would move the buttons away from under the
/// pointer, and another one there. So while the pointer is on them the first
/// stays where it is, as far as the pane has room, and the rest makes way.
struct HeldRow: Layout {
    /// Where the first button comes to rest. It slides there as the pill opens,
    /// and the pointer can be on it before: held where it is then, the row would
    /// stop halfway.
    final class Rest { var first: CGFloat? }
    /// Where the first button is to stay.
    var at: CGFloat?
    let rest: Rest

    private struct FirstButton: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d[HorizontalAlignment.center] }
    }
    private static let first = HorizontalAlignment(FirstButton.self)
    /// The way back from filling the tab stands before them all. With a guide of its
    /// own the others keep theirs, and stay the same views as it comes and goes.
    private struct BackButton: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d[HorizontalAlignment.center] }
    }
    private static let back = HorizontalAlignment(BackButton.self)

    /// For each of the buttons.
    struct First: ViewModifier {
        var isFirst = true, isBack = false
        let reached: () -> Void
        func body(content: Content) -> some View {
            Group { if isBack { content.alignmentGuide(HeldRow.back) { $0[.leading] } } else if isFirst { content.alignmentGuide(HeldRow.first) { $0[.leading] } } else { content } }
                .onHover { if $0 { reached() } }
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let own = subviews.first?.sizeThatFits(proposal) ?? .zero
        return CGSize(width: proposal.width.map { $0.isFinite ? $0 : own.width } ?? own.width, height: own.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for v in subviews {
            let d = v.dimensions(in: proposal), room = bounds.width - d.width
            let first = d[explicit: Self.back] ?? d[explicit: Self.first]
            var x = room / 2
            if room > 0, let at, let first { x = min(max(at - first, 0), room) }
            rest.first = first.map { x + $0 }
            v.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY), proposal: proposal)
        }
    }
}

/// What goes on: a figure that moves as the work does, what it is and for how
/// long. An agent has its own mark, and a sphere while it thinks.
private struct PillWords: View {
    let state: PillState
    /// The machine at the other end of an `ssh`.
    let host: String?
    let compact: Bool

    var body: some View {
        HStack(spacing: Theme.ui(6)) {
            switch state {
            case .place: EmptyView()
            case .cutOff(let words):
                LinkMark(size: 16)
                text(words)
            case .reaching(let there):
                DotMotion(there.installs ? .pack : .twist, size: Theme.ui(18))
                text(there.words)
            case .agent(let agent):
                mark(of: agent.tool)
                text(agent.label, isLoud: agent.phase == .attention)
                if agent.phase == .working {
                    if let percent = agent.progress { ProgressMark(color: .secondary, percent: percent) } else { DotSphere(size: Theme.ui(16)) }
                }
            case .copies(let upload):
                switch upload.phase {
                case .uploading: DotMotion(.handover, size: Theme.ui(18)); text("Copying \(upload.label)…")
                case .done: ResultMark(failed: false); text("Copied \(upload.label)")
                case .failed: ResultMark(failed: true); text("Copy failed")
                }
            case .work(let work):
                DotMotion(work.name?.kind.figure ?? .path, size: Theme.ui(18))
                text(work.name.map { name in host.map { "\(name.title) on \($0)" } ?? name.title } ?? "")
                if let percent = work.progress {
                    ProgressMark(color: .secondary, percent: percent)
                    if !compact { Text("\(percent)%").modifier(Figures()).contentTransition(.numericText()) }
                } else if !compact {
                    // Counted by the system, and only while it is seen.
                    Text(work.began, style: .timer).modifier(Figures())
                }
            case .ended(let result):
                // Below zero the shell never said how it ended.
                ResultMark(failed: result.exitCode < 0 ? nil : result.failed)
                text(Self.word(for: result))
                if !compact { Text((result.failed ? "exit \(result.exitCode) · " : "") + formatCommandDuration(result.durationNs)).modifier(Figures()) }
            }
        }
    }

    private static func word(for r: Pane.CommandResult) -> String { r.exitCode < 0 ? "Ended" : r.failed ? "Failed" : "Done" }

    static func spoken(_ state: PillState) -> String? {
        switch state {
        case .place: nil
        case .cutOff(let words): words
        case .reaching(let there): there.words
        case .agent(let agent): agent.label
        case .copies(let u): (u.phase == .uploading ? "Copying " : u.phase == .done ? "Copied " : "Could not copy ") + u.label
        case .work(let work): work.name?.title
        case .ended(let result): word(for: result) + " after " + formatCommandDuration(result.durationNs)
        }
    }

    private struct Figures: ViewModifier {
        func body(content: Content) -> some View {
            content.font(.system(size: Theme.ui(12), weight: .medium)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).fixedSize()
        }
    }

    @ViewBuilder private func text(_ words: String, isLoud: Bool = false) -> some View {
        if !compact {
            Text(words)
                .font(.system(size: Theme.ui(12), weight: isLoud ? .semibold : .medium))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .fixedSize()
                .contentTransition(.numericText())
        }
    }

    @ViewBuilder private func mark(of tool: AgentTool) -> some View {
        if let asset = tool.pillMarkAsset, let image = MarkImage.load(asset, template: tool.markIsTemplate) {
            Image(nsImage: image)
                .resizable().interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: Theme.ui(16), height: Theme.ui(16))
                .foregroundStyle(.primary)
        } else {
            Image(systemName: tool.fallbackSymbol)
                .font(.system(size: Theme.ui(11), weight: .medium))
                .foregroundStyle(.primary)
        }
    }
}

private struct ResultMark: View {
    /// nil when it isn't known.
    let failed: Bool?
    @State private var landed = false

    var body: some View {
        Image(systemName: failed == nil ? "clock" : failed! ? "xmark.circle.fill" : "checkmark.circle.fill")
            .font(.system(size: Theme.ui(12), weight: .medium))
            .foregroundStyle(failed == nil ? Color.secondary : failed! ? .red : .green)
            .symbolEffect(.bounce, value: landed)
            .onAppear { landed = true }
            .accessibilityHidden(true)
    }
}
