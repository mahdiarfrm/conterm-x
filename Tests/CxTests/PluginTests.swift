import CxCore
import Foundation
import Testing

/// Plugins in a pane of a real server.
@Suite struct PluginTests {
    typealias Harness = ServerTests.Harness
    static let included = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Resources/plugins").path

    private func write(_ h: Harness, _ name: String, _ code: String) throws {
        let dir = h.dir.path + "/.config/conterm-x/plugins"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try code.write(toFile: "\(dir)/\(name).lua", atomically: true, encoding: .utf8)
    }
    private func start(_ h: Harness, _ code: String, _ args: String = "", size: Cx.Size = .init(cols: 80, rows: 24)) throws
        -> (id: String, a: ServerTests.Attached) {
        try write(h, "t", code)
        let p = try h.start("cx plugin run t \(args); echo LEFT-$?").pane
        return (p, try h.attach(p, size))
    }
    /// The screen's rows without the space at their ends.
    private func rows(_ h: Harness, _ id: String) throws -> [String] {
        try h.text(id).split(separator: "\n", omittingEmptySubsequences: false).map { r in
            String(r.reversed().drop { $0 == " " }.reversed())
        }
    }
    private func waitRow(_ h: Harness, _ id: String, _ row: String) throws {
        do { try h.wait("row \(row)") { try rows(h, id).contains(row) } }
        catch { Issue.record("no “\(row)” in:\n\(try h.text(id))"); throw error }
    }

