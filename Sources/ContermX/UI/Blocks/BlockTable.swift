import AppKit
import CxCore
import SwiftUI

/// The rows of a block in a table of the system: several can be selected, one
/// can be typed over, and files are dragged out of it and dropped on it.
struct BlockTable: NSViewRepresentable {
    @ObservedObject var model: BlockModel
    @Environment(\.colorScheme) private var scheme

    func makeCoordinator() -> Rows { Rows(model) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.documentView = context.coordinator.table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        // The table has the colours of the terminals, whatever the window has.
        scroll.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        context.coordinator.update()
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Rows) { coordinator.leave() }
}

extension BlockTable {
    @MainActor final class Rows: NSObject {
        let model: BlockModel
        let table = Table()
        /// As they are in the table.
        private(set) var rows: [BlockView.Row] = []
        private var place: String?
        private var isUpdating = false
        /// What is typed in now, and for which row.
        private var asking: BlockModel.Asking?
        private weak var typing: Cell?
        /// The row that a drop would go to.
        private weak var under: Line?
        /// The first row while something new gets its name there.
        private static let draft = "\0draft"
        /// What stands above the rows of a group.
        private static let heading = "\0group "
        /// What is asked is typed over a row, unless there is a field for it.
        private var asked: BlockModel.Asking? { model.asksBelow ? nil : model.asking }
        /// What a drag brings, read once.
        private var brought: (drag: Int, cargo: Cargo?)?
        private var springs: DispatchWorkItem?, sprung: String?

        init(_ model: BlockModel) {
            self.model = model
            super.init()
            let column = NSTableColumn(identifier: .init("row"))
            column.resizingMask = .autoresizingMask
            table.addTableColumn(column)
            table.headerView = nil
            table.style = .inset
            table.backgroundColor = .clear
            table.rowHeight = Theme.ui(24)
            table.intercellSpacing = .zero
            table.allowsMultipleSelection = true
            table.allowsEmptySelection = true
            table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
            table.focusRingType = .none
            table.dataSource = self
            table.delegate = self
            table.target = self
            table.doubleAction = #selector(open)
            table.menu = NSMenu()
            table.menu?.delegate = self
            table.registerForDraggedTypes(Cargo.types)
            table.setDraggingSourceOperationMask(.copy, forLocal: false)
            table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
            // It says itself where a drop goes, in the app's own colour.
            table.draggingDestinationFeedbackStyle = .none
            table.rowSizeStyle = .custom
        }
        func leave() { springs?.cancel(); table.delegate = nil; table.dataSource = nil }

        // MARK: What is shown

        func update() {
            // Its cell is the user's until they are done with it.
            let isTyping = asking != nil && asking == asked
            if let was = asking, !isTyping {
                asking = nil
                typing?.leave()
                if let r = rows.first(where: { $0.id == was.row }) { typing?.show(r) }
                typing = nil
            }
            let isNew = place != model.view?.whereabouts
            var new = Self.headed(model.rows)
            if let a = asked, a.row == nil { new.insert(.init(id: Self.draft, title: a.action.title, icon: a.action.icon), at: 0) }
            isUpdating = true
            defer { isUpdating = false }
            show(new, afresh: isNew, but: isTyping ? asked?.row ?? Self.draft : nil)
            place = model.view?.whereabouts
            let chosen = IndexSet(rows.indices.filter { model.selection.contains(rows[$0].id) })
            if table.selectedRowIndexes != chosen {
                table.selectRowIndexes(chosen, byExtendingSelection: false)
                if let i = chosen.first, chosen.count == 1 { table.scrollRowToVisible(i) }
            }
            if let a = asked, asking == nil { type(a) }
        }
        private static func headed(_ all: [BlockView.Row]) -> [BlockView.Row] {
            guard all.contains(where: { $0.group != nil }) else { return all }
            var out: [BlockView.Row] = [], seen: [String: Int] = [:], group: String?
            for r in all {
                if let g = r.group, g != group {
                    seen[g, default: 0] += 1
                    out.append(.init(id: "\(heading)\(seen[g]!) \(g)", title: g))
                }
                group = r.group
                out.append(r)
            }
            return out
        }
        private func isHeading(_ i: Int) -> Bool { rows[i].id.hasPrefix(Self.heading) }

