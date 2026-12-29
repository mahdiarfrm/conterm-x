import AppKit
import CBloodPane

extension Ghostty {
    /// Where a pane is drawn, and where the user's keys and clicks for it arrive.
    @MainActor
    final class SurfaceView: NSView, @MainActor NSTextInputClient {
        weak var controller: SurfaceController?
        let paneLayer = PaneLayer()
        private(set) lazy var screenReader = ScreenReader(self)
        /// While a tab is taken to another window; a pane stays in its own otherwise.
        static var movesWithTab = false

        override init(frame: NSRect) {
            // The renderer needs a size before there is a layout.
            super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
            wantsLayer = true
            // Until there is a frame for a new size the old one stays as it is, at the top.
            layerContentsPlacement = .topLeft
            layerContentsRedrawPolicy = .never
            registerForDraggedTypes([.fileURL, .png, .tiff])
        }
        required init?(coder: NSCoder) { nil }
        isolated deinit {
            NotificationCenter.default.removeObserver(self)
            if let dragMonitor { NSEvent.removeMonitor(dragMonitor) }
        }

        override func makeBackingLayer() -> CALayer { paneLayer }

        // MARK: In the window

        override var acceptsFirstResponder: Bool { true }
        /// Tab in a panel over the terminal goes through the panel's controls, and must not come out
        /// here: the next word would be typed into the shell.
        override var canBecomeKeyView: Bool { false }
        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func becomeFirstResponder() -> Bool {
            let ok = super.becomeFirstResponder()
            clog("conterm: pane=\(controller?.logID ?? "?") took keyboard ok=\(ok)")
            controller?.setFocus(true)
            controller?.onActivate?()
            return ok
        }
        override func resignFirstResponder() -> Bool {
            let ok = super.resignFirstResponder()
            clog("conterm: pane=\(controller?.logID ?? "?") lost keyboard ok=\(ok)")
            controller?.setFocus(false)
            return ok
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSWindow.didChangeScreenNotification, object: nil)
            guard let window else { return }
            updateTrackingAreas()
            // A display with another density isn't always told of as a change of backing.
            center.addObserver(self, selector: #selector(screenChanged), name: NSWindow.didChangeScreenNotification, object: window)
            pushSizeToSurface()
        }
        /// The window still has the density of the display before.
        @objc private func screenChanged(_: Notification) {
            DispatchQueue.main.async { [weak self] in self?.pushSizeToSurface() }
        }
        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            pushSizeToSurface()
        }
        override func viewDidEndLiveResize() {
            super.viewDidEndLiveResize()
            pushSizeToSurface()
        }
        /// In another window now, with its tab.
        func windowChanged() {
            pushSizeToSurface()
            controller?.refresh()
        }

        func pushSizeToSurface() {
            // Less than this is only passed through, while panes are being arranged.
            guard bounds.width > 40, bounds.height > 40 else { return }
            controller?.setSize(bounds.size, scale: window?.backingScaleFactor ?? paneLayer.contentsScale)
        }

