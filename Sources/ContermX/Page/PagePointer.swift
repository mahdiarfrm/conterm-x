import AppKit
import Combine
import CxCore
import WebKit

/// Pointing at parts of a page to say something about them. All of it is drawn
/// by the app, over the page: the page hears nothing of it and can't imitate it.
@MainActor final class PagePointer: ObservableObject {
    /// What is under the pointer, in points of the page's view.
    struct Aim: Equatable {
        var at: CGRect
        /// As a style sheet has it, and as a reader does.
        var what: String, said: String, size: String
    }
    /// Something that is being said, or said in other words.
    struct Draft: Identifiable {
        let id = UUID()
        var at: CGRect, what: String, said: String
        var text = "", isSending = false, problem: String?
        /// The file it was made from, once that is known.
        var source: String?
        /// The one that is changed, and what does that.
        var note: BlockView.Note?, action: BlockView.Action?
        fileprivate var place: [String: JSON] = [:], picture: Data?
    }
    @Published private(set) var isOn = false
    @Published private(set) var aim: Aim?
    @Published private(set) var draft: Draft?
    /// The frame that is being drawn.
    @Published private(set) var frame: CGRect?
    @Published private(set) var notes: [BlockView.Note] = []
    /// Where they are; one whose part isn't on the page has no place.
    @Published private(set) var places: [String: CGRect] = [:]

    private unowned let page: WebPage
    /// Gives what was said to the block, if it wants it.
    var onPoint: ((JSON) async throws -> Void)?
    /// What has the keyboard while it is on.
    weak var keys: NSView?
    private var wanted: CGPoint?, isAsking = false
    private var looking: Task<Void, Never>?

    init(_ page: WebPage) { self.page = page }

    var canPoint: Bool { onPoint != nil }
    func turn(_ on: Bool) {
        guard on != isOn, canPoint || !on else { return }
        isOn = on
        aim = nil; frame = nil; draft = nil; wanted = nil
        looking?.cancel()
    }
    /// The page is another now, and nothing of it is where it was.
    func leave() { aim = nil; frame = nil; draft = nil; places = [:]; if !notes.isEmpty { track() } }

    // MARK: Looking for it

    /// The pointer moves faster than the page answers: only where it is last counts.
    func move(to p: CGPoint) {
        guard draft == nil, frame == nil else { return }
        wanted = p
        guard !isAsking else { return }
        isAsking = true
        Task {
            while let p = wanted {
                wanted = nil
                let z = page.scale
                let r = try? await page.hand("return cxPoint.aim(x, y)", ["x": p.x / z, "y": p.y / z])
                if isOn, draft == nil, frame == nil { aim = r.flatMap(aimed) }
            }
            isAsking = false
        }
    }
    func away() { wanted = nil; if draft == nil { aim = nil } }
    /// To what is around it, or back to what is in it.
    func widen(by n: Int) {
        guard draft == nil else { return }
        Task { if let r = try? await page.hand("return cxPoint.turn(by)", ["by": n]), let a = aimed(r) { aim = a } }
    }
    private func aimed(_ r: [String: Any]) -> Aim? {
        guard let at = page.rect(r["at"]) else { return nil }
        return Aim(at: at, what: Self.word(r["what"]), said: Self.word(r["said"]), size: Self.word(r["size"]))
    }
    /// What the page says is shown, but only so much of it.
    private static func word(_ v: Any?, _ most: Int = 120) -> String { String((v as? String ?? "").prefix(most)).withoutControls }

    func draw(_ r: CGRect?) { if draft == nil { frame = r; if r != nil { aim = nil } } }

    // MARK: Saying something about it