        /// Rows that come and go are seen to, so that one that was put into the
        /// Trash isn't just missing. `kept`: the row that is typed in.
        private func show(_ new: [BlockView.Row], afresh: Bool, but kept: String?) {
            let old = rows
            guard old != new || afresh else { return }
            let changes = afresh || old.isEmpty ? nil : new.map(\.id).difference(from: old.map(\.id))
            let isAFew = changes.map { $0.count < 60 } ?? false
            // All of it again would end what is typed.
            guard isAFew || kept == nil else { return }
            rows = new
            guard let changes, isAFew else {
                table.reloadData()
                if afresh { table.scroll(.zero) }
                return
            }
            // A row that moves loses the keyboard, and with it what is typed.
            let isStill = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || table.window == nil || asked != nil
            func places(_ all: [CollectionDifference<String>.Change]) -> IndexSet {
                IndexSet(all.map { switch $0 { case .remove(let i, _, _), .insert(let i, _, _): i } })
            }
            // All at once: each is counted as the list was before, or will be
            // after, and one by one they would be off by those that went first.
            table.beginUpdates()
            table.removeRows(at: places(changes.removals), withAnimation: isStill ? [] : [.effectFade, .slideUp])
            table.insertRows(at: places(changes.insertions), withAnimation: isStill ? [] : [.effectFade, .slideDown])
            table.endUpdates()
            let was = Dictionary(old.map { ($0.id, $0) }) { a, _ in a }
            for (i, r) in new.enumerated() where r.id != kept && was[r.id].map({ $0 != r }) == true {
                if was[r.id]?.isNote != r.isNote { table.reloadData(forRowIndexes: [i], columnIndexes: [0]); continue }
                let cell = table.view(atColumn: 0, row: i, makeIfNecessary: false)
                (cell as? Cell)?.show(r)
                (cell as? Note).map { show(r, in: $0) }
            }
            measure(isStill)
            // What was just written is seen, also with many below it.
            if model.asksBelow, table.window?.firstResponder !== table,
               let i = new.lastIndex(where: { was[$0.id] == nil && !$0.id.hasPrefix("\0") }) { table.scrollRowToVisible(i) }
        }

        private func show(_ r: BlockView.Row, in cell: Note) {
            cell.show(r)
            cell.onMark = { [weak model] in r.marking.map { model?.perform($0, on: r.id) } }
        }
        /// The rows that are read are as high as their text at this width.
        private func measure(_ isStill: Bool = true) {
            guard rows.contains(where: \.isNote) else { return }
            NSAnimationContext.runAnimationGroup { c in
                if isStill { c.duration = 0 }
                table.noteHeightOfRows(withIndexesChanged: IndexSet(rows.indices))
            }
        }
        fileprivate func height(ofRow i: Int) -> CGFloat {
            guard rows.indices.contains(i) else { return table.rowHeight }
            if isHeading(i) { return Theme.ui(i == 0 ? 22 : 32) }
            return rows[i].isNote ? Note.height(of: rows[i], in: table.tableColumns[0].width) : table.rowHeight
        }

        // MARK: What is done with them

        @objc private func open() {
            guard rows.indices.contains(table.clickedRow), !isHeading(table.clickedRow) else { return }
            model.press(rows[table.clickedRow])
        }

