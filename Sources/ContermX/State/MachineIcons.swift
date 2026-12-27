import CxCore
import SwiftUI

/// The symbol beside each machine's name: what its server says it runs on,
/// unless the user chose another.
@MainActor
final class MachineIcons: ObservableObject {
    static let shared = MachineIcons()
    @Published private var chosen: [String: String]
    /// Kept, so that a machine that is off has its symbol too.
    @Published private var known: [String: String]
    private var asked: Set<String> = []

    private static let chosenKey = "conterm.machineIcons", knownKey = "conterm.machineKinds"

    private init() {
        chosen = InstanceState.defaults.dictionary(forKey: Self.chosenKey) as? [String: String] ?? [:]
        known = InstanceState.defaults.dictionary(forKey: Self.knownKey) as? [String: String] ?? [:]
    }

    /// This Mac under the empty name.
    private static func id(_ host: String?) -> String { host ?? "" }

    func kind(_ host: String?) -> MachineKind {
        choice(host) ?? found(host)
    }

    func choice(_ host: String?) -> MachineKind? { chosen[Self.id(host)].flatMap(MachineKind.init(rawValue:)) }

    private func found(_ host: String?) -> MachineKind {
        if let k = known[Self.id(host)].flatMap(MachineKind.init(rawValue:)), k != .other { return k }
        return host.map { MachineKind(name: CxRemote.display($0)) ?? .other } ?? .desktop
    }

    func symbol(_ host: String?) -> String { kind(host).symbol }

    /// Nil goes back to what was found.
    func choose(_ kind: MachineKind?, for host: String?) {
        chosen[Self.id(host)] = kind?.rawValue
        InstanceState.defaults.set(chosen, forKey: Self.chosenKey)
    }

    /// Once for each launch: hardware changes, but seldom.
    func learn(_ host: String?) {
        guard asked.insert(Self.id(host)).inserted else { return }
        let take: @MainActor (MachineKind?) -> Void = { [self] kind in
            guard let kind else { return }
            known[Self.id(host)] = kind.rawValue
            InstanceState.defaults.set(known, forKey: Self.knownKey)
        }
        if let host {
            RemoteHosts.shared.send(.init(op: .server), to: host) { [self] r in
                if case .success(let r) = r { take(r.server?.kind) } else { asked.remove(host) }
            }
        } else {
            CxServer.tell(.init(op: .server)) { take($0?.server?.kind) }
        }
    }
}

extension MachineKind {
    var symbol: String {
        switch self {
        case .laptop: "macbook"
        case .mini: "macmini"
        case .studio: "macstudio"
        case .desktop: "desktopcomputer"
        case .server: "server.rack"
        case .cloud: "cloud"
        case .other: "globe"
        }
    }

    var name: String {
        switch self {
        case .laptop: "Laptop"
        case .mini: "Mac mini"
        case .studio: "Mac Studio"
        case .desktop: "Desktop"
        case .server: "Server"
        case .cloud: "Cloud"
        case .other: "Globe"
        }
    }
}

/// The choice of a machine's symbol, for a menu.
struct MachineIconMenu: View {
    let host: String?
    @ObservedObject private var icons = MachineIcons.shared

    var body: some View {
        Picker("Icon", selection: .init(get: { icons.choice(host) }, set: { icons.choose($0, for: host) })) {
            Text("Automatic").tag(MachineKind?.none)
            ForEach(MachineKind.allCases, id: \.self) { Label($0.name, systemImage: $0.symbol).tag(MachineKind?.some($0)) }
        }
        .pickerStyle(.menu)
    }
}

/// A machine's symbol and name.
struct MachineName: View {
    let host: String?
    @ObservedObject private var icons = MachineIcons.shared

    static func text(_ host: String?) -> String { host.map(CxRemote.display) ?? "This Mac" }

    var body: some View { Label(Self.text(host), systemImage: icons.symbol(host)) }
}
