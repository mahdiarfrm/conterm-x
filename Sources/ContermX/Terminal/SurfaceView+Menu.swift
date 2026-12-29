import AppKit

extension Ghostty.SurfaceView {
    // MARK: - Context menu

    func makeContextMenu() -> NSMenu {
        let menu = NSMenu()

        func item(_ title: String, _ symbol: String,
                  _ action: Selector, enabled: Bool = true) -> NSMenuItem {
            let mi = NSMenuItem(title: title, action: action,
                                keyEquivalent: "")
            mi.target = self
            mi.isEnabled = enabled
            let cfg = NSImage.SymbolConfiguration(pointSize: 12,
                                                   weight: .regular)
            mi.image = NSImage(systemSymbolName: symbol,
                               accessibilityDescription: title)?
                .withSymbolConfiguration(cfg)
            return mi
        }

        menu.addItem(item("Copy", "doc.on.doc",
                          #selector(ctxCopy),
                          enabled: controller?.hasSelection() ?? false))
        menu.addItem(item("Paste", "doc.on.clipboard",
                          #selector(ctxPaste),
                          enabled: NSPasteboard.general
                              .string(forType: .string) != nil))
        menu.addItem(item("Select All", "selection.pin.in.out",
                          #selector(ctxSelectAll)))
        // The quick terminal is one pane, without the window's panels.
        if window is QuickPanel {
            menu.addItem(item("Clear Screen", "eraser", #selector(ctxClear)))
            return menu
        }
        menu.addItem(.separator())
        menu.addItem(item("Find…", "magnifyingglass", #selector(ctxFind)))
        menu.addItem(item("Clear Screen", "eraser", #selector(ctxClear)))
        menu.addItem(.separator())
        // Named as in the File menu. `SplitAxis.horizontal` puts the
        // panes side by side; `.vertical` stacks them.
        menu.addItem(item("Split Right", "rectangle.split.2x1",
                          #selector(ctxSplitHorizontally)))
        menu.addItem(item("Split Down", "rectangle.split.1x2",
                          #selector(ctxSplitVertically)))
        menu.addItem(item("Close Pane", "xmark.rectangle",
                          #selector(ctxClosePane)))
        menu.addItem(.separator())
        menu.addItem(item("Command Palette", "command", #selector(ctxPalette)))

        return menu
    }

    @objc private func ctxCopy()  { controller?.copySelection() }
    @objc private func ctxPaste() { controller?.paste() }
    // The right-click took first responder, so this pane is the active
    // one and the app-level actions below land on it.
    @objc private func ctxSelectAll() { _ = controller?.performBindingAction("select_all") }
    @objc private func ctxClear()     { _ = controller?.performBindingAction("clear_screen") }
    @objc private func ctxFind()      { (NSApp.delegate as? AppDelegate)?.showSearch(nil) }
    @objc private func ctxClosePane() { (NSApp.delegate as? AppDelegate)?.closeActive(nil) }
    @objc private func ctxPalette()   { (NSApp.delegate as? AppDelegate)?.togglePalette(nil) }
    @objc private func ctxSplitHorizontally() { controller?.onSplit?(.horizontal) }
    @objc private func ctxSplitVertically()   { controller?.onSplit?(.vertical) }

    // MARK: - Drag-and-drop

    /// Files from Finder, images from Safari/CleanShot, screenshots
    /// from Slack, etc. all land here. We resolve every drop to one
    /// or more absolute paths and paste them, shell-quoted, at the
    /// cursor. Image data without a backing file is materialized as
    /// a PNG in the Conterm X cache directory so an agent (Claude
    /// Code, opencode) can read it from the path verbatim.
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        return dropOperation(for: sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        return dropOperation(for: sender)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        var paths: [String] = []

        // Prefer real file URLs when present — they survive
        // round-trips and the agent reads them directly.
        if let urls = pb.readObjects(forClasses: [NSURL.self],
                                     options: [.urlReadingFileURLsOnly: true])
                        as? [URL] {
            paths.append(contentsOf: urls.map { $0.path })
        }

        // Fall back to raw bitmap data — Safari/web drags, pasted
        // screenshots in Slack, etc. Materialize each as PNG.
        if paths.isEmpty,
           let p = ImagePaste.materializePNG(from: pb, prefix: "drop") {
            paths.append(p)
        }

        guard !paths.isEmpty else { return false }
        // The app the file came from is still the active one, and what is
        // typed next is meant for this pane.
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(self)
        // An SSH pane's shell can't read local paths — offer the
        // drop to the scp upload path first. Local panes decline,
        // keeping the plain path-paste that agents rely on.
        if controller?.onFileDrop?(paths) == true { return true }
        // One bracketed paste per path. An agent that attaches a single
        // dropped image (Claude Code recognizes one image path per drop)
        // sees each path as its own drop and attaches them all; a single
        // space-joined paste only ever attaches the first. The trailing
        // space keeps a plain shell receiving them as separate, quoted
        // arguments on one line.
        for path in paths {
            controller?.sendText(ImagePaste.shellQuote(path) + " ")
        }
        return true
    }

    private func dropOperation(for sender: any NSDraggingInfo) -> NSDragOperation {
        let pb = sender.draggingPasteboard
        let types: Set<NSPasteboard.PasteboardType> = [.fileURL, .png, .tiff]
        return pb.types?.contains(where: { types.contains($0) }) == true
            ? .copy : []
    }
}
