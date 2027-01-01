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
    /// Whether it is in sight. What isn't needs no drawing.
    func setVisible(_ on: Bool)
    /// Its window shows another session for a while (`isOut`), or this one again.
    func rest(_ isOut: Bool)
    /// Larger or smaller text; nil is the size that is set. False for what has
    /// one size only.
    func enlarge(by points: Double?) -> Bool
    /// Text that goes where the cursor is, as if it was pasted. False for what
    /// has no place for it.
    func insert(_ text: String) -> Bool
    /// Files that were dropped on it and have arrived on its machine. False for
    /// what has no use for them.
    func take(files: [String]) -> Bool
}

extension PaneContent {
    func setVisible(_ on: Bool) {}
    func rest(_ isOut: Bool) {}
    func enlarge(by points: Double?) -> Bool { false }
    func insert(_ text: String) -> Bool { false }
    func take(files: [String]) -> Bool { false }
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
    func rest(_ isOut: Bool) { rests.tell(isOut) }
    func enlarge(by points: Double?) -> Bool {
        performBindingAction(points.map { $0 > 0 ? "increase_font_size:\(Int($0))" : "decrease_font_size:\(Int(-$0))" } ?? "reset_font_size")
    }
    func insert(_ text: String) -> Bool { sendText(text); return true }
    /// Their paths are typed, one after the other.
    func take(files: [String]) -> Bool {
        for path in files { sendText(Upload.quoted(path) + " ") }
        return true
    }
}

extension BlockHost: PaneContent {
    var paneView: NSView { self }
    func find() -> Bool {
        model.filter = model.filter ?? ""
        return true
    }
    var seesItsEnd: Bool { false }
    /// The page itself goes with its block: the pane may only have left this window.
    func close() {}
    /// What a page plays isn't to be heard from nowhere.
    func rest(_ isOut: Bool) { model.browsed?.view.setAllMediaPlaybackSuspended(isOut) }
    func enlarge(by points: Double?) -> Bool {
        guard let page = model.browsed else { return false }
        page.enlarge(by: points)
        return true
    }
}
