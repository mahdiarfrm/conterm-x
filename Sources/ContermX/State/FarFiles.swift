import AppKit
import Combine
import CxCore
import Network

/// The program that copies something, for calling it off.
final class Transfer: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }
    func began(_ p: Process) {
        lock.withLock {
            process = p
            if cancelled { p.terminate() }
        }
    }
    /// Stops it where it is, or lets it go on.
    func hold(_ on: Bool) {
        lock.withLock { if let process, process.isRunning { kill(process.processIdentifier, on ? SIGSTOP : SIGCONT) } }
    }
    func cancel() {
        lock.withLock {
            cancelled = true
            if let process, process.isRunning {
                process.terminate()
                // One that is held hears of nothing until it goes on.
                kill(process.processIdentifier, SIGCONT)
            }
        }
    }
}

/// Files and pages between this Mac and the machines sessions are on.
@MainActor
enum FarFiles {
    /// Runs our own `cx`; what it printed, or what went wrong.
    private static func cx(_ arguments: [String], transfer: Transfer? = nil, then: @escaping @MainActor (Result<String, CxSocket.Failure>) -> Void) {
        guard let tool = CxServer.toolPath else { return then(.failure(.init("cx is missing"))) }
        let env = ProcessInfo.processInfo.environment.merging(["CX_SOCKET": CxServer.socketPath]) { $1 }
        Task.detached(priority: .userInitiated) {
            let p = Process(), out = Pipe(), err = Pipe()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = arguments
            p.environment = env
            p.standardOutput = out; p.standardError = err; p.standardInput = FileHandle.nullDevice
            let r: Result<String, CxSocket.Failure>
            do {
                try p.run()
                transfer?.began(p)
                let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                let wrong = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                p.waitUntilExit()
                r = p.terminationStatus == 0 ? .success(said.trimmingCharacters(in: .newlines))
                    : .failure(.init(wrong.replacingOccurrences(of: "cx: ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)))
            } catch { r = .failure(.init(error.localizedDescription)) }
            await MainActor.run { then(r) }
        }
    }

    /// What `cx cp` says of a copy that the user has stopped.
    static let stopped = "stopped"

    /// Copies files to another machine, or to this Mac, and gives where each
    /// went, in order.
    static func carry(_ cargo: Cargo, to host: String?, transfer: Transfer? = nil, then: @escaping @MainActor (Result<[String], CxSocket.Failure>) -> Void) {
        let lots = cargo.lots
        guard lots.count > 1 else { return carry(lot: cargo, to: host, transfer: transfer, then: then) }
        Task {
            var there: [String: String] = [:]
            for lot in lots {
                let r = await withCheckedContinuation { c in carry(lot: lot, to: host, transfer: transfer) { c.resume(returning: $0) } }
                guard case .success(let paths) = r, transfer?.isCancelled != true else { return then(r) }
                there.merge(zip(lot.paths, paths)) { $1 }
            }
            then(.success(cargo.paths.compactMap { there[$0] }))
        }
    }
    private static func carry(lot cargo: Cargo, to host: String?, transfer: Transfer?, then: @escaping @MainActor (Result<[String], CxSocket.Failure>) -> Void) {
        // A folder for each: two screenshots of one name both stay.
        let drop = UUID().uuidString.prefix(8).lowercased()
        // `cxd` clears old ones away, on any machine.
        let to = (host.map { "\($0):~" } ?? InstanceState.userHome) + "/.cache/conterm-x/uploads/\(drop)/"
        cx(["cp", "-r", "--wait"] + cargo.paths.map { (cargo.host.map { $0 + ":" } ?? "") + $0 } + [to], transfer: transfer) { r in
            then(r.map { $0.split(separator: "\n").map(String.init) })
        }
    }

    /// What an image in a block's view is made of.
    static func picture(_ p: BlockView.Part, on host: String?) async throws -> Data {
        if let d = p.data { return Data(base64Encoded: d) ?? Data() }
        guard let file = p.file, file.hasPrefix("/") else { throw CxSocket.Failure("There is no image") }
        guard let host else {
            return try await Task.detached(priority: .userInitiated) {
                // Where a link leads, which may be a device that never ends.
                let at = URL(fileURLWithPath: file).resolvingSymlinksInPath(), about = try at.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard about.isRegularFile == true else { throw CxSocket.Failure("That is not a file") }
                guard let size = about.fileSize, size <= most else { throw CxSocket.Failure("The image is too large") }
                let from = try FileHandle(forReadingFrom: at)
                defer { try? from.close() }
                return try from.read(upToCount: most) ?? Data()
            }.value
        }
        let to = try await fetch(file, from: host)
        defer { try? FileManager.default.removeItem(at: to) }
        return try Data(contentsOf: to)
    }
    /// What is shown of another machine at most, in bytes: whoever goes through
    /// a list wants a look, and not every film that is in it.
    private nonisolated static let most = 64_000_000

    /// Copies a file here to be shown, for as long as the task runs. Who asked
    /// takes it away again.
    static func fetch(_ file: String, from host: String, as ext: String = "") async throws -> URL {
        let to = FileManager.default.temporaryDirectory.appendingPathComponent("block-\(UUID().uuidString)" + (ext.isEmpty ? "" : "." + ext))
        let transfer = Transfer()
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
                    cx(["cp", "--hidden", "--most", "\(most)", "\(host):\(file)", to.path], transfer: transfer) { r in c.resume(with: r.map { _ in }.mapError { $0 }) }
                }
            } onCancel: { transfer.cancel() }
            try Task.checkCancellation()
        } catch { try? FileManager.default.removeItem(at: to); throw error }
        return to
    }

    // MARK: What a machine asks to have opened

