import AppKit
import CxCore
import SwiftUI

/// The changes of a file, line below line, with what was said about them.
struct ChangesPart: View {
    @ObservedObject var model: BlockModel
    @ObservedObject var reader: ChangesReader
    /// By itself it goes through them; among other parts they do that.
    var scrolls = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if scrolls {
            ScrollViewReader { to in
                ScrollView { lines.padding(.bottom, Theme.ui(28)) }
                    .onChange(of: reader.jump) { _, j in
                        guard let j else { return }
                        withAnimation(reduceMotion || !j.isFar ? nil : Theme.Spring.snappy) { to.scrollTo(j.line, anchor: j.isFar ? UnitPoint(x: 0, y: 0.25) : nil) }
                    }
            }
        } else { lines }
    }

    private var lines: some View {
        let notes = reader.notes, all = reader.changes.lines, digits = String(all.last { $0.new ?? $0.old != nil }.flatMap { max($0.new ?? 0, $0.old ?? 0) } ?? 0).count
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(notes[-1] ?? []) { NoteCard(model: model, reader: reader, note: $0) }
            ForEach(all) { l in
                VStack(alignment: .leading, spacing: 0) {
                    if l.kind == .gap { Gap(line: l) }
                    else {
                        LineRow(line: l, digits: max(digits, 2), isFirst: !isChange(all, l.id - 1), isLast: !isChange(all, l.id + 1), isAt: reader.at == l.id,
                                canSay: reader.canSay) { reader.begin(at: l.id) }
                        .equatable()
                    }
                    ForEach(notes[l.id] ?? []) { n in
                        NoteCard(model: model, reader: reader, note: n, isElsewhere: !reader.isAtItsLine(n, below: l.id))
                    }
                    if reader.writing?.about == .line(l.id) { Composer(reader: reader) }
                }
                .id(l.id)
            }
        }
        .padding(.horizontal, Theme.ui(8))
    }
    private func isChange(_ all: [Changes.Line], _ i: Int) -> Bool { all.indices.contains(i) && [.added, .removed].contains(all[i].kind) }
}

private struct LineRow: View, Equatable {
    let line: Changes.Line
    let digits: Int
    /// Of the lines that changed together.
    let isFirst: Bool, isLast: Bool
    let isAt: Bool
    let canSay: Bool, say: () -> Void
    @State private var isOver = false

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.line == b.line && a.digits == b.digits && a.isFirst == b.isFirst && a.isLast == b.isLast && a.isAt == b.isAt && a.canSay == b.canSay
    }

    private var ink: Color? { line.kind == .added ? Drop.good : line.kind == .removed ? Drop.bad : nil }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            ZStack(alignment: .trailing) {
                Text(String(line.new ?? line.old ?? 0)).foregroundStyle(.tertiary).opacity(canSay && (isOver || isAt) ? 0 : 1)
                if canSay, isOver || isAt { Image(systemName: "plus.bubble").foregroundStyle(.primary) }
            }
            .font(.system(size: Theme.ui(10), design: .monospaced))
            .frame(width: Theme.ui(CGFloat(digits) * 6.4 + 8), alignment: .trailing)
            // Not by the colour alone.
            Text(line.kind == .added ? "+" : line.kind == .removed ? "−" : " ").foregroundStyle(ink ?? .secondary)
                .frame(width: Theme.ui(20))
            Text(text).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: Theme.ui(11.5), design: .monospaced))
        .padding(.vertical, Theme.ui(1.5)).padding(.trailing, Theme.ui(8))
        .background { shape.fill(ink?.opacity(0.12) ?? .clear) }
        .overlay { if isAt { RoundedRectangle(cornerRadius: Theme.ui(6), style: .continuous).fill(.primary.opacity(0.08)).stroke(.primary.opacity(0.28)).allowsHitTesting(false) } }
        .contentShape(.rect)
        .onHover { isOver = $0 }
        .onTapGesture(perform: say)
        .contextMenu {
            if canSay { Button("Comment…", action: say) }
            Button("Copy Line") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(line.text, forType: .string) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(line.kind == .added ? "Added, " : line.kind == .removed ? "Removed, " : "")line \(line.new ?? line.old ?? 0): \(line.text)")
        .accessibilityAddTraits(isAt ? .isSelected : [])
        .accessibilityAction(named: "Comment") { say() }
    }

    private var shape: UnevenRoundedRectangle {
        let r = Theme.ui(6)
        return .init(topLeadingRadius: isFirst ? r : 0, bottomLeadingRadius: isLast ? r : 0, bottomTrailingRadius: isLast ? r : 0, topTrailingRadius: isFirst ? r : 0, style: .continuous)
    }

    /// What changed in the line stands out in it.
    private var text: AttributedString {
        // Longer than this it is no text that anybody wrote, and laying it out
        // would take seconds.
        let all = Array(line.text.prefix(2_000))
        func piece(_ r: Range<Int>) -> AttributedString { AttributedString(String(all[r]).replacingOccurrences(of: "\t", with: "    ")) }
        guard let c = line.changed?.clamped(to: 0..<all.count), !c.isEmpty, let ink else { return piece(0..<all.count) }
        var middle = piece(c)
        middle.backgroundColor = ink.opacity(0.26)
        return piece(0..<c.lowerBound) + middle + piece(c.upperBound..<all.count)
    }
}

