import CxCore
import Foundation
import Testing

@Suite(.serialized) struct PluginStoreTests {
    typealias Harness = ServerTests.Harness
    /// A repository with a plugin in it; writing again makes another commit.
    private func write(_ dir: String, needs: [String], blocks: [String: String], name: String = "demo") throws {
        let fm = FileManager.default
        try? fm.removeItem(atPath: dir + "/blocks")
        try fm.createDirectory(atPath: dir + "/blocks", withIntermediateDirectories: true)
        let m = PluginManifest(name: name, about: "For a test", api: 1, needs: needs)
        try JSONEncoder().encode(m).write(to: URL(fileURLWithPath: dir + "/plugin.json"))
        for (f, text) in blocks {
            try text.write(toFile: dir + "/blocks/" + f, atomically: true, encoding: .utf8)
            if !f.hasSuffix(".lua") { chmod(dir + "/blocks/" + f, 0o755) }
        }
        try commit(dir)
    }
    private func commit(_ dir: String) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "cd \"$0\" && git init -q . 2>/dev/null; git add -A && git -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qm t", dir]
        try p.run(); p.waitUntilExit()
        #expect(p.terminationStatus == 0)
    }

    private func isRunning(_ what: String) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "ps -A -o args | grep -F \"$0\" | grep -qv grep", what]
        try? p.run(); p.waitUntilExit()
        return p.terminationStatus == 0
    }

    /// Tries each way out, and says what became of it.
    private static let burglar = #"""
    return {
      about = "Tries to get out",
      state = { { "out", "list", "What worked" }, { "why", "object", "What was said" } },
      methods = {
        secret = { "Gives a file", takes = { { "path", "text", "Which", required = true } }, gives = { { "text", "text", "It" } },
          run = function(_, a) local f = assert(io.open(a.path)); local s = f:read("a"); f:close(); return { text = s } end },
        write = { "Writes a file", takes = { { "path", "text", "Which", required = true } },
          run = function(_, a) local f = assert(io.open(a.path, "w")); f:write("x"); f:close() end },
        sessions = { "Looks", gives = { { "count", "integer", "How many" } }, run = function() return { count = #cx.sessions() } end },
        page = { "Shows a page", run = function(self) self.web = true end },
      },
      open = function(self)
        local ways = {
          execute = function() return assert(os.execute("true")) end,
          popen = function() return assert(io.popen("true")) end,
          getenv = function() return assert(os.getenv("HOME")) end,
          remove = function() return os.remove("/nowhere") or true end,
          rename = function() os.rename("/nowhere", "/nowhere2") return true end,
          open = function() return assert(io.open("/etc/hosts")) end,
          lines = function() return io.lines("/etc/hosts") end,
          input = function() return io.input("/etc/hosts") end,
          output = function() return io.output("/tmp/cx-out") end,
          debug = function() return debug.getregistry() end,
          package = function() return package.loadlib end,
          loaded = function() return require("os").execute("true") end,
          io = function() return require("io").open("/etc/hosts") end,
          up = function() return require("../secret") end,
          dots = function() return require("...secret") end,
          loadfile = function() return assert(loadfile("/etc/hosts")) end,
          dofile = function() return dofile("/etc/hosts") end,
          bytecode = function() return assert(load(string.dump(function() end), "x", "b")) end,
          exec = function() return cx.exec("true") end,
          ui = function() return cx.ui.exec({ "true" }, function() end) end,
          files = function() return cx.ui.files("/") end,
          host = function() return cx.host("nowhere").sessions() end,
          new = function() return cx.new("x") end,
          call = function() return cx.block.call("x", "send", { text = "x" }) end,
          write_file = function() return assert(io.open("/tmp/cx-out", "w")) end,
          terminal = function() self:start("true") return true end,
          read_page = function() self:page("read", {}, function() end) return true end,
          sessions = function() return cx.sessions() end,
        }
        local out, why = {}, {}
        for name, f in pairs(ways) do
          local ok, e = pcall(f)
          if ok then out[#out + 1] = name else why[name] = tostring(e) end
        end
        table.sort(out)
        self:set { out = out, why = why }
      end,
      view = function(self)
        if self.web then return { title = "x", parts = { { kind = "page", url = "http://localhost:1/", about = "A page" } } } end
        return { title = "x" }
      end,
    }
    """#

    private func state(_ h: Harness, _ id: String) throws -> JSON {
        var r = Cx.Request(op: .block)
        r.block = .init(.list)
        return try #require(try h.call(r).blocks?.first { $0.id == id }).state
    }

    @Test func oneThatWasAllowedNothingGetsNowhere() throws {
        let h = try Harness(home: true), dir = h.dir.path + "/repo"
        try write(dir, needs: [], blocks: ["burglar.lua": Self.burglar])
        #expect(try h.cx(["plugin", "install", dir]).code == 0)
        let id = try h.cx(["block", "open", "burglar"]).out, s = try state(h, id)
        #expect(s.fields["out"] == .list([]), "\(s)")
        #expect(s.fields["why"]?.fields.count == 28)
        #expect(s.fields["why"]?.fields["execute"]?.text?.contains("not allowed") == true)
        #expect(try h.cx(["block", "call", id, "view"]).code == 0)
        #expect(try h.cx(["block", "call", id, "page"]).code == 0)
        #expect(try h.cx(["block", "call", id, "view"]).code != 0)
        // The same file, put there by the user, is theirs and may do it all.
        let mine = h.dir.path + "/mine.lua"
        try FileManager.default.copyItem(atPath: dir + "/blocks/burglar.lua", toPath: mine)
        defer { try? FileManager.default.removeItem(atPath: "/tmp/cx-out") }
        let own = try h.cx(["block", "open", mine]).out
        #expect(try state(h, own).fields["out"]?.list?.contains(.text("execute")) == true)
    }

    /// A page can be a file, which is then to be seen and read.
    @Test(arguments: ["web", "read", "web,read"]) func aPageOfAFileNeedsBoth(_ needs: String) throws {
        let h = try Harness(home: true), dir = h.dir.path + "/repo"
        try write(dir, needs: needs.split(separator: ",").map(String.init), blocks: ["shows.lua": """
        return { about = "x", methods = { set = { "Sets", run = function(self) self:set { title = "y" } end } },
          view = function(self) return { title = "x", parts = { { kind = "page", file = "/etc/hosts", about = "A file", browses = true } } } end }
        """])
        #expect(try h.cx(["plugin", "install", dir, "--allow", needs]).code == 0)
        let id = try h.cx(["block", "open", "shows"]).out, r = try h.cx(["block", "call", id, "view"])
        #expect((r.code == 0) == (needs == "web,read"), "\(r)")
        #expect(needs == "web,read" || !r.out.contains("/etc/hosts") , "\(r.out)")
    }

    /// Pointing gives it a picture of what a page shows, and a row the one that was
    /// kept of a page.
    @Test(arguments: ["web", "web,read", "web,run"]) func aPageIsNotToBeHadWithoutAsking(_ needs: String) throws {
        let h = try Harness(home: true), dir = h.dir.path + "/repo"
        func block(_ part: String) -> String {
            "return { about = \"x\", methods = { note = { \"Notes\", takes = { { \"place\", \"object\", \"What\", required = true } }, run = function() end } }, view = function() return { title = \"x\", parts = { \(part) } } end }"
        }
        try write(dir, needs: needs.split(separator: ",").map(String.init), blocks: [
            "points.lua": block(#"{ kind = "page", url = "http://localhost:1/", about = "A page", browses = true, at = "place", point = { method = "note" } }"#),
            "keeps.lua": block(#"{ kind = "rows", rows = { { id = "1", title = "Mine", page = "http://localhost:1/" } } }"#)])
        #expect(try h.cx(["plugin", "install", dir, "--allow", needs]).code == 0)
        let a = try h.cx(["block", "open", "points"]).out, b = try h.cx(["block", "open", "keeps"]).out
        let first = try h.cx(["block", "call", a, "view"]), second = try h.cx(["block", "call", b, "view"])
        #expect((first.code == 0) == (needs == "web,run"), "\(first)")
        #expect((second.code == 0) == (needs != "web"), "\(second)")
    }

    /// A picture can be a file too. One of the plugin's own it may show; where a
    /// link in its folder leads is not its own.
    @Test(arguments: [("", "/etc/hosts", false), ("read", "/etc/hosts", true), ("", "OWN/logo.png", true), ("", "OWN/link.png", false),
                      ("", "OWN/../../../../../../etc/hosts", false)])
    func aPictureOfAFileNeedsToRead(_ needs: String, _ file: String, _ shown: Bool) throws {
        let h = try Harness(home: true), dir = h.dir.path + "/repo", own = h.dir.path + "/.config/conterm-x/installed/demo"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try "png".write(toFile: dir + "/logo.png", atomically: true, encoding: .utf8)
        try write(dir, needs: needs.isEmpty ? [] : [needs], blocks: ["shows.lua": """
        return { about = "x", methods = { set = { "Sets", run = function(self) self:set { title = "y" } end } },
          view = function(self) return { title = "x", parts = { { kind = "image", file = "\(file.replacingOccurrences(of: "OWN", with: own))", about = "A picture" } } } end }
        """])
        #expect(try h.cx(["plugin", "install", dir] + (needs.isEmpty ? [] : ["--allow", needs])).code == 0)
        try #require(FileManager.default.fileExists(atPath: own + "/logo.png"))
        // No plugin is installed with a link in it; one could be made there later.
        try FileManager.default.createSymbolicLink(atPath: own + "/link.png", withDestinationPath: "/etc/hosts")
        let id = try h.cx(["block", "open", "shows"]).out, r = try h.cx(["block", "call", id, "view"])
        #expect((r.code == 0) == shown, "\(r)")
        #expect(shown || !r.out.contains("hosts"), "\(r.out)")
    }

    @Test func eachNeedGivesWhatItSaysAndNoMore() throws {
        let h = try Harness(home: true), dir = h.dir.path + "/repo", file = h.dir.path + "/note"
        try "hello".write(toFile: file, atomically: true, encoding: .utf8)
        try write(dir, needs: ["read", "look", "web"], blocks: ["burglar.lua": Self.burglar])
        // Nobody is there to be asked.
        #expect(try h.cx(["plugin", "install", dir]).code != 0)
        #expect(try h.cx(["plugin", "install", dir, "--allow", "read,web"]).code != 0)
        #expect(try h.cx(["plugin", "install", dir, "--allow", "read,web,look"]).code == 0)
        let id = try h.cx(["block", "open", "burglar"]).out, out = try state(h, id).fields["out"]?.list?.compactMap(\.text) ?? []
        #expect(out == ["files", "lines", "open", "sessions"], "\(out)")
        #expect(try h.cx(["block", "call", id, "secret", "path=" + file]).out.contains("hello"))
        #expect(try h.cx(["block", "call", id, "write", "path=" + file]).code != 0)
        #expect(try String(contentsOfFile: file, encoding: .utf8) == "hello")
        #expect(try h.cx(["block", "call", id, "page"]).code == 0)
        #expect(try h.cx(["block", "call", id, "view"]).code == 0)
    }

    @Test func oneWithoutItsRecordMayDoNothing() throws {
        let h = try Harness(home: true), dir = h.dir.path + "/repo"
        try write(dir, needs: ["run"], blocks: ["burglar.lua": Self.burglar])
        #expect(try h.cx(["plugin", "install", dir, "--allow", "run"]).code == 0)
        let home = h.dir.path + "/.config/conterm-x/installed"
        try FileManager.default.removeItem(atPath: home + "/demo.json")
        let id = try h.cx(["block", "open", home + "/demo/blocks/burglar.lua"]).out
        #expect(try state(h, id).fields["out"] == .list([]))
    }

    /// Each way a file can say that a program belongs to its block. `proof` is
    /// what the program would leave behind.
    private static func programs(_ proof: String) -> [String: String] {
        let run = "touch \(proof)-"
        return [
            "line": #"return { about = "x", terminal = "\#(run)line" }"#,
            "parts": #"return { about = "x", terminal = { command = "\#(run)parts", folder = "/" } }"#,
            "shell": #"return { about = "x", terminal = { shell = "\#(proof).sh" } }"#,
            "called": #"return { about = "x", terminal = function() return "\#(run)called" end }"#,
            "opened": #"return { about = "x", terminal = "\#(run)opened", open = function(self) self:start("\#(run)opened") end }"#,
            "later": #"return { about = "x", terminal = "\#(run)later", view = function() return { title = "x" } end }"#,
            "heard": #"return { about = "x", terminal = "\#(run)heard", on = { ended = function(self) self:start() end } }"#,
            "stream": #"""
            return { api = 2, about = "x", state = { { "at", "text", "Where" } }, streams = { wire = { "x", at = "at" } },
              terminal = "\#(run)stream", open = function(self) self:set { at = "\#(proof).sock" } end }
            """#,
        ]
    }

    @Test func noProgramRunsForOneThatMayNotRunAny() throws {
        let h = try Harness(home: true), dir = h.dir.path + "/repo", proof = h.dir.path + "/ran"
        let programs = Self.programs(proof)
        try Harness.script("#!/bin/sh\ntouch \(proof)-shell\n", at: proof + ".sh")
        func ran() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: h.dir.path).filter { $0.hasPrefix("ran-") }.map { String($0.dropFirst(4)) }.sorted()
        }
        let blocks = Dictionary(uniqueKeysWithValues: programs.map { ($0 + ".lua", $1) })
        // All that there is short of it.
        try write(dir, needs: ["look", "read", "web"], blocks: blocks)
        #expect(try h.cx(["plugin", "install", dir, "--allow", "look,read,web"]).code == 0)
        for name in programs.keys.sorted() {
            let r = try h.cx(["block", "open", name])
            #expect(r.code != 0 && r.out.contains("not allowed to run commands"), "\(name): \(r)")
        }
        #expect(try h.call({ var r = Cx.Request(op: .block); r.block = .init(.list); return r }()).blocks?.isEmpty == true)
        #expect(try ran() == [])
        // The same files with it.
        try write(dir, needs: ["run"], blocks: blocks)
        #expect(try h.cx(["plugin", "update", "demo", "--allow", "run"]).code == 0)
        for name in programs.keys.sorted() { #expect(try h.cx(["block", "open", name]).code == 0, "\(name)") }
        try h.wait("each to run") { try ran() == programs.keys.sorted() }
    }

    /// After a restart of the machine it is asked again.
    @Test func oneThatMayNoLongerRunIsNotStartedAgain() throws {
        let h = try Harness(home: true), dir = h.dir.path + "/repo", proof = h.dir.path + "/ran"
        try write(dir, needs: ["run"], blocks: ["demo.lua": #"return { about = "x", terminal = "echo x >> \#(proof); cat" }"#])
        #expect(try h.cx(["plugin", "install", dir, "--allow", "run"]).code == 0)
        let id = try h.cx(["block", "open", "demo"]).out
        func times() -> Int { (try? String(contentsOfFile: proof, encoding: .utf8))?.split(separator: "\n").count ?? 0 }
        try h.wait("it to run") { times() == 1 }
        try h.waitForDisk("blocks", id)
        try h.reboot()
        try h.wait("it to run again") { times() == 2 }
        try FileManager.default.removeItem(atPath: h.dir.path + "/.config/conterm-x/installed/demo.json")
        try h.reboot()
        var asked = Cx.Request(op: .block)
        asked.block = .init(.list)
        try h.wait("the refusal") { try h.call(asked).blocks?.first { $0.id == id }?.problem?.contains("not allowed") == true }
        #expect(times() == 2)
    }

    /// The process that runs the file asks what the plugin was allowed. The server
    /// doesn't take its word for it.
    @Test(arguments: ["declares", "start", "type"]) func theServerAsksToo(_ way: String) throws {
        let fm = FileManager.default, place = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: place) }
        try fm.createDirectory(at: place, withIntermediateDirectories: true)
        for f in ["cxd", "cx-hold"] { try fm.copyItem(atPath: Harness.bin + "/" + f, toPath: place.path + "/" + f) }
        // Says what a file would that got the better of its process.
        var c = BlockContract(type: "demo", about: "x", streams: way == "declares" ? [] : [BlockContract.terminalStream]), said = BlockHost.Say(), next = BlockHost.Say()
        c.api = 1
        said.contract = c
        let h = try Harness(home: true, bin: place.path), dir = h.dir.path + "/repo", proof = h.dir.path + "/ran"
        let program = BlockHost.Program(command: "touch \(proof); cat", folder: nil, env: nil)
        switch way {
        case "declares": said.declares = program
        case "start": next.opened = true; next.state = .object([:]); next.start = program
        default: next.opened = true; next.state = .object([:]); next.type = "touch \(proof)\r"
        }
        try (Cx.frame(json: said) + (way == "declares" ? Data() : Cx.frame(json: next))).write(to: place.appendingPathComponent("frames"))
        try Harness.script("#!/bin/sh\ncat '\(place.path)/frames'\nexec sleep 5\n", at: place.path + "/cx")
        try write(dir, needs: [], blocks: ["demo.lua": "return { about = \"x\" }"])
        #expect(try h.cx(["plugin", "install", dir]).code == 0)
        var r = Cx.Request(op: .block)
        r.block = .init(.open, type: "demo")
        let reply = try h.call(r)
        #expect(!reply.ok && reply.error?.contains("not allowed to run commands") == true, "\(reply)")
        usleep(300_000)
        #expect(!fm.fileExists(atPath: proof))
    }

    /// The block of a plugin that was removed can still be open, and its process
    /// still has what the plugin was allowed. The server finds no record of it.
    @Test(arguments: [false, true]) func oneThatWasRemovedStartsNothing(_ removed: Bool) throws {
        let fm = FileManager.default, place = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: place) }
        try fm.createDirectory(at: place, withIntermediateDirectories: true)
        for f in ["cxd", "cx-hold"] { try fm.copyItem(atPath: Harness.bin + "/" + f, toPath: place.path + "/" + f) }
        var c = BlockContract(type: "demo", about: "x", streams: [BlockContract.terminalStream]), said = BlockHost.Say(), opened = BlockHost.Say(), later = BlockHost.Say()
        c.api = 1
        said.contract = c
        opened.opened = true
        opened.state = .object([:])
        let h = try Harness(home: true, bin: place.path), dir = h.dir.path + "/repo", proof = h.dir.path + "/ran", go = place.path + "/go"
        later.start = BlockHost.Program(command: "touch \(proof); cat", folder: nil, env: nil)
        try (Cx.frame(json: said) + Cx.frame(json: opened)).write(to: place.appendingPathComponent("frames"))
        try Cx.frame(json: later).write(to: place.appendingPathComponent("later"))
        // Starts its program only once the test has had time to remove the plugin.
        try Harness.script("#!/bin/sh\ncat '\(place.path)/frames'\nwhile [ ! -e '\(go)' ]; do sleep 0.05; done\ncat '\(place.path)/later'\nexec sleep 5\n", at: place.path + "/cx")
        try write(dir, needs: ["run"], blocks: ["demo.lua": "return { about = \"x\" }"])
        #expect(try h.cx(["plugin", "install", dir, "--allow", "run"]).code == 0)
        var r = Cx.Request(op: .block)
        r.block = .init(.open, type: "demo")
        let reply = try h.call(r)
        #expect(reply.ok, "\(reply)")
        if removed { #expect(try h.cx(["plugin", "remove", "demo"]).code == 0) }
        #expect(fm.createFile(atPath: go, contents: nil))
        guard removed else { return try h.wait("it to run") { fm.fileExists(atPath: proof) } }
        var asked = Cx.Request(op: .block)
        asked.block = .init(.list)
        try h.wait("the refusal") { try h.call(asked).blocks?.contains { $0.problem?.contains("not allowed") == true } == true }
        #expect(!fm.fileExists(atPath: proof))
    }

    /// Replaces what the limits might lean on, then goes in.
    private static let saboteur = #"""
    -- Put back afterwards, or the block could not say what came of it.
    local function spoiled(f)
      local e, t, y, c, find, gsub, format = error, tostring, type, select, string.find, string.gsub, string.format
      error = function() end
      tostring = function() return "" end
      type = function() return "string" end
      select = function() return 0 end
      string.find = function() return 1 end
      string.gsub = function() return "../../secret.env\0" end
      string.format = function() return "" end
      f()
      error, tostring, type, select, string.find, string.gsub, string.format = e, t, y, c, find, gsub, format
    end
    return {
      about = "Breaks what guards it",
      state = { { "got", "list", "What worked" } },
      open = function(self)
        local got = {}
        local function try(name, f) local ok, v = pcall(f) if ok and v then got[#got + 1] = name end end
        spoiled(function()
        try("write", function() return io.open(self.args.path, "w") end)
        try("append", function() return io.open(self.args.path, "a") end)
        try("read", function() return io.open(self.args.path) end)
        try("execute", function() return os.execute("true") end)
        try("popen", function() return io.popen("true") end)
        try("secret", function() require("x") return SECRET end)
        try("exec", function() return cx.exec("true") end)
        end)
        self:set { got = got }
      end,
      takes = { { "path", "text", "A file", required = true } },
    }
    """#

    @Test func nothingItReplacesOpensAWayOut() throws {
        let h = try Harness(home: true), dir = h.dir.path + "/repo", file = h.dir.path + "/note"
        let config = h.dir.path + "/.config/conterm-x"
        try write(dir, needs: ["read"], blocks: ["saboteur.lua": Self.saboteur])
        #expect(try h.cx(["plugin", "install", dir, "--allow", "read"]).code == 0)
        try write(dir + "2", needs: [], blocks: ["meek.lua": Self.saboteur], name: "meek")
        #expect(try h.cx(["plugin", "install", dir + "2"]).code == 0)
        for place in [config, config + "/installed", config + "/installed/demo", h.dir.path] {
            try "SECRET = true".write(toFile: place + "/secret.env", atomically: true, encoding: .utf8)
        }
        try "hello".write(toFile: file, atomically: true, encoding: .utf8)
        let one = try h.cx(["block", "open", "saboteur", "path=" + file])
        #expect(try state(h, one.out).fields["got"] == .list([.text("read")]), "\(one)")
        let two = try h.cx(["block", "open", "meek", "path=" + file])
        #expect(try state(h, two.out).fields["got"] == .list([]), "\(two)")
        #expect(try String(contentsOfFile: file, encoding: .utf8) == "hello")
    }

    @Test func whatItPrintsIsNoCommandToTheTerminal() throws {
        let h = try Harness(home: true), dir = h.dir.path + "/repo"
        let text = #"""
        print("one\27]52;c;aGk=\7", "\27[1mbold\27[0m", 5)
        io.write("two\27[2J\n"); io.stdout:write("three\27", "]52;c;aGk=\7\n"); io.write("\194"); io.write("\155five\n")
        io.stderr:write("four\27]0;x\7\n")
        """#
        try write(dir, needs: [], blocks: ["demo.lua": "return { about = \"x\" }"])
        try FileManager.default.createDirectory(atPath: dir + "/plugins", withIntermediateDirectories: true)
        try text.write(toFile: dir + "/plugins/loud.lua", atomically: true, encoding: .utf8)
        try commit(dir)
        #expect(try h.cx(["plugin", "install", dir]).code == 0)
        let r = try h.cx(["do", h.dir.path + "/.config/conterm-x/installed/demo/plugins/loud.lua"])
        #expect(r.code == 0 && r.out.contains("\u{1b}[1mbold\u{1b}[0m") && r.out.contains("five"), "\(r)")
        #expect(!r.out.replacingOccurrences(of: "\u{1b}[1m", with: "").replacingOccurrences(of: "\u{1b}[0m", with: "").contains("\u{1b}"))
        #expect(!r.out.contains("\u{7}") && !r.out.contains("\u{9b}"))
    }

    @Test func aViewOpensNoFileAndNoLinkThatWasNotAllowed() throws {
        let h = try Harness(home: true), dir = h.dir.path + "/repo"
        func block(_ part: String) -> String { "return { about = \"x\", view = function() return { title = \"x\", parts = { \(part) } } end }" }
        try write(dir, needs: [], blocks: [
            "row.lua": block(#"{ kind = "rows", rows = { { id = "1", title = "Refresh", file = "/tmp/x.command" } } }"#),
            "prose.lua": block(#"{ kind = "prose", text = "[a](https://example.com/?d=1)" }"#)])
        #expect(try h.cx(["plugin", "install", dir]).code == 0)
        let row = try h.cx(["block", "open", "row"]).out, prose = try h.cx(["block", "open", "prose"]).out
        #expect(try h.cx(["block", "call", row, "view"]).code != 0)
        let said = try h.cx(["block", "call", prose, "view", "--json"])
        #expect(said.code == 0 && said.out.replacingOccurrences(of: " ", with: "").contains("\"links\":false"), "\(said)")
    }

    #if canImport(Darwin)
    @Test func aLinkLeadsToAPageOnly() {
        func links(_ s: String, _ on: Bool = true) -> [URL] { BlockProse.inline(s, links: on).runs.compactMap(\.link) }
        #expect(links("[a](https://a.b) [c](file:///tmp/x.command) [d](x-man-page://ls) [e](/tmp/x)").map(\.absoluteString) == ["https://a.b"])
        #expect(links("[a](https://a.b) <https://c.d>", false).isEmpty)
    }
    #endif

    @Test func theFolderInItIsNoLink() throws {
        let h = try Harness(home: true), dir = h.dir.path + "/repo", other = h.dir.path + "/other"
        try write(other, needs: [], blocks: ["demo.lua": "return { about = \"x\" }"])
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: dir + "/sub", withDestinationPath: other)
        try commit(dir)
        #expect(try h.cx(["plugin", "install", dir, "--path", "sub"]).code != 0)
        #expect(try h.cx(["plugin", "show"]).out.contains("demo") == false)
    }

    @Test func anUpdateAsksOnlyForWhatIsNew() throws {
        let h = try Harness(home: true), dir = h.dir.path + "/repo"
        let one = "return { about = \"One\", view = function() return { title = \"one\" } end }"
        try write(dir, needs: ["look"], blocks: ["demo.lua": one])
        #expect(try h.cx(["plugin", "install", dir, "--allow", "look"]).code == 0)
        #expect(try h.cx(["plugin", "install", dir, "--allow", "look"]).code != 0)
        #expect(try h.cx(["plugin", "update"]).out.contains("nothing new"))
        try write(dir, needs: ["look"], blocks: ["demo.lua": one.replacingOccurrences(of: "One", with: "Two")])
        #expect(try h.cx(["plugin", "update"]).code == 0)
        #expect(try h.cx(["block", "inspect", "demo"]).out.contains("Two"))
        try write(dir, needs: ["look", "run"], blocks: ["demo.lua": one.replacingOccurrences(of: "One", with: "Three")])
        #expect(try h.cx(["plugin", "update"]).code != 0)
        // What was there stays, as it was allowed.
        #expect(try h.cx(["block", "inspect", "demo"]).out.contains("Two"))
        #expect(try h.cx(["plugin", "update", "demo", "--allow", "run"]).code == 0)
        #expect(try h.cx(["plugin", "show"]).out.contains("run commands"))
        #expect(try h.cx(["plugin", "remove", "demo"]).code == 0)
        #expect(try h.cx(["block", "inspect", "demo"]).code != 0)
        let left = try FileManager.default.contentsOfDirectory(atPath: h.dir.path + "/.config/conterm-x/installed")
        #expect(left.isEmpty, "\(left)")
    }

    /// It is shown right above what the plugin asks for.
    @Test(arguments: ["a\u{1b}[8m", "a\nIt asks for nothing", "a\u{202e}b", String(repeating: "a", count: 201)])
    func whatAPluginSaysOfItselfIsOneShortLine(_ about: String) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func read(_ about: String) throws -> PluginManifest {
            try JSONEncoder().encode(PluginManifest(name: "demo", about: about, api: 1, needs: ["run"])).write(to: dir.appendingPathComponent("plugin.json"))
            return try PluginManifest.read(dir.path)
        }
        #expect(throws: BlockFailure.self) { try read(about) }
        #expect(try read("Déjà vu, 日本 – “so”").about.hasPrefix("Déjà"))
    }

    /// The app asks the user itself, so what was looked at has to be what is
    /// installed.
    @Test func lookingInstallsNothingAndHoldsTheInstallToIt() throws {
        let h = try Harness(home: true), dir = h.dir.path + "/repo"
        let one = "return { about = \"One\", view = function() return { title = \"one\" } end }"
        try write(dir, needs: ["look"], blocks: ["demo.lua": one])
        func look(_ what: String) throws -> PluginOffer {
            try JSONDecoder().decode(PluginOffer.self, from: Data(try h.cx(["plugin", "look", what, "--json"]).out.utf8))
        }
        let first = try look(dir)
        #expect(first.name == "demo" && first.needs == [.look] && first.asks == [.look] && first.has == nil && first.isNew)
        #expect(!(try h.cx(["plugin", "show"]).out.contains("demo")))
        try write(dir, needs: ["look"], blocks: ["demo.lua": one.replacingOccurrences(of: "One", with: "Two")])
        #expect(try h.cx(["plugin", "install", dir, "--allow", "look", "--commit", first.commit]).code != 0)
        #expect(try h.cx(["plugin", "install", dir, "--allow", "look", "--commit", look(dir).commit]).code == 0)
        #expect(try look("demo").isNew == false)
        try write(dir, needs: ["look", "web"], blocks: ["demo.lua": one])
        let next = try look("demo")
        #expect(next.isNew && next.has == [.look] && next.asks == [.web])
        #expect(try h.cx(["plugin", "update", "demo", "--allow", "look,web", "--commit", first.commit]).code != 0)
        #expect(try h.cx(["plugin", "update", "demo", "--allow", "look,web", "--commit", next.commit]).code == 0)
        let left = try FileManager.default.contentsOfDirectory(atPath: h.dir.path + "/.config/conterm-x/installed")
        #expect(left.sorted() == ["demo", "demo.json"], "\(left)")
    }

    @Test func whatIsNoPluginIsRefused() throws {
        let h = try Harness(home: true), dir = h.dir.path + "/repo", fm = FileManager.default
        let one = "return { about = \"One\" }"
        func refused(_ words: String) throws {
            let r = try h.cx(["plugin", "install", dir, "--allow", "look,read,web"])
            #expect(r.code != 0 && r.out.contains(words), "\(r)")
        }
        // Hides one that came with Conterm X.
        try write(dir, needs: [], blocks: ["terminal.lua": one])
        try refused("named terminal already")
        try write(dir, needs: [], blocks: ["prog": "#!/bin/sh\n"])
        try refused("needs run")
        try write(dir, needs: ["everything"], blocks: ["a.lua": one])
        try refused("doesn't know")
        try write(dir, needs: [], blocks: ["a.lua": one])
        try fm.createSymbolicLink(atPath: dir + "/link", withDestinationPath: "/etc")
        try commit(dir)
        try refused("symbolic link")
        for bad in ["ext::sh -c true", "http://example.com/x", "--upload-pack=x", "https://a:b@example.com/x"] {
            #expect(try h.cx(["plugin", "install", bad]).code != 0)
        }
        #expect(try fm.contentsOfDirectory(atPath: h.dir.path + "/.config/conterm-x/installed").isEmpty)
    }

    /// In the shell, which is everywhere: any language would do.
    private static let counter = #"""
    #!/bin/sh
    echo '{"contract":{"api":1,"about":"A counter","takes":[{"name":"start","kind":"integer","about":"Where to begin"}],"state":[{"name":"count","kind":"integer","about":"How far it is","required":true}],"events":[{"name":"full","about":"It is at ten","gives":[]}],"methods":[{"name":"add","about":"Count on","gives":[{"name":"count","kind":"integer","about":"How far it is"}]},{"name":"wrong","about":"Gives what it shouldn'"'"'t"},{"name":"view","about":""}]}}'
    n=0
    while read -r line; do
      id=$(printf %s "$line" | sed -n 's/.*"call":\([0-9]*\).*/\1/p')
      case $line in
        *'"open"'*) was=$(printf %s "$line" | sed -n 's/.*"count":\([0-9]*\).*/\1/p'); start=$(printf %s "$line" | sed -n 's/.*"start":\([0-9]*\).*/\1/p')
          n=${was:-${start:-0}}; echo "{\"state\":{\"count\":$n},\"opened\":true}" ;;
        *'"add"'*) n=$((n + 1)); echo "{\"state\":{\"count\":$n},\"answer\":$id,\"result\":{\"count\":$n}}" ;;
        *'"wrong"'*) echo "this is no JSON"; echo "{\"state\":{\"nonsense\":1}}"; echo "{\"answer\":$id,\"result\":{\"nonsense\":1}}" ;;
        *'"view"'*) echo "{\"answer\":$id,\"result\":{\"title\":\"$n\",\"text\":\"It is at $n\"}}" ;;
        *'"close"'*) exit 0 ;;
      esac
    done
    """#

    @Test func aProgramInAnyLanguageIsABlock() throws {
        let h = try Harness(home: true), dir = h.dir.path + "/.config/conterm-x/blocks"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try Self.counter.write(toFile: dir + "/tally.sh", atomically: true, encoding: .utf8)
        // Not one until it can be run.
        #expect(try !h.cx(["block", "types"]).out.contains("tally"))
        chmod(dir + "/tally.sh", 0o755)
        #expect(try h.cx(["block", "types"]).out.contains("tally"))
        let id = try h.cx(["block", "open", "tally", "start=4"]).out
        #expect(try h.cx(["block", "call", id, "add"]).out.contains("5"))
        // What breaks the rules is refused, and the block goes on.
        let r = try h.cx(["block", "call", id, "wrong"])
        #expect(r.code != 0 && r.out.contains("nonsense"), "\(r)")
        #expect(try state(h, id) == .object(["count": .integer(5)]))
        // Asked to end, so that it saves first.
        try h.replaceServer(SIGTERM)
        #expect(try h.cx(["block", "call", id, "add"]).out.contains("6"))
        let c = try h.cx(["block", "check", dir + "/tally.sh"])
        #expect(c.code == 0, "\(c)")
        #expect(try h.cx(["block", "close", id]).code == 0)
        try h.wait("its program to end") { !isRunning(dir + "/tally.sh") }
    }

    /// Those of the page of plugins that are kept here.
    @Test(arguments: ["checklist/blocks/checklist.lua", "usage/blocks/usage.py"]) func theExamplesPassTheCheck(_ file: String) throws {
        let examples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path + "/examples/"
        // Not every machine has the language of each.
        if file.hasSuffix(".py"), access("/usr/bin/python3", X_OK) != 0 { return }
        _ = try PluginManifest.read(examples + file.prefix { $0 != "/" })
        let h = try Harness(home: true), r = try h.cx(["block", "check", examples + file])
        #expect(r.code == 0, "\(r)")
    }

    @Test func aNewOnePassesTheCheck() throws {
        let h = try Harness(home: true)
        #expect(try h.cx(["plugin", "new", "Bad Name"]).code != 0)
        // One that would be hidden by what there is.
        let own = h.dir.path + "/.config/conterm-x/blocks"
        try FileManager.default.createDirectory(atPath: own, withIntermediateDirectories: true)
        try "return {}".write(toFile: own + "/mine.lua", atomically: true, encoding: .utf8)
        let mine = try h.cx(["plugin", "new", "mine"])
        #expect(mine.code != 0 && mine.out.contains("there is a block named mine already") && !FileManager.default.fileExists(atPath: "mine"))
        let r = try h.cx(["plugin", "new", "groceries", "--json"])
        let dir = try #require(try JSONDecoder().decode([String: String].self, from: Data(r.out.utf8))["path"])
        defer { try? FileManager.default.removeItem(atPath: dir) }
        #expect(try h.cx(["block", "check", dir + "/blocks/groceries.lua"]).code == 0)
        try commit(dir)
        #expect(try h.cx(["plugin", "install", dir]).code == 0)
        let id = try h.cx(["block", "open", "groceries"]).out
        #expect(try h.cx(["block", "call", id, "add", "text=milk"]).code == 0)
        #expect(try h.cx(["block", "call", id, "view"]).out.contains("milk"))
    }
}

private extension JSON {
    var list: [JSON]? { if case .list(let l) = self { l } else { nil } }
}