        private var trackingArea: NSTrackingArea?
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea { removeTrackingArea(trackingArea) }
            let area = NSTrackingArea(rect: bounds, options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate], owner: self)
            addTrackingArea(area)
            trackingArea = area
        }

        // MARK: Keyboard

        /// What AppKit made of the key that is being dealt with. Nil outside of `keyDown`.
        private var typed: [String]?
        private var marked = ""

        override func keyDown(with event: NSEvent) {
            guard let controller else { return }
            controller.wasUsed = true
            // Nothing here is bound to ⌘Return, and AppKit would beep.
            if PaneKeys.name(of: event)?.hasSuffix("enter") == true, event.modifierFlags.contains(.command) { return }
            // It goes to the agent as well.
            if event.keyCode == 53 { controller.onInterrupt?() }

            // As Alt, Option has no part in which character this is: ⌥a is an `a` and not an `å`.
            var flags = event.modifierFlags, plain = event
            if PaneKeys.optionIsAlt(flags, controller.config.optionIsAlt) {
                flags.remove(.option)
                plain = NSEvent.keyEvent(with: event.type, location: event.locationInWindow, modifierFlags: flags, timestamp: event.timestamp,
                                         windowNumber: event.windowNumber, context: nil, characters: event.characters(byApplyingModifiers: flags) ?? "",
                                         charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "", isARepeat: event.isARepeat,
                                         keyCode: event.keyCode) ?? event
            }
            let wasComposing = hasMarkedText()
            typed = []
            interpretKeyEvents([plain])
            let made = typed?.joined() ?? ""
            typed = nil
            // The input method has the key: it goes on composing, or has just stopped.
            if hasMarkedText() { return }
            if wasComposing {
                controller.compose(made, cursor: 0, isDone: true)
                return
            }
            if let action = controller.config.keys.action(for: event), controller.performBindingAction(action) { return }
            send(event, action: event.isARepeat ? 1 : 0, text: PaneKeys.text(made.isEmpty ? plain.characters ?? "" : made))
        }
        override func keyUp(with event: NSEvent) { if !hasMarkedText() { send(event, action: 2, text: "") } }

        private func send(_ event: NSEvent, action: UInt32, text: String) {
            // A character that no single key gives, as from the panel of emoji, is only text.
            guard let key = PaneKeys.key(of: event) ?? text.unicodeScalars.first?.value else { return }
            let shifted = event.modifierFlags.contains(.shift) ? event.characters(byApplyingModifiers: .shift)?.unicodeScalars.first?.value : nil
            controller?.key(key, mods: PaneKeys.mods(event.modifierFlags), action: action, text: text, shifted: shifted.map { $0 < 0x20 || $0 > 0xf6ff && $0 < 0xf900 ? 0 : $0 } ?? 0)
        }

        /// A link shows itself as ⌘ goes down over it.
        override func flagsChanged(with event: NSEvent) {
            guard let window, !isPressed else { return }
            let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            if bounds.contains(p) { controller?.pointer(0, button: 3, at: p, clicks: 0, mods: PaneKeys.mods(event.modifierFlags)) }
        }

        func insertText(_ string: Any, replacementRange: NSRange) {
            guard let s = Self.plain(string) else { return }
            controller?.wasUsed = true
            marked = ""
            if typed != nil { typed?.append(s) } else { controller?.compose(s, cursor: 0, isDone: true) }
        }
        func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
            guard let s = Self.plain(string) else { return }
            marked = s
            controller?.compose(s, cursor: selectedRange.location == NSNotFound ? s.count : s.utf16.prefix(selectedRange.location).count, isDone: false)
        }
        func unmarkText() {
            guard hasMarkedText() else { return }
            marked = ""
            controller?.compose("", cursor: 0, isDone: false)
        }
        private static func plain(_ s: Any) -> String? { s as? String ?? (s as? NSAttributedString)?.string }
        func hasMarkedText() -> Bool { !marked.isEmpty }
        func markedRange() -> NSRange { NSRange(location: marked.isEmpty ? NSNotFound : 0, length: marked.utf16.count) }
        func selectedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
        func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
        func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
        /// Where the list of an input method goes: at the cursor.
        func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
            guard let window, let i = controller?.info else { return .zero }
            let cell = CGSize(width: CGFloat(i.cell_width), height: CGFloat(i.cell_height))
            let r = NSRect(x: CGFloat(i.pad_x) + CGFloat(i.cursor_x) * cell.width, y: CGFloat(i.pad_y) + CGFloat(i.cursor_y) * cell.height, width: cell.width, height: cell.height)
            return window.convertToScreen(convert(r, to: nil))
        }
        func characterIndex(for point: NSPoint) -> Int { NSNotFound }
        /// AppKit would beep for the keys it has a command for.
        override func doCommand(by selector: Selector) {}

        // MARK: Mouse

        private var isPressed = false
        /// Reads a drag from the window's events. The view itself loses it when the panes are laid out
        /// anew under it, which a click can bring about.
        private var dragMonitor: Any?
        private var rest: CGFloat = 0

        private func pointer(_ what: UInt32, _ button: UInt32, _ event: NSEvent, clicks: Int = 0) {
            controller?.pointer(what, button: button, at: convert(event.locationInWindow, from: nil), clicks: clicks, mods: PaneKeys.mods(event.modifierFlags))
        }

        override func mouseDown(with event: NSEvent) {
            // The first click on another pane only gives it the keyboard.
            if window?.firstResponder !== self { window?.makeFirstResponder(self); return }
            isPressed = true
            pointer(1, 0, event, clicks: event.clickCount)
            guard dragMonitor == nil else { return }
            dragMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] e in
                MainActor.assumeIsolated {
                    guard let self, e.window === self.window else { return }
                    if e.type == .leftMouseUp { self.letGo(e) } else { self.pointer(0, 0, e) }
                }
                return e
            }
        }
        override func mouseUp(with event: NSEvent) { letGo(event) }
        private func letGo(_ event: NSEvent) {
            if let dragMonitor { NSEvent.removeMonitor(dragMonitor) }
            dragMonitor = nil
            guard isPressed else { return }
            isPressed = false
            pointer(2, 0, event)
        }

        override func rightMouseDown(with event: NSEvent) {
            if window?.firstResponder !== self { window?.makeFirstResponder(self) }
            NSMenu.popUpContextMenu(makeContextMenu(), with: event, for: self)
        }
        override func rightMouseUp(with event: NSEvent) {}
        override func otherMouseDown(with event: NSEvent) { if event.buttonNumber == 2 { pointer(1, 2, event, clicks: event.clickCount) } }
        override func otherMouseUp(with event: NSEvent) { if event.buttonNumber == 2 { pointer(2, 2, event) } }
        override func otherMouseDragged(with event: NSEvent) { if event.buttonNumber == 2 { pointer(0, 2, event) } }

        override func mouseMoved(with event: NSEvent) {
            // Nothing is pressed while this comes, so the end of a drag was missed.
            if isPressed { letGo(event) }
            pointer(0, 3, event)
        }
        override func mouseExited(with event: NSEvent) { isOverLink = false }

        var isOverLink = false {
            didSet { if isOverLink != oldValue { (isOverLink ? NSCursor.pointingHand : .arrow).set() } }
        }
        override func cursorUpdate(with event: NSEvent) { (isOverLink ? NSCursor.pointingHand : .arrow).set() }

        override func scrollWheel(with event: NSEvent) {
            guard let controller, let cell = controller.font?.cellSize.height else { return }
            let by = controller.config.scroll
            if event.phase == .began { rest = 0 }
            // A trackpad says how far in points; a wheel, how many notches.
            rest += event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 2 * by.precise / cell : event.scrollingDeltaY * by.notch
            let lines = rest.rounded(.towardZero)
            guard lines != 0 else { return }
            rest -= lines
            controller.scroll(lines: Int(lines), at: convert(event.locationInWindow, from: nil), mods: PaneKeys.mods(event.modifierFlags))
        }
    }
}
