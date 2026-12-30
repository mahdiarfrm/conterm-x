import AppKit
import CxCore
import Foundation
import Testing
@testable import ContermX

/// The table a block's rows are in: what is dragged where, what is selected
/// after something is gone, and what the menu offers.
@MainActor @Suite struct BlockTableTests {
    init() { _ = NSApplication.shared }

    /// A block that a test answers for, so that no server is asked.
    @MainActor private final class Stage {
        let model: BlockModel, rows: BlockTable.Rows, window: NSWindow
        private(set) var calls: [BlockView.Call] = []
        var view: String, gives: JSON?, refuses: String?
        /// Answers to a closer look that are held back, if they are to be.
        var late: [() -> Void]?
        static let contract = BlockContract(type: "files", about: "t", methods: [
            .init("take", "", .act, takes: [.init("paths", .list, "", required: true), .init("to", .text, ""), .init("move", .flag, "")]),
            .init("rename", "", .act, takes: [.init("path", .text, ""), .init("name", .text, "")]),
            .init("trash", "", .end, takes: [.init("paths", .list, "")]), .init("go", "", .act, takes: [.init("path", .text, "")]), BlockView.method,
        ])

        init(host: String? = nil, contract: BlockContract = Stage.contract, folder: String = "/w", _ names: [String] = ["sub/", "a.txt", "b.txt"]) {
            model = BlockModel(id: UUID(), type: contract.type, host: host)
            rows = BlockTable.Rows(model)
            view = Self.view(folder, names)
            window = NSWindow(contentRect: .init(x: 0, y: 0, width: 400, height: 300), styleMask: .borderless, backing: .buffered, defer: true)
            let scroll = NSScrollView(frame: window.contentView!.bounds)
            scroll.documentView = rows.table
            window.contentView!.addSubview(scroll)
            model.send = { [unowned self] q, then in
                var r = Cx.Reply(ok: true)
                switch q.verb {
                case .inspect: r.contract = contract
                case .call where q.method == "view" && q.args?["of"] != nil: 
                    r.result = .object(["title": q.args!["of"]!, "text": .text("inside")])
                    if late != nil { return late!.append { then(.success(r)) } }
                case .call where q.method == "view": r.result = try? JSONDecoder().decode(JSON.self, from: Data(view.utf8))
                default:
                    calls.append(.init(q.method ?? "", q.args)); r.result = gives
                    if let refuses { r = Cx.Reply(ok: false); r.error = refuses }
                }
                then(.success(r))
            }
            shows(names, in: folder)
        }
        func shows(_ names: [String], in folder: String = "/w") {
            view = Self.view(folder, names)
            model.refresh()
            rows.update()
            window.contentView!.layoutSubtreeIfNeeded()
        }
        /// Those with a slash are folders.
        static func view(_ folder: String, _ names: [String]) -> String {
            let rows = names.map { n -> String in
                let isFolder = n.hasSuffix("/"), name = isFolder ? String(n.dropLast()) : n, p = "\(folder)/\(name)"
                let more = isFolder ? #""call":{"method":"go","args":{"path":"\#(p)"}},"drop":{"call":{"method":"take","args":{"to":"\#(p)"}},"into":"paths","move":"move"}"#
                    : #""file":"\#(p)","view":true"#
                return #"{"id":"\#(name)","title":"\#(name)","path":"\#(p)",\#(more),"actions":[{"title":"Rename…","key":"f2","into":"name","call":{"method":"rename","args":{"path":"\#(p)","name":"\#(name)"}}},{"title":"Move to Trash","key":"cmd+backspace","many":"paths","call":{"method":"trash","args":{"paths":["\#(p)"]}}}]}"#
            }
            return #"{"title":"\#(folder)","drop":{"call":{"method":"take","args":{"to":"\#(folder)"}},"into":"paths","move":"move"},"rows":[\#(rows.joined(separator: ","))]}"#
        }
        func drag(_ d: Drag, on row: Int?) -> NSDragOperation {
            let t = rows.table, r = row.map(t.rect(ofRow:)) ?? .init(x: 0, y: t.rect(ofRow: t.numberOfRows - 1).maxY + 40, width: 100, height: 10)
            d.draggingLocation = t.convert(.init(x: r.midX, y: r.midY), to: nil)
            return rows.tableView(t, validateDrop: d, proposedRow: 0, proposedDropOperation: .on)
        }
        func drop(_ d: Drag) -> BlockView.Call? {
            calls = []
            return rows.tableView(rows.table, acceptDrop: d, row: 0, dropOperation: .on) ? calls.first : nil
        }
    }

