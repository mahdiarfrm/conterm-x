import SwiftUI

/// Drags the sidebar wider or narrower.
///
/// Implemented at the AppKit level so we can override
/// `mouseDownCanMoveWindow` — otherwise the window's
/// `isMovableByWindowBackground = true` setting eats the drag and
/// drags the whole window instead of resizing.
struct SidebarResizeHandle: NSViewRepresentable {
    @Binding var width: Double

    func makeNSView(context: Context) -> HandleView {
        let v = HandleView()
        v.onDrag = { delta in
            let proposed = width + Double(delta)
            width = max(260, min(360, proposed))
        }
        return v
    }

    func updateNSView(_ v: HandleView, context: Context) {
        v.onDrag = { delta in
            let proposed = width + Double(delta)
            width = max(260, min(360, proposed))
        }
    }

    // The handle draws nothing — the resize cursor is the affordance.
    // A painted line can't work here: tracking areas only fire on
    // mouse moves, so when the auto-hide panel slides out from under
    // a stationary cursor the hover state (and its bright line)
    // sticks until the next mouse pass.
    final class HandleView: NSView {
        var onDrag: (CGFloat) -> Void = { _ in }
        private var trackingArea: NSTrackingArea?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            translatesAutoresizingMaskIntoConstraints = false
        }
        required init?(coder: NSCoder) { nil }

        /// THE fix for #1: tells AppKit "don't initiate a window
        /// drag from this region, even though the window is set
        /// as isMovableByWindowBackground." The SwiftUI gesture
        /// path was racing the window-drag path and losing.
        override var mouseDownCanMoveWindow: Bool { false }
        override var isFlipped: Bool { true }

        override var intrinsicContentSize: NSSize {
            NSSize(width: Theme.ui(8), height: NSView.noIntrinsicMetric)
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let t = trackingArea { removeTrackingArea(t) }
            let t = NSTrackingArea(
                rect: bounds,
                options: [.activeInKeyWindow, .inVisibleRect,
                          .mouseEnteredAndExited, .cursorUpdate],
                owner: self
            )
            addTrackingArea(t)
            trackingArea = t
        }

        override func mouseEntered(with event: NSEvent) {
            NSCursor.resizeLeftRight.set()
        }
        override func mouseExited(with event: NSEvent) {
            NSCursor.arrow.set()
        }
        override func cursorUpdate(with event: NSEvent) {
            NSCursor.resizeLeftRight.set()
        }

        override func mouseDown(with event: NSEvent) {}
        override func mouseDragged(with event: NSEvent) {
            onDrag(event.deltaX)
        }
        override func mouseUp(with event: NSEvent) {}
    }
}