    /// What is outlined, also when that is wider than what is under the pointer.
    func pick() { take("return cxPoint.pick()", [:]) }
    /// The first click can come before it was known what is there.
    func pick(at p: CGPoint) {
        let z = page.scale
        take("cxPoint.aim(x, y); return cxPoint.pick()", ["x": p.x / z, "y": p.y / z])
    }
    func pickFrame() {
        guard let f = frame else { return }
        frame = nil
        let z = page.scale
        take("return cxPoint.frame(x, y, w, h)", ["x": f.minX / z, "y": f.minY / z, "w": f.width / z, "h": f.height / z])
    }
    private func take(_ code: String, _ args: [String: Any]) {
        guard draft == nil else { return }
        Task {
            guard let r = try? await page.hand(code, args), isOn, let at = page.rect(r["at"]) else { return NSSound.beep() }
            var d = Draft(at: at, what: Self.word(r["what"]), said: Self.word(r["said"]))
            for k in ["part", "selector", "what", "kind", "look"] { d.place[k] = .text(Self.word(r[k], 600)) }
            d.place["said"] = .text(d.said)
            for k in ["width", "height", "wide"] { if let n = r[k] as? Int { d.place[k] = .integer(n) } }
            if let inside = r["inside"] as? [String], !inside.isEmpty { d.place["inside"] = .list(inside.prefix(8).map { .text(Self.word($0, 300)) }) }
            d.picture = await page.picture(at: at.insetBy(dx: -16, dy: -16))
            guard isOn else { return }
            aim = nil
            draft = d
            if let way = r["way"] { look(for: way, of: d.id) }
        }
    }
    /// Which file it is from. Only the page's own world can tell, and the maps that
    /// lead from what runs to what was written take a moment to load.
    private func look(for way: Any, of id: UUID) {
        looking?.cancel()
        looking = Task {
            guard let r = try? await page.ask(PointScript.source, ["way": way]) as? [String: Any] else { return }
            var file = r["file"] as? String, line = r["line"] as? Int
            let names = (r["names"] as? [String] ?? []).prefix(4).map { Self.word($0, 60) }
            if file == nil, let url = r["url"] as? String, let l = line {
                let o = try? await page.hand("return cxPoint.original(url, line, column)", ["url": url, "line": l, "column": r["column"] as? Int ?? 1])
                file = o?["file"] as? String; line = o?["line"] as? Int
            }
            guard !Task.isCancelled, draft?.id == id else { return }
            if !names.isEmpty { draft?.place["names"] = .list(names.map { .text($0) }) }
            if let e = r["element"] as? String { draft?.place["element"] = .text(Self.word(e, 80)) }
            // No name of a file has these, and they end up in a message.
            guard let file, file.count < 400, !file.contains(where: { $0.isNewline || "“”\"<>|".contains($0) }) else { draft?.source = names.first; return }
            draft?.place["file"] = .text(file.withoutControls)
            if let line, line > 0 { draft?.place["line"] = .integer(line) }
            draft?.source = (file as NSString).lastPathComponent + (line.map { ":\($0)" } ?? "")
        }
    }

    func type(_ text: String) { draft?.text = text }
    func cancel() { draft = nil; looking?.cancel() }
    func finish(_ perform: (BlockView.Action, String) -> Void) {
        guard var d = draft, !d.isSending else { return }
        let text = d.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let a = d.action { cancel(); return perform(a, text) }
        guard !text.isEmpty else { return cancel() }
        d.isSending = true
        draft = d
        Task {
            // What it is made from is worth a moment.
            if d.source == nil, let looking { _ = await Self.first(looking, within: 1.5) }
            guard var now = draft, now.id == d.id else { return }
            now.place["text"] = .text(text)
            if let p = now.picture { now.place["picture"] = .text(p.base64EncodedString()) }
            do { try await onPoint?(.object(now.place)); if draft?.id == d.id { draft = nil } } catch {
                draft?.isSending = false
                draft?.problem = (error as? CxSocket.Failure)?.description ?? error.localizedDescription
            }
        }
    }
    private static func first(_ t: Task<Void, Never>, within seconds: Double) async {
        await withTaskGroup(of: Void.self) { g in
            g.addTask { await t.value }
            g.addTask { try? await Task.sleep(for: .seconds(seconds)) }
            await g.next()
            g.cancelAll()
            t.cancel()
        }
    }

    // MARK: What was said

    func show(_ new: [BlockView.Note]) {
        guard new != notes else { return }
        notes = new
        track()
    }
    /// Another way to say it, where it stands.
    func change(_ n: BlockView.Note, with a: BlockView.Action) {
        guard let at = places[n.id] else { return }
        var d = Draft(at: at, what: "", said: "")
        d.text = a.into.flatMap { a.call.args?[$0]?.text } ?? n.text
        d.note = n; d.action = a
        draft = d
    }
    func track() {
        let all = notes.compactMap { n in n.at.map { ["id": n.id, "at": $0] } }
        Task { if let r = try? await page.hand("return cxPoint.track(marks)", ["marks": all]) { placed(r["places"]) } }
    }
    func placed(_ v: Any?) {
        guard let all = v as? [String: Any] else { return }
        let now = all.compactMapValues { page.rect($0) }
        if now != places { places = now }
    }
    func reveal(_ n: BlockView.Note) {
        guard let at = n.at else { return }
        Task { _ = try? await page.hand("cxPoint.reveal(at); return {}", ["at": at]) }
    }
}
