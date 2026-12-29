import AppKit
import CxNvim

/// The menu of the other mouse button: Neovim's own, with what the user and
/// plugins have added to it, as one of the Mac.
extension EditorView {
    struct Entry: Equatable, Sendable {
        /// What a Mac has a shortcut and a clipboard for.
        enum Use: String, Sendable { case cut, copy, paste, all }
        var name: String
        var use: Use?
        /// What it types, and whether mappings count in it.
        var keys = "", isMapped = false
        var entries: [Entry]?

        init?(_ v: NvimValue) {
            guard let name = v["name"]?.text else { return nil }
            self.name = name
            use = v["use"]?.text.flatMap(Use.init)
            keys = v["keys"]?.text ?? ""
            isMapped = v["mapped"]?.flag == true
            entries = v["entries"].map { $0.list.compactMap(Entry.init) }
        }
        var isLine: Bool { name == "-" }
    }

    /// Shows it for the cell, or leaves the click to Neovim, where it means
    /// something else: on a tab line, or if the user has mapped it.
    func askForMenu(_ t: (grid: Int, row: Int, column: Int), _ e: NSEvent) {
        let at = convert(e.locationInWindow, from: nil), modifiers = Self.modifiers(e.modifierFlags.subtracting(.control))
        func leave() {
            for a in ["press", "release"] { model.mouse(.right, a, modifiers, grid: t.grid, row: t.row, column: t.column) }
        }
        guard modifiers.isEmpty else { return leave() }
        // While it waits for a key it answers nothing but this.
        model.call("nvim_get_mode") { [weak self] r in
            guard let self, case .success(let m) = r, m["blocking"]?.flag == false else { return leave() }
            // Where the pointer is; as an event of its own it does nothing.
            model.mouse(.move, "", [], grid: t.grid, row: t.row, column: t.column)
            model.run("menu") { [weak self] r in
                guard let self, case .success(let v) = r else { return leave() }
                let entries = v.list.compactMap(Entry.init)
                guard !entries.isEmpty else { return leave() }
                showMenu(entries, at)
            }
        }
    }

    private func showMenu(_ entries: [Entry], _ at: CGPoint) {
        // It runs a loop of its own until it is closed. From a block of the main
        // queue that would keep all others waiting, of every pane.
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.window != nil else { return }
                self.menu(entries).popUp(positioning: nil, at: at, in: self)
            }
        }
    }
    func menu(_ entries: [Entry]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for e in entries {
            if e.isLine { menu.addItem(.separator()); continue }
            let (action, key): (Selector, String) = switch e.use {
            case .cut: (#selector(cut(_:)), "x")
            case .copy: (#selector(copy(_:)), "c")
            case .paste: (#selector(paste(_:)), "v")
            case .all: (#selector(selectAll(_:)), "a")
            case nil: (#selector(pick(_:)), "")
            }
            let i = NSMenuItem(title: e.name, action: action, keyEquivalent: key)
            i.target = self
            i.representedObject = e
            if e.use == .paste { i.isEnabled = NSPasteboard.general.string(forType: .string) != nil }
            if let more = e.entries { i.submenu = self.menu(more) }
            menu.addItem(i)
        }
        return menu
    }
    @objc private func pick(_ i: NSMenuItem) {
        guard let e = i.representedObject as? Entry, !e.keys.isEmpty else { return }
        model.act("pick", .text(e.keys), .flag(e.isMapped))
    }
}
