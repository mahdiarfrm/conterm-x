import AppKit
import CxCore
import SwiftUI

/// Where a text of several lines is written: Return is the end of it, and
/// Return with ⇧ a new line. It is as high as what is in it.
struct WritingField: NSViewRepresentable {
    let text: String
    /// What it is for, for VoiceOver.
    let label: String
    var size = 12.0
    /// Whether it takes the keyboard as soon as it is there.
    var comesForward = true
    let type: (String) -> Void, finish: () -> Void, cancel: () -> Void
    /// ↑ in the first line, and files that are pasted or dropped. False leaves
    /// them to the text.
    var above: () -> Bool = { false }
    var take: ((NSPasteboard) -> Bool)?

    final class Field: NSTextView {
        fileprivate var comesForward = true
        fileprivate var take: ((NSPasteboard) -> Bool)?
        /// Set for the one a block has below its list.
        fileprivate(set) var isEntry = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard comesForward, let window, window.firstResponder !== self else { return }
            window.makeFirstResponder(self)
            toEnd()
        }
        func toEnd() { setSelectedRange(NSRange(location: (string as NSString).length, length: 0)) }
        /// Beside its own layout, which is for the width it has: several are
        /// tried before one is taken.
        func height(for width: CGFloat) -> CGFloat {
            // The last line counts too while nothing is in it.
            let all = string.isEmpty || string.hasSuffix("\n") ? string + "x" : string
            return (all as NSString).boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                  attributes: [.font: font ?? .systemFont(ofSize: Theme.ui(12))]).height.rounded(.up)
        }
        fileprivate var isInFirstLine: Bool {
            guard let layoutManager, layoutManager.numberOfGlyphs > 0 else { return true }
            let at = min(layoutManager.glyphIndexForCharacter(at: selectedRange().location), layoutManager.numberOfGlyphs - 1)
            return layoutManager.lineFragmentRect(forGlyphAt: at, effectiveRange: nil).minY < 1
        }

        // MARK: Files

        override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { take == nil ? super.readablePasteboardTypes : super.readablePasteboardTypes + Cargo.types }
        override func paste(_ sender: Any?) { if take?(.general) != true { pasteAsPlainText(sender) } }
        /// Text goes where it is dropped, and files to those that are kept for it.
        override func draggingEntered(_ s: any NSDraggingInfo) -> NSDragOperation { take != nil && Cargo.isIn(s.draggingPasteboard) ? .copy : super.draggingEntered(s) }
        override func draggingUpdated(_ s: any NSDraggingInfo) -> NSDragOperation { take != nil && Cargo.isIn(s.draggingPasteboard) ? .copy : super.draggingUpdated(s) }
        override func performDragOperation(_ s: any NSDraggingInfo) -> Bool {
            if let take, Cargo.isIn(s.draggingPasteboard) { return take(s.draggingPasteboard) }
            return super.performDragOperation(s)
        }
    }
    @MainActor final class Keys: NSObject, NSTextViewDelegate {
        var field: WritingField
        init(_ field: WritingField) { self.field = field }
        func textDidChange(_ n: Notification) { (n.object as? NSTextView).map { field.type($0.string) } }
        func textView(_ v: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline(_:)):
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true { v.insertNewlineIgnoringFieldEditor(nil) } else { field.finish() }
            case #selector(NSResponder.cancelOperation(_:)): field.cancel()
            case #selector(NSResponder.moveUp(_:)): return (v as? Field)?.isInFirstLine == true && field.above()
            // Out of it, as from any field; a tab in such a text is of no use.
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
        v.comesForward = comesForward
        v.isEntry = take != nil
        v.isRichText = false
        v.allowsUndo = true
        v.drawsBackground = false
        v.textContainerInset = .zero
        v.textContainer?.lineFragmentPadding = 0
        v.textContainer?.widthTracksTextView = true
        v.isAutomaticQuoteSubstitutionEnabled = false
        v.isAutomaticDashSubstitutionEnabled = false
        v.font = .systemFont(ofSize: Theme.ui(size))
        v.textColor = .labelColor
        v.string = text
        if take != nil { v.registerForDraggedTypes(v.acceptableDragTypes + Cargo.types) }
        update(v)
        return v
    }
    func updateNSView(_ v: Field, context: Context) {
        context.coordinator.field = self
        update(v)
        // Only from outside: what is typed is there already.
        if v.string != text, !v.hasMarkedText() { v.string = text; v.toEnd() }
    }
    private func update(_ v: Field) { v.take = take; if v.accessibilityLabel() != label { v.setAccessibilityLabel(label) } }
    func sizeThatFits(_ size: ProposedViewSize, nsView: Field, context: Context) -> CGSize? {
        guard let w = size.width, w.isFinite, w > 0 else { return nil }
        return CGSize(width: w, height: nsView.height(for: w))
    }
}
