import AppKit
import Combine
import CxCore

/// Keeps every machine of the user's that is open on their Tailscale network
/// connected, without one having been chosen first. Only those signed in as
/// the same user: another's machine can be on the network too.
@MainActor
final class AutoConnect: ObservableObject {
    static let shared = AutoConnect()
    private static let key = "conterm.connectsMachines", hiddenKey = "conterm.hiddenMachines", askedKey = "conterm.askedToConnectMachines"

    @Published private(set) var isOn = InstanceState.defaults.bool(forKey: key)
    /// Those the user has sent away, by host.
    @Published private(set) var hidden = Set(InstanceState.defaults.stringArray(forKey: hiddenKey) ?? [])
    @Published var asks = false
    /// The machines may have been gone through before this one's state is known.
    private var opensHere = false
    private var watches: Set<AnyCancellable> = []
    private var looking: Task<Void, Never>?

    func start() {
        let net = TailnetModel.shared
        net.$machines.sink { [weak self] in self?.found($0) }.store(in: &watches)
        net.$here.sink { [weak self] in self?.openHere($0) }.store(in: &watches)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            // The network takes a moment to come back.
            .delay(for: .seconds(3), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in if self?.isOn == true { TailnetModel.shared.refresh() } }
            .store(in: &watches)
        follow()
    }

    func set(_ on: Bool) {
        isOn = on
        InstanceState.defaults.set(on, forKey: Self.key)
        opensHere = on
        if !on { RemoteHosts.shared.setAutomatic([]) }
        follow()
    }

    /// Tailscale tells nobody of a machine that comes, so it is looked for.
    private func follow() {
        looking?.cancel()
        guard isOn else { return looking = nil }
        looking = Task {
            while !Task.isCancelled {
                TailnetModel.shared.refresh()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func found(_ machines: [TailnetModel.Machine]) {
        guard isOn else { return }
        let net = TailnetModel.shared
        // Without a network nothing is found, and nothing is gone either.
        guard net.isReachable || !net.canOpen else { return }
        RemoteHosts.shared.setAutomatic(Self.wanted(machines, now: RemoteHosts.shared.automatic, hidden: hidden))
    }

    /// Those that are ready, and those that were and are still the user's: one
    /// that sleeps stays in the list and says so.
    nonisolated static func wanted(_ machines: [TailnetModel.Machine], now: Set<String>, hidden: Set<String>) -> Set<String> {
        // A name that two machines have could lead to the other one.
        let names = Dictionary(grouping: machines) { $0.name.lowercased() }
        return Set(machines.filter { m in
            m.isOwn && names[m.name.lowercased()]?.count == 1 && (m.state == .ready || now.contains(m.host))
        }.map(\.host)).subtracting(hidden)
    }

    /// Opens this machine to the user's others, once, as the switch is turned
    /// on. With other people on the list it is left to the switch that says so.
    private func openHere(_ here: Cx.TailnetInfo?) {
        guard opensHere, let here, TailnetModel.shared.canOpen else { return }
        opensHere = false
        // The value isn't set yet as this is called.
        if !here.on, here.allow.isEmpty { DispatchQueue.main.async { TailnetModel.shared.setOpen(true) } }
    }

    // MARK: One machine

    func hide(_ host: String) { keep(hidden.union([host])) }
    func unhide(_ host: String) { if hidden.contains(host) { keep(hidden.subtracting([host])) } }

    private func keep(_ all: Set<String>) {
        hidden = all
        InstanceState.defaults.set(all.sorted(), forKey: Self.hiddenKey)
    }

    // MARK: Asking

    /// Once, and only of someone who has just signed in here.
    func offer() {
        guard !isOn, !InstanceState.defaults.bool(forKey: Self.askedKey) else { return }
        InstanceState.defaults.set(true, forKey: Self.askedKey)
        asks = true
    }
}