        private func type(_ a: BlockModel.Asking) {
            let id = a.row ?? Self.draft
            guard let i = rows.firstIndex(where: { $0.id == id }) else { return DispatchQueue.main.async { [model] in model.asking = nil } }
            asking = a
            // The table has to have the row before the row can have the keyboard.
            DispatchQueue.main.async { [self] in
                guard asking == a, rows.indices.contains(i), rows[i].id == id else { return }
                table.scrollRowToVisible(i)
                guard let cell = table.view(atColumn: 0, row: i, makeIfNecessary: true) as? Cell else { return }
                typing = cell
                cell.type(a.action.into.flatMap { a.action.call.args?[$0]?.text } ?? "", for: self, stem: rows[i].file != nil)
            }
        }
        /// The row has its name again. Without a text nothing was wanted.
        /// `byKey`: and not by a click, which has given the keyboard to another.
        fileprivate func typed(_ text: String?, byKey: Bool) {
            guard let a = asking else { return }
            asking = nil
            typing = nil
            if let i = rows.firstIndex(where: { $0.id == a.row ?? Self.draft }) { (table.view(atColumn: 0, row: i, makeIfNecessary: false) as? Cell)?.show(rows[i]) }
            if byKey { table.window?.makeFirstResponder(table) }
            if let text, !text.trimmingCharacters(in: .whitespaces).isEmpty { model.answer(text) } else { model.asking = nil }
        }

        /// Those a menu or a drag is about: the selected ones if it began at one
        /// of them.
        private func meant(by i: Int) -> [BlockView.Row] {
            guard rows.indices.contains(i), !isHeading(i) else { return [] }
            return table.selectedRowIndexes.contains(i) ? table.selectedRowIndexes.map { rows[$0] } : [rows[i]]
        }
    }
}

// MARK: The table asks

extension BlockTable.Rows: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row i: Int) -> NSView? {
        func cell<C: NSView>(_ name: String, _ new: () -> C) -> C {
            let id = NSUserInterfaceItemIdentifier(name)
            return t.makeView(withIdentifier: id, owner: nil) as? C ?? { let c = new(); c.identifier = id; return c }()
        }
        if isHeading(i) {
            let c = cell("heading", BlockTable.Heading.init)
            c.show(rows[i].title)
            return c
        }
        if rows[i].isNote {
            let c = cell("note", BlockTable.Note.init)
            show(rows[i], in: c)
            return c
        }
        let c = cell("cell", BlockTable.Cell.init)
        c.show(rows[i])
        return c
    }
    func tableView(_ t: NSTableView, heightOfRow i: Int) -> CGFloat { height(ofRow: i) }
    func tableViewColumnDidResize(_ n: Notification) { measure() }
    func tableView(_ t: NSTableView, rowViewForRow i: Int) -> NSTableRowView? { BlockTable.Line() }
    func tableView(_ t: NSTableView, typeSelectStringFor column: NSTableColumn?, row i: Int) -> String? { isHeading(i) ? nil : rows[i].title }
    func tableView(_ t: NSTableView, shouldSelectRow i: Int) -> Bool { rows[i].id != Self.draft && !isHeading(i) }

    func tableViewSelectionDidChange(_ n: Notification) {
        guard !isUpdating else { return }
        model.selection = Set(table.selectedRowIndexes.filter { !isHeading($0) }.map { rows[$0].id })
    }

    // MARK: Dragging

    func tableView(_ t: NSTableView, pasteboardWriterForRow i: Int) -> (any NSPasteboardWriting)? {
        rows[i].item.map { Cargo.writer($0, isFolder: rows[i].file == nil, on: model.host) }
    }

    func tableView(_ t: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow i: Int, proposedDropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard let (_, row, how) = target(of: info) else { mark(nil); table.isTarget = false; return [] }
        t.setDropRow(row ?? -1, dropOperation: .on)
        mark(row)
        table.isTarget = row == nil
        return how
    }
    func tableView(_ t: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        mark(nil)
        table.isTarget = false
        guard let (drop, _, how) = target(of: info), let cargo = Cargo.read(info.draggingPasteboard) else { return false }
        model.take(cargo, into: drop, moving: how == .move)
        return true
    }

    /// Where a drop at this place goes, and what becomes of the files: within
    /// one machine and the app they are moved, as in the Finder, and copied with
    /// ⌥. What comes from elsewhere is copied.
    private func target(of info: any NSDraggingInfo) -> (drop: BlockView.Drop, row: Int?, how: NSDragOperation)? {
        let pb = info.draggingPasteboard
        if brought?.drag != info.draggingSequenceNumber { brought = (info.draggingSequenceNumber, Cargo.isIn(pb) ? Cargo.read(pb, pictures: false) : nil) }
        guard Cargo.isIn(pb) else { return nil }
        let cargo = brought?.cargo, at = table.row(at: table.convert(info.draggingLocation, from: nil))
        let isOurs = info.draggingSource is BlockTable.Table && cargo?.host == model.host && cargo != nil
        func how(_ d: BlockView.Drop) -> NSDragOperation {
            let mask = info.draggingSourceOperationMask
            return isOurs && d.move != nil && mask.contains(.move) ? .move : mask.contains(.copy) ? .copy : []
        }
        if rows.indices.contains(at), let d = rows[at].drop, rows[at].item.map({ cargo?.paths.contains($0) == true }) != true, how(d) != [] { return (d, at, how(d)) }
        guard let d = model.view?.drop, how(d) != [] else { return nil }
        // They are here already.
        if how(d) == .move, cargo?.paths.allSatisfy({ p in rows.contains { $0.item == p } }) == true { return nil }
        return (d, nil, how(d))
    }

    /// Shows where a drop would go. A folder that a drag rests on opens, as in
    /// the Finder.
    fileprivate func mark(_ row: Int?) {
        let line = row.flatMap { table.rowView(atRow: $0, makeIfNecessary: false) as? BlockTable.Line }
        if line !== under { under?.isTarget = false; line?.isTarget = true; under = line }
        let id = row.map { rows[$0].id }
        guard id != sprung else { return }
        springs?.cancel()
        sprung = id
        guard let row, rows[row].call != nil else { return }
        let r = rows[row], w = DispatchWorkItem { [weak self] in
            guard let self, sprung == r.id else { return }
            sprung = nil
            model.open(r)
        }
        springs = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: w)
    }
}

