import AppKit
import CxCore
import UniformTypeIdentifiers

/// Files on their way to or from this Mac, as its server has them, however they
/// were begun: from the app, by `cx cp` here or on another machine, by an agent.
/// The server is asked for what the user wants done with one, and its answer is
/// what is shown.
@MainActor
final class Transfers: ObservableObject {
    static let shared = Transfers()

    /// The newest first.
    @Published private(set) var all: [Cx.Transfer] = []
    /// Those that show themselves, until they are through or sent away.
    @Published private(set) var fresh: [String] = []
    /// The window with the whole list open. Weak, as it may close with the list.
    private struct Place { weak var window: AppState? }
    @Published private var list = Place()
    /// The pointer is over them, so they stay for now.
    var isHovered = false

    private var source: DispatchSourceRead?
    private var parser = Cx.Parser()
    private var local: [String: Transfer] = [:]

    var unfinished: [Cx.Transfer] { all.filter(\.isActive) }
    /// How far all that is under way is, together. Nil where that isn't known.
    var fraction: Double? { Self.fraction(unfinished) }
    static func fraction(_ some: [Cx.Transfer]) -> Double? {
        guard !some.isEmpty, some.allSatisfy({ $0.bytes != nil }) else { return nil }
        let total = some.reduce(0) { $0 + Double($1.bytes ?? 0) }
        return total > 0 ? min(1, some.reduce(0) { $0 + Double($1.moved) } / total) : 0
    }
    /// Something runs, waits for the user, or has just come to its end.
    var isWorthAButton: Bool { list.window != nil || !unfinished.isEmpty || all.contains { lately($0) } }
    private func lately(_ t: Cx.Transfer) -> Bool { !t.isActive && Date().timeIntervalSince1970 - t.changed < 60 }

    // MARK: The list

    func isOpen(in w: AppState) -> Bool { list.window === w }
    func toggle(in w: AppState) { isOpen(in: w) ? close() : open(in: w) }
    func open(in w: AppState) {
        w.makeWay(for: .transfers)
        list.window = w
        fresh = []
    }
    func close() { list.window = nil; fresh = [] }
    /// What has begun meanwhile shows itself in the next window.
    func closed(_ w: AppState) { if isOpen(in: w) { list.window = nil } }
    /// Off the terminal; it goes on, and stays in the list.
    func dismiss(_ id: String) { fresh.removeAll { $0 == id } }