    @MainActor private final class Drag: NSObject, @preconcurrency NSDraggingInfo {
        private static var count = 0
        let draggingPasteboard = NSPasteboard.withUniqueName(), draggingSequenceNumber: Int, draggingSource: Any?
        var draggingSourceOperationMask: NSDragOperation, draggingLocation = NSPoint.zero
        var draggingDestinationWindow: NSWindow?, draggedImageLocation = NSPoint.zero, draggedImage: NSImage?
        var draggingFormation = NSDraggingFormation.default, animatesToDestination = false, numberOfValidItemsForDrop = 0
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        init(_ items: [any NSPasteboardWriting], from source: Any? = nil, _ mask: NSDragOperation) {
            Self.count += 1
            draggingSequenceNumber = Self.count; draggingSource = source; draggingSourceOperationMask = mask
            draggingPasteboard.clearContents()
            draggingPasteboard.writeObjects(items)
        }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                    searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
        func resetSpringLoading() {}
    }
    /// What the table itself gives for these rows.
    private func drag(_ s: Stage, _ rows: [Int], _ mask: NSDragOperation = [.copy, .move]) -> Drag {
        Drag(rows.compactMap { s.rows.tableView(s.rows.table, pasteboardWriterForRow: $0) }, from: s.rows.table, mask)
    }
    private func said(_ c: BlockView.Call?) -> String {
        guard let c else { return "nothing" }
        return "\(c.method) \((c.args?["paths"]?.items ?? []).compactMap(\.text).joined(separator: " ")) > \(c.args?["to"]?.text ?? "") \(c.args?["move"] == .flag(true) ? "moved" : "copied")"
    }

    @Test func whatComesFromElsewhereIsCopied() {
        let s = Stage(), d = Drag([URL(fileURLWithPath: "/x/new.txt") as NSURL], [.copy, .move, .generic])
        #expect(s.drag(d, on: nil) == .copy && said(s.drop(d)) == "take /x/new.txt > /w copied")
        #expect(s.drag(d, on: 0) == .copy && said(s.drop(d)) == "take /x/new.txt > /w/sub copied")
        // On a file it is for the folder that is shown.
        #expect(s.drag(d, on: 1) == .copy && said(s.drop(d)) == "take /x/new.txt > /w copied")
        #expect(s.drag(Drag(["text" as NSString], .copy), on: nil) == [])
    }

    @Test func withinTheAppItIsMoved() {
        let s = Stage(), other = Stage(folder: "/v", ["c.txt", "d.txt"])
        let two = drag(other, [0, 1])
        #expect(s.drag(two, on: nil) == .move && said(s.drop(two)) == "take /v/c.txt /v/d.txt > /w moved")
        // With ⌥ only a copy is offered.
        let copy = drag(other, [0], .copy)
        #expect(s.drag(copy, on: 0) == .copy && said(s.drop(copy)) == "take /v/c.txt > /w/sub copied")
        // Its own rows go into its folders, but not to where they are.
        let own = drag(s, [1])
        #expect(s.drag(own, on: nil) == [] && s.drag(own, on: 2) == [])
        #expect(s.drag(own, on: 0) == .move && said(s.drop(own)) == "take /w/a.txt > /w/sub moved")
        #expect(s.drag(drag(s, [0]), on: 0) == [])
        #expect(s.drag(drag(s, [1], .copy), on: nil) == .copy)
        // Into one that opened under the drag.
        s.shows(["e.txt"], in: "/w/sub")
        #expect(s.drag(own, on: nil) == .move && said(s.drop(own)) == "take /w/a.txt > /w/sub moved")
    }

