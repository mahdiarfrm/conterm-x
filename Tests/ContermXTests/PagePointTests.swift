import AppKit
import CxCore
import Foundation
import Testing
import WebKit
@testable import ContermX

/// What is pointed at on a page, and what else the app does with one.
@MainActor @Suite(.serialized) struct PagePointTests {
    private typealias Site = WebPageTests.Site
    private func until(_ seconds: Double = 5, _ ok: () -> Bool) async -> Bool {
        for _ in 0..<Int(seconds / 0.02) { if ok() { return true }; try? await Task.sleep(for: .seconds(0.02)) }
        return ok()
    }
    /// A page that has loaded, and what its block was told.
    private final class Told { var all: [JSON] = [] }
    private func pointed(_ html: String) async throws -> (Site, Told) {
        let s = try WebPageTests.site(html), told = Told()
        _ = try await s.ask("read")
        s.page.pointer.onPoint = { told.all.append($0) }
        s.page.pointer.turn(true)
        return (s, told)
    }

    private static let card = """
    <style>body{margin:0}#card{position:absolute;left:40px;top:40px;width:300px;height:200px;background:#eee}button{position:absolute;left:20px;top:20px;width:120px;height:40px}</style>
    <div id=card><button class="wide primary">Follow <b>now</b></button><p style="position:absolute;top:100px;left:20px">Some words</p></div>
    """

    @Test func aPartIsPointedAt() async throws {
        let (s, told) = try await pointed(Self.card)
        let p = s.page.pointer
        p.move(to: CGPoint(x: 70, y: 70))
        #expect(await until { p.aim != nil })
        #expect(p.aim?.what.contains("button") == true && p.aim?.said == "button" && p.aim?.size == "120 × 40", "\(String(describing: p.aim))")
        #expect(p.aim?.at == CGRect(x: 60, y: 60, width: 120, height: 40))
        p.widen(by: 1)
        #expect(await until { p.aim?.at.width == 300 })
        p.widen(by: -1)
        #expect(await until { p.aim?.at.width == 120 })
        p.pick()
        #expect(await until { p.draft != nil })
        p.finish { _, _ in }
        #expect(p.draft == nil, "nothing to say is no note")
        p.pick(at: CGPoint(x: 70, y: 70))
        #expect(await until { p.draft != nil })
        p.type("Make it wider ")
        p.finish { _, _ in }
        #expect(await until { told.all.count == 1 && p.draft == nil })
        let place = try #require(told.all.first)
        #expect(place["text"] == .text("Make it wider") && place["kind"] == .text("button") && place["width"] == .integer(120))
        #expect(place["picture"]?.text.flatMap { Data(base64Encoded: $0) }.flatMap(NSImage.init(data:)) != nil)
        let at = try #require(place["selector"]?.text)
        #expect(try await s.ask("read", ["part": .text(at)]).contains("Follow now"))
        // The page has heard nothing of it.
        #expect(p.isOn)
        p.turn(false)
        #expect(p.aim == nil)
    }

    @Test func aFrameHasWhatIsInIt() async throws {
        let (s, told) = try await pointed(Self.card)
        let p = s.page.pointer
        p.draw(CGRect(x: 50, y: 50, width: 200, height: 130))
        p.pickFrame()
        #expect(await until { p.draft != nil })
        p.type("Closer together")
        p.finish { _, _ in }
        #expect(await until { !told.all.isEmpty })
        #expect(told.all.first?["kind"] == .text("area") && told.all.first?["inside"]?.items.count == 2, "\(told.all)")
    }

