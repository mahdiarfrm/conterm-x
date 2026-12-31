import AppKit
import CoreImage
import SwiftUI

/// AppKit-backed single-line text field with a custom insertion point.
/// macOS `TextField` ignores `.tint` for the caret, and a recolored caret
/// can only be a solid color — so to get a **grey caret with a faint
/// internal prism** (a static light-dispersion shimmer, not a cycling hue)
/// the caret has to be *drawn*. That needs `drawInsertionPoint`, which lives
/// on `NSTextView`, so the input is a single-line `NSTextView` rather than an
/// `NSTextField` (whose caret rides the shared field editor we don't own).
///
/// Self-focuses on appear; routes Return / ↑ / ↓ back out. In the command
/// palette those are already consumed by the global key monitor, so the
/// callbacks default to no-ops.
struct NeonCaretField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var fontSize: CGFloat = 14
    /// The field sits on a light panel — pick a dark, visible caret. The
    /// NSView's own `effectiveAppearance` doesn't follow the light-glass
    /// setting on the palette overlay, so it's passed in explicitly.
    var lightBackground: Bool = false
    /// What is in it at first is there to be typed over.
    var startsSelected = false
    var onSubmit: () -> Void = {}
    var onUp: () -> Void = {}
    var onDown: () -> Void = {}
    /// The keyboard has gone elsewhere, or Escape was pressed.
    var onLeave: ((_ byEscape: Bool) -> Void)?

    func makeNSView(context: Context) -> PrismCaretTextView {
        let tv = PrismCaretTextView()
        // Force TextKit 1 so the layout manager (used to centre the line) is
        // the classic one.
        _ = tv.layoutManager
        tv.wantsLayer = true

        tv.delegate = context.coordinator
        tv.isFieldEditor = true          // single line: Return/Tab end editing
        tv.drawsBackground = false
        tv.backgroundColor = .clear
        tv.isRichText = false
        tv.allowsUndo = true
        tv.focusRingType = .none
        tv.smartInsertDeleteEnabled = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.textColor = NSColor(Theme.textPrimary)
        // Grey fallback if the custom draw path is ever bypassed — never the
        // system blue. The prism override paints over this when it runs.
        tv.insertionPointColor = NSColor(white: 0.6, alpha: 1)

        tv.font = .systemFont(ofSize: fontSize)
        tv.setAccessibilityPlaceholderValue(placeholder)

        // Hug the frame: text starts at the leading edge (the search bar's
        // HStack supplies the surrounding padding), one clipped line.
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = false
        tv.textContainerInset = .zero
        if let container = tv.textContainer {
            container.lineFragmentPadding = 0
            container.maximumNumberOfLines = 1
            container.lineBreakMode = .byClipping
            container.widthTracksTextView = true
        }

        tv.placeholder = placeholder
        tv.lightBackground = lightBackground
        tv.onSubmit = onSubmit
        tv.onUp = onUp
        tv.onDown = onDown
        tv.string = text

        // Self-focus, deferred + re-asserted: the open path may call
        // makeFirstResponder(nil) just before this mounts.
        for delay in [0.0, 0.08, 0.2] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak tv] in
                guard let tv, let w = tv.window,
                      w.firstResponder !== tv else { return }
                w.makeFirstResponder(tv)
                if startsSelected { tv.selectAll(nil) }
            }
        }
        return tv
    }

    func updateNSView(_ tv: PrismCaretTextView, context: Context) {
        // Re-seat the coordinator on the current view value. SwiftUI makes a
        // fresh NeonCaretField (and a fresh `text` binding) on every parent
        // re-render, but the coordinator is created once — so without this it
        // keeps writing through the binding captured at first mount, and
        // `onChange(of:)` on the bound state stops firing reliably.
        context.coordinator.parent = self
        if tv.string != text {
            tv.string = text
            // Typing goes on after what was put there.
            tv.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        }
        tv.placeholder = placeholder
        tv.setAccessibilityPlaceholderValue(placeholder)
        tv.lightBackground = lightBackground
        tv.onSubmit = onSubmit
        tv.onUp = onUp
        tv.onDown = onDown
        tv.needsDisplay = true
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NeonCaretField
        init(_ parent: NeonCaretField) { self.parent = parent }
        func textDidChange(_ note: Notification) {
            guard let tv = note.object as? NSTextView else { return }
            parent.text = tv.string
            // Repaint so the placeholder appears/clears the moment the
            // field empties or gains its first character.
            tv.needsDisplay = true
        }
        func textDidEndEditing(_ note: Notification) { parent.onLeave?(false) }
        func textView(_ tv: NSTextView, doCommandBy command: Selector) -> Bool {
            guard command == #selector(NSResponder.cancelOperation(_:)), let leave = parent.onLeave else { return false }
            leave(true)
            return true
        }
    }
}

