import AppKit
import CxCore

/// Files on their way from a drop to the machine a pane's shell is on. The pane
/// shows how it goes, and gets their paths there typed once they arrive.
@MainActor
struct Upload {
    /// The machine they come from, if it isn't this Mac.
    var from: String?
    let paths: [String]
    let pane: Pane
    /// Where the pane is found. On show, its pill says how it went, and no
    /// message besides.
    let place: PanePlace?
    let notifications: NotificationStore?
    private let transfer = Transfer()

    init(_ cargo: Cargo, pane: Pane, at place: PanePlace?, notifications: NotificationStore?) {
        paths = cargo.paths; from = cargo.host; self.pane = pane; self.place = place; self.notifications = notifications
    }

    private var names: [String] { paths.map { ($0 as NSString).lastPathComponent } }
    private var label: String { names.count == 1 ? names[0] : "\(names.count) files" }

    /// To a machine the app has a connection with, or to this Mac.
    func overConnection(to host: String?) {
        show(.uploading)
        FarFiles.carry(.init(host: from, paths: paths), to: host, transfer: transfer) { r in
            guard !transfer.isCancelled else { return }
            switch r {
            case .success(let there): arrived(there)
            // Among the transfers, where it says so.
            case .failure(let e) where e.description == FarFiles.stopped: show(nil)
            case .failure(let e): failed(e.description)
            }
        }
    }

    /// What becomes of files dropped on a pane that names another machine.
    enum Course: Equatable {
        /// They go there with `scp`.
        case scp(SSHDial)
        /// The shell is where the pane runs after all.
        case stay
        case refused(String)
    }

    /// A pane names a machine by a title or by the folder that the far end
    /// reports, and any program can write those, also one on the far end: the
    /// files would go wherever it says. They go only where the pane's own `ssh`
    /// leads, which its server sees, and `found` is that.
    ///
    /// `said` is the `ssh` of the last title. Another host than the one found is
    /// further on, or made up.
    nonisolated static func course(_ found: Whereabouts, said: SSHDial?) -> Course {
        switch found {
        case .own: return .stay
        case .outOfReach(let why): return .refused(why + ". Nothing was sent.")
        case .reached(let way, _):
            guard let dial = SSHDial(address: way) else { return .refused("“\(way)” can’t be the name of a machine.") }
            if let said, said.host.lowercased() != dial.host.lowercased() {
                return .refused("\(said.host) is reached from \(dial.host), not from this Mac. Nothing was sent.")
            }
            return .scp(dial)
        }
    }

    func refused(_ why: String) { failed(why) }

    /// To one that the shell itself went to with `ssh`.
    func overSCP(_ dial: SSHDial) {
        let target = dial.target
        // Until the far end has said where its shell is, the folder is one of
        // this Mac, and the files go to the home folder there.
        let folder = pane.cwdIsRemote ? pane.cwd : nil
        let arguments = InstanceState.sshArguments + ["-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-q"]
            + (paths.contains(where: Self.isFolder) ? ["-r"] : []) + dial.scpFlags + paths + ["\(dial.scpTarget):\(Self.place(folder))"]
        show(.uploading)
        let id = Transfers.shared.began(label, to: target, by: transfer)
        Task {
            let (status, said) = await Self.scp(arguments, transfer)
            Transfers.shared.ended(id, status == 0 ? nil : Self.reason(said, status: status, target: target))
            guard !transfer.isCancelled else {
                show(nil)
                // `scp` writes to the file itself, also over one that was there.
                notifications?.post(tool: .generic, title: "Upload cancelled",
                                    message: "Part of \(names.joined(separator: ", ")) may be in \(folder ?? "the home folder") on \(target).")
                return
            }
            guard status == 0 else { return failed(Self.reason(said, status: status, target: target)) }
            // Quoted, a `~` would be a name; but the shell is in that folder.
            arrived(names.map { name in folder.flatMap { $0.hasPrefix("/") ? $0 + "/" + name : nil } ?? name })
            notifications?.post(tool: .generic, title: "Uploaded to \(target)", message: "\(names.joined(separator: ", ")) → \(folder ?? "~")", pane: place)
        }
    }

    /// For `scp`, which begins in the home folder. Not every server's knows `~`.
    nonisolated static func place(_ folder: String?) -> String {
        guard let folder, folder != "~" else { return "" }
        return (folder.hasPrefix("~/") ? String(folder.dropFirst(2)) : folder) + "/"
    }

    /// Or a link to one: `scp` follows those, and refuses folders without `-r`.
    private static func isFolder(_ path: String) -> Bool {
        var yes: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &yes) && yes.boolValue
    }

    private nonisolated static func scp(_ arguments: [String], _ transfer: Transfer) async -> (Int32, String) {
        clog("upload: scp " + arguments.joined(separator: " "))
        let p = Process(), errors = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/scp")
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice
        p.standardError = errors
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        transfer.began(p)
        // Before waiting for its end, which wouldn't come with the pipe full.
        let said = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        clog("upload: scp exited \(p.terminationStatus) \(said.trimmingCharacters(in: .whitespacesAndNewlines))")
        return (p.terminationStatus, said)
    }

    // MARK: How it went

    private func arrived(_ there: [String]) {
        show(.done)
        _ = pane.content?.take(files: there)
    }

    private func failed(_ why: String) {
        show(.failed)
        if !why.isEmpty { pane.clip = .init(note: why, symbol: "exclamationmark.triangle", failed: true) }
        notifications?.post(tool: .generic, title: "Copy failed", message: why, pane: place, sound: .error)
    }

    /// Nil once it was called off.
    private func show(_ phase: Pane.Upload.Phase?) {
        pane.transfers.removeAll { $0.copy === transfer }
        if phase == .uploading { pane.transfers.append((transfer, label)) }
        if let runs = pane.transfers.last {
            pane.upload = Pane.Upload(label: runs.label, phase: .uploading)
            return
        }
        guard let phase else { pane.upload = nil; return }
        let shown = Pane.Upload(label: label, phase: phase)
        pane.upload = shown
        // Unless something else was dropped since.
        DispatchQueue.main.asyncAfter(deadline: .now() + (phase == .failed ? 4 : 2.5)) { [pane] in
            if pane.upload == shown { pane.upload = nil }
        }
    }

    /// How the user last connected to a host, which has the login too.
    static func recentTarget(_ host: String) -> String {
        SSHHistory.recentTargets(limit: 50).first { $0 == host || $0.hasSuffix("@\(host)") } ?? host
    }

    /// What `scp` said first, or what to do about it where that is known. It has
    /// no terminal to ask for a password in, so all it would ask is a refusal.
    nonisolated static func reason(_ said: String, status: Int32, target: String) -> String {
        let line = said.split(whereSeparator: \.isNewline).map(String.init)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "scp exited \(status)"
        let low = line.lowercased()
        if low.contains("permission denied") || low.contains("publickey") {
            return "\(target) refused the key. Uploads can't type a password — load the key with ssh-add first."
        }
        if low.contains("could not resolve hostname") {
            return "\(target) isn't a name this Mac can reach. Connect by the name in ~/.ssh/config so the upload can follow."
        }
        if low.contains("host key verification failed") { return "\(target)'s host key isn't trusted for this login yet." }
        return line
    }

    /// Safe for any POSIX shell.
    nonisolated static func quoted(_ s: String) -> String {
        if s.range(of: #"[^A-Za-z0-9_/.\-]"#, options: .regularExpression) == nil { return s }
        return "'" + s.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
}
