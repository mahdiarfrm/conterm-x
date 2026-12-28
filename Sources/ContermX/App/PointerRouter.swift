import AppKit

/// What the pointer does before the view under it hears of it.
@MainActor
final class PointerRouter {
    private unowned let app: AppDelegate
    private var monitors: [Any?] = []
    /// How far fingers have scrolled since the last step in the palette, in
    /// points.
    private var scrolled = 0.0
    private static let step = 18.0
    init(_ app: AppDelegate) { self.app = app }

    func install() {
        monitors = [
            NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] e in
                // One that lies still must not take the selection from the arrows.
                if let state = self?.app.state, state.paletteOpen, !state.palette.hoverArmed { state.palette.hoverArmed = true }
                return e
            },
            NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] e in
                guard let self else { return e }
                return self.scroll(e)
            },
            NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] e in
                guard let self else { return e }
                return self.click(e)
            },
        ]
    }

    /// In the palette scrolling moves the selection. It goes to the view under
    /// the pointer otherwise, which is mostly a terminal.
    private func scroll(_ event: NSEvent) -> NSEvent? {
        guard let state = app.state, !(event.window is UtilityWindow), state.paletteOpen else { return event }
        let y = event.scrollingDeltaY
        guard event.hasPreciseScrollingDeltas else {
            // A wheel: a row for each notch.
            if y != 0 { state.palette.step(y > 0 ? -1 : 1) }
            return nil
        }
        // The selection follows the fingers and doesn't glide on.
        guard event.momentumPhase == [] else { return nil }
        scrolled += y
        let rows = Int(scrolled / Self.step)
        if rows != 0 {
            for _ in 0..<abs(rows) { state.palette.step(rows > 0 ? -1 : 1) }
            scrolled -= Double(rows) * Self.step
        }
        if event.phase == .ended || event.phase == .cancelled { scrolled = 0 }
        return nil
    }

    /// A double click in the strip at the top zooms the window, as on any title
    /// bar, but for one on a tab, which renames it.
    private func click(_ event: NSEvent) -> NSEvent? {
        guard event.clickCount == 2, let window = event.window ?? NSApp.keyWindow, app.allWindows.contains(where: { $0.window === window }),
              event.locationInWindow.y >= window.frame.height - 32 else { return event }
        var hit = window.contentView?.hitTest(event.locationInWindow)
        while let v = hit {
            if v is ClickCatcher.CatcherView { return event }
            hit = v.superview
        }
        window.performZoom(nil)
        return nil
    }
}