/// Single-line `NSTextView` whose insertion point is a thick, grey,
/// prism-tinted bar with a big soft bloom. The caret is a view of its own
/// (the system caret is suppressed): `drawInsertionPoint` clips to the
/// system's ~1pt caret rect. `CaretPicture` draws it.
final class PrismCaretTextView: NSTextView {
    var onSubmit: () -> Void = {}
    var onUp: () -> Void = {}
    var onDown: () -> Void = {}
    var placeholder: String = "" { didSet { if placeholder != oldValue { needsDisplay = true } } }
    var lightBackground = false { didSet { if lightBackground != oldValue { updateCaret() } } }

    private let caretView = CaretView()
    private let caretLayer = CALayer()
    private var isFocused = false
    private static let caretWidth: CGFloat = 4

    // Single-line behavior — Return/arrows leave the field.
    override func insertNewline(_ sender: Any?) { onSubmit() }
    override func insertLineBreak(_ sender: Any?) { onSubmit() }
    override func insertTab(_ sender: Any?) {}
    override func moveUp(_ sender: Any?) { onUp() }
    override func moveDown(_ sender: Any?) { onDown() }

    // The CALayer caret replaces the system one entirely.
    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {}

    // MARK: - Caret layer

    private func setupCaretLayer() {
        guard caretView.superview == nil else { return }
        caretView.wantsLayer = true
        caretView.clipsToBounds = false
        caretLayer.isHidden = true
        caretView.layer?.addSublayer(caretLayer)
        addSubview(caretView)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { setupCaretLayer(); updateCaret() }
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateCaret()
    }

    /// Keep the single line vertically centred, then track the caret.
    override func layout() {
        super.layout()
        let lineH = layoutManager?.defaultLineHeight(for: font ?? .systemFont(ofSize: 14)) ?? 0
        let inset = max(0, (bounds.height - lineH) / 2)
        if abs(textContainerInset.height - inset) > 0.5 {
            textContainerInset = NSSize(width: 0, height: inset)
        }
        updateCaret()
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true   // refresh placeholder
        updateCaret(); restartBlink()
    }
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity,
                                    stillSelecting flag: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: flag)
        updateCaret(); restartBlink()
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { isFocused = true; setupCaretLayer(); updateCaret(); restartBlink() }
        return ok
    }
    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { isFocused = false; stopBlink(); caretLayer.isHidden = true }
        return ok
    }

    /// The caret's x in view coords, cached so `draw(_:)` can abut the
    /// placeholder to it — the caret layer and the drawn text don't share an
    /// origin, so the placeholder is anchored to this measured value.
    private var caretX: CGFloat = 0

    private func updateCaret() {
        setupCaretLayer()
        guard let lm = layoutManager else { return }
        let f = font ?? NSFont.systemFont(ofSize: 14)
        let sel = selectedRange()
        let show = isFocused && sel.length == 0
        caretLayer.isHidden = !show
        guard show else { return }
        caretX = caretXPosition(at: sel.location) + 1      // a touch right
        let inset = max(0, (bounds.height - lm.defaultLineHeight(for: f)) / 2)
        let textCenter = inset + f.ascender - f.capHeight / 2   // glyph visual centre
        let height = f.capHeight + 7                        // a tall, present bar
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let bar = CGRect(x: caretX, y: textCenter - height / 2, width: Self.caretWidth, height: height)
        caretView.frame = bar.insetBy(dx: -CaretPicture.room, dy: -CaretPicture.room)
        caretLayer.frame = caretView.bounds
        let scale = window?.backingScaleFactor ?? 2
        caretLayer.contentsScale = scale
        caretLayer.contents = CaretPicture.of(bar.size, light: lightBackground, scale: scale)
        CATransaction.commit()
        needsDisplay = true   // keep the placeholder glued to the caret
    }

    /// Caret x in view coords, measured from the text itself. The input
    /// system's rect goes by way of the screen and the last finished layout,
    /// and both lag while the palette moves or the text is replaced.
    private func caretXPosition(at location: Int) -> CGFloat {
        guard let storage = textStorage else { return textContainerOrigin.x }
        let line = CTLineCreateWithAttributedString(storage)
        let x = textContainerOrigin.x + CTLineGetOffsetForStringIndex(line, min(location, storage.length), nil)
        return min(x, max(0, bounds.width - Self.caretWidth - 1))
    }
    var caretFrame: CGRect { caretView.frame.insetBy(dx: CaretPicture.room, dy: CaretPicture.room) }

    /// Above the text, but never in the way of a click on it.
    private final class CaretView: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    private func restartBlink() {
        guard isFocused else { return }
        caretLayer.removeAnimation(forKey: "blink")
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.values = [1, 1, 0, 0]
        blink.keyTimes = [0, 0.5, 0.5, 1]
        blink.duration = 1.06
        blink.repeatCount = .infinity
        blink.calculationMode = .discrete
        caretLayer.add(blink, forKey: "blink")
    }
    private func stopBlink() { caretLayer.removeAnimation(forKey: "blink") }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font ?? NSFont.systemFont(ofSize: 14),
            .foregroundColor: NSColor(Theme.textSecondary),
        ]
        // Anchor the placeholder to the actual caret x so the caret sits
        // right against the text, "▌Search", never floating.
        placeholder.draw(at: NSPoint(x: caretX + Self.caretWidth + 2,
                                     y: textContainerInset.height),
                         withAttributes: attrs)
    }
}

