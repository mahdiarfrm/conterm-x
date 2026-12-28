import AppKit
import SwiftUI
import Testing
@testable import ContermX

@MainActor @Suite struct CaretTests {
    /// It glows evenly to both sides, and the glow has run out at the edge.
    @Test func itHasABloom() throws {
        for light in [true, false] {
            let image = try #require(CaretPicture.of(CGSize(width: 4, height: 18), light: light, scale: 2))
            let rep = NSBitmapImageRep(cgImage: image), middle = image.width / 2, row = image.height / 2
            func clear(_ x: Int) -> CGFloat { rep.colorAt(x: x, y: row)?.alphaComponent ?? 0 }
            #expect(clear(middle) > 0.75 && clear(middle - 16) > 0.03 && clear(0) < 0.01)
            #expect(abs(clear(middle - 16) - clear(middle + 15)) < 0.02)
        }
    }

    /// The palette's cursor stands right after the text, however the text got there.
    @Test func caretFollowsTheText() throws {
        final class Box { var text = "" }
        let box = Box()
        func field() -> NeonCaretField {
            NeonCaretField(text: .init(get: { box.text }, set: { box.text = $0 }), placeholder: "Search")
        }
        let host = NSHostingView(rootView: field())
        let w = NSWindow(contentRect: .init(x: 0, y: 0, width: 400, height: 40), styleMask: .borderless, backing: .buffered, defer: false)
        w.contentView = host
        host.layoutSubtreeIfNeeded()
        func find(_ v: NSView) -> PrismCaretTextView? { v as? PrismCaretTextView ?? v.subviews.lazy.compactMap(find).first }
        let tv = try #require(find(host))
        w.makeFirstResponder(tv)
        let font = try #require(tv.font)
        func expected(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: font]).width + tv.textContainerOrigin.x + 1 }
        for c in "open in new tab " { tv.insertText(String(c), replacementRange: tv.selectedRange()) }
        #expect(abs(tv.caretFrame.minX - expected("open in new tab ")) < 1)
        // As high as the letters are, from the same edge the text is drawn from.
        let letters = tv.textContainerInset.height + font.ascender - font.capHeight / 2
        #expect(tv.isFlipped && abs(tv.caretFrame.midY - letters) < 1)
        for s in ["split right", "a", "close the window now"] {
            box.text = s
            host.rootView = field()
            host.layoutSubtreeIfNeeded()
            #expect(tv.string == s && abs(tv.caretFrame.minX - expected(s)) < 1, "\(s): \(tv.caretFrame.minX) vs \(expected(s))")
        }
        tv.setSelectedRange(NSRange(location: 5, length: 0))
        #expect(abs(tv.caretFrame.minX - expected("close")) < 1)
        box.text = String(repeating: "long words ", count: 20)
        host.rootView = field()
        host.layoutSubtreeIfNeeded()
        #expect(tv.caretFrame.maxX <= tv.bounds.width)
    }
}
