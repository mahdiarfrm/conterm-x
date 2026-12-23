import AppKit
import CxCore

/// The actions and keys of init.lua. `cx config dump` reads the file and
/// `cx do --action` runs what is in it, so a script can hang or fail without
/// the app noticing more than the message.
@MainActor
final class LuaActions {
    static let shared = LuaActions()

    private(set) var config = CxConfig()
    private var keys = KeyMachine()
    private var watches: [DispatchSourceFileSystemObject] = []
    private var stamp: Date?
    private var reload: DispatchWorkItem?
    private weak var noted: Pane?
    private let path = InstanceState.configPath("init.lua")
    /// Where to say something, and what an action is about.
    var state: () -> AppState? = { nil }
    /// Does one of `CxActions.builtin`.
    var perform: (String) -> Void = { _ in }

    /// Those with a name, for the palette, with the keys they have.
    var listed: [(action: CxConfig.Action, keys: String)] {
        config.actions.filter { $0.hidden != true }.map { a in (a, symbols(for: a.name)) }
    }
    private func symbols(for action: String) -> String {
        config.keys.first { $0.action == action && $0.mode == nil }
            .flatMap { try? KeyChord.sequence($0.keys).map(\.symbols).joined(separator: " ") } ?? ""
    }

    // MARK: The file

    func start() {
        guard CxServer.toolPath != nil else { return }
        watch()
        load()
    }