/// Lines that are the same, and aren't shown.
private struct Gap: View {
    let line: Changes.Line
    var body: some View {
        HStack(spacing: Theme.ui(8)) {
            Image(systemName: "ellipsis")
            Text(line.skipped == 1 ? "1 line" : "\(line.skipped) lines").monospacedDigit()
            if !line.text.isEmpty { Text(line.text).font(.system(size: Theme.ui(10.5), design: .monospaced)).lineLimit(1).truncationMode(.tail) }
        }
        .font(.system(size: Theme.ui(10.5))).foregroundStyle(.tertiary)
        .padding(.horizontal, Theme.ui(8)).padding(.vertical, Theme.ui(8))
        .accessibilityElement(children: .combine)
    }
}

private struct NoteCard: View {
    @ObservedObject var model: BlockModel
    @ObservedObject var reader: ChangesReader
    let note: BlockView.Note
    /// Its line isn't among those that are shown.
    var isElsewhere = false

    var body: some View {
        if reader.writing?.about == .note(note.id) { Composer(reader: reader) }
        else {
            HStack(alignment: .firstTextBaseline, spacing: Theme.ui(8)) {
                Image(systemName: "bubble").font(.system(size: Theme.ui(10.5))).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: Theme.ui(2)) {
                    Text(note.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    let about = [isElsewhere ? note.line.map { "Line \($0)" } : nil, note.detail].compactMap { $0 }
                    if !about.isEmpty { Text(about.joined(separator: " · ")).font(.system(size: Theme.ui(10.5))).foregroundStyle(.secondary).lineLimit(2) }
                }
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    ForEach((note.actions ?? []).numbered, id: \.id) { _, a in
                        GlassButton(symbol: BlockView.symbol(a.icon) ?? "ellipsis", help: a.title, size: Theme.ui(22)) {
                            if a.into != nil { reader.begin(a, in: note) } else { model.perform(a) }
                        }
                    }
                }
            }
            .font(.system(size: Theme.ui(12)))
            .card()
            .accessibilityElement(children: .contain).accessibilityLabel("Comment")
        }
    }
}