    /// `isNews`: it happens now, and isn't what the server had when it was asked.
    func take(_ n: Cx.TransferNews, isNews: Bool = true) {
        if let id = n.removed { return drop(id) }
        guard let t = n.transfer else { return }
        let was = all.first { $0.id == t.id }
        if let i = all.firstIndex(where: { $0.id == t.id }) { all[i] = t } else { all.insert(t, at: 0) }
        guard was?.state != t.state else { return }
        // Also with the list open, which may be in another window. In the same one
        // it covers them, and they go when it closes.
        if t.state == .running, was == nil || was?.isActive == false { fresh.removeAll { $0 == t.id }; fresh.insert(t.id, at: 0) }
        // A small file is through before anybody hears of it, and is here all the same.
        if t.state == .done, was == nil, isNews, t.isIncoming, lately(t) { fresh.insert(t.id, at: 0) }
        // One that waits or failed has something to ask.
        if t.state == .failed || t.state == .paused && t.reason != nil, was != nil, !fresh.contains(t.id) { fresh.insert(t.id, at: 0) }
        fresh = Array(fresh.prefix(3))
        if t.state == .stopped { dismiss(t.id) }
        if t.state == .done { retire(t.id, after: 6) }
        // Looked at again once the button has no more reason to be there.
        if !t.isActive { DispatchQueue.main.asyncAfter(deadline: .now() + 61) { [weak self] in self?.objectWillChange.send() } }
    }
    private func retire(_ id: String, after s: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in
            guard let self, all.first(where: { $0.id == id })?.isActive != true else { return }
            // Its time begins when somebody can see it.
            if !isInView() { unseen.insert(id) } else if isHovered { retire(id, after: 2) } else { dismiss(id) }
        }
    }
    var isInView: () -> Bool = { NSApp?.isActive ?? true }
    private var unseen: Set<String> = []
    func cameIntoView() {
        for id in unseen { retire(id, after: 6) }
        unseen = []
    }
    private func drop(_ id: String) {
        all.removeAll { $0.id == id }
        local[id] = nil
        dismiss(id)
    }

    // MARK: What the user wants

    func pause(_ t: Cx.Transfer) { order(.pause, t) }
    func resume(_ t: Cx.Transfer) { order(.resume, t) }
    func stop(_ t: Cx.Transfer) { order(.stop, t) }
    func remove(_ t: Cx.Transfer) { order(.remove, t) }
    func clear() {
        for id in all.filter({ !$0.isActive && local[$0.id] != nil }).map(\.id) { drop(id) }
        ask(.remove, nil)
    }
    private func order(_ o: Cx.TransferOrder, _ t: Cx.Transfer) {
        guard let program = local[t.id] else { return ask(o, t.id) }
        switch o {
        case .pause: program.hold(true); change(t.id) { $0.state = .paused }
        case .resume: program.hold(false); change(t.id) { $0.state = .running }
        case .stop: program.cancel(); change(t.id) { $0.state = .stopped }
        case .remove: drop(t.id)
        }
    }
    private func ask(_ o: Cx.TransferOrder, _ id: String?) {
        var r = Cx.Request(op: .transfers, id: id)
        r.text = o.rawValue
        let request = r, path = CxServer.socketPath
        Task.detached(priority: .userInitiated) {
            guard let fd = try? CxSocket.connect(path) else { return }
            defer { Darwin.close(fd) }
            if let a = try? CxSocket.call(fd, request), !a.ok { clog("transfers: \(a.error ?? "refused")") }
        }
    }

    // MARK: By a program that knows of no server

    /// `scp` says nothing of how far it is, but can be held and ended.
    func began(_ name: String, to host: String, by program: Transfer) -> String {
        var t = Cx.Transfer(name: name)
        t.to = host
        local[t.id] = program
        // As with the others: only one that takes a while.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            if let self, local[t.id] != nil { take(.init(transfer: t)) }
        }
        return t.id
    }
    func ended(_ id: String, _ why: String? = nil) {
        guard let program = local[id] else { return }
        guard all.contains(where: { $0.id == id }) else { local[id] = nil; return }
        if !program.isCancelled { change(id) { $0.state = why == nil ? .done : .failed; $0.reason = why } }
    }
    private func change(_ id: String, _ f: (inout Cx.Transfer) -> Void) {
        guard var t = all.first(where: { $0.id == id }) else { return }
        f(&t)
        t.changed = Date().timeIntervalSince1970
        take(.init(transfer: t))
    }

    // MARK: What has arrived

    /// Files of it that are here. What was sent from here was here before.
    static func arrived(_ t: Cx.Transfer) -> [URL] {
        guard t.state == .done, t.isIncoming else { return [] }
        return (t.paths ?? []).map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }
    /// The one file to open, if it is of a kind that is only looked at: it is
    /// from another machine, and nothing on this Mac has checked it.
    static func toOpen(_ t: Cx.Transfer) -> URL? {
        guard let u = arrived(t).first, t.paths?.count == 1 else { return nil }
        let v = try? u.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey, .isExecutableKey])
        if v?.isDirectory == true { return v?.contentType == .folder ? u : nil }
        let shows: [UTType] = [.image, .audiovisualContent, .pdf, .plainText, .presentation, .spreadsheet]
        // Settings of an app and links to elsewhere are text too.
        let acts: [UTType] = [.script, .executable, .xml, .propertyList]
        guard v?.isExecutable != true, let type = v?.contentType,
              shows.contains(where: type.conforms(to:)), !acts.contains(where: type.conforms(to:)) else { return nil }
        return u
    }

    // MARK: The server

    /// Called whenever there is a server to listen to: this connection ends with
    /// the one the app has for its events.
    func connect() {
        source?.cancel()
        source = nil
        guard let fd = try? CxSocket.connect(CxServer.socketPath) else { return }
        var r = Cx.Request(op: .transfers)
        r.text = "follow"
        guard let frame = try? Cx.frame(json: r), CxSocket.writeAll(fd, frame) else { Darwin.close(fd); return }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        parser = Cx.Parser()
        let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        s.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.readable(fd) } }
        s.setCancelHandler { Darwin.close(fd) }
        source = s
        s.resume()
    }
    private func readable(_ fd: Int32) {
        var buf = [UInt8](repeating: 0, count: 65536)
        let n = read(fd, &buf, buf.count)
        if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
        guard n > 0 else { source?.cancel(); source = nil; return }
        parser.push(Data(buf[0..<n]))
        do {
            while let (kind, d) = try parser.next() {
                if kind == .event, let n = try? JSONDecoder().decode(Cx.TransferNews.self, from: d) { take(n) }
                if kind == .json, let r = try? JSONDecoder().decode(Cx.Reply.self, from: d), r.ok { all(r.transfers ?? []) }
            }
        } catch { source?.cancel(); source = nil }
    }
    /// The list as it is now. One that has begun already shows itself as well.
    private func all(_ now: [Cx.Transfer]) {
        for t in all where local[t.id] == nil && !now.contains(where: { $0.id == t.id }) { drop(t.id) }
        for t in now { take(.init(transfer: t), isNews: false) }
    }
}
