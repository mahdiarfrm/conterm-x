import AppKit

extension Ghostty {
    /// Stable host container for a `SurfaceView`. Created once per
    /// `Pane`, this is what SwiftUI's `NSViewRepresentable` returns
    /// and reparents through tree restructures (splits, closes).
    /// The actual `SurfaceView` lives inside this host and is never
    /// reparented internally — which is the trick that keeps
    /// libghostty's IOSurface layer attached and producing fresh
    /// frames even after rapid splits.
    ///
    /// Without this layer of indirection, SwiftUI's tree mutations
    /// caused the SurfaceView's CAMetalLayer / IOSurfaceLayer to be
    /// reparented through AppKit's layer hierarchy. Under stress
    /// (many rapid splits) the layer would get into a state where
    /// libghostty's renderer was still alive but the IOSurface
    /// stopped being refreshed — the "blank original pane" bug.
    /// This is the pattern Ghostty.app uses (their SurfaceScrollView
    /// plays the same role, on top of also providing native macOS
    /// scrollbars).
    @MainActor
    final class SurfaceHostView: NSView {
        let surfaceView: SurfaceView

        init(surfaceView: SurfaceView) {
            self.surfaceView = surfaceView
            super.init(frame: .zero)
            // DO NOT set autoresizingMask on surfaceView. With the
            // host starting at 0×0 bounds, autoresizing would
            // instantly snap surfaceView to 0×0 — defeating the
            // non-zero initial frame that libghostty's renderer
            // needs to come up properly. We update surfaceView.frame
            // explicitly in layout() instead (Ghostty's pattern).
            addSubview(surfaceView)
            postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(hostFrameDidChange),
                name: NSView.frameDidChangeNotification,
                object: self)
        }

        required init?(coder: NSCoder) { nil }

        /// The one PaneBox this host belongs to. A host may be re-boxed only
        /// after its previous box is gone (weak ref cleared) — two live boxes
        /// must never trade a host, that's the view recycling that detaches
        /// the IOSurface. Debug-only (assert compiles out of release).
        private weak var weldedBox: NSView?

        override func viewWillMove(toSuperview newSuperview: NSView?) {
            super.viewWillMove(toSuperview: newSuperview)
            guard let newSuperview else { return }   // detach on close teardown
            assert(newSuperview is PaneBox, "SurfaceHostView mounted outside a PaneBox")
            assert(weldedBox == nil || weldedBox === newSuperview,
                   "SurfaceHostView moved between live PaneBoxes — panes are reframed, never rebuilt")
            weldedBox = newSuperview
        }

        @objc private func hostFrameDidChange() {
            needsLayout = true
        }

        isolated deinit {
            NotificationCenter.default.removeObserver(self)
        }

        override func layout() {
            super.layout()
            // Only sync surfaceView to host's bounds when those
            // bounds are real. While the host is 0×0 (which it is
            // initially, and during transient tree-restructure
            // states), leave surfaceView at its non-zero default
            // frame so libghostty's renderer doesn't enter a
            // degenerate state.
            guard bounds.width > 0, bounds.height > 0 else { return }
            surfaceView.frame = bounds
            surfaceView.pushSizeToSurface()
        }
    }
}