// MARK: The menu of the rows

extension BlockTable.Rows: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) { fill(menu, for: meant(by: table.clickedRow)) }

    func fill(_ menu: NSMenu, for all: [BlockView.Row]) {
        menu.removeAllItems()
        func add(_ title: String, _ key: String? = nil, _ f: @escaping () -> Void) {
            let i = MenuChoice(title: title, f)
            if let k = key.flatMap({ try? KeyChord(parsing: $0) }), let (letter, flags) = k.menu { i.keyEquivalent = letter; i.keyEquivalentModifierMask = flags }
            menu.addItem(i)
        }
        let one = all.count == 1 ? all[0] : nil
        if let one, one.isUsed {
            add(one.call != nil ? "Open" : one.pane != nil ? "Go There" : model.host == nil || one.instead != nil ? "Open" : "Download") { [model] in model.open(one) }
            if one.call == nil, one.instead != nil, let file = one.file {
                add(model.host == nil ? Self.opener(of: file).map { "Open in \($0)" } ?? "Open in Its App" : "Download") { [model] in model.openFile(of: one) }
            }
        }
        let actions = all.isEmpty ? (model.view?.actions ?? []).filter { $0.into != nil || $0.key != nil } : BlockView.Action.common(to: all)
        if !actions.isEmpty, !menu.items.isEmpty { menu.addItem(.separator()) }
        for a in actions { add(a.title, a.key) { [model] in model.perform(a, on: one?.id) } }
        let items = all.compactMap(\.item)
        guard !items.isEmpty, items.count == all.count else { return }
        menu.addItem(.separator())
        if model.host == nil { add("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(items.map { URL(fileURLWithPath: $0) }) } }
        add("Copy", "cmd+c") { [weak self] in self?.copy(all) }
        add(items.count == 1 ? "Copy Path" : "Copy Paths") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(items.joined(separator: "\n"), forType: .string)
        }
    }
    /// The app that the Mac opens a file with.
    private static func opener(of file: String) -> String? {
        NSWorkspace.shared.urlForApplication(toOpen: URL(fileURLWithPath: file)).map { FileManager.default.displayName(atPath: $0.path) }
    }
    func copy(_ all: [BlockView.Row]) {
        Cargo.copy(all.compactMap { r in r.item.map { ($0, r.file == nil) } }, on: model.host)
    }
}

