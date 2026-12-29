import AppKit
import CxNvim
import SwiftUI

/// Where the command line, messages, completions and the row of tabs are.
extension EditorView {
    /// Around a panel, and around the text in it.
    static let margin: CGFloat = 6, padding = CGSize(width: 10, height: 6), choiceHeight: CGFloat = 36

    /// What the rows of Neovim's windows leave free below them. The rows that
    /// the user gives the command line are drawn there, as roomy as the panel
    /// that takes their place.
    var strip: CGFloat {
        guard model.isShared == false, model.lineRows > 0 else { return Self.inset.bottom }
        return CGFloat(model.lineRows) * painter.font.cellSize.height + 2 * Self.padding.height + Self.margin
    }
    /// Where the first row of the windows is.
    var top: CGFloat { Self.inset.top + tabsHeight }

    // MARK: Panels

    private var isOpen: Bool { !model.screen.commandLines.isEmpty }
    /// The top of a panel that begins there: between two rows, or half of a
    /// status line would look out above it.
    private func between(_ y: CGFloat) -> CGFloat {
        let h = painter.font.cellSize.height, end = top + CGFloat(model.screen.grids[1]?.rows.count ?? 0) * h
        return y >= end ? y : max(Self.margin, top + ((y - top) / h).rounded(.down) * h)
    }

    /// Brings the panels in line with the screen.
    func arrange() {
        guard isVisible, model.isShown, bounds.width > 40 else { return }
        let s = model.screen
        guard model.isShared == false else {
            panels.show(bar: nil); panels.show(menu: nil); panels.show(output: nil); panels.show(note: nil)
            showFoot([], [])
            return
        }
        // It was read, unless a command is being typed below it. What the mode
        // is takes the place of a message for good.
        if s.isRead, panels.output != nil && !isOpen && !opensLine || s.modeText != nil { s.forgetNotes() }
        panels.dress(painter, corner: max(4, Theme.paneCorner - Self.margin))
        let width = bounds.width - 2 * Self.margin, columns = max(8, Int((width - 2 * Self.padding.width) / painter.font.cellSize.width))
        let asks = s.commandLines.last?.kind.isEmpty == true
        // A question is seen as long as it is asked.
        let question = asks ? s.notes.filter { $0.message.isQuestion }.flatMap { EditorText.lines($0.message.text) } : []
        if said.stamp != s.noteStamp {
            said = (s.noteStamp, s.notes.filter { !$0.message.isQuestion }.flatMap { lines($0.message) })
            if s.hasMoreNotes { said.lines.insert(EditorText.cells("… only the end of it is shown", EditorPainter.quiet), at: 0) }
        }
        let said = said.lines

        let bar = s.commandLines.last.map { self.bar($0, question, columns, width) }
        panels.show(bar: bar)
        var right = (s.keysText?.pieces ?? []).flatMap { EditorText.cells($0.text, $0.style) }
        if let r = s.ruler { right += (right.isEmpty ? [] : EditorText.cells("  ")) + r.pieces.flatMap { EditorText.cells($0.text, $0.style) } }
        let isShort = said.count <= max(1, model.lineRows) && said.allSatisfy { $0.count <= columns - (model.lineRows > 0 ? right.count + 2 : 0) }
        let mode = (s.modeText?.pieces ?? []).flatMap { EditorText.cells($0.text, $0.style) }
        showOutput(isShort ? [] : said, columns, width, above: bar?.frame.minY)
        showFoot(bar != nil || !isShort ? [] : said.isEmpty ? [mode] : said, right)
        showNote(isShort && model.lineRows == 0 ? said.first : nil)
        showMenu(bar)
    }

    private func lines(_ m: NvimMessage) -> [[NvimScreen.Cell]] {
        let all = EditorText.lines(m.text)
        // The count of matches stands at the end of a row as wide as Neovim has
        // it.
        guard m.kind.hasPrefix("search_") else { return all }
        return all.map { l in
            var out: [NvimScreen.Cell] = []
            for c in l where !(c.text == " " && out.suffix(2).allSatisfy { $0.text == " " } && out.count > 1) { out.append(c) }
            while out.last?.text == " " { out.removeLast() }
            return out
        }
    }