    /// React keeps where a part was made beside it, and what runs isn't what was written.
    @Test func theFileOfAPartIsFound() async throws {
        let (s, told) = try await pointed(Self.card + """
        <script>const b = document.querySelector('button'); function Card() {}
        b['__reactFiber$x'] = { type: 'button', _debugSource: { fileName: '/work/src/Card.tsx', lineNumber: 12, columnNumber: 5 }, _debugOwner: { type: Card, tag: 0 }, return: null }</script>
        """)
        let p = s.page.pointer
        p.pick(at: CGPoint(x: 70, y: 70))
        #expect(await until { p.draft?.source != nil })
        #expect(p.draft?.source == "Card.tsx:12")
        p.type("x")
        p.finish { _, _ in }
        #expect(await until { !told.all.isEmpty })
        #expect(told.all.first?["file"] == .text("/work/src/Card.tsx") && told.all.first?["line"] == .integer(12), "\(told.all)")
    }

    @Test func notesStayWithTheirPart() async throws {
        let (s, _) = try await pointed(Self.card + "<div style='height:4000px'></div>")
        let p = s.page.pointer
        let notes = try JSONDecoder().decode([BlockView.Note].self, from: Data(##"[{"id":"1","at":"#card","text":"Larger"},{"id":"2","at":"#gone","text":"Which?"}]"##.utf8))
        p.show(notes)
        #expect(await until { p.places["1"] != nil })
        #expect(p.places["1"] == CGRect(x: 40, y: 40, width: 300, height: 200) && p.places["2"] == nil)
        _ = try await s.ask("run", ["code": .text("document.querySelector('#card').style.top = '90px'")])
        #expect(await until { p.places["1"]?.minY == 90 })
        s.show("a.html")
        p.show(notes)
        _ = try await s.ask("read")
        #expect(await until { p.places["1"]?.minY == 40 }, "and on the next page like it")
    }

    @Test func aPageIsLookedOver() async throws {
        let s = try WebPageTests.site("""
        <div style="width:3000px;height:10px">wide</div><img src=none.png><input placeholder=Email><button style="width:12px;height:12px;padding:0"></button>
        <p style="color:#aaa;background:#fff">Faint</p><p style="color:#111;background:#fff">Clear</p><i id=a></i><i id=a></i>
        """)
        let said = try await s.ask("check")
        for w in ["scrolled sideways", "Pictures without alt", "no name for a screen reader", "Smaller than 24 × 24", "hard to tell", "Ids that several parts have: a", "no lang"] { #expect(said.contains(w), "\(w): \(said)") }
        #expect(said.contains("Faint") && !said.contains("Clear"))
        #expect(try await WebPageTests.site("").ask("check").contains("no lang"))
    }

    @Test func thePointerIsMovedAndDrags() async throws {
        let s = try WebPageTests.site("""
        <button onmouseenter="out.textContent += 'over '">Menu</button><div id=box draggable=true ondragstart="event.dataTransfer.setData('text/plain','it')">Card</div>
        <div id=to style="height:60px" ondragover="event.preventDefault()" ondrop="out.textContent += 'dropped ' + event.dataTransfer.getData('text/plain')">Done</div><p id=out></p>
        """)
        #expect(try await s.act(["do": .text("hover"), "part": .text("Menu")]).contains("over"))
        #expect(try await s.act(["do": .text("drag"), "part": .text("#box"), "to": .text("#to")]).contains("dropped it"))
    }

    @Test func whoLooksCanTakeItOver() async throws {
        let s = try WebPageTests.site("<button>Go</button>")
        _ = try await s.act(["do": .text("click"), "part": .text("Go")])
        #expect(s.page.isInUse)
        s.page.hold(true)
        #expect(!s.page.isInUse)
        #expect(await WebPageTests.refusal { try await s.act(["do": .text("click"), "part": .text("Go")]) }.contains("the user has taken the page over"))
        #expect(await WebPageTests.refusal { try await s.ask("run", ["code": .text("return 1")]) }.contains("taken the page over"))
        #expect(try await s.ask("read").contains("Go"), "looking is no harm")
        s.page.hold(false)
        _ = try await s.act(["do": .text("click"), "part": .text("Go")])
    }

    @Test func aWindowOfThePageIsShownOverIt() async throws {
        let s = try Site(), door = WebPageTests.Door("""
        <button onclick="w = open('about:blank', 'sign', 'width=420,height=520')">Sign in</button><button onclick="w.document.body.textContent = 'hi'; out.textContent = w.opener === window">Ask</button><p id=out></p>
        <script>open('about:blank', 'early', 'width=300,height=300')</script>
        """)
        var part = BlockView.Part(.page)
        part.url = "http://localhost:\(door.port)/"; part.version = "0"; part.browses = true
        s.page.show(part)
        _ = try await s.ask("read")
        #expect(s.page.popup == nil, "nobody asked for that one")
        #expect(try await s.act(["do": .text("click"), "part": .text("Sign in")]).contains("true") == false)
        let p = try #require(s.page.popup)
        #expect(p.size == CGSize(width: 420, height: 520))
        #expect(try await s.act(["do": .text("click"), "part": .text("Ask")]).contains("true"), "the two know each other")
        #expect(try await s.ask("read").contains("opened a window"))
        _ = try await s.act(["do": .text("close")])
        #expect(s.page.popup == nil)
        #expect(await WebPageTests.refusal { try await s.act(["do": .text("close")]) }.contains("no window open"))
    }

    /// Whoever opened it can empty it again and write a page of their own into it.
    @Test func anEmptiedWindowKeepsNoAddress() async throws {
        let s = try Site(), other = WebPageTests.Door("<p>The bank</p>"), door = WebPageTests.Door("""
        <button onclick="w = open('http://127.0.0.1:\(other.port)/', 'sign', 'width=420,height=520')">Sign in</button><button onclick="w.location = 'about:blank'">Empty</button>
        """)
        var part = BlockView.Part(.page)
        part.url = "http://localhost:\(door.port)/"; part.version = "0"; part.browses = true
        s.page.show(part)
        _ = try await s.ask("read")
        _ = try await s.act(["do": .text("click"), "part": .text("Sign in")])
        let p = try #require(s.page.popup)
        #expect(await until { p.address == "http://127.0.0.1:\(other.port)/" }, "\(p.address)")
        _ = try await s.act(["do": .text("click"), "part": .text("Empty")])
        #expect(await until { p.address.isEmpty }, "\(p.address)")
    }

    /// It outlives the page that opened it, and can still send the one after it elsewhere.
    @Test func aWindowOfTheWebLeadsToNoFile() async throws {
        let s = try Site()
        try s.write("a.html", "<p>A document</p>"); try s.write("b.html", "<p>Another</p>")
        let to = try #require(PageDocument.url(s.dir.appendingPathComponent("b.html").path))
        let other = WebPageTests.Door("<script>setInterval(() => { opener.location = '\(to.absoluteString)' }, 20)</script>")
        let door = WebPageTests.Door("<button onclick=\"open('http://127.0.0.1:\(other.port)/', 'sign', 'width=420,height=520')\">Sign in</button>")
        var part = BlockView.Part(.page)
        part.url = "http://localhost:\(door.port)/"; part.version = "0"; part.browses = true
        s.page.show(part)
        _ = try await s.ask("read")
        _ = try await s.act(["do": .text("click"), "part": .text("Sign in")])
        #expect(s.page.popup != nil)
        s.show("a.html")
        #expect(await until { s.page.address.hasSuffix("a.html") }, "\(s.page.address)")
        #expect(!(await until(0.8) { s.page.address.hasSuffix("b.html") }))
        #expect(s.page.popup == nil)
        #expect(try await s.ask("read").contains("A document"))
    }

    @Test func aPageThatIsNotThereIsNotUsed() async throws {
        let s = try Site()
        s.show("none.html")
        for (what, args) in [("read", [:]), ("run", ["code": .text("return 1")]), ("check", [:]), ("act", ["steps": .list([.object(["do": .text("click"), "part": .text("Go")])])])] as [(String, [String: JSON])] {
            #expect(await WebPageTests.refusal { try await s.ask(what, args) }.contains("the page didn't load"), "\(what)")
        }
    }

    @Test func itIsShownForSeveralScreens() async throws {
        let s = try WebPageTests.site("<p>One</p><div style='height:4000px'></div>")
        try s.write("b.html", "<title>B</title><p>Two")
        _ = try await s.ask("read")
        s.page.showSides(true)
        let sides = try #require(s.page.sides)
        #expect(sides.others.map(\.screen) == [.phone, .tablet] && sides.main == .laptop)
        #expect(await until { sides.others.allSatisfy { $0.view.url == s.page.view.url && !$0.view.isLoading } })
        s.show("b.html")
        #expect(await until { sides.others.allSatisfy { $0.view.title == "B" } }, "they go where it goes")
        s.page.showSides(false)
        #expect(s.page.sides == nil)
        _ = try await s.ask("read")
    }

    /// While one fades out for another, both are updated.
    @Test func theLastThatShowsAPageKeepsIt() async throws {
        let s = try WebPageTests.site("<p>One</p>")
        _ = try await s.ask("read")
        let old = PageFrame(s.page), new = PageFrame(s.page)
        old.take()
        #expect(PageFrame.of(s.page.view) === old)
        let w = NSWindow(contentRect: .init(x: 0, y: 0, width: 300, height: 200), styleMask: .borderless, backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        w.contentView?.addSubview(new)
        #expect(PageFrame.of(s.page.view) === new)
        old.take()
        #expect(PageFrame.of(s.page.view) === new)
        new.removeFromSuperview()
        s.page.frame = nil
        old.take()
        #expect(PageFrame.of(s.page.view) === old)
    }

    @Test func aScreenFitsWhereItIsShown() {
        #expect(PageScreen.phone.zoom(in: CGSize(width: 600, height: 844)) == 1)
        #expect(PageScreen.phone.zoom(in: CGSize(width: 600, height: 422)) == 0.5)
        #expect(PageScreen.laptop.zoom(in: CGSize(width: 640, height: 800)) == 0.5)
        #expect(PageScreen(width: 390, height: nil).zoom(in: CGSize(width: 600, height: 100)) == 1)
        #expect(PageScreen.phone.turned == .init(width: 844, height: 390) && PageScreen.phone.turned.name == "Phone" && PageScreen.phone.turned.isKnown)
    }

    /// Only pages of this Mac are kept as pictures.
    @Test func aPictureIsKeptOfLocalPagesOnly() {
        #expect(PagePictures.key("http://localhost:5173/a/b?c") == PagePictures.key("http://localhost:5173/"))
        #expect(PagePictures.key("http://localhost:5173/") != PagePictures.key("http://localhost:5174/"))
        #expect(PagePictures.key("/a/b.html") == "/a/b.html")
        for a in ["https://bank.example/", "http://192.168.1.4/", "http://localhost.example/", ""] { #expect(PagePictures.key(a) == nil, "\(a)") }
    }

    @Test func wordsAreLookedFor() {
        #expect(BlockModel.search("swift lazy grid")?.typed == "https://duckduckgo.com/?q=swift%20lazy%20grid")
        #expect(BlockModel.search("c++")?.typed.contains("c%2B%2B") == true)
        for a in ["5173", "localhost:5173", "example.com", "/tmp/a.html", "~/a.md", "./a.md", "https://a.example/b c"] { #expect(BlockModel.search(a) == nil, "\(a)") }
    }

    @Test func aLinkIsOfItsMachine() throws {
        for (a, isIt) in [("http://localhost:5173/", true), ("https://127.0.0.1/", true), ("http://[::1]:80/", true), ("http://0.0.0.0:8000", true), ("http://app.localhost/", true),
                          ("https://example.com/", false), ("http://127.0.0.1.example.com/", false), ("ftp://localhost/", false), ("http://localhost.example/", false)] {
            #expect(PathLink.isOfThisMachine(try #require(URL(string: a))) == isIt, "\(a)")
        }
    }
}