/// The caret as it glows: a grey bar with a whisper of prism, softened, in a
/// wide bloom. Drawn once and shown as a picture, since a layer with a Core
/// Image filter lies some points off, and how many differs between versions of
/// macOS.
enum CaretPicture {
    /// Around the bar, for the bloom to run out in.
    static let room: CGFloat = 24
    private static let softness = 1.6, bloom = 8.0

    private struct Key: Hashable { let width, height, scale: CGFloat; let light: Bool }
    @MainActor private static var drawn: [Key: CGImage] = [:]
    @MainActor private static let painter = CIContext(options: [.cacheIntermediates: false])

    @MainActor
    static func of(_ bar: CGSize, light: Bool, scale: CGFloat) -> CGImage? {
        let key = Key(width: bar.width, height: bar.height, scale: scale, light: light)
        if let image = drawn[key] { return image }
        // A light-grey caret disappears on a light bar: a dark one there, with a
        // deeper, tamer bloom that doesn't smear.
        let body = NSColor(white: light ? 0.18 : 0.74, alpha: 1)
        let glow = light ? NSColor(srgbRed: 0.20, green: 0.45, blue: 0.95, alpha: 0.5) : NSColor(srgbRed: 0.64, green: 0.82, blue: 1, alpha: 1)
        let all = CGRect(x: 0, y: 0, width: (bar.width + 2 * room) * scale, height: (bar.height + 2 * room) * scale)
        guard let light = shape(bar, scale, all, glow.cgColor), let core = shape(bar, scale, all, body.cgColor, over: prism) else { return nil }
        let halo = light.applyingGaussianBlur(sigma: bloom * scale), soft = core.applyingGaussianBlur(sigma: softness * scale)
        let image = painter.createCGImage(soft.composited(over: halo), from: all, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        drawn[key] = image
        return image
    }

    /// Top to bottom.
    private static let prism: [CGColor] = [
        NSColor(srgbRed: 1.00, green: 0.32, blue: 0.38, alpha: 0.3),
        NSColor(srgbRed: 1.00, green: 0.72, blue: 0.28, alpha: 0.3),
        NSColor(srgbRed: 0.55, green: 0.86, blue: 0.46, alpha: 0.3),
        NSColor(srgbRed: 0.34, green: 0.70, blue: 1.00, alpha: 0.3),
        NSColor(srgbRed: 0.66, green: 0.46, blue: 1.00, alpha: 0.3),
    ].map(\.cgColor)

    private static func shape(_ bar: CGSize, _ scale: CGFloat, _ all: CGRect, _ fill: CGColor, over: [CGColor] = []) -> CIImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: Int(all.width.rounded(.up)), height: Int(all.height.rounded(.up)), bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: room * scale, y: room * scale, width: bar.width * scale, height: bar.height * scale)
        c.addPath(CGPath(roundedRect: rect, cornerWidth: rect.width / 2, cornerHeight: rect.width / 2, transform: nil))
        c.clip()
        c.setFillColor(fill)
        c.fill(rect)
        if !over.isEmpty, let g = CGGradient(colorsSpace: space, colors: over as CFArray, locations: nil) {
            c.drawLinearGradient(g, start: CGPoint(x: 0, y: rect.maxY), end: CGPoint(x: 0, y: rect.minY), options: [])
        }
        return c.makeImage().map { CIImage(cgImage: $0) }
    }
}