    private func bar(_ l: NvimCommandLine, _ question: [[NvimScreen.Cell]], _ columns: Int, _ width: CGFloat) -> EditorPanels.Bar {
        let s = model.screen, cell = painter.font.cellSize
        var rows = (s.commandBlock.flatMap { EditorText.lines($0) } + question).flatMap { EditorText.wrap($0, columns) }
        let (asked, choices) = l.kind.isEmpty && l.text.isEmpty ? EditorPanels.choices(of: l.prompt) : ("", [])
        var content = EditorCellsView.Content(look: look.number)
        if choices.isEmpty {
            let prompt = l.prompt.split(separator: "\n", omittingEmptySubsequences: false)
            rows += prompt.dropLast().flatMap { EditorText.wrap(EditorText.cells($0), columns) }
            var line = EditorText.cells(l.kind, EditorPainter.quiet) + EditorText.cells(prompt.last ?? "") + EditorText.cells(String(repeating: " ", count: min(l.indent, 40)))
            let start = line.count
            for p in l.text.pieces { line += EditorText.cells(p.text, p.style, from: line.count - start) }
            var at = start + EditorText.column(ofByte: l.cursor, in: l.text.plain)
            // The cursor is on it, or after it.
            line.append(.init())
            at = min(at, line.count - 1)
            if let k = s.commandKey { line.insert(contentsOf: EditorText.cells(k, EditorPainter.quiet), at: at) }
            if !marked.isEmpty {
                let typed = EditorText.cells(marked, EditorPainter.marked)
                line.insert(contentsOf: typed, at: at)
                at += typed.count
            }
            let wrapped = EditorText.wrap(line, columns)
            var row = 0
            while row < wrapped.count - 1, at >= wrapped[row].count { at -= wrapped[row].count; row += 1 }
            let under = wrapped[row], isWide = under.indices.contains(at + 1) && under[at + 1].text.isEmpty
            content.cursor = EditorCursor(over: isWide ? [under[at], under[at + 1]] : [under[at]], s, painter, hasFocus: hasFocus)
            content.at = (rows.count + row, at)
            rows += wrapped
        } else if !asked.isEmpty { rows += EditorText.wrap(EditorText.cells(asked), columns) }
        // The end is where one types.
        let most = max(1, Int(bounds.height * 0.7 / cell.height))
        if rows.count > most { content.at.row -= rows.count - most; rows.removeFirst(rows.count - most) }
        content.rows = rows
        let height = CGFloat(rows.count) * cell.height + 2 * Self.padding.height + (choices.isEmpty ? 0 : Self.choiceHeight - Self.padding.height)
        let end = bounds.height - Self.margin, y = between(end - height)
        return .init(frame: CGRect(x: Self.margin, y: y, width: width, height: end - y), content: content, choices: choices)
    }
    /// The cursor of the command line, in the view.
    var barCursor: CGRect? {
        guard let b = panels.bar, b.content.cursor != nil else { return nil }
        let c = painter.font.cellSize
        return CGRect(x: b.frame.minX + Self.padding.width + CGFloat(b.content.at.column) * c.width,
                      y: b.frame.maxY - Self.padding.height - CGFloat(b.content.rows.count - b.content.at.row) * c.height, width: c.width, height: c.height)
    }

    // MARK: Messages