private final class MenuChoice: NSMenuItem {
    private let run: () -> Void
    init(title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(choose), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("not in a nib") }
    @objc private func choose() { run() }
}

extension KeyChord {
    /// As a menu item has it.
    var menu: (String, NSEvent.ModifierFlags)? {
        let named = ["backspace": "\u{8}", "delete": "\u{7F}", "enter": "\r", "tab": "\t", "space": " ", "esc": "\u{1B}",
                     "up": "\u{F700}", "down": "\u{F701}", "left": "\u{F702}", "right": "\u{F703}"]
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.cmd) { flags.insert(.command) }
        if modifiers.contains(.ctrl) { flags.insert(.control) }
        if modifiers.contains(.opt) { flags.insert(.option) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if key.count == 1 { return (key, flags) }
        if let c = named[key] { return (c, flags) }
        guard key.hasPrefix("f"), let n = UInt32(key.dropFirst()), let s = Unicode.Scalar(UInt32(NSF1FunctionKey) + n - 1) else { return nil }
        return (String(Character(s)), flags)
    }
}

// MARK: Its views

extension BlockTable {
    final class Table: NSTableView {
        /// A drop would go to none of the rows but to the whole.
        var isTarget = false { didSet { if isTarget != oldValue { enclosingScrollView?.needsDisplay = true; outline() } } }
        private var rim: CALayer?
        private func outline() {
            guard let scroll = enclosingScrollView else { return }
            scroll.wantsLayer = true
            rim?.removeFromSuperlayer()
            rim = nil
            guard isTarget, let layer = scroll.layer else { return }
            let l = CALayer()
            l.frame = layer.bounds.insetBy(dx: 6, dy: 4)
            l.cornerRadius = Theme.ui(8); l.cornerCurve = .continuous; l.borderWidth = 2
            effectiveAppearance.performAsCurrentDrawingAppearance { l.borderColor = NSColor.labelColor.withAlphaComponent(0.35).cgColor }
            layer.addSublayer(l)
            rim = l
        }
        override func draggingExited(_ s: (any NSDraggingInfo)?) { super.draggingExited(s); isOver() }
        override func draggingEnded(_ s: any NSDraggingInfo) { super.draggingEnded(s); isOver() }
        private func isOver() { isTarget = false; (delegate as? Rows)?.mark(nil) }
        /// What isn't for moving through the list is for the block.
        override func keyDown(with e: NSEvent) {
            if sequence(first: self as NSView, next: \.superview).lazy.compactMap({ $0 as? BlockHost }).first?.press(e) != true { super.keyDown(with: e) }
        }
    }

    /// The row's ground: what is selected is lighter, not coloured.
    final class Line: NSTableRowView {
        private var room: NSBezierPath { NSBezierPath(roundedRect: bounds.insetBy(dx: Theme.ui(8), dy: 0.5), xRadius: Theme.ui(6), yRadius: Theme.ui(6)) }
        override func drawSelection(in dirtyRect: NSRect) {
            NSColor.labelColor.withAlphaComponent(isEmphasized ? 0.17 : 0.09).setFill()
            room.fill()
        }
        var isTarget = false { didSet { if isTarget != oldValue { needsDisplay = true } } }
        override func drawBackground(in dirtyRect: NSRect) {
            super.drawBackground(in: dirtyRect)
            guard isTarget else { return }
            NSColor.labelColor.withAlphaComponent(0.14).setFill()
            NSColor.labelColor.withAlphaComponent(0.5).setStroke()
            let p = room
            p.lineWidth = 1.5
            p.fill()
            p.stroke()
        }
        override func prepareForReuse() { super.prepareForReuse(); isTarget = false }
        /// Text that turned white with the selection would be unreadable on it.
        override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    }

