import AppKit
import SwiftUI

/// What a command has printed: text that can be selected and copied.
struct EditorOutputText: NSViewRepresentable {
    let output: EditorPanels.Output, scroller: EditorOutputScroller

    final class Text: NSTextView {
        /// As the text of the editor is drawn, or the same letters are heavier.
        override func draw(_ dirtyRect: NSRect) {
            NSGraphicsContext.current?.cgContext.setShouldSmoothFonts(false)
            super.draw(dirtyRect)
        }
        /// Keys go on to the editor; only what is copied is of this.
        override func keyDown(with event: NSEvent) {
            guard let editor else { return super.keyDown(with: event) }
            window?.makeFirstResponder(editor)
            editor.keyDown(with: event)
        }
        private var editor: EditorView? {
            var v = superview
            while let one = v { if let e = one as? EditorView { return e }; v = one.superview }
            return nil
        }
    }

    func makeNSView(context: Context) -> NSScrollView {
        let text = Text(usingTextLayoutManager: false), scroll = NSScrollView()
        text.isEditable = false
        text.drawsBackground = false
        text.textContainerInset = EditorView.padding
        text.textContainer?.lineFragmentPadding = 0
        text.textContainer?.widthTracksTextView = true
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.setAccessibilityLabel("Output")
        scroll.documentView = text
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroller.view = scroll
        return scroll
    }
    func updateNSView(_ v: NSScrollView, context: Context) {
        guard let text = v.documentView as? Text, text.textStorage?.isEqual(to: output.text) != true else { return }
        // More of the same, as from a program that still runs: its end is seen,
        // unless the user has gone back.
        let goesOn = scroller.number == output.number, isAtEnd = scroller.isAtEnd
        text.textStorage?.setAttributedString(output.text)
        scroller.number = output.number
        DispatchQueue.main.async { goesOn && isAtEnd ? scroller.toEnd() : goesOn ? () : scroller.toStart() }
    }
}

/// Moves the output by keys.
@MainActor
final class EditorOutputScroller {
    weak var view: NSScrollView?
    fileprivate(set) var number = 0

    private var reach: CGFloat {
        guard let view, let d = view.documentView else { return 0 }
        return max(0, d.frame.height - view.contentView.bounds.height)
    }
    /// Whether there is more of it than is in sight.
    var canMove: Bool { reach > 1 }
    var isAtEnd: Bool { (view?.contentView.bounds.minY ?? 0) >= reach - 1 }
    func move(by points: CGFloat) { go(to: (view?.contentView.bounds.minY ?? 0) + points) }
    func movePages(_ n: CGFloat) { move(by: n * (view?.contentView.bounds.height ?? 0)) }
    func toStart() { go(to: 0) }
    func toEnd() { go(to: .greatestFiniteMagnitude) }
    private func go(to y: CGFloat) {
        guard let view else { return }
        view.contentView.scroll(to: CGPoint(x: 0, y: min(max(0, y), reach)))
        view.reflectScrolledClipView(view.contentView)
        view.flashScrollers()
    }
}