    @Test func anotherMachinesFilesAreFetched() throws {
        let far = Stage(host: "box"), d = drag(far, [0, 1])
        #expect(Stage().drag(d, on: nil) == .copy)
        #expect(Stage(host: "box", folder: "/v", ["x"]).drag(d, on: nil) == .move)
        #expect(Cargo.read(d.draggingPasteboard) == Cargo(host: "box", paths: ["/w/sub", "/w/a.txt"]))
        // Other apps get a promise and no path, which would be one of this Mac.
        let item = try #require(d.draggingPasteboard.pasteboardItems?.last)
        #expect(!item.types.contains(.fileURL) && !item.types.contains(.string))
        #expect(d.draggingPasteboard.canReadObject(forClasses: [NSFilePromiseReceiver.self]))
        let near = drag(Stage(), [1])
        #expect(Cargo.read(near.draggingPasteboard) == Cargo(paths: ["/w/a.txt"]) && near.draggingPasteboard.canReadObject(forClasses: [NSURL.self]))
    }

    @Test func copiedFilesCanBePasted() {
        let pb = NSPasteboard.withUniqueName()
        Cargo.copy([("/w/a b.txt", false), ("/w/sub", true)], on: "box", to: pb)
        #expect(Cargo.read(pb) == Cargo(host: "box", paths: ["/w/a b.txt", "/w/sub"]) && pb.string(forType: .string)?.hasPrefix("/w/a b.txt") == true)
        #expect(!pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]))
        // A program can put anything there.
        pb.clearContents()
        pb.setData(Data(#"{"paths":["relative","-r"]}"#.utf8), forType: Cargo.type)
        #expect(Cargo.read(pb) == nil)
    }

    /// What is selected is the block's too: it is told, and says so itself.
    @Test func theBlockKnowsWhatIsSelected() async throws {
        let s = Stage(), picks = BlockContract(type: "files", about: "t", state: [.init("chosen", .list, "")], methods: Stage.contract.methods + [
            .init("pick", "", .act, takes: [.init("ids", .list, "")])])
        var chosen: [JSON] = [], told: [[String]] = [], folder = "/w"
        s.model.send = { q, then in
            var r = Cx.Reply(ok: true)
            switch q.verb {
            case .inspect:
                r.contract = picks
                r.blocks = [.init(id: "", type: "files", created: .now, session: nil, state: .object(["chosen": .list(chosen)]), problem: nil)]
            case .call where q.method == "pick": chosen = q.args?["ids"]?.items ?? []; told.append(chosen.compactMap(\.text))
            case .call where q.args?["of"] != nil: r.result = .object(["title": .text("x"), "text": .text("y")])
            case .call:
                r.result = try? JSONDecoder().decode(JSON.self, from: Data(Stage.view(folder, ["sub/", "a.txt", "b.txt"]
                    .map { folder == "/w" ? $0 : "in-" + $0 }).replacingOccurrences(of: #"{"title":"\#(folder)","#, with: #"{"title":"\#(folder)","choose":{"call":{"method":"pick"},"into":"ids","at":"chosen"},"#).utf8))
            default: break
            }
            then(.success(r))
        }
        func settle() async throws {
            for _ in 0..<1000 where s.model.isTelling { try await Task.sleep(for: .milliseconds(10)) }
            #expect(!s.model.isTelling)
        }
        s.model.refresh()
        #expect(s.model.view?.choose != nil)
        // Of three in a row only the last is worth telling.
        for one in ["sub", "a.txt", "b.txt"] { s.model.selection = [one] }
        // Nor is it put off by a block that changes all the time.
        for _ in 0..<1000 where told.isEmpty { s.model.refresh(); try await Task.sleep(for: .milliseconds(10)) }
        try await settle()
        #expect(told == [["b.txt"]])
        s.model.refresh()
        try await settle()
        #expect(told.count == 1 && s.model.selection == ["b.txt"])
        // Somebody else selects others.
        chosen = [.text("a.txt"), .text("sub")]
        s.model.filter = "b"
        s.model.refresh()
        #expect(s.model.selection == ["a.txt", "sub"] && s.model.filter == nil)
        // In another folder nothing is, until something is there.
        folder = "/v"
        chosen = [.text("in-a.txt")]
        s.model.refresh()
        #expect(s.model.selection == ["in-a.txt"])
        try await settle()
        #expect(told.count == 1)
        // One of the same name in the next folder is another one.
        folder = "/u"
        s.model.refresh()
        #expect(s.model.selection == ["in-a.txt"])
        try await settle()
        #expect(told.count == 1)
        s.model.selection = []
        try await settle()
        #expect(told.last == [] && told.count == 2)
    }

    /// Answers of another machine take a while, and are of the time they left.
    @Test func anOldAnswerDoesNotMoveTheSelection() async throws {
        let s = Stage(), its = BlockContract(type: "files", about: "t", state: [.init("chosen", .list, "")], methods: Stage.contract.methods + [
            .init("pick", "", .act, takes: [.init("ids", .list, "")])])
        var chosen: [JSON] = [], waiting: [() -> Void] = []
        s.model.send = { q, then in
            var r = Cx.Reply(ok: true)
            switch q.verb {
            case .inspect:
                r.contract = its
                r.blocks = [.init(id: "", type: "files", created: .now, session: nil, state: .object(["chosen": .list(chosen)]), problem: nil)]
                then(.success(r))
            case .call where q.method == "pick":
                chosen = q.args?["ids"]?.items ?? []
                waiting.append { then(.success(r)) }
            case .call:
                r.result = try? JSONDecoder().decode(JSON.self, from: Data(Stage.view("/w", ["a.txt", "b.txt", "c.txt"])
                    .replacingOccurrences(of: #"{"title":"/w","#, with: #"{"title":"/w","choose":{"call":{"method":"pick"},"into":"ids","at":"chosen"},"#).utf8))
                waiting.append { then(.success(r)) }
            default: then(.success(r))
            }
        }
        func answer() { let all = waiting; waiting = []; all.forEach { $0() } }
        func tell() async throws { for _ in 0..<1000 where s.model.isTelling { try await Task.sleep(for: .milliseconds(10)) } }
        s.model.refresh(); answer()
        s.model.selection = ["a.txt"]
        try await tell(); answer(); answer(); answer()
        #expect(chosen == [.text("a.txt")])
        // Asked while a was selected, and answered when the block knows of b.
        s.model.refresh()
        s.model.selection = ["b.txt"]
        try await tell()
        answer()
        #expect(s.model.selection == ["b.txt"])
        for _ in 0..<4 { answer() }
        #expect(s.model.selection == ["b.txt"] && chosen == [.text("b.txt")])
        // What the block says after that counts again.
        chosen = [.text("c.txt")]
        s.model.refresh(); answer()
        #expect(s.model.selection == ["c.txt"])
    }

    @Test func aRowCanBeOpenedInsteadOfItsFile() {
        let s = Stage(), c = BlockView.Call("go", .object(["path": .text("/x")]))
        var row = BlockView.Row(id: "a", title: "a")
        row.file = "/w/a.txt"; row.instead = c
        s.model.open(row)
        #expect(s.calls == [c])
    }

    /// A file with nothing else to open it is shown in the block, and no app of
    /// the Mac is asked.
    @Test func aFileOpensInTheBlock() async throws {
        let s = Stage(), was = s.model.looksCloser
        s.model.looksCloser = false
        defer { s.model.looksCloser = was }
        s.model.open(try #require(s.model.rows.first { $0.id == "a.txt" }))
        for _ in 0..<200 where s.model.closer == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(s.model.fills && s.model.closer?.row == "a.txt" && s.model.selection == ["a.txt"] && s.calls.isEmpty)
        // The next one in the same place, as in Quick Look.
        s.model.selection = ["b.txt"]
        for _ in 0..<200 where s.model.closer?.row != "b.txt" { try await Task.sleep(for: .milliseconds(10)) }
        #expect(s.model.fills && s.model.closer?.row == "b.txt")
        s.model.shrink()
        #expect(!s.model.fills && s.model.closer == nil && s.model.selection == ["b.txt"])
        // A folder has nothing to show, and the list is there again.
        s.model.open(try #require(s.model.rows.first { $0.id == "b.txt" }))
        s.model.selection = ["sub"]
        #expect(!s.model.fills)
    }

    /// macOS takes the `.ts` of TypeScript for a film.
    @Test func sourcesAreNoFilms() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let code = dir.appendingPathComponent("a.ts"), film = dir.appendingPathComponent("b.ts")
        try Data("export const a = 1\n".utf8).write(to: code)
        try Data([0x47, 0, 0, 0x10, 0]).write(to: film)
        #expect(UsualApp.of(code) == NSWorkspace.shared.urlForApplication(toOpen: .plainText))
        #expect(UsualApp.of(film) == NSWorkspace.shared.urlForApplication(toOpen: film))
    }

    @Test func theNextOneIsSelected() {
        let s = Stage()
        s.model.selection = ["a.txt"]
        s.shows(["sub/", "b.txt"])
        #expect(s.model.selection == ["b.txt"] && s.rows.table.selectedRowIndexes == [1])
        s.shows(["sub/"])
        #expect(s.model.selection == ["sub"])
        // One that a call says it made.
        s.gives = .object(["row": .text("z")])
        s.view = Stage.view("/w", ["sub/", "z"])
        s.model.call(.init("rename", nil))
        #expect(s.model.selection == ["z"])
        // Another folder begins with none.
        s.shows(["z"], in: "/w/sub")
        #expect(s.model.selection == [])
        s.model.selection = ["z", "gone"]
        s.shows(["y", "z"], in: "/w/sub")
        #expect(s.model.selection == ["z"])
    }

    @Test func aCloserLookStaysOpen() async throws {
        let s = Stage()
        let was = s.model.looksCloser
        s.model.looksCloser = true
        defer { s.model.looksCloser = was }
        func shown(_ title: String) async throws {
            for _ in 0..<200 where s.model.closer?.view.title != title { try await Task.sleep(for: .milliseconds(10)) }
            #expect(s.model.closer?.view.title == title)
        }
        // A folder alone opens none.
        s.model.selection = ["sub"]
        #expect(s.model.closer == nil)
        s.model.selection = ["a.txt"]
        try await shown("a.txt")
        #expect(s.model.closer?.row == "a.txt" && s.model.closer?.view.text == "inside")
        s.model.selection = ["sub"]
        #expect(s.model.closer?.row == nil && s.model.closer?.view.title == "sub")
        s.model.selection = ["a.txt", "b.txt"]
        #expect(s.model.closer?.view.title == "2 selected")
        s.model.selection = ["b.txt"]
        try await shown("b.txt")
        s.model.looksCloser = false
        #expect(s.model.closer == nil)
    }

    /// What was on its way as the folder changed is of a file over there.
    @Test func aLateLookIsNotOfTheNextFolder() async throws {
        let s = Stage()
        let was = s.model.looksCloser
        s.model.looksCloser = true
        defer { s.model.looksCloser = was }
        s.late = []
        s.model.selection = ["b.txt"]
        for _ in 0..<200 where s.late?.isEmpty == true { try await Task.sleep(for: .milliseconds(10)) }
        let late = try #require(s.late?.first)
        s.shows(["a.txt", "b.txt"], in: "/w/sub")
        late()
        s.late = nil
        s.model.selection = ["a.txt"]
        for _ in 0..<200 where s.model.closer?.row != "a.txt" { try await Task.sleep(for: .milliseconds(10)) }
        s.model.selection = ["b.txt"]
        #expect(s.model.closer?.row == "a.txt")
    }

    @Test func aNameIsAskedFor() {
        let s = Stage()
        s.model.selection = ["a.txt"]
        let rename = s.model.action(for: [KeyChord([], "f2")])
        #expect(rename?.row == "a.txt" && rename?.action.title == "Rename…")
        s.model.perform(rename!.action, on: rename!.row)
        #expect(s.model.asking?.row == "a.txt" && s.calls.isEmpty)
        // Left as it is, there is nothing to do.
        s.model.answer("a.txt")
        #expect(s.model.asking == nil && s.calls.isEmpty)
        s.model.perform(rename!.action, on: rename!.row)
        s.model.answer("c.txt")
        #expect(s.calls.first?.args?["name"] == .text("c.txt") && s.calls.first?.args?["path"] == .text("/w/a.txt"))
        // Several have only what can be done with several.
        s.model.selection = ["a.txt", "b.txt"]
        #expect(s.model.action(for: [KeyChord([], "f2")]) == nil)
        #expect(s.model.action(for: [KeyChord(.cmd, "backspace")])?.action.call.args?["paths"]?.items.count == 2)
    }

    @Test func aYesComesBeforeTheName() {
        let s = Stage()
        let a = try! JSONDecoder().decode(BlockView.Action.self, from: Data(#"{"title":"R","confirm":"Sure?","into":"name","call":{"method":"rename","args":{"name":"old"}}}"#.utf8))
        s.model.perform(a, on: "a.txt")
        #expect(s.model.asking == nil && s.model.confirming?.action == a && s.calls.isEmpty)
        s.model.go(on: s.model.confirming!)
        #expect(s.model.asking == .init(action: a, row: "a.txt") && s.calls.isEmpty)
        s.model.answer("new")
        #expect(s.calls.first?.args?["name"]?.text == "new")
        #expect([a, a].numbered.map(\.id) == ["1 R", "2 R"])
    }

    @Test func aNameThatIsGivenUpLeavesNothing() async throws {
        let s = Stage()
        func type(_ row: Int) async throws -> NSTextField {
            let r = s.rows.rows[row]
            s.model.perform(try #require(r.actions?.first { $0.into != nil }), on: r.id)
            s.rows.update()
            try await Task.sleep(for: .milliseconds(50))
            return try #require((s.rows.table.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView)?.textField)
        }
        let first = try await type(1)
        #expect(first.isEditable)
        first.stringValue = "half"
        let second = try await type(2)
        #expect(second.isEditable && !first.isEditable && !first.drawsBackground && first.stringValue == "a.txt" && s.calls.isEmpty)
    }

    @Test func filesOfOneNameGoInLots() {
        #expect(Cargo(host: "box", paths: ["/a/r.pdf", "/b/R.pdf", "/a/x", "/c/r.pdf"]).lots.map(\.paths) == [["/a/r.pdf", "/a/x"], ["/b/R.pdf"], ["/c/r.pdf"]])
    }

    @Test func theMenuIsAboutWhatIsMeant() {
        let s = Stage(host: "box"), m = NSMenu()
        s.rows.fill(m, for: Array(s.rows.rows[1...1]))
        #expect(m.items.map(\.title) == ["Open", "Download", "", "Rename…", "Move to Trash", "", "Copy", "Copy Path"])
        #expect(m.items[4].keyEquivalent == "\u{8}" && m.items[4].keyEquivalentModifierMask == .command)
        s.rows.fill(m, for: s.rows.rows)
        #expect(m.items.map(\.title) == ["Move to Trash", "", "Copy", "Copy Paths"])
        let near = Stage()
        near.rows.fill(m, for: Array(near.rows.rows[0...0]))
        #expect(m.items.map(\.title) == ["Open", "", "Rename…", "Move to Trash", "", "Show in Finder", "Copy", "Copy Path"])
    }

    // MARK: A list to write in

    private static let list = #"""
        {"title":"shop","aside":false,"field":{"title":"Add something","into":"text","call":{"method":"add"}},
         "drop":{"call":{"method":"attach"},"into":"paths"},"rows":[
          {"id":"1","title":"First","text":"Why?","group":"Needs You","icon":"message","view":true,
           "actions":[{"title":"Answer","key":"enter","into":"text","call":{"method":"answer","args":{"id":"1","text":""}}}]},
          {"id":"2","title":"Second, which is long enough to need more than the one line that there is for it in this window","group":"Next","icon":"circle","mark":"Done",
           "actions":[{"title":"Edit","key":"enter","into":"text","call":{"method":"change","args":{"id":"2","text":"Second"}}},
                      {"title":"Done","call":{"method":"tick","args":{"ids":["2"]}}}]},
          {"id":"3","title":"Third","group":"Next","icon":"circle"}]}
        """#
    private static let listContract = BlockContract(type: "todo", about: "t", methods: [
        .init("add", "", .act, takes: [.init("text", .text, "", required: true)]), .init("attach", "", .act, takes: [.init("paths", .list, "", required: true)]),
        .init("answer", "", .act, takes: [.init("id", .text, ""), .init("text", .text, "")]), .init("change", "", .act, takes: [.init("id", .text, ""), .init("text", .text, "")]),
        .init("tick", "", .act, takes: [.init("ids", .list, "")]), BlockView.method,
    ])
    private func written() -> Stage {
        let s = Stage(contract: Self.listContract)
        s.view = Self.list
        s.model.refresh()
        s.rows.update()
        s.window.contentView!.layoutSubtreeIfNeeded()
        return s
    }

    @Test func rowsStandUnderTheirGroup() throws {
        let s = written(), t = s.rows.table
        #expect(s.rows.rows.map(\.title).map { $0.prefix(6) } == ["Needs ", "First", "Next", "Second", "Third"])
        // A heading is only read.
        #expect([0, 1, 2, 3, 4].map { s.rows.tableView(t, shouldSelectRow: $0) } == [false, true, false, true, true])
        t.selectAll(nil)
        #expect(s.model.selection == ["1", "2", "3"])
        #expect(t.view(atColumn: 0, row: 0, makeIfNecessary: true) is BlockTable.Heading && t.view(atColumn: 0, row: 1, makeIfNecessary: true) is BlockTable.Note)
        // As high as what is in them.
        let high = (0..<5).map { t.rect(ofRow: $0).height }
        #expect(high[1] > high[4] && high[3] > high[4] && high[4] >= Theme.ui(24))
        #expect(!s.model.looksCloser)
    }

    /// Several that go at once, also the last ones, are as many fewer in the table.
    @Test func aGroupGoesWithItsRows() throws {
        let s = written(), t = s.rows.table
        func now(_ rows: String) throws -> [String] {
            s.view = #"{"title":"shop","rows":[\#(rows)]}"#
            s.model.refresh()
            s.rows.update()
            s.window.contentView!.layoutSubtreeIfNeeded()
            #expect(t.numberOfRows == s.rows.rows.count)
            return s.rows.rows.indices.map { ((t.view(atColumn: 0, row: $0, makeIfNecessary: true) as? BlockTable.Note)?.textField?.stringValue).map { "\($0)" } ?? s.rows.rows[$0].title }
        }
        let first = #"{"id":"1","title":"First","group":"Failing"}"#, last = #"{"id":"9","title":"Last","group":"Commands"}"#
        #expect(try now(first) == ["Failing", "First"])
        #expect(try now(last) == ["Commands", "Last"])
        #expect(try now(first + "," + last) == ["Failing", "First", "Commands", "Last"])
        #expect(try now(last) == ["Commands", "Last"])
        #expect(try now(#"{"id":"3","title":"Third","group":"Next"},{"id":"1","title":"First","group":"Needs You"}"#) == ["Next", "Third", "Needs You", "First"])
        #expect(try now("") == [])
    }

    @Test func whatAnActionAsksIsWrittenBelow() throws {
        let s = written(), m = s.model
        m.written = "half a thought"
        m.press(m.rows[0])
        s.rows.update()
        #expect(m.asking?.action.title == "Answer" && m.written.isEmpty)
        m.written = " Because \n"
        m.finishWriting()
        #expect(s.calls == [.init("answer", .object(["id": .text("1"), "text": .text("Because")]))])
        // What was begun before is there again.
        #expect(m.asking == nil && m.written == "half a thought")
        m.press(m.rows[1])
        #expect(m.written == "Second")
        m.leaveWriting()
        #expect(m.asking == nil && m.written == "half a thought" && s.calls.count == 1)
        m.finishWriting()
        #expect(s.calls.last == .init("add", .object(["text": .text("half a thought")])) && m.written.isEmpty)
        m.written = "  "
        m.finishWriting()
        #expect(s.calls.count == 2)
    }

    @Test func whatIsRefusedIsStillThere() {
        let s = written(), m = s.model
        s.refuses = "the list changes all the time"
        m.written = "A thought"
        m.finishWriting()
        #expect(m.written == "A thought" && m.problem == s.refuses)
        m.press(m.rows[0])
        m.written = "An answer"
        m.finishWriting()
        #expect(m.asking?.row == "1" && m.written == "An answer")
    }

    @Test func aClickOnTheIconTicksItOff() throws {
        let s = written()
        let note = try #require(s.rows.table.view(atColumn: 0, row: 3, makeIfNecessary: true) as? BlockTable.Note)
        let button = try #require(note.subviews.compactMap { $0 as? NSButton }.first)
        #expect(!button.isHidden && button.toolTip == "Done")
        button.performClick(nil)
        #expect(s.calls == [.init("tick", .object(["ids": .list([.text("2")])]))])
        let other = try #require(s.rows.table.view(atColumn: 0, row: 4, makeIfNecessary: true) as? BlockTable.Note)
        #expect(other.subviews.compactMap { $0 as? NSButton }.first?.isHidden == true)
    }
}
