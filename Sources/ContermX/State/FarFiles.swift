import AppKit
import CxCore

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

    /// Copies files to the machine and gives where each went, in order.
    static func upload(_ paths: [String], to host: String, transfer: Transfer, then: @escaping @MainActor (Result<[String], CxSocket.Failure>) -> Void) {
        // A folder for each drop: two screenshots of one name both stay.
        let to = "\(host):~/.cache/conterm-x/uploads/\(UUID().uuidString.prefix(8).lowercased())/"
        cx(["cp", "-r", "--wait"] + paths + [to], transfer: transfer) { r in then(r.map { $0.split(separator: "\n").map(String.init) }) }
    }

    /// What an image in a block's view is made of.
    static func picture(_ p: BlockView.Part, on host: String?) async throws -> Data {
        let most = 64 << 20
        if let d = p.data { return Data(base64Encoded: d) ?? Data() }
        guard let file = p.file, file.hasPrefix("/") else { throw CxSocket.Failure("There is no image") }
        guard let host else {
            return try await Task.detached(priority: .userInitiated) {
                guard let size = try FileManager.default.attributesOfItem(atPath: file)[.size] as? Int, size <= most else { throw CxSocket.Failure("The image is too large") }
                return try Data(contentsOf: URL(fileURLWithPath: file))
            }.value
        }
        let to = FileManager.default.temporaryDirectory.appendingPathComponent("block-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: to) }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
            cx(["cp", "--hidden", "\(host):\(file)", to.path]) { r in c.resume(with: r.map { _ in }.mapError { $0 }) }
        }
        return try Data(contentsOf: to)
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
            let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            // Never over a file that is there.
            let to = freeName((what as NSString).lastPathComponent, in: dir.path)
            cx(["cp", "--wait", "\(host):\(what)", to]) { r in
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

    nonisolated static func freeName(_ name: String, in dir: String) -> String {
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var path = dir + "/" + name, n = 2
        while FileManager.default.fileExists(atPath: path) {
            path = dir + "/\(stem) \(n)" + (ext.isEmpty ? "" : ".\(ext)")
            n += 1
        }
        return path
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
        p.standardOutput = out; p.standardError = err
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
    private static var started: [Process] = []
    /// On quitting: a forward has no window to end it.
    static func stop() { for p in started where p.isRunning { p.terminate() } }
}
