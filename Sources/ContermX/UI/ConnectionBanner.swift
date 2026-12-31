import CxCore
import SwiftUI

/// The panes that are cut off from their machine, for what shows a pane without
/// drawing it.
@MainActor
final class CutOffPanes: ObservableObject {
    static let shared = CutOffPanes()
    @Published private(set) var all: [UUID: Cx.Link] = [:]
    /// Why their machines can't be reached.
    @Published private(set) var reasons: [UUID: String] = [:]
    func set(_ id: UUID, _ link: Cx.Link?) {
        guard all[id] != link else { return }
        all[id] = link
        if link == nil { reasons[id] = nil }
    }
    func explain(_ id: UUID, _ reason: String) { if reasons[id] != reason { reasons[id] = reason } }
    func contains(_ tab: Tab) -> Bool { !all.isEmpty && tab.paneTree.root.leaves().contains { all[$0.id] != nil } }
    /// It is tried again, and not only slow to answer.
    static func isWaiting(_ link: Cx.Link?) -> Bool { link == .connecting || link == .waiting }
}

/// Another machine is being reached again.
struct LinkMark: View {
    var size: CGFloat = 18
    var body: some View { DotMotion(.twist, size: Theme.ui(size)) }
}

/// Over a pane that takes nothing now: what it shows is from before. The pill
/// says why, and the window's banner with whom.
struct PaneVeil: View {
    @ObservedObject var pane: Pane
    @State private var isDown = false

    var body: some View {
        ZStack {
            if isDown { RoundedRectangle(cornerRadius: Theme.paneCorner, style: .continuous).fill(.black.opacity(0.4)).transition(.opacity) }
        }
        .allowsHitTesting(false)
        .task(id: pane.isWaiting) {
            let waits = pane.isWaiting
            if waits, (try? await Task.sleep(for: ConnectionBanner.patience)) == nil { return }
            withAnimation(Theme.Spring.snappy) { isDown = waits }
        }
    }
}

/// The panes of a tab that wait for their machine.
struct Outage: Equatable {
    let tab: UUID, panes: Set<UUID>
    /// Each once, as the panes come.
    let machines: [String]

    @MainActor init?(_ tab: Tab, _ links: [UUID: Cx.Link], host: (Pane) -> String?) {
        let waiting = tab.paneTree.root.leaves().filter { CutOffPanes.isWaiting(links[$0.id]) }
        guard !waiting.isEmpty else { return nil }
        self.tab = tab.id
        panes = Set(waiting.map(\.id))
        machines = waiting.compactMap(host).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// What came of it, when none of them waits any more. nil when there is nothing
    /// to say: the panes are gone, or another tab is in front.
    @MainActor func end(in tab: Tab) -> Swarm.Form? {
        let links = tab.id == self.tab ? tab.paneTree.root.leaves().filter { panes.contains($0.id) }.map(\.link) : []
        return links.contains(.lost) ? .lost : links.contains(.connected) ? .connected : nil
    }

    /// Why, below a line that has the machine's name already.
    static func reason(_ error: String, of name: String) -> String {
        let said = error.hasPrefix(name + " ") ? "It" + error.dropFirst(name.count) : error.prefix(1).uppercased() + error.dropFirst()
        // One that ends with a command to run, or with another program's words, stays as it is.
        return said.contains(":") || said.hasSuffix(".") ? said : said + "."
    }
}

/// At the bottom of the window, once for all panes in front that wait for their
/// machine: which it is, why, and what a key does meanwhile.
struct ConnectionBanner: View {
    /// Most answer at once; those shouldn't flash.
    static let patience = Duration.milliseconds(300)

    let tab: Tab
    @ObservedObject var tree: PaneTree
    @ObservedObject private var links = CutOffPanes.shared
    @ObservedObject private var hosts = RemoteHosts.shared
    @EnvironmentObject private var state: AppState
    @State private var shown: Outage?
    @State private var form = Swarm.Form.connecting
    /// Closed by hand, until the next time.
    @State private var isHidden = false
    @Environment(\.accessibilityReduceMotion) private var still