/// Where a comment is typed: below its line, so that both are in sight.
private struct Composer: View {
    @ObservedObject var reader: ChangesReader

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.ui(8)) {
            CommentField(text: reader.writing?.text ?? "", type: reader.type, finish: reader.finish, cancel: reader.cancel)
                .overlay(alignment: .topLeading) {
                    if reader.writing?.text.isEmpty != false { Text("Comment").foregroundStyle(.tertiary).allowsHitTesting(false).accessibilityHidden(true) }
                }
            HStack(spacing: Theme.ui(8)) {
                Text("⇧↩ for a new line").font(.system(size: Theme.ui(10.5))).foregroundStyle(.tertiary).lineLimit(1)
                Spacer(minLength: 0)
                DropButton(title: "Cancel") { reader.cancel() }
                DropButton(title: "Comment", prominent: true) { reader.finish() }
                    .disabled(reader.writing?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false || reader.writing?.isSending == true)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: Theme.ui(12)))
        .card()
    }
}

/// A few lines of text, sent with Return. It has the keyboard as soon as it is
/// there: a field of SwiftUI gets it a moment later, and what is typed until
/// then would go to the list.
private struct CommentField: NSViewRepresentable {
    let text: String
    let type: (String) -> Void, finish: () -> Void, cancel: () -> Void

    final class Field: NSTextView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.firstResponder !== self else { return }
            window.makeFirstResponder(self)
            setSelectedRange(NSRange(location: (string as NSString).length, length: 0))
        }
        /// Beside its own layout, which is for the width it has: several are
        /// tried before one is taken.
        func height(for width: CGFloat) -> CGFloat {
            // The last line counts too while nothing is in it.
            let all = string.isEmpty || string.hasSuffix("\n") ? string + "x" : string
            return (all as NSString).boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                  attributes: [.font: font ?? .systemFont(ofSize: Theme.ui(12))]).height.rounded(.up)
        }
    }
    @MainActor final class Keys: NSObject, NSTextViewDelegate {
        var field: CommentField
        init(_ field: CommentField) { self.field = field }
        func textDidChange(_ n: Notification) { (n.object as? NSTextView).map { field.type($0.string) } }
        func textView(_ v: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline(_:)):
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { v.insertNewlineIgnoringFieldEditor(nil) } else { field.finish() }
            case #selector(NSResponder.cancelOperation(_:)): field.cancel()
            // Out of it, as from any field; a tab in a comment is of no use.
            case #selector(NSResponder.insertTab(_:)): v.window?.selectNextKeyView(nil)
            case #selector(NSResponder.insertBacktab(_:)): v.window?.selectPreviousKeyView(nil)
            default: return false
            }
            return true
        }
    }
    func makeCoordinator() -> Keys { Keys(self) }

    func makeNSView(context: Context) -> Field {
        let v = Field(usingTextLayoutManager: false)
        v.delegate = context.coordinator
        v.isRichText = false
        v.allowsUndo = true
        v.drawsBackground = false
        v.textContainerInset = .zero
        v.textContainer?.lineFragmentPadding = 0
        v.textContainer?.widthTracksTextView = true
        v.isAutomaticQuoteSubstitutionEnabled = false
        v.isAutomaticDashSubstitutionEnabled = false
        v.font = .systemFont(ofSize: Theme.ui(12))
        v.textColor = .labelColor
        v.string = text
        v.setAccessibilityLabel("Comment")
        return v
    }
    func updateNSView(_ v: Field, context: Context) {
        context.coordinator.field = self
        if v.string != text, !v.hasMarkedText() { v.string = text }
    }
    func sizeThatFits(_ size: ProposedViewSize, nsView: Field, context: Context) -> CGSize? {
        guard let w = size.width, w.isFinite, w > 0 else { return nil }
        return CGSize(width: w, height: nsView.height(for: w))
    }
}

private extension View {
    func card() -> some View {
        padding(.horizontal, Theme.ui(12)).padding(.vertical, Theme.ui(9)).frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.07), in: .rect(cornerRadius: Theme.ui(10), style: .continuous))
            .padding(.vertical, Theme.ui(5)).padding(.leading, Theme.ui(24)).padding(.trailing, Theme.ui(4))
    }
}