    final class Cell: NSTableCellView, NSTextFieldDelegate {
        private let icon = NSImageView(), name = NSTextField(labelWithString: ""), detail = NSTextField(labelWithString: "")
        private weak var rows: Rows?
        private var isOver = false

        init() {
            super.init(frame: .zero)
            let size = Theme.ui(12.5)
            name.font = .systemFont(ofSize: size)
            name.lineBreakMode = .byTruncatingMiddle
            name.usesSingleLineMode = true
            detail.font = .monospacedDigitSystemFont(ofSize: size, weight: .regular)
            detail.textColor = .secondaryLabelColor
            detail.alignment = .right
            detail.lineBreakMode = .byTruncatingTail
            icon.contentTintColor = .secondaryLabelColor
            icon.symbolConfiguration = .init(pointSize: size, weight: .regular)
            icon.setAccessibilityElement(false)
            for v in [icon, name, detail] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
            name.setContentCompressionResistancePriority(.init(400), for: .horizontal)
            detail.setContentCompressionResistancePriority(.init(300), for: .horizontal)
            detail.setContentHuggingPriority(.required, for: .horizontal)
            name.setContentHuggingPriority(.init(200), for: .horizontal)
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.ui(4)),
                icon.widthAnchor.constraint(equalToConstant: Theme.ui(20)),
                icon.centerYAnchor.constraint(equalTo: centerYAnchor),
                name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: Theme.ui(6)),
                name.centerYAnchor.constraint(equalTo: centerYAnchor),
                detail.leadingAnchor.constraint(equalTo: name.trailingAnchor, constant: Theme.ui(8)),
                detail.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.ui(6)),
                detail.firstBaselineAnchor.constraint(equalTo: name.firstBaselineAnchor),
            ])
            textField = name
        }
        required init?(coder: NSCoder) { nil }

        /// Half a number is another number.
        override func layout() {
            super.layout()
            detail.alphaValue = detail.frame.width + 1 < detail.intrinsicContentSize.width ? 0 : 1
        }

        func show(_ r: BlockView.Row) {
            icon.image = BlockView.symbol(r.icon).flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            name.isEditable = false
            name.isSelectable = false
            name.drawsBackground = false
            name.isBezeled = false
            name.stringValue = r.title
            name.toolTip = nil
            detail.stringValue = r.detail ?? ""
            detail.isHidden = r.detail?.isEmpty != false
        }

        /// `stem`: only what comes before the last dot is selected.
        func type(_ text: String, for rows: Rows, stem: Bool) {
            self.rows = rows
            isOver = false
            name.stringValue = text
            name.isEditable = true
            name.isSelectable = true
            name.drawsBackground = true
            name.backgroundColor = .textBackgroundColor
            name.focusRingType = .exterior
            name.delegate = self
            detail.isHidden = true
            window?.makeFirstResponder(name)
            let bare = stem ? (text as NSString).deletingPathExtension as NSString : text as NSString
            name.currentEditor()?.selectedRange = NSRange(location: 0, length: bare.length > 0 ? bare.length : (text as NSString).length)
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.cancelOperation(_:)): end(nil, byKey: true)
            case #selector(NSResponder.insertNewline(_:)): end(name.stringValue, byKey: true)
            default: return false
            }
            return true
        }
        /// A click elsewhere keeps the name, as in the Finder.
        func controlTextDidEndEditing(_ n: Notification) { end(name.stringValue, byKey: false) }
        private func end(_ text: String?, byKey: Bool) {
            guard !isOver else { return }
            isOver = true
            name.delegate = nil
            rows?.typed(text, byKey: byKey)
        }
        /// It isn't wanted any more.
        func leave() { isOver = true; name.delegate = nil; name.abortEditing(); name.isEditable = false }
    }
}