    /// Under the picture of a session that is on its way, nobody sees it.
    private var now: Outage? { state.isArriving ? nil : Outage(tab, links.all) { state.host(of: $0) } }

    var body: some View {
        ZStack {
            if let shown, !isHidden {
                ConnectionCard(machines: shown.machines, form: form, reason: reason(shown), typing: typing(shown)) {
                    withAnimation(Theme.Spring.snappy) { isHidden = true }
                }
                .frame(maxWidth: Theme.ui(620))
                .padding(Theme.ui(20))
                .transition(still ? .opacity : .offset(y: 28).combined(with: .scale(scale: 0.95, anchor: .bottom)).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .task(id: now) {
            if let now {
                if shown == nil {
                    guard (try? await Task.sleep(for: Self.patience)) != nil else { return }
                    isHidden = false
                }
                withAnimation(Theme.Spring.bouncy) { (shown, form) = (now, .connecting) }
            } else if let shown {
                if let end = shown.end(in: tab) {
                    withAnimation(Theme.Spring.snappy) { form = end }
                    guard (try? await Task.sleep(for: .seconds(1.4))) != nil else { return }
                }
                withAnimation(Theme.Spring.snappy) { self.shown = nil }
            }
        }
    }

    /// What one of the panes heard, or else the app itself, which asks too.
    private func reason(_ outage: Outage) -> String? {
        guard form == .connecting, outage.machines.count == 1, let host = outage.machines.first else { return nil }
        let own = tree.root.leaves().lazy.compactMap { outage.panes.contains($0.id) ? links.reasons[$0.id] : nil }.first
        return (own ?? hosts.hosts[host]?.error).map { Outage.reason($0, of: MachineName.text(host)) }
    }

    /// What becomes of a key. An editor takes none to try again.
    private func typing(_ outage: Outage) -> ConnectionCard.Typing {
        guard let pane = tree.activePane, outage.panes.contains(pane.id) else { return .elsewhere }
        return pane.content is EditorHost ? .lost : .triesAgain
    }
}

private struct ConnectionCard: View {
    /// Whether a key reaches a pane that waits, and what it does there.
    enum Typing { case elsewhere, lost, triesAgain }

    let machines: [String]
    let form: Swarm.Form
    let reason: String?
    let typing: Typing
    let hide: () -> Void
    @State private var takesLong = false

    private var title: String {
        let names = ListFormatter.localizedString(byJoining: machines.map(MachineName.text))
        return switch form {
        case .connected: "Connected to \(names)"
        case .lost: "Not connected to \(names)"
        default: "Reconnecting to \(names)…"
        }
    }

    private var hint: String? {
        guard form == .connecting, typing != .elsewhere else { return nil }
        return takesLong && typing == .triesAgain ? "What you type isn’t sent. Any key tries again now." : "What you type isn’t sent."
    }

    var body: some View {
        HStack(spacing: Theme.ui(18)) {
            DotMark(size: Theme.ui(54), form: form, label: title)
            VStack(alignment: .leading, spacing: Theme.ui(3)) {
                Text(title).font(.system(size: Theme.ui(18), weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Group {
                    if let reason { Text(reason).lineLimit(3) }
                    if let hint { Text(hint).lineLimit(2) }
                }
                .font(.system(size: Theme.ui(14)))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .contentTransition(.interpolate)
            .accessibilityHidden(true)
            GlassButton(symbol: "xmark", help: "Hide until the next time", size: Glass.chip, action: hide)
        }
        .padding(.leading, Theme.ui(20)).padding(.trailing, Theme.ui(16)).padding(.vertical, Theme.ui(16))
        .glassPanel()
        .animation(Theme.Spring.snappy, value: reason)
        .task {
            guard (try? await Task.sleep(for: .seconds(8))) != nil else { return }
            withAnimation(Theme.Spring.snappy) { takesLong = true }
        }
        .onChange(of: title, initial: true) { AccessibilityNotification.Announcement([title, reason, hint].compactMap { $0 }.joined(separator: " ")).post() }
    }
}
