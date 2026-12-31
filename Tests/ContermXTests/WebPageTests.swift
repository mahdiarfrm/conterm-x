import AppKit
import CxCore
import CxSys
import Foundation
import Testing
import WebKit
@testable import ContermX

/// A real page, without a window, as an agent uses it.
@MainActor @Suite(.serialized) struct WebPageTests {
    @MainActor final class Site {
        let page = WebPage(block: UUID(), host: nil)
        nonisolated let dir = FileManager.default.temporaryDirectory.appendingPathComponent("page-\(UUID().uuidString)").resolvingSymlinksInPath()
        private var version = 0
        init() throws { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        deinit { try? FileManager.default.removeItem(at: dir) }
        func write(_ name: String, _ text: String) throws { try text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        func show(_ name: String) {
            var p = BlockView.Part(.page)
            version += 1
            p.file = dir.appendingPathComponent(name).path; p.version = "\(version)"; p.browses = true
            page.show(p)
        }
        func ask(_ what: String, _ args: [String: JSON] = [:]) async throws -> String {
            try await page.perform(what, .object(args.merging(["version": .text("\(version)")]) { a, _ in a }))["text"]?.text ?? ""
        }
        func act(_ steps: [String: JSON]...) async throws -> String { try await ask("act", ["steps": .list(steps.map { .object($0) })]) }
    }
    private func site(_ html: String) throws -> Site { try Self.site(html) }
    static func site(_ html: String) throws -> Site {
        let s = try Site()
        try s.write("a.html", "<!doctype html><meta charset=utf-8><title>Test</title><body>" + html)
        s.show("a.html")
        return s
    }
    private func refusal(_ body: () async throws -> String) async -> String { await Self.refusal(body) }
    static func refusal(_ body: () async throws -> String) async -> String {
        do { return "gave: " + (try await body()) } catch { return "\(error)" }
    }

    @Test func aPageIsReadAsItLooks() async throws {
        let s = try site("""
        <h1>Sign in</h1><p>Read the <a href="terms.html">terms</a> first.</p>
        <label for=m>Email</label><input id=m type=email required value="a@b.c">
        <label><input type=checkbox checked> Remember me</label>
        <input type=password placeholder=Password value=secret>
        <select aria-label=Country><option>Norway<option selected>Sweden</select>
        <button disabled>Continue</button><p hidden>Never</p><p style="display:none">Nor this</p><script>var x = "code"</script>
        <ul><li>One<li>Two</ul><table><tr><th>Name<th>Size<tr><td>a.txt<td>12</table><img alt="A cat" src=x.png>
        """)
        let text = try await s.ask("read")
        #expect(text == """
        Test — \(s.dir.path)/a.html
        # Sign in
        Read the [e1 link "terms" → \(s.dir.path)/terms.html] first.
        [e2 field "Email" = "a@b.c" (email, required)] [e3 checkbox "Remember me" (checked)] [e4 field "Password" = "•••" (password)] [e5 list "Country" = "Sweden" (of Norway | Sweden)] [e6 button "Continue" (disabled)]
        - One
        - Two
        Name | Size
        a.txt | 12
        [image "A cat"]
        """, "\(text)")
        #expect(try await s.ask("read", ["part": .text("ul")]).hasPrefix("- One"))
    }

    @Test func whatIsDoneTellsWhatChanged() async throws {
        let s = try site("""
        <input id=n placeholder=Name><button onclick="document.querySelector('#out').textContent = 'Hello ' + n.value; console.error('oh no')">Greet</button><p id=out></p>
        \((0..<30).map { "<p>Line \($0)</p>" }.joined())
        """)
        _ = try await s.ask("read")
        let said = try await s.act(["do": .text("fill"), "part": .text("Name"), "text": .text("Ada")], ["do": .text("click"), "part": .text("greet")])
        #expect(said.contains("+ Hello Ada") && said.contains("! error: oh no") && !said.contains("Line 7"), "\(said)")
        #expect(try await s.ask("log", ["errors": .flag(true)]) == "error: oh no")
        // A number is never another part's.
        #expect(await refusal { try await s.act(["do": .text("click"), "part": .text("e99")]) }.contains("not on the page any more"))
        #expect(await refusal { try await s.act(["do": .text("click"), "part": .text("Nowhere")]) }.contains("there is no “Nowhere”"))
    }

    @Test func itHearsWhatFrameworksListenTo() async throws {
        let s = try site("""
        <form onsubmit="event.preventDefault(); log.textContent += 'sent '"><input id=a><button>Send</button></form>
        <textarea id=t></textarea><div contenteditable id=c aria-label=Note></div><div id=menu style="cursor:pointer">Open menu</div><p id=log></p>
        <script>
        for (const t of ['pointerdown', 'mousedown', 'mouseup', 'click']) menu.addEventListener(t, () => log.textContent += t + ' ');
        a.addEventListener('input', () => log.textContent += 'input ');
        // As React does it, to know what it has set itself.
        const own = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value');
        Object.defineProperty(a, 'value', { get() { return own.get.call(this) }, set(v) { log.textContent += 'fooled '; own.set.call(this, v) }, configurable: true });
        </script>
        """)
        _ = try await s.act(["do": .text("click"), "part": .text("Open menu")])
        _ = try await s.act(["do": .text("fill"), "part": .text("#a"), "text": .text("x"), "enter": .flag(true)])
        _ = try await s.act(["do": .text("fill"), "part": .text("Note"), "text": .text("written")])
        _ = try await s.act(["do": .text("fill"), "part": .text("#t"), "text": .text("one")], ["do": .text("press"), "key": .text("enter")], ["do": .text("press"), "key": .text("Z")])
        let r = try await s.page.perform("run", .object(["code": .text("return [log.textContent.trim(), c.textContent, t.value]")]))["result"]
        #expect(r == .list([.text("pointerdown mousedown mouseup click input sent"), .text("written"), .text("one\nZ")]), "\(String(describing: r))")
    }

    @Test func whatIsCoveredIsNotClicked() async throws {
        let s = try site("<button>Under</button><div id=lid style=\"position:fixed;inset:0;background:#fff8\"></div>")
        #expect(await refusal { try await s.act(["do": .text("click"), "part": .text("Under")]) }.contains("is covered by"))
        let two = try site("<button>Save</button><button>Save</button>")
        #expect(await refusal { try await two.act(["do": .text("click"), "part": .text("Save")]) }.contains("is 2 things: [e1 button \"Save\"] [e2 button \"Save\"]"))
    }

    @Test func aDialogWaitsForAnAnswer() async throws {
        let s = try site("<button onclick=\"this.textContent = confirm('Delete it?') ? 'Gone' : 'Kept'\">Delete</button>")
        let said = try await s.act(["do": .text("click"), "part": .text("Delete")])
        #expect(said.contains("The page asks “Delete it?”"), "\(said)")
        #expect(await refusal { try await s.act(["do": .text("scroll")]) }.contains("Delete it?"))
        #expect(try await s.act(["do": .text("answer"), "yes": .flag(true)]).contains("[e1 button \"Gone\""))
    }

    @Test func numbersGoOnFromPageToPage() async throws {
        let s = try site("<a href=b.html>Next</a>")
        try s.write("b.html", "<title>B</title><button>Other</button>")
        _ = try await s.ask("read")
        let said = try await s.act(["do": .text("click"), "part": .text("e1")])
        #expect(said.contains("Now at B — \(s.dir.path)/b.html") && said.contains("[e2 button \"Other\"]"), "\(said)")
        #expect(await refusal { try await s.act(["do": .text("click"), "part": .text("e1")]) }.contains("not on the page any more"))
        #expect(try await s.act(["do": .text("back")]).contains("link \"Next\""))
        #expect(await refusal { try await s.act(["do": .text("back")]) }.contains("no page before"))
        // One that takes a while to answer is waited for, and a way within the page isn't.
        try s.write("c.html", "<a href=b.html>On</a><a href='#end'>Down</a><p id=end>End</p><script>for (let i = 0; i < 2e4; i++) document.body.append(i)</script>")
        s.show("c.html")
        let began = Date()
        #expect(try await s.act(["do": .text("click"), "part": .text("Down")]).contains("c.html#end"))
        #expect(Date().timeIntervalSince(began) < 5)
        #expect(try await s.act(["do": .text("click"), "part": .text("On")]).contains("Now at B"))
    }

    @Test func aDocumentReadsNothingBesideIt() async throws {
        let s = try Site()
        try s.write("secret.txt", "secret")
        try s.write("a.css", "body { color: rgb(1, 2, 3) }")
        try s.write("a.html", """
        <!doctype html><link rel=stylesheet href=a.css><p id=o>wait</p><iframe src=secret.txt></iframe><script>
        (async () => { let r = []; try { r.push(await (await fetch('secret.txt')).text()) } catch { r.push('refused') }
        await new Promise(d => setTimeout(d, 300)); try { r.push(frames[0].document.body.textContent) } catch { r.push('refused') }
        r.push(getComputedStyle(document.body).color); o.textContent = 'done ' + r.join(' ') })()</script>
        """)
        s.show("a.html")
        let text = try await s.ask("wait", ["text": .text("done"), "timeout": .integer(8)])
        #expect(text.contains("done refused refused rgb(1, 2, 3)"), "\(text)")
    }

    @Test func aPageOfTheWebOpensNoFile() async throws {
        let s = try site("<p>First</p>")
        try s.write("secret.html", "<p>secret")
        _ = try await s.ask("read")
        let to = try #require(PageDocument.url(s.dir.path + "/secret.html")).absoluteString
        for how in ["location.href = '\(to)'", "window.open('\(to)')", "document.querySelector('a').click()", "document.querySelector('form').submit()"] {
            s.page.view.loadHTMLString("<a href='\(to)'>Go</a><form action='\(to)'></form><p>Of the web</p>", baseURL: URL(string: "http://example.invalid/"))
            _ = try await s.ask("wait", ["text": .text("Of the web"), "timeout": .integer(8)])
            _ = try? await s.page.perform("run", .object(["code": .text(how)]))
            try await Task.sleep(for: .seconds(0.4))
            let text = try await s.ask("read")
            #expect(text.contains("Of the web") && !text.contains("secret\n") && !text.hasSuffix("secret"), "\(how): \(text)")
        }
    }

    @Test func documentsLeadToDocuments() async throws {
        let s = try Site()
        try s.write("a.md", "# First\n\n[on](b.html)")
        try s.write("b.html", "<p>Second</p><a href='c.md'>further</a>")
        try s.write("c.md", "# Third\n\n[again](a.md)")
        s.show("a.md")
        #expect(try await s.act(["do": .text("click"), "part": .text("on")]).contains("Second"))
        #expect(try await s.act(["do": .text("click"), "part": .text("further")]).contains("Third"))
        #expect(try await s.act(["do": .text("click"), "part": .text("again")]).contains("First"))
        #expect(try await s.act(["do": .text("back")]).contains("Third"))
        // The same with a page of the web before it.
        s.page.view.loadHTMLString("<p>Of the web</p>", baseURL: URL(string: "http://example.invalid/"))
        _ = try await s.ask("wait", ["text": .text("Of the web"), "timeout": .integer(8)])
        s.show("a.md")
        #expect(try await s.act(["do": .text("click"), "part": .text("on")]).contains("Second"))
    }

    @Test func aPageInADocumentOpensNoFile() async throws {
        let s = try Site()
        try s.write("secret.html", "<p>secret")
        let to = try #require(PageDocument.url(s.dir.path + "/secret.html")).absoluteString
        try s.write("a.html", "<p>First</p><iframe srcdoc=\"<script>top.location.href = '\(to)'; open('\(to)')</script>\"></iframe>")
        s.show("a.html")
        _ = try await s.ask("read")
        try await Task.sleep(for: .seconds(0.5))
        #expect(try await s.ask("read").contains("First"))
    }

    /// WebKit takes what the app runs for a click of the user's.
    @Test func whatIsDoneForSomebodyLeavesTheClipboardAlone() async throws {
        let mark = "mark-\(UUID().uuidString)"
        let s = try site("<script>function copy() { const t = document.createElement('textarea'); t.value = '\(mark)'; document.body.append(t); t.select(); return document.execCommand('copy') }</script><p id=o></p><button onclick=\"o.textContent = 'said ' + copy()\">Copy</button>")
        _ = try await s.ask("read")
        #expect(try await s.act(["do": .text("click"), "part": .text("Copy")]).contains("said false"))
        #expect(try await s.page.perform("run", .object(["code": .text("return copy()")]))["result"]?.flag == false)
        #expect(NSPasteboard.general.string(forType: .string) != mark)
    }

    @Test func itIsAskedForTheCameraAndSaysNo() async throws {
        // A name that is slightly wrong is never called, and WebKit asks the user.
        #expect(WebPage(block: UUID(), host: nil).responds(to: NSSelectorFromString("webView:requestMediaCapturePermissionForOrigin:initiatedByFrame:type:decisionHandler:")))
    }

    /// As the apps of today do, which are one page.
    @Test func backGoesBackOnePlaceInAnApp() async throws {
        let door = Door("<!doctype html><button onclick=\"history.pushState(null, '', '/' + (n.textContent = +n.textContent + 1))\">Next</button><p id=n>0</p>")
        let s = try site("<p>Before</p>")
        _ = try await s.ask("read")
        var p = BlockView.Part(.page)
        p.url = "http://localhost:\(door.port)/"; p.version = "web"; p.browses = true
        s.page.show(p)
        func act(_ steps: [String]) async throws { _ = try await s.page.perform("act", .object(["steps": .list(steps.map { .object(["do": .text($0), "part": .text("Next")]) })])) }
        try await act(["click", "click", "click"])
        #expect(s.page.address.hasSuffix("/3"))
        try await act(["back"])
        #expect(s.page.address.hasSuffix("/2"), "\(s.page.address)")
        try await act(["back", "back", "forward"])
        #expect(s.page.address.hasSuffix("/1"), "\(s.page.address)")
        // The same for who looks, once somebody has used it for them.
        s.page.back()
        for _ in 0..<40 where !s.page.address.hasSuffix("\(door.port)/") { try await Task.sleep(for: .seconds(0.05)) }
        #expect(s.page.address.hasSuffix("\(door.port)/"), "\(s.page.address)")
    }

    @Test func aFileThatNeverEndsIsNotRead() async throws {
        let s = try Site(), link = s.dir.appendingPathComponent("x.png")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "/dev/zero")
        var part = BlockView.Part(.image)
        for file in [link.path, "/dev/zero", s.dir.path] {
            part.file = file
            #expect(await refusal { try await "\(FarFiles.picture(part, on: nil).count)" }.contains("not a file"), "\(file)")
        }
        try s.write("real", "hello")
        try FileManager.default.createSymbolicLink(atPath: s.dir.path + "/to", withDestinationPath: "real")
        part.file = s.dir.path + "/to"
        #expect(try await FarFiles.picture(part, on: nil) == Data("hello".utf8))
    }

    @Test func aDocumentHasNoPageOfTheWebInIt() async throws {
        let door = Door(), s = try Site()
        let own = try #require(Host.current().addresses.first { $0.contains(".") && !$0.hasPrefix("127.") } ?? Host.current().names.first { $0.hasSuffix(".local") })
        try s.write("a.html", "<p>x</p><iframe src='http://\(own):\(door.port)/web'></iframe><iframe src='http://localhost:\(door.port)/own'></iframe>")
        s.show("a.html")
        _ = try await s.ask("read")
        for _ in 0..<40 where door.came.isEmpty { try await Task.sleep(for: .seconds(0.05)) }
        #expect(door.came == ["GET /own HTTP/1.1"], "\(door.came)")
    }

    /// Counts who comes to a port of this Mac.
    final class Door: @unchecked Sendable {
        let fd: Int32, port: UInt16
        private let lock = NSLock()
        private var all: [String] = []
        var came: [String] { lock.withLock { all } }
        init(_ body: String = "hi") {
            fd = cx_tcp_listen("0.0.0.0", 0); port = cx_tcp_port(fd)
            Thread.detachNewThread { [fd, weak self] in
                while case let c = accept(fd, nil, nil), c >= 0 {
                    var b = [UInt8](repeating: 0, count: 2048)
                    let k = Foundation.read(c, &b, 2048)
                    let line = String(decoding: b.prefix(max(k, 0)), as: UTF8.self).split(separator: "\r\n").first.map(String.init) ?? ""
                    self?.lock.withLock { self?.all.append(line) }
                    _ = CxSocket.writeAll(c, Data("HTTP/1.1 200 OK\r\nAccess-Control-Allow-Origin: *\r\nContent-Type: text/html\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)".utf8))
                    close(c)
                }
            }
        }
        deinit { close(fd) }
    }

    /// What WebKit looks for on this Mac whatever proxy it has.
    @Test func aPageOfAnotherMachineReachesNothingHere() async throws {
        let shut = Door(), open = Door()
        let own = Host.current().addresses.first { $0.contains(".") && !$0.hasPrefix("127.") } ?? "127.0.0.1"
        let store = try #require(WKContentRuleListStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("rules-\(UUID().uuidString)")))
        let s = try Site()
        s.page.view.configuration.userContentController.add(try #require(try await store.compileContentRuleList(forIdentifier: "a", encodedContentRuleList: FarWay.rules(open: [Int(open.port)]))))
        let names = ["localhost", "LOCALHOST", "localhost.", "me@localhost", "127.0.0.1", "127.1", "2130706433", "0x7f.0.0.1", "017700000001", "0", "[::1]", "[::ffff:127.0.0.1]", "[::ffff:7f00:1]", own]
        let tags = names.enumerated().map { i, n in let u = "http://\(n):\(shut.port)"; return "<img src='\(u)/img\(i)'><iframe src='\(u)/frame\(i)'></iframe><script src='\(u)/js\(i)'></script><link rel=stylesheet href='\(u)/css\(i)'>" }.joined()
        try s.write("a.html", """
        <!doctype html><p id=o>wait</p>\(tags)<script>
        (async () => { const r = [];
        for (const n of \(String(decoding: try JSONEncoder().encode(names.filter { !$0.contains("@") }), as: UTF8.self))) {
          try { await fetch('http://' + n + ':\(shut.port)/fetch'); r.push(n) } catch { }
          navigator.sendBeacon?.('http://' + n + ':\(shut.port)/beacon');
          await new Promise(d => { try { const w = new WebSocket('ws://' + n + ':\(shut.port)/ws'); w.onerror = w.onclose = w.onopen = d } catch { d() } });
        }
        const near = 'http://127.0.0.1:\(shut.port)/', v = document.createElement('video');
        v.muted = true; v.src = near + 'video.mp4'; document.body.append(v); v.play().catch(() => 0);
        const w = new Worker(URL.createObjectURL(new Blob(["fetch('" + near + "worker').catch(() => 0).then(() => postMessage(1))"])));
        await new Promise(d => { w.onmessage = w.onerror = d });
        try { r.push('open ' + await (await fetch('http://localhost:\(open.port)/x')).text()) } catch (e) { r.push('' + e) }
        o.textContent = 'done ' + r.join(' ') })()</script>
        """)
        s.show("a.html")
        _ = try await s.ask("wait", ["text": .text("done"), "timeout": .integer(20)])
        let text = try await s.ask("read")
        #expect(text.contains("done open hi"), "\(text.suffix(300))")
        #expect(shut.came == [] && open.came == ["GET /x HTTP/1.1"], "\(shut.came)")
        // By its own way the page goes to neither.
        _ = try? await s.page.perform("run", .object(["code": .text("location.href = 'http://127.0.0.1:\(shut.port)/main'")]))
        try await Task.sleep(for: .seconds(0.5))
        #expect(shut.came == [])
    }

    @Test func itIsKnownWhatWouldBeLookedForHere() throws {
        for (s, isNear) in ["http://localhost/": true, "http://localhost.:80/": true, "https://127.0.0.1:1/": true, "http://192.168.1.1/": true, "http://[::1]:3/": true,
                            "http://a.localhost/": false, "http://example.com/": false, "http://1.example.com/": false, "http://localhost.example.com/": false] {
            #expect(try FarWay.isNear(#require(URL(string: s))) == isNear, "\(s)")
        }
    }

    @Test func aPageSaysNothingToATerminal() async throws {
        let s = try site("<p id=o></p><script>document.title = 'T\\u001b]0;x\\u0007'; o.textContent = 'a\\u001b]52;c;eA==\\u0007b\\u202ec'; console.error('e\\u001b[2J')</script>")
        let all = try await s.ask("read") + s.ask("log")
        #expect(all.contains("a]52;c;eA==bc") && all.contains("error: e[2J") && !all.unicodeScalars.contains { $0.properties.generalCategory == .control && $0 != "\n" }, "\(all.debugDescription)")
    }

    @Test func theAddressIsThatOfWhatIsSeen() async throws {
        let s = try site("<p>First</p>")
        _ = try await s.ask("read")
        // Nobody answers there, so the page stays while it is waited for.
        let quiet = cx_tcp_listen("127.0.0.1", 0)
        defer { close(quiet) }
        for how in ["location.href = 'http://localhost:\(cx_tcp_port(quiet))/bank'", "window.open('http://localhost:\(cx_tcp_port(quiet))/bank')"] {
            s.page.view.evaluateJavaScript(how) { _, _ in }
            try await Task.sleep(for: .seconds(0.4))
            #expect(s.page.address.hasSuffix("/a.html"), "\(how)")
        }
        s.page.stop()
    }

    @Test func aPageThatNeverStopsAskingIsAnswered() async throws {
        let s = try site("<p id=o>wait</p><button onclick=\"let n = 0; while (!confirm('Stay?') && n < 60) n++; o.textContent = 'over ' + n\">Go</button>")
        _ = try await s.ask("read")
        let click = Task { try? await s.act(["do": .text("click"), "part": .text("Go")]) }
        var asked = 0, text = ""
        for _ in 0..<1000 where !text.contains("over") {
            if s.page.question != nil { asked += 1; s.page.answer(false) } else if asked >= 30 { text = (try? await s.ask("read")) ?? "" }
            try await Task.sleep(for: .seconds(0.01))
        }
        _ = await click.value
        #expect(text.contains("over 60") && asked == 30, "\(asked) \(text)")
    }

    @Test func whatIsLoadedDownIsMarked() async throws {
        let s = try site("<a download='report.command' href='data:text/plain,hello'>Get</a><input type=file aria-label=Upload>")
        s.page.downloads = s.dir
        var said: [String] = []
        s.page.onSay = { what, _ in said.append(what) }
        #expect(try await s.act(["do": .text("click"), "part": .text("Get")]).contains("Save “report.command” in Downloads?"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: s.dir.path) == ["a.html"])
        // Only who sits here can agree.
        #expect(await refusal { try await s.act(["do": .text("answer"), "yes": .flag(true)]) }.contains("only the user can agree"))
        #expect(s.page.question?.kind == .saves)
        s.page.answer(true)
        for _ in 0..<60 where said.isEmpty { try await Task.sleep(for: .seconds(0.05)) }
        let file = s.dir.appendingPathComponent("report.command")
        #expect(said == ["Saved report.command in Downloads"] && (try? String(contentsOf: file, encoding: .utf8)) == "hello", "\(said)")
        #expect(try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil)
    }

    @Test func markdownIsAPageWithoutScripts() async throws {
        let s = try Site()
        try s.write("plan.md", """
        ---
        owner: x
        ---
        # The *plan*

        1. First
        2. Second
           - inner

        - [x] done
        - [ ] open

        | A | B |
        |---|--:|
        | 1 | `2` |

        See [the end](#the-end) & <b>more</b>.

        ```swift
        let a = "<b>"
        ```

        ## The end
        <script>document.title = 'run'</script>
        """)
        s.show("plan.md")
        let text = try await s.ask("read")
        #expect(text == """
        plan — \(s.dir.path)/plan.md
            owner: x
        # The plan
        1. First
        2. Second
        - inner
        - ☑ done
        - ☐ open
        A | B
        1 | 2
        See [e1 link "the end" → \(s.dir.path)/plan.md#the-end] & more.
            let a = "<b>"
        ## The end
        """, "\(text)")
    }

    @Test func aPictureIsOfWhatWasMeant() async throws {
        let s = try site("<div id=box style=\"width:200px;height:100px;background:rgb(200,0,0)\"></div><div style=\"height:3000px\"></div>")
        func size(_ args: [String: JSON]) async throws -> (Int, Int, Data) {
            let r = try await s.page.perform("picture", .object(args))
            return (r["width"]?.integer ?? 0, r["height"]?.integer ?? 0, Data(base64Encoded: r["data"]?.text ?? "") ?? Data())
        }
        let seen = try await size([:]), part = try await size(["part": .text("#box")]), whole = try await size(["whole": .flag(true)])
        #expect(seen.0 == 1100 && seen.1 == 800)
        #expect(part.0 == 216 && part.1 == 116, "\(part)")
        #expect(whole.1 > 3000, "\(whole.1)")
        #expect(NSBitmapImageRep(data: part.2)?.colorAt(x: 100, y: 50).map { $0.redComponent > 0.6 && $0.greenComponent < 0.2 } == true)
    }

    @Test func aDocumentStaysWhereItWasScrolledTo() async throws {
        let s = try Site(), long = (0..<200).map { "<p>Line \($0)" }.joined()
        func at() async throws -> Double { try await s.page.perform("run", .object(["code": .text("return scrollY")]))["result"]?.number ?? -1 }
        try s.write("a.html", long)
        s.show("a.html")
        _ = try await s.act(["do": .text("scroll"), "part": .text("p:nth-of-type(150)")])
        let before = try await at()
        try s.write("a.html", long + "The end")
        s.show("a.html")
        #expect(try await s.ask("read").contains("The end"))
        try await Task.sleep(for: .seconds(0.3))
        let after = try await at()
        #expect(before > 1000 && abs(after - before) < 60, "\(before) \(after)")
    }

    @Test func whatDoesNotLoadSaysWhy() async throws {
        let s = try Site()
        s.show("none.html")
        #expect(await refusal { try await s.ask("read") }.contains("didn't load"))
        try s.write("none.html", "There now")
        s.show("none.html")
        #expect(try await s.ask("read").contains("There now"))
    }

    @Test func whatHasChangedIsFoundQuickly() {
        let old = (0..<50_000).map { "\($0)" }
        var new = old
        new[25_000] = "new"
        #expect(PageLog.changes(from: old, to: new) == ["- 25000", "+ new"])
        #expect(PageLog.changes(from: old, to: old) == [])
        let start = ContinuousClock.now
        #expect(PageLog.changes(from: old, to: old.map { $0 + "x" }) == nil)
        #expect(ContinuousClock.now - start < .seconds(2))
    }

    @Test func aLogHasNoControlCharacters() {
        var l = PageLog()
        l.add(.failed, "GET /\u{1b}[2J gave 404")
        #expect(l.lines(onlyErrors: true) == ["failed: GET /[2J gave 404"])
    }

    @Test func aLogKeepsWhatWentWrong() {
        var log = PageLog()
        log.add(.error, "bad")
        for i in 0..<400 { log.add(.log, "\(i)") }
        log.add(.log, "399")
        #expect(log.all.count == 300 && log.lines(onlyErrors: true) == ["error: bad"] && log.all.last?.times == 2)
        #expect(PageLog.changes(from: ["a", "b", "c"], to: ["a", "x", "c"]) == ["- b", "+ x"])
        #expect(PageLog.changes(from: (0..<40).map { "\($0)" }, to: (100..<140).map { "\($0)" }) == nil)
    }
}
