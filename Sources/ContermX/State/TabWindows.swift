import AppKit

/// Which tabs are out in windows of their own, and where those stand. It is
/// this app's to know, and kept apart from the layout: that is shared with
/// other Macs and phones, which have their own screens.
@MainActor
enum TabWindows {
    /// A tab gets another ID with every launch; its panes keep theirs.
    struct Out: Codable, Equatable {
        var panes: [String]
        var frame: String
    }

    private struct Record: Codable, Equatable {
        let session: String
        var out: [Out]
    }

    private nonisolated static let key = "conterm.tabWindows"
    /// Sessions end on other machines without this app hearing of it.
    nonisolated static let most = 60

    static func remembered(_ session: UUID, in store: UserDefaults = InstanceState.defaults) -> [Out] {
        records(store).first { $0.session == session.uuidString }?.out ?? []
    }

    static func remember(_ out: [Out], of session: UUID, in store: UserDefaults = InstanceState.defaults) {
        let before = records(store)
        guard before.first(where: { $0.session == session.uuidString })?.out ?? [] != out else { return }
        var all = before.filter { $0.session != session.uuidString }
        if !out.isEmpty { all.append(Record(session: session.uuidString, out: out)) }
        guard !all.isEmpty else { return store.removeObject(forKey: key) }
        store.set(try? JSONEncoder().encode(Array(all.suffix(most))), forKey: key)
    }

    static func forget(_ session: UUID, in store: UserDefaults = InstanceState.defaults) { remember([], of: session, in: store) }

    private static func records(_ store: UserDefaults) -> [Record] {
        store.data(forKey: key).flatMap { try? JSONDecoder().decode([Record].self, from: $0) } ?? []
    }

    /// Any pane does, as the others may have been closed or moved since from
    /// another device. A session with one tab is a window by itself.
    static func match(_ out: [Out], _ tabs: [Tab]) -> [(tab: Tab, frame: NSRect)] {
        guard tabs.count > 1 else { return [] }
        var taken = Set<UUID>()
        return out.compactMap { o in
            guard let tab = tabs.first(where: { tab in
                !taken.contains(tab.id) && tab.paneTree.root.leaves().contains { o.panes.contains($0.id.uuidString) }
            }) else { return nil }
            taken.insert(tab.id)
            return (tab, NSRectFromString(o.frame))
        }
    }

    // MARK: Where a window goes

    /// The pointer's place in a window it has just dropped: on the name of the
    /// tab, which is where it holds it.
    nonisolated static let grip = CGPoint(x: 150, y: 25)

    /// Under the pointer, or a step away from the window it comes from and from
    /// `others` that went the same way.
    nonisolated static func frame(_ size: CGSize, droppedAt point: CGPoint?, from home: CGRect, others: [CGRect] = [], screens: [CGRect]) -> CGRect {
        var topLeft = CGPoint(x: home.minX + 32, y: home.maxY - 32)
        if let point { topLeft = CGPoint(x: point.x - grip.x, y: point.y + grip.y) }
        else {
            while others.contains(where: { abs($0.minX - topLeft.x) < 8 && abs($0.maxY - topLeft.y) < 8 }) { topLeft.x += 32; topLeft.y -= 32 }
        }
        let frame = CGRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height)
        let at = point ?? CGPoint(x: home.midX, y: home.midY)
        return fit(frame, in: screens.first { $0.contains(at) } ?? nearest(to: at, screens))
    }

    /// Where it was, unless that is on a display that is gone.
    nonisolated static func frame(restoring frame: CGRect, from home: CGRect, screens: [CGRect]) -> CGRect {
        let title = CGRect(x: frame.minX, y: frame.maxY - 50, width: frame.width, height: 50)
        if screens.contains(where: { let seen = $0.intersection(title); return seen.width >= 120 && seen.height >= 20 }) { return frame }
        return fit(frame, in: nearest(to: CGPoint(x: home.midX, y: home.midY), screens))
    }

    private nonisolated static func nearest(to p: CGPoint, _ screens: [CGRect]) -> CGRect? {
        screens.min { hypot($0.midX - p.x, $0.midY - p.y) < hypot($1.midX - p.x, $1.midY - p.y) }
    }

    private nonisolated static func fit(_ frame: CGRect, in screen: CGRect?) -> CGRect {
        guard let screen else { return frame }
        let size = CGSize(width: min(frame.width, screen.width), height: min(frame.height, screen.height))
        // The top stays in reach before the bottom does.
        return CGRect(x: min(max(frame.minX, screen.minX), screen.maxX - size.width),
                      y: min(max(frame.maxY - size.height, screen.minY), screen.maxY - size.height),
                      width: size.width, height: size.height)
    }

    /// Far enough from the tabs that it was no slip of the hand.
    nonisolated static func isPulledOut(_ point: CGPoint, of tabs: CGRect) -> Bool { !tabs.insetBy(dx: -40, dy: -40).contains(point) }
}
