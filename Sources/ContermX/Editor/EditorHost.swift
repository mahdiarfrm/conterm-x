import AppKit
import CxCore

/// A pane whose program is a Neovim, drawn by the app. The terminal it also has
/// goes on in the server, for whoever looks at that, and is shown here instead
/// when Neovim can't be drawn.
@MainActor
final class EditorHost: PaneContent {
    let model: EditorModel, view: EditorView
    /// Nothing more comes of it.
    private var isOver = false

    init(pane: Pane, machine: String?, isGone: @escaping (_ why: String?) -> Void) {
        model = EditorModel()
        view = EditorView(model: model)
        let whileAway = machine != nil
        model.onLink = { [weak pane] l in
            // The server here is back before anyone could read that it is gone.
            if whileAway, let pane, pane.link != l { pane.link = l }
            if l == .connected, let machine { RemoteHosts.shared.isThere(machine) }
        }
        view.onTitle = { [weak pane, weak model] in
            guard let pane, let model else { return }
            if pane.drawn == nil { pane.drawn = Date() }
            let title = model.screen.title, folder = model.screen.folder
            if !title.isEmpty, pane.blockTitle != title { pane.blockTitle = title }
            if !folder.isEmpty, pane.cwd != folder { pane.cwd = folder }
        }
        view.onClip = { [weak pane] pasted, text in pane?.clip = Pane.Clip(pasted: pasted, text: text) }
        model.onEnd = { [weak self] why in
            guard let self, !isOver else { return }
            isOver = true
            isGone(why)
        }
        pane.blockTitle = pane.programTitle ?? "Neovim"
        pane.blockSymbol = "doc.text"
        // Drawn once for a size that is wrong, everything would jump.
        view.onSized = { [weak self, id = pane.id] in
            guard let self, !isOver else { return }
            model.connect(pane: id, host: machine, pixels: view.pixels)
        }
    }

    var paneView: NSView { view }
    func takeFocus() {
        guard let window = view.window, window.firstResponder !== view else { return }
        window.makeFirstResponder(view)
    }
    /// Its own search, whose keys anyone who uses it knows.
    func find() -> Bool {
        model.input("<C-\\><C-n>/")
        // The window has taken the keyboard for a field of its own.
        DispatchQueue.main.async { [weak self] in self?.takeFocus() }
        return true
    }
    var seesItsEnd: Bool { false }
    func close() {
        isOver = true
        model.close()
        view.setVisible(false)
    }
    func setVisible(_ on: Bool) { view.setVisible(on) }
    func rest(_ isOut: Bool) { model.rest(isOut) }
    func enlarge(by points: Double?) -> Bool { view.enlarge(by: points); return true }
    func insert(_ text: String) -> Bool { model.paste(text); return true }
    func take(files: [String]) -> Bool {
        model.run("open", .list(files.map { .text($0) }))
        return true
    }
}

extension EditorHost {
    /// What an editor in one of the windows shows. The terminal that Neovim also
    /// has may be empty meanwhile.
    static func text(of pane: UUID) -> String? {
        (NSApp?.delegate as? AppDelegate)?.windows.lazy.compactMap { $0.state.pane(id: pane)?.content as? EditorHost }.first
            .flatMap { $0.model.isShown ? $0.model.screen.text : nil }
    }
}

extension AppState {
    /// The pane in front has a Neovim, and this is what is seen of it.
    var editorInFront: (pane: Pane, isDrawn: Bool)? {
        guard let pane = selectedTab?.paneTree.activePane, pane.type == nil, pane.streams.contains(EditorLink.stream), prefs.nativeEditor else { return nil }
        return (pane, !pane.staysTerminal)
    }
    /// The terminal that Neovim also has, or the editor again.
    func toggleEditor() {
        guard let (pane, isDrawn) = editorInFront else { return }
        pane.staysTerminal = isDrawn
        reshow(pane)
    }

    /// Shows something else in a pane whose program goes on, as its terminal
    /// for the editor.
    func reshow(_ pane: Pane) {
        guard let tab = tabs.first(where: { $0.paneTree.root.leaves().contains { $0 === pane } }) else { return }
        pane.content?.close()
        pane.content = nil
        pane.drawn = nil
        pane.blockTitle = nil
        pane.blockSymbol = nil
        tab.paneTree.objectWillChange.send()
        if tab.id == selectedID, tab.paneTree.activePaneID == pane.id { focusActiveSurface() }
    }

    /// What the servers say of the streams that panes have beside their terminal.
    func learnStreams() {
        let panes = tabs.flatMap { $0.paneTree.root.leaves() }.filter { $0.type == nil }
        for (machine, mine) in Dictionary(grouping: panes, by: { host(of: $0) }) {
            let known = DetachedSessions.shared.streams(on: machine)
            for pane in mine {
                if let new = known[pane.id.uuidString] { set(streams: new, of: pane); continue }
                // The session is kept elsewhere, and that machine knows only
                // what kind of block it is.
                guard pane.host != nil, pane.streams.isEmpty, let type = DetachedSessions.shared.pane(pane.id.uuidString, on: machine)?.type,
                      type != Pane.terminal, !pane.hasAskedForStreams else { continue }
                pane.hasAskedForStreams = true
                BlockModel.ask(.init(.inspect, type: type), on: machine) { [weak self, weak pane] r in
                    guard let self, let pane, case .success(let reply) = r, let c = reply.contract else { return }
                    set(streams: c.programStreams, of: pane)
                }
            }
        }
    }
    func set(streams new: [String], of pane: Pane) {
        guard new != pane.streams else { return }
        let was = pane.isEditor(prefs)
        pane.streams = new
        // That it couldn't be drawn was said of the program before.
        if new.isEmpty { pane.staysTerminal = false }
        if pane.content != nil, was != pane.isEditor(prefs) { reshow(pane) }
    }
}

extension Pane {
    /// Whether it is drawn as an editor.
    func isEditor(_ prefs: Preferences) -> Bool { type == nil && streams.contains(EditorLink.stream) && prefs.nativeEditor && !staysTerminal }
}

/// The editor for a pane, as `makePaneSurface` makes the terminal.
@MainActor
func makePaneEditor(pane: Pane, state: AppState) -> EditorHost {
    let machine = state.host(of: pane)
    pane.note(machine: machine)
    pane.joined = Date()
    let host = EditorHost(pane: pane, machine: machine) { [weak pane, weak state] why in
        guard let pane, let state else { return }
        if let why { clog("conterm: editor \(pane.id.uuidString.prefix(8)) falls back to the terminal: \(why)") }
        // One that has ended is taken away by the server's word. If that leaves
        // it, its terminal says why.
        DispatchQueue.main.asyncAfter(deadline: .now() + (why == nil ? 1 : 0)) { [weak pane, weak state] in
            guard let pane, let state, pane.content is EditorHost else { return }
            pane.staysTerminal = true
            state.reshow(pane)
        }
    }
    host.view.onActivate = { [weak pane, weak state] in
        guard let pane, let tree = state?.tabs.first(where: { $0.paneTree.root.findLeaf(of: pane.id) != nil })?.paneTree else { return }
        if tree.activePaneID != pane.id { tree.focus(pane) }
    }
    host.view.onFileDrop = { [weak pane, weak state] cargo in
        guard let pane, let state else { return false }
        return state.uploadDropped(cargo, to: pane)
    }
    pane.content = host
    CxServer.layoutChanged()
    return host
}