    @Test func drawsAndHears() throws {
        let h = try Harness()
        let (id, a) = try start(h, #"""
        local ui, last = cx.ui, "nothing"
        local list = ui.list { items = { "one", "two", "three" }, width = 10, open = function(x) last = "open " .. x end }
        os.exit(ui.run {
          view = function()
            return ui.column {
              ui.text({ "last: ", { last, fg = "red" } }, { click = function(b) last = "clicked " .. b end }),
              false,
              ui.row { list, ui.rule(), ui.text("日本語\nsecond", { wrap = true, grow = 1 }), grow = 1 },
              ui.text(select(1, ui.size()) .. "x" .. select(2, ui.size())),
            }
          end,
          key = function(k) if k == "q" then ui.quit(4) return true end if utf8.len(k) > 1 then return end last = "key " .. k return true end,
          paste = function(s) last = "paste " .. s end,
        })
        """#)
        try waitRow(h, id, "last: nothing")
        #expect(try rows(h, id).prefix(3).dropFirst() == ["one       │日本語", "two       │second"])
        try waitRow(h, id, "80x24")
        a.type("é"); try waitRow(h, id, "last: key é")
        a.type("\u{1b}[B\r"); try waitRow(h, id, "last: open two")
        // A click selects, a second one opens.
        a.type("\u{1b}[<0;2;4M\u{1b}[<0;2;4m"); a.type("\u{1b}[<0;2;4M"); try waitRow(h, id, "last: open three")
        a.type("\u{1b}[<2;2;1M"); try waitRow(h, id, "last: clicked right")
        a.type("\u{1b}[200~x\u{1b}[31my\u{1b}[201~"); try waitRow(h, id, "last: paste x␛[31my")
        a.type("q"); try h.waitText(id, "LEFT-4")
        // The screen before it is back.
        #expect(try !h.text(id).contains("last:"))
    }

    @Test func scrolls() throws {
        let h = try Harness()
        let (id, a) = try start(h, """
        local ui, lines, items = cx.ui, {}, {}
        for i = 1, 100 do lines[i] = "line " .. i items[i] = "item " .. i end
        local pager, list = ui.pager { text = table.concat(lines, "\\n") }, ui.list { items = items, height = 5 }
        ui.run { view = function() return ui.column { list, pager } end }
        """)
        try waitRow(h, id, "line 19")
        a.type("\u{1b}[<65;1;10M"); try waitRow(h, id, "line 22")
        #expect(try rows(h, id)[0] == "item 1" && rows(h, id)[5] == "line 4")
        a.type("\u{1b}[<65;1;2M"); try waitRow(h, id, "item 8")
        #expect(try rows(h, id)[5] == "line 4")
        a.type("\u{1b}[F"); try waitRow(h, id, "item 100")
        a.type("\t\u{1b}[F"); try waitRow(h, id, "line 100")
        a.type("\u{1b}[<64;1;10M"); try h.wait("up") { try rows(h, id).last { !$0.isEmpty } == "line 97" }
    }

    @Test func followsTheSize() throws {
        let h = try Harness()
        let (id, a) = try start(h, """
        cx.ui.run { view = function() local c, r = cx.ui.size() return cx.ui.column { cx.ui.text("", { grow = 1 }), c .. "x" .. r } end }
        """)
        try waitRow(h, id, "80x24")
        _ = CxSocket.writeAll(a.fd, Cx.frame(.resize, Cx.Size(cols: 50, rows: 12).data))
        try waitRow(h, id, "50x12")
    }

    @Test func timersAndCommandsRunBesideTheDrawing() throws {
        let h = try Harness()
        let (id, a) = try start(h, """
        local ui, n, got, gone = cx.ui, 0, "", "running"
        ui.every(0.05, function() n = n + 1 end)
        ui.after(0.1, function() got = got .. "after " end)
        local stop = ui.after(0.1, function() got = "never" end)
        stop()
        ui.exec("sleep 0.6; echo $PWD; echo no >&2; exit 3", { cwd = "/" }, function(s, out) got = got .. s .. " " .. out:gsub("\\n", ",") .. (n > 5 and "meanwhile" or "") end)
        ui.exec({ "printf", "%s", "a b;$HOME" }, function(_, out) gone = out end)
        ui.exec("exec sleep 98765", function() got = "never" end)()
        ui.run { view = function() return ui.column { got, gone } end, key = function(k) if k == "q" then ui.quit() end end }
        """)
        try waitRow(h, id, "after 3 /,no,meanwhile")
        try waitRow(h, id, "a b;$HOME")
        a.type("q"); try h.waitText(id, "LEFT-0")
    }

    @Test func leavesTheTerminalAsItWas() throws {
        let h = try Harness()
        let code = """
        print("said early")
        local ui, _, pid = cx.ui, cx.exec("echo $PPID")
        ui.run { view = function() return ui.column { "UP", "pid " .. pid } end, key = function(k)
          if k == "e" then print("said\\nmeanwhile") error("bad \\27[31mthing") elseif k == "x" then os.exit(5)
          elseif k == "b" then while true do end elseif k == "u" then ui.text({ "x", fg = "mauve" }) end
        end }
        """
        for (key, end) in [("e", "bad ␛[31mthing"), ("x", "LEFT-5"), ("\u{3}", "LEFT-"), ("TERM", "LEFT-143")] {
            let (id, a) = try start(h, code)
            try waitRow(h, id, "UP")
            if key == "TERM" {
                let row = try #require(try rows(h, id).first { $0.hasPrefix("pid ") })
                sysKill(try #require(Int32(row.dropFirst(4))), SIGTERM)
            } else { a.type(key) }
            try h.waitText(id, end)
            try h.waitText(id, "LEFT-")
            #expect(try !h.text(id).contains("UP"))
            if key == "e" { try h.waitText(id, "said\nmeanwhile") }
            let raw = String(decoding: try a.until("\u{1b}[?1049l"), as: UTF8.self)
            for off in ["2004l", "1006l", "1000l", "25h"] { #expect(raw.contains("\u{1b}[?\(off)")) }
            // Lines are the terminal's to edit again.
            a.type("stty -a | grep -c ' icanon'\r")
            try waitRow(h, id, "1")
            sysKill(try #require(try h.call(.init(op: .list)).panes?.first { $0.id == id }?.pid), SIGKILL)
        }
    }

    @Test func aBusyPluginCanBeInterrupted() throws {
        let h = try Harness()
        let (id, a) = try start(h, "cx.ui.run { view = function() return 'UP' end, key = function() while true do end end }")
        try waitRow(h, id, "UP")
        a.type("b"); usleep(200_000)
        a.type("\u{3}"); usleep(200_000); a.type("\u{3}")
        // The shell drops the rest of a line that was interrupted.
        try h.wait("end") { try !rows(h, id).contains("UP") }
        a.type("echo ba''ck\r"); try waitRow(h, id, "back")
    }

    @Test func drawsOnlyWhatChanged() throws {
        let h = try Harness()
        let (id, a) = try start(h, """
        local n = 0
        cx.ui.run { view = function() return cx.ui.column { "steady", "n=" .. n } end, key = function() n = n + 1 end }
        """)
        try waitRow(h, id, "n=0")
        a.type("a")
        let seen = String(decoding: try a.until("1\u{1b}[0m\u{1b}[?2026l"), as: UTF8.self)
        #expect(seen.hasSuffix("\u{1b}[?2026h\u{1b}[2;3H\u{1b}[0m1\u{1b}[0m\u{1b}[?2026l"), "\(seen.debugDescription)")
    }

    @Test func comesBackAfterARestart() throws {
        let h = try Harness()
        try write(h, "t", "cx.ui.resume('again', \"it's\") cx.ui.run { view = function() return 'args: ' .. table.concat(arg, ' ') end }")
        let p = try h.start().pane
        try h.send(p, "cx plugin run t first\r")
        try waitRow(h, p, "args: first")
        usleep(900_000)
        try h.restart()
        let a = try RestoreTests().reattach(h, p)
        try waitRow(h, p, "args: again it's")
        // Left on purpose, it stays away.
        a.type("\u{3}")
        try h.wait("prompt") { try !h.text(p).contains("args: again it's\n") }
        usleep(900_000)
        try h.restart()
        let b = try RestoreTests().reattach(h, p)
        usleep(1_500_000)
        #expect(try !rows(h, p).contains("args: again it's"))
        _ = b
    }

    @Test func areFoundByName() throws {
        let h = try Harness()
        try write(h, "mine", "print('mine', ...)")
        #expect(try h.cx(["plugin", "run", "mine", "--x", "y"]) == ("mine\t--x\ty", 0))
        #expect(try h.cx(["plugin", "list"]).out.contains("mine  /"))
        let none = try h.cx(["plugin", "run", "other"])
        #expect(none.code == 2 && none.out.contains("there is no plugin “other”; there are ") && none.out.contains("mine"), "\(none.out)")
        #expect(try h.cx(["plugin"]).code == 64)
        #expect(try h.cx(["do", "-e", "cx.ui.run { view = function() end }"]).out.contains("cx.ui needs a terminal"))
        #expect(try h.cx(["do", "-e", "cx.ui.run {}"]).out.contains("write it as cx.ui.run"))
    }

    @Test func scriptsOpenThemBesideAPane() throws {
        let h = try Harness(), p = try h.start().pane
        try write(h, "t", "cx.ui.run { view = function() return arg[1] .. ' beside ' .. os.getenv('CX_PLUGIN_PANE') end }")
        let r = try h.cx(["do", "-e", "print((cx.plugin('t', { pane = ..., args = { \"it's\" } })))", p])
        #expect(r.code == 0, "\(r.out)")
        let a = try h.attach(r.out)
        try waitRow(h, r.out, "it's beside \(p)")
        _ = a
    }

    // MARK: Those that come with it

    private func git(_ dir: String, _ args: String...) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["git", "-C", dir, "-c", "user.name=Demo", "-c", "user.email=demo@example.com"] + args
        p.environment = ["PATH": "/usr/bin:/bin", "HOME": dir]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        #expect(p.terminationStatus == 0, "git \(args)")
    }

    @Test func fileBrowser() throws {
        let h = try Harness(), dir = h.dir.path + "/it's"
        try FileManager.default.createDirectory(atPath: dir + "/sub/deep", withIntermediateDirectories: true)
        try "in \u{1b}]0;title\u{7} it\n".write(toFile: dir + "/a file.txt", atomically: true, encoding: .utf8)
        try "x".write(toFile: dir + "/.hidden", atomically: true, encoding: .utf8)
        let shell = try h.start().pane
        let r = try h.cx(["do", "-e", "print((cx.plugin(..., { pane = select(2, ...), cwd = select(3, ...) })))", Self.included + "/files.lua", shell, dir])
        let id = r.out, a = try h.attach(id)
        try h.waitText(id, "a file.txt  1")
        #expect(try !h.text(id).contains(".hidden"))
        #expect(try h.text(id).contains("│deep/"))
        a.type("\u{1b}[B"); try h.waitText(id, "│in ␛]0;title␇ it")
        a.type("t"); try h.waitText(id, "Typed a file.txt")
        try h.wait("path") { try h.text(shell).replacingOccurrences(of: "\n", with: "").contains("'\\''s/a file.txt'") }
        a.type("."); try h.waitText(id, ".hidden")
        a.type("\u{1b}[H\r"); try h.waitText(id, "it's/sub\n")
        a.type("\u{1b}[D"); try h.waitText(id, "sub/")
        a.type("q"); try h.wait("end") { try !h.text(id).contains("│") }
    }

    @Test func gitStatus() throws {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/git") else { return }
        let h = try Harness(), dir = h.dir.path + "/repo"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        func put(_ f: String, _ s: String) throws { try s.write(toFile: dir + "/" + f, atomically: true, encoding: .utf8) }
        try git(dir, "init", "-q")
        try put("one.txt", "old\n"); try put("moved.txt", "a\nb\nc\nd\n")
        try git(dir, "add", "."); try git(dir, "commit", "-qm", "x")
        try put("one.txt", "new\n"); try put("[odd] ü.txt", "fresh\n")
        try git(dir, "mv", "moved.txt", "to here.txt")
        let p = try h.start("cx plugin run \(Self.included)/git.lua \(dir)").pane, a = try h.attach(p, .init(cols: 100, rows: 24))
        try h.waitText(p, "Untracked (1)")
        #expect(try h.text(p).contains(" R moved.txt → to here.txt"))
        a.type("j"); try h.waitText(p, "│+new")
        a.type("\r"); try h.waitText(p, "Staged (2)")
        try h.waitText(p, "│+fresh")
        a.type("s"); try h.waitText(p, "Staged (3)")
        #expect(try !h.text(p).contains("Untracked"))
        a.type("\u{1b}[Hs"); try h.waitText(p, "Untracked")
        // Changed from elsewhere, it is seen without a key.
        try git(dir, "reset", "-q")
        try h.wait("refresh") { try !h.text(p).contains("Staged") }
        a.type("q")
    }
}