    /// Ports in use here for one on another machine, while the app runs.
    private static var forwards: [String: (process: Process, url: URL)] = [:]
    private static var lastOpened = Date.distantPast

    /// A page, or a file, that `cx open` was given. Only pages of the web are
    /// opened, and a file is shown in the Finder and not run: the request may
    /// be from a machine that is not this one.
    static func open(_ what: String, from host: String?, notify: @escaping @MainActor (String, String) -> Void) {
        // One that keeps asking gets one page a second.
        guard lastOpened.timeIntervalSinceNow < -1 else { return }
        lastOpened = Date()
        if what.hasPrefix("/") {
            guard let host else { return NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: what)]) }
            let name = (what as NSString).lastPathComponent
            guard !["/", ".", ".."].contains(name) else { return }
            let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            // Never over a file that is there, nor over one that comes while this
            // is on its way.
            cx(["cp", "--wait", "--keep", "\(host):\(what)", dir.path + "/"]) { r in
                switch r {
                case .success(let path): NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                case .failure(let e) where e.description == stopped: break
                case .failure(let e): notify("Couldn't copy the file", e.description)
                }
            }
            return
        }
        guard let url = webPage(what) else { return }
        guard let host, let (there, port) = localPort(url) else { NSWorkspace.shared.open(url); return }
        forward(there, port, on: host) { r in
            switch r {
            case .success(let base):
                var c = URLComponents(url: url, resolvingAgainstBaseURL: false)
                c?.host = "localhost"; c?.port = base.port
                if let u = c?.url { NSWorkspace.shared.open(u) }
            case .failure(let e): notify("Couldn't reach \(url.absoluteString)", e.description)
            }
        }
    }

    nonisolated static func webPage(_ s: String) -> URL? {
        guard let u = URL(string: s), let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https", u.host?.isEmpty == false else { return nil }
        return u
    }
    /// The port of a page that only the machine itself can open.
    nonisolated static func localPort(_ u: URL) -> (String, Int)? {
        guard let h = u.host?.lowercased(), ["localhost", "127.0.0.1", "0.0.0.0", "::1", "[::1]"].contains(h) || h.hasSuffix(".localhost") else { return nil }
        return ("localhost", u.port ?? (u.scheme == "https" ? 443 : 80))
    }

    /// Makes a port of the machine available here and gives its address.
    static func forward(_ name: String, _ port: Int, on host: String, then: @escaping @MainActor (Result<URL, CxSocket.Failure>) -> Void) {
        let key = "\(host) \(name):\(port)"
        if let f = forwards[key], f.process.isRunning { return then(.success(f.url)) }
        guard let tool = CxServer.toolPath else { return }
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = ["-S", host, "forward", "\(name):\(port)"]
        p.environment = ProcessInfo.processInfo.environment.merging(["CX_FOR_APP": "1"]) { $1 }
        p.standardOutput = out; p.standardError = err
        p.terminationHandler = { p in
            Task { @MainActor in if let f = forwards[key], f.process === p, let port = f.url.port { forwards[key] = nil; ended.send(port) } }
        }
        do { try p.run() } catch { return then(.failure(.init(error.localizedDescription))) }
        started.append(p)
        Task.detached {
            // Its one line starts with the address.
            let line = String(decoding: out.fileHandleForReading.availableData, as: UTF8.self)
            let url = line.split(separator: " ").first.flatMap { URL(string: String($0)) }
            let wrong = url == nil ? String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) : ""
            await MainActor.run {
                guard let url else { return then(.failure(.init(wrong.replacingOccurrences(of: "cx: ", with: "")))) }
                forwards[key] = (p, url)
                then(.success(url))
            }
        }
    }

    /// The ports of forwards that have ended. Anything can be at one after that.
    static let ended = PassthroughSubject<Int, Never>()

    /// A proxy for pages of the machine: what they load is fetched there. One for
    /// all of them; the process tells it from another that came after it.
    static func proxy(on host: String) async throws -> (way: ProxyConfiguration, process: Process) {
        if let p = proxies[host] {
            let (way, process) = try await p.value
            if process.isRunning { return (way, process) }
        }
        let start = Task { () throws -> (ProxyConfiguration, Process) in
            guard let tool = CxServer.toolPath else { throw CxSocket.Failure("cx is missing") }
            let p = Process(), out = Pipe(), err = Pipe(), key = UUID().uuidString
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = ["-S", host, "forward", "--pages"]
            p.environment = ProcessInfo.processInfo.environment.merging(["CX_FOR_APP": "1", "CX_PAGES_KEY": key]) { $1 }
            p.standardOutput = out; p.standardError = err
            try p.run()
            started.append(p)
            let (line, wrong) = await Task.detached {
                let line = String(decoding: out.fileHandleForReading.availableData, as: UTF8.self)
                return (line, line.isEmpty ? String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) : "")
            }.value
            guard let port = URL(string: line.trimmingCharacters(in: .whitespacesAndNewlines))?.port.flatMap({ NWEndpoint.Port(rawValue: UInt16($0)) }) else {
                throw CxSocket.Failure(wrong.replacingOccurrences(of: "cx: ", with: "").trimmingCharacters(in: .whitespacesAndNewlines))
            }
            var way = ProxyConfiguration(socksv5Proxy: .hostPort(host: "127.0.0.1", port: port))
            way.applyCredential(username: "cx", password: key)
            // Never from here instead.
            way.allowFailover = false
            return (way, p)
        }
        proxies[host] = start
        do { return try await start.value } catch { proxies[host] = nil; throw error }
    }
    private static var proxies: [String: Task<(ProxyConfiguration, Process), any Error>] = [:]
    private static var started: [Process] = []
    /// On quitting: a forward has no window to end it.
    static func stop() { for p in started where p.isRunning { p.terminate() } }
}