    private func showOutput(_ lines: [[NvimScreen.Cell]], _ columns: Int, _ width: CGFloat, above y: CGFloat?) {
        guard !lines.isEmpty else {
            let had = panels.output != nil
            panels.show(output: nil)
            // Its text may have been clicked.
            if had, let r = window?.firstResponder as? NSView, r !== self, r.isDescendant(of: self) { window?.makeFirstResponder(self) }
            return
        }
        let cell = painter.font.cellSize, bottom = y.map { $0 - 2 } ?? bounds.height - Self.margin
        let rows = lines.reduce(0) { $0 + max(1, ($1.count + columns - 1) / columns) }
        let height = min(CGFloat(rows) * cell.height + 2 * Self.padding.height, max(4 * cell.height, bounds.height * 0.6), bottom - Self.margin)
        let number = model.screen.notes.first?.id ?? 0, start = between(bottom - height)
        let isNew = panels.output?.number != number
        panels.show(output: .init(frame: CGRect(x: Self.margin, y: start, width: width, height: bottom - start), text: text(of: lines, isNew: isNew), number: number))
        if isNew { say(lines) }
    }
    /// A program that prints a lot does so in many pieces. The window goes on in
    /// between, however long it takes to make a text of all of them.
    private func text(of lines: [[NvimScreen.Cell]], isNew: Bool) -> NSAttributedString {
        let stamp = said.stamp, now = ProcessInfo.processInfo.systemUptime
        if let p = printed, p.stamp == stamp, p.look == look.number { return p.text }
        if !isNew, now < printsAgain, let p = printed {
            if !isPrintingLater {
                isPrintingLater = true
                DispatchQueue.main.asyncAfter(deadline: .now() + (printsAgain - now)) { [weak self] in
                    self?.isPrintingLater = false
                    self?.arrange()
                }
            }
            return p.text
        }
        let text = painter.text(lines), end = ProcessInfo.processInfo.systemUptime
        printed = (stamp, look.number, text)
        printsAgain = end + 4 * (end - now)
        return text
    }
    private func showNote(_ line: [NvimScreen.Cell]?) {
        let number = model.screen.notes.last?.id ?? 0
        guard let line, number != lastNote else {
            if line == nil { noteEnd?.cancel(); panels.show(note: nil) }
            return
        }
        lastNote = number
        let cell = painter.font.cellSize, size = CGSize(width: CGFloat(line.count) * cell.width + 2 * Self.padding.width, height: cell.height + 2 * Self.padding.height)
        // Above a status line, at the side where the lines of a text seldom end.
        let at = CGPoint(x: bounds.width - Self.margin - size.width, y: bounds.height - strip - cell.height - Self.margin - size.height)
        panels.show(note: .init(frame: CGRect(origin: at, size: size), content: .init(rows: [line], look: look.number)))
        say([line])
        noteEnd?.cancel()
        let end = DispatchWorkItem { [weak self] in self?.panels.show(note: nil) }
        noteEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + min(8, 2 + Double(line.count) / 25), execute: end)
    }
    private func say(_ lines: [[NvimScreen.Cell]]) {
        guard NSWorkspace.shared.isVoiceOverEnabled, hasFocus, let window else { return }
        let text = lines.prefix(20).map { $0.map(\.text).joined() }.joined(separator: "\n")
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
    func closeOutput() { model.screen.forgetNotes(); arrange() }

    /// The rows of the command line while nothing is typed in it: a message or
    /// the mode at the left, keys that wait for more at the right.
    private func showFoot(_ left: [[NvimScreen.Cell]], _ right: [NvimScreen.Cell]) {
        let cell = painter.font.cellSize, columns = max(8, Int((bounds.width - 2 * (Self.margin + Self.padding.width)) / cell.width))
        var rows = model.lineRows > 0 && model.isShared == false ? left : []
        if !rows.isEmpty, !right.isEmpty {
            while rows.count < model.lineRows { rows.append([]) }
            let last = Array(rows[rows.count - 1].prefix(max(0, columns - right.count - 1))), gap = max(0, columns - last.count - right.count)
            rows[rows.count - 1] = last + Array(repeating: .init(), count: gap) + right
        }
        let now = EditorCellsView.Content(rows: rows, look: look.number)
        foot.frame = CGRect(x: Self.margin + Self.padding.width, y: bounds.height - strip + Self.padding.height, width: CGFloat(columns) * cell.width, height: CGFloat(rows.count) * cell.height)
        foot.show(now, painter)
    }

    /// Something is typed or clicked: what was said has been read.
    func hasTyped() {
        let s = model.screen
        guard !s.notes.isEmpty, !s.isRead else { return }
        // Who types a text didn't ask for what a program has to say meanwhile.
        if panels.output != nil, !isAtRest { return }
        s.read()
        if panels.output != nil || s.modeText != nil { arrange() }
    }
    private var isAtRest: Bool { ["normal", "visual", "visual_select", "operator"].contains(model.screen.mode.name) }

    /// Keys while long output is open, as they are at the prompt that Neovim has
    /// after it in a terminal: some close it, some move it. Every other closes it
    /// and does what it does.
    func isForOutput(_ e: NSEvent) -> Bool {
        guard panels.output != nil, !isOpen, isAtRest else { return false }
        let s = panels.scroller, row = painter.font.cellSize.height, flags = e.modifierFlags.intersection([.command, .control, .option])
        guard flags.isEmpty || flags == .control else { return false }
        let c = e.charactersIgnoringModifiers ?? "", isControl = flags == .control
        if !isControl, [36, 76, 53, 49].contains(e.keyCode) || c == "q" { closeOutput(); return true }
        if s.canMove {
            switch (e.keyCode, isControl ? "^" + c.lowercased() : c) {
            case (125, _), (_, "j"), (_, "^e"): s.move(by: row)
            case (126, _), (_, "k"), (_, "^y"): s.move(by: -row)
            case (121, _), (_, "f"), (_, "^f"): s.movePages(1)
            case (116, _), (_, "b"), (_, "^b"): s.movePages(-1)
            case (_, "d"), (_, "^d"): s.movePages(0.5)
            case (_, "u"), (_, "^u"): s.movePages(-0.5)
            case (115, _), (_, "g"): s.toStart()
            case (119, _), (_, "G"): s.toEnd()
            default: return leave(c)
            }
            return true
        }
        return leave(c)
    }
    private func leave(_ c: String) -> Bool {
        // The list stays while the command about it is typed.
        opensLine = [":", "/", "?"].contains(c)
        return false
    }

    // MARK: Completions

    private func showMenu(_ bar: EditorPanels.Bar?) {
        let s = model.screen, cell = painter.font.cellSize, side = Self.padding.width
        guard let m = s.menu, !m.items.isEmpty else { panels.show(menu: nil); lastMenu = nil; return }
        // A list as long as a dictionary isn't measured whole.
        let seen = m.items.prefix(2000)
        func widest(_ f: (NvimMenu.Item) -> String) -> Int { seen.map { EditorText.cells(f($0).prefix(80)).count }.max() ?? 0 }
        var sizes = lastMenu?.items == m.items ? lastMenu!.sizes : (widest(\.word), widest(\.kind), widest(\.menu))
        lastMenu = (m.items, sizes)
        let gaps = CGFloat((sizes.1 > 0 ? 1 : 0) + (sizes.2 > 0 ? 1 : 0)) * 12, around = gaps + 2 * side
        // What is said of a word gives way to the words.
        let most = max(12, Int((bounds.width * 0.8 - around) / cell.width))
        sizes.2 = min(sizes.2, max(0, most - sizes.0 - sizes.1), 48)
        let width = min(max(CGFloat(sizes.0 + sizes.1 + sizes.2) * cell.width + around, 120), bounds.width - 2 * Self.margin)
        let rowHeight = cell.height + 4
        var x: CGFloat, above: CGFloat, below: CGFloat?
        if m.isForCommandLine, let bar {
            let start = (s.commandLines.last?.kind.count ?? 0) + EditorText.column(ofByte: m.column, in: s.commandLines.last?.text.plain ?? "")
            x = bar.frame.minX + CGFloat(start) * cell.width
            above = bar.frame.minY - Self.margin
        } else {
            let o = s.origin(of: m.grid)
            x = Self.inset.left + CGFloat(o.column + Double(m.column)) * cell.width - side
            above = top + CGFloat(o.row + Double(m.row)) * cell.height - 2
            below = above + cell.height + 4
        }
        let whole = CGFloat(m.items.count) * rowHeight + 8, tallest = 12 * rowHeight + 8, under = below.map { bounds.height - Self.margin - $0 } ?? 0
        let isBelow = below != nil && (under >= min(whole, tallest) || under >= above - Self.margin)
        let room = isBelow ? under : above - Self.margin, count = max(1, Int((min(whole, tallest, room) - 8) / rowHeight))
        let height = CGFloat(min(count, m.items.count)) * rowHeight + 8
        x = max(Self.margin, min(x, bounds.width - Self.margin - width))
        let frame = CGRect(x: x, y: isBelow ? below! : above - height, width: width, height: height)
        var menu = EditorPanels.Menu(frame: frame, items: m.items, chosen: m.chosen, word: sizes.0, kind: sizes.1, more: sizes.2, rowHeight: rowHeight)
        if let c = m.chosen, m.items.indices.contains(c), !m.items[c].info.isEmpty {
            let right = bounds.width - Self.margin - frame.maxX - Self.margin, left = frame.minX - 2 * Self.margin, space = min(max(left, right), 440)
            if space > 160 {
                menu.info = m.items[c].info
                let tall = min(max(height, 8 * rowHeight), isBelow ? under : frame.maxY - Self.margin)
                menu.infoFrame = CGRect(x: right >= left ? frame.maxX + Self.margin : frame.minX - Self.margin - space, y: isBelow ? frame.minY : frame.maxY - tall, width: space, height: tall)
            }
        }
        if panels.menu?.frame.height != height { model.tell("nvim_ui_pum_set_height", .integer(count)) }
        panels.show(menu: menu)
    }

    // MARK: Tabs

    /// Asks what is in the row at the top. Neovim says only that it is another.
    func askForTabs() {
        let s = model.screen, when = s.options["showtabline"]?.integer ?? 1
        guard model.isShared == false, when == 2 || when == 1 && s.tabs.all.count > 1, let columns = s.grids[1]?.columns else { return show(tabs: .none) }
        guard !isAskingForTabs else { asksAgain = true; return }
        isAskingForTabs = true
        model.run("tabline", .integer(columns)) { [weak self] r in
            guard let self else { return }
            isAskingForTabs = false
            if model.isShared == false, case .success(let v) = r { show(tabs: v == .null ? .plain : .init(v)) }
            if asksAgain { asksAgain = false; askForTabs() }
        }
    }
    func show(tabs row: EditorTabRow) {
        tabRow = row
        let height = row.height(painter)
        if height != tabsHeight { tabsHeight = height; needsLayout = true }
        drawTabs()
    }
    func drawTabs() {
        still {
            files.contents = nil
            band.backgroundColor = nil
            if case .drawn(let cells, let styles) = tabRow {
                let cell = painter.font.cellSize, usual = painter.styles
                painter.styles = { styles[$0] ?? .init() }
                files.contentsScale = painter.font.choice.scale
                files.contents = painter.picture(cells)
                files.frame = CGRect(x: Self.inset.left, y: Self.inset.top, width: CGFloat(cells.count) * cell.width, height: cell.height)
                // Its ground goes on to the edges.
                if let last = cells.last, let ground = painter.look(painter.styles(last.style)).ground { band.backgroundColor = painter.color(ground) }
                band.frame = CGRect(x: 0, y: 0, width: bounds.width, height: Self.inset.top + cell.height)
                painter.styles = usual
            }
        }
        guard case .plain = tabRow else { tabs?.removeFromSuperview(); tabs = nil; return }
        let s = model.screen, items = EditorTabs.items(s.tabs.all)
        panels.dress(painter, corner: panels.corner)
        if tabsModel.items != items { tabsModel.items = items }
        if tabsModel.current != s.tabs.current { tabsModel.current = s.tabs.current }
        if tabsModel.isDark != panels.isDark { tabsModel.isDark = panels.isDark }
        if tabs == nil {
            tabsModel.onPick = { [weak self] in self?.model.tell("nvim_set_current_tabpage", .integer($0)) }
            tabsModel.onClose = { [weak self] in self?.model.lua("pcall(function(t) vim.cmd('confirm tabclose ' .. vim.api.nvim_tabpage_get_number(t)) end, ...)", .integer($0)) }
            let new = NSHostingView(rootView: EditorTabs(model: tabsModel))
            new.sizingOptions = []
            new.safeAreaRegions = []
            addSubview(new, positioned: .below, relativeTo: overlay)
            tabs = new
        }
        tabs?.frame = CGRect(x: Self.inset.left, y: Self.inset.top, width: bounds.width - Self.inset.left - Self.inset.right, height: EditorTabs.height)
    }

    /// A click in the row that Neovim or a plugin has drawn. False if it is
    /// somewhere else.
    func clicksTabs(_ e: NSEvent, _ button: String) -> Bool {
        guard case .drawn = tabRow else { return false }
        let p = convert(e.locationInWindow, from: nil), cell = painter.font.cellSize, m = Self.modifiers(e.modifierFlags)
        guard (Self.inset.top..<top).contains(p.y) else { return false }
        let letters = [(NvimKeys.Modifiers.shift, "s"), (.control, "c"), (.option, "a"), (.command, "m")].map { m.contains($0.0) ? $0.1 : " " }.joined()
        model.run("click", .integer(Int((p.x - Self.inset.left) / cell.width)), .integer(e.clickCount), .text(button), .text(letters))
        return true
    }
}
