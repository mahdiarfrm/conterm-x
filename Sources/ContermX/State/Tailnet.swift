import CxCore
import Foundation

/// The user's machines on their Tailscale network, and whether this one lets
/// them in. Asked for when something shows it, never on a timer.
@MainActor
final class TailnetModel: ObservableObject {
    static let shared = TailnetModel()

    struct Machine: Identifiable, Equatable, Sendable {
        enum State: Sendable { case ready, closed, offline }
        var name: String
        var os: String
        var state: State
        var id: String { name }
        var host: String { Tailscale.scheme + name }
    }

    @Published private(set) var machines: [Machine] = []
    /// What the server here says of itself; nil until asked.
    @Published private(set) var here: Cx.TailnetInfo?
    @Published private(set) var problem: String?
    @Published private(set) var startsAtLogin = CxService.isInstalled
    @Published private(set) var changing = false
    private var looking = false

    var isInstalled: Bool { Tailscale.isInstalled }

    func refresh() {
        guard !looking, Tailscale.isInstalled else { return }
        looking = true
        let path = CxServer.socketPath
        Task.detached {
            let found = (try? Tailscale.status())?.peers.filter(\.canServe) ?? []
            let quick = found.map { Machine(name: $0.name, os: $0.os, state: $0.online ? .closed : .offline) }
            await MainActor.run { if self.machines.isEmpty { self.machines = quick } }
            let here = Self.ask(.init(op: .server), path)?.server?.tailnet
            let open = await withTaskGroup(of: (String, Bool).self) { group in
                for m in found where m.online {
                    group.addTask { (m.name, Tailscale.answers(m)) }
                }
                return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
            }
            let all = quick.map { m in
                var m = m
                if open[m.name] == true { m.state = .ready }
                return m
            }
            await MainActor.run {
                self.looking = false
                if self.machines != all { self.machines = all }
                if let here { self.here = here }
            }
        }
    }

    func setOpen(_ on: Bool) {
        guard CxServer.start() else { return }
        var r = Cx.Request(op: .tailnet)
        r.on = on
        // Who else was let in from the command line stays let in.
        change(r)
    }

    func setStartsAtLogin(_ on: Bool) {
        guard let tool = CxServer.toolPath else { return }
        let server = (tool as NSString).deletingLastPathComponent + "/cxd"
        changing = true
        Task.detached {
            let r = Result { try on ? CxService.install(server: server) : CxService.uninstall() }
            await MainActor.run {
                self.changing = false
                self.startsAtLogin = CxService.isInstalled
                if case .failure(let e) = r { self.problem = "\(e)" } else { self.problem = nil }
            }
        }
    }

    private func change(_ r: Cx.Request) {
        changing = true
        let path = CxServer.socketPath
        Task.detached {
            let reply = Self.ask(r, path)
            await MainActor.run {
                self.changing = false
                self.here = reply?.server?.tailnet ?? self.here
                self.problem = reply.map { $0.ok ? nil : $0.error } ?? "The server didn't answer."
            }
        }
    }

    private nonisolated static func ask(_ r: Cx.Request, _ path: String) -> Cx.Reply? {
        guard let fd = (try? CxSocket.connect(path)) ?? nil else { return nil }
        defer { close(fd) }
        return try? CxSocket.call(fd, r, timeoutMS: 10_000)
    }
}
