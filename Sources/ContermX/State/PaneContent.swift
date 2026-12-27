import AppKit
import CxCore

/// What fills a pane. The window lays panes out, gives them the keyboard,
/// searches and closes them by this alone: a terminal is one kind of content,
/// a block that describes itself another.
@MainActor
protocol PaneContent: AnyObject {
    /// Fills the pane. Put into one box, and taken out only for good.
    var paneView: NSView { get }
    /// Gives it the keyboard. For contents that are asked again and again until
    /// they have it, so once it does, this changes nothing.
    func takeFocus()
    /// Shows a way to search that is its own. False leaves it to the window's
    /// find bar.
    func find() -> Bool
    /// Whether it closes its pane itself when what runs in it ends, or shows why
    /// it ended. Otherwise the server's word closes it.
    var seesItsEnd: Bool { get }
    /// The pane is closed. What runs in it is the server's to end.
    func close()
}

extension Ghostty.SurfaceController: PaneContent {
    /// It has one from when it is made; see `makePaneSurface`.
    var paneView: NSView { hostView ?? NSView() }
    func takeFocus() {
        guard let view, let window = view.window, window.firstResponder !== view else { return }
        window.makeFirstResponder(view)
    }
    func find() -> Bool { false }
    var seesItsEnd: Bool { true }
    func close() { forceFreeSurface() }
}

extension BlockHost: PaneContent {
    var paneView: NSView { self }
    func find() -> Bool {
        model.filter = model.filter ?? ""
        return true
    }
    var seesItsEnd: Bool { false }
    func close() {}
}