    /// The folder tells of a file made or replaced, as editors do; the file
    /// itself of one written in place.
    private func watch() {
        watches.forEach { $0.cancel() }
        watches = [(path as NSString).deletingLastPathComponent, path].compactMap { p in
            let fd = open(p, O_EVTONLY)
            guard fd >= 0 else { return nil }
            let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .rename, .delete], queue: .main)
            s.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.touched() } }
            s.setCancelHandler { close(fd) }
            s.resume()
            return s
        }
    }

    private func touched() {
        // Other files live in that folder too, and a save is several events.
        reload?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.modified() != self.stamp else { return }
                self.watch()
                self.load()
            }
        }
        reload = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    private func modified() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: (path as NSString).resolvingSymlinksInPath))?[.modificationDate] as? Date
    }

    private func load() {
        stamp = modified()
        guard stamp != nil else { take(CxConfig()); return }
        run(["config", "dump"], [:], limit: 10) { [weak self] status, out, err in
            guard let self else { return }
            guard let c = try? JSONDecoder().decode(CxConfig.self, from: out) else {
                self.say("init.lua: " + (status == nil ? "took too long to read" : Self.lastLine(err)))
                return
            }
            // One that can't be read at all leaves the last good one in use.
            let empty = c.actions.isEmpty && c.keys.isEmpty && c.modes.isEmpty
            if c.problems.isEmpty || !empty { self.take(c) }
            if let p = c.problems.first {
                self.say("init.lua" + (p.line.map { " line \($0)" } ?? "") + ": \(p.text)")
            }
        }
    }

    func take(_ c: CxConfig) {
        config = c
        keys = config.machine()
        noteMode()
    }

    // MARK: Keys

    /// True when the press was for init.lua. `typing`: a text field of the
    /// app's has the keyboard, and only what has begun already goes on.
    func press(_ event: NSEvent, typing: Bool) -> Bool {
        let now = event.timestamp
        guard !config.keys.isEmpty, !typing || keys.isWaiting(at: now) else { return false }
        switch keys.press(Self.chords(event), at: now) {
        case .pass: return false
        case .run(let name): run(action: name)
        case .swallow, .entered, .left: break
        }
        noteMode()
        return true
    }

    /// While a mode has the keys, the pane in front says so.
    private func noteMode() {
        let pane = keys.mode == nil ? nil : state()?.selectedTab?.paneTree.activePane
        if let old = noted, old !== pane || pane == nil, old.clip?.stays == true { old.clip = nil }
        noted = pane
        if let mode = keys.mode, let pane, pane.clip?.stays != true {
            pane.clip = .init(note: "\(mode) · esc to leave", symbol: "keyboard", stays: true)
        }
    }

    /// The ways to read a press: by the plain key, by what ⇧ makes of it, and
    /// by the Latin letter a layout without any gives with ⌘.
    static func chords(_ e: NSEvent) -> [KeyChord] {
        var m: KeyChord.Modifiers = []
        if e.modifierFlags.contains(.command) { m.insert(.cmd) }
        if e.modifierFlags.contains(.control) { m.insert(.ctrl) }
        if e.modifierFlags.contains(.option) { m.insert(.opt) }
        if e.modifierFlags.contains(.shift) { m.insert(.shift) }
        if let name = named[e.keyCode] { return [KeyChord(m, name)] }
        var all: [KeyChord] = []
        func add(_ m: KeyChord.Modifiers, _ s: String?) {
            guard let s = s?.lowercased(), s.count == 1, let c = s.unicodeScalars.first, c.value > 0x20 else { return }
            let k = KeyChord(m, s)
            if !all.contains(k) { all.append(k) }
        }
        let plain = e.characters(byApplyingModifiers: [])
        add(m, plain)
        if m.contains(.shift), let s = e.characters(byApplyingModifiers: .shift), s.lowercased() != plain { add(m.subtracting(.shift), s) }
        add(m, e.characters(byApplyingModifiers: .command))
        return all
    }

    private static let named: [UInt16: String] = [
        36: "enter", 76: "enter", 48: "tab", 53: "esc", 49: "space", 51: "backspace", 117: "delete",
        123: "left", 124: "right", 125: "down", 126: "up", 115: "home", 119: "end", 116: "pageup", 121: "pagedown",
        122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6", 98: "f7", 100: "f8", 101: "f9", 109: "f10",
        103: "f11", 111: "f12", 105: "f13", 107: "f14", 113: "f15", 106: "f16", 64: "f17", 79: "f18", 80: "f19", 90: "f20",
    ]

    // MARK: Running

    func run(action name: String) {
        // One of the user's own goes before the app's of the same name.
        if !config.actions.contains(where: { $0.name == name }), CxActions.builtin.contains(name) { perform(name); return }
        guard let state = state() else { return }
        let pane = state.selectedTab?.paneTree.activePane
        var env = ["CX_SESSION": state.sessionID.uuidString]
        env["CX_PANE"] = pane?.id.uuidString
        env["CX_CWD"] = pane?.cwd
        env["CX_HOST"] = state.host
        run(["do", "--action", name], env, limit: nil) { [weak self] status, _, err in
            guard let status, status != 0 else { return }
            self?.say(Self.lastLine(err), in: pane)
        }
    }

    private func say(_ text: String, in pane: Pane? = nil) {
        clog("conterm: \(text)")
        (pane ?? state()?.selectedTab?.paneTree.activePane)?.clip = .init(note: text, symbol: "xmark.circle.fill", failed: true)
    }

    /// The error without who says it and in which folder.
    static func lastLine(_ err: Data) -> String {
        let line = String(decoding: err, as: UTF8.self).split(separator: "\n").last.map(String.init) ?? "failed"
        let bare = line.hasPrefix("cx: ") ? String(line.dropFirst(4)) : line
        return bare.replacingOccurrences(of: #"^\S*/(?=[^/\s]+\.lua:\d+:)"#, with: "", options: .regularExpression)
    }

    private func run(_ arguments: [String], _ more: [String: String], limit: TimeInterval?,
                     then: @escaping @MainActor (Int32?, Data, Data) -> Void) {
        guard let tool = CxServer.toolPath else { return }
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("CX_") }
        env["CX_SOCKET"] = CxServer.socketPath
        env["CX_INIT"] = path
        env["PATH"] = (tool as NSString).deletingLastPathComponent + ":" + (env["PATH"] ?? "/usr/bin:/bin")
        env.merge(more) { $1 }
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        p.environment = env
        p.currentDirectoryURL = URL(fileURLWithPath: InstanceState.userHome)
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = err
        DispatchQueue.global(qos: .userInitiated).async {
            do { try p.run() } catch {
                let text = Data("\(error.localizedDescription)".utf8)
                DispatchQueue.main.async { then(1, Data(), text) }
                return
            }
            if let limit { DispatchQueue.global().asyncAfter(deadline: .now() + limit) { if p.isRunning { p.terminate() } } }
            // Both at once, or a full pipe would stop it.
            nonisolated(unsafe) var said = Data()
            let g = DispatchGroup()
            DispatchQueue.global().async(group: g) { said = err.fileHandleForReading.readDataToEndOfFile() }
            let answer = out.fileHandleForReading.readDataToEndOfFile()
            g.wait()
            p.waitUntilExit()
            let status: Int32? = p.terminationReason == .uncaughtSignal ? nil : p.terminationStatus
            DispatchQueue.main.async { then(status, answer, said) }
        }
    }
}
