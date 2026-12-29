import AppKit
import SwiftUI
import UserNotifications

/// A pane on some machine, in a window or not.
struct PanePlace: Equatable {
    let pane: UUID
    var session: String?
    /// Nil is this Mac.
    var host: String?
}

extension PanePlace {
    /// What a banner carries, for the click that may come much later.
    var userInfo: [String: String] {
        var info = ["pane": pane.uuidString]
        info["session"] = session
        info["host"] = host
        return info
    }

    init?(userInfo: [AnyHashable: Any]) {
        guard let pane = (userInfo["pane"] as? String).flatMap(UUID.init) else { return nil }
        self.init(pane: pane, session: userInfo["session"] as? String, host: userInfo["host"] as? String)
    }
}

/// One entry in the in-app notification center.
struct AppNotification: Identifiable, Equatable {
    let id = UUID()
    var tool: AgentTool
    var title: String
    var message: String
    /// Where it happened, in words, and the pane to go to.
    var place: String?
    var pane: PanePlace?
    var date: Date = Date()
    /// An agent waited for an answer.
    var asks = false
}

/// App-wide notification center, shared across all windows (created
/// once in AppDelegate, injected like ThemeCatalog). Fed by
/// agent state transitions (Claude / opencode finishing or needing
/// you). Also posts a best-effort macOS banner — but only while the
/// app is in the background, so it never nags while you're watching.
@MainActor
final class NotificationStore: ObservableObject {
    /// The one the app built, for services that run outside any window and so
    /// have nothing injected into them — the plan's engine, most of all, which
    /// fires whether or not a window is watching.
    static weak var shared: NotificationStore?

    @Published private(set) var items: [AppNotification] = []
    /// When the list was last looked at. What came since is new.
    private(set) var looked = Date()

    /// A banner was clicked: go to what it is about.
    var onOpen: (PanePlace) -> Void = { _ in }
    private var clicks: BannerClicks?

    private let isForSystem: Bool
    private let cap = 60
    /// Last OS-banner time per tool. A flapping agent (working↔needs-you)
    /// would otherwise post one banner per transition and flood Notification
    /// Center; the in-app list still records every event.
    private var lastBannerAt: [AgentTool: Date] = [:]
    private let bannerThrottle: TimeInterval = 8

    /// `system` false keeps to itself: Notification Center only answers a
    /// process with an app bundle, which tests don't have.
    init(system: Bool = true) {
        isForSystem = system
        guard system else { return }
        // On a Developer-ID build this raises the system permission prompt
        // at first launch. An ad-hoc build is refused outright
        // (UNErrorDomain 1, no prompt) — the legacy fallback in
        // `postBanner` is that build's route, so failure here is fine
        // and silent.
        UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .sound]) { _, _ in }
        Self.shared = self
        let clicks = BannerClicks { [weak self] in self?.onOpen($0) }
        self.clicks = clicks
        UNUserNotificationCenter.current().delegate = clicks
        (LegacyBanner.self as LegacyBannerPosting.Type).listen(clicks)
    }

    /// `kind` places the event in the briefing's bands. Callers that know
    /// what they are reporting say so; the rest are classified by tool,
    /// which is right for the agent transitions that make up most of them.
    func post(tool: AgentTool, briefing kind: Briefing.Kind? = nil,
              title: String, message: String, place: String? = nil, pane: PanePlace? = nil, sound: Sounds.Effect = .done) {
        let n = AppNotification(tool: tool, title: title, message: message, place: place, pane: pane, asks: sound == .attention)
        items.insert(n, at: 0)
        Briefing.shared.record(kind: kind ?? (tool == .generic ? .run : .agent),
                               title: title, message: message, tool: tool == .generic ? nil : tool)
        if items.count > cap { items.removeLast(items.count - cap) }
        Sounds.play(sound)
        News.shared.tell(n, sound == .attention ? .asks : sound == .error ? .failed : .done)
        // Banner only when the user isn't looking at Conterm X — the
        // whole point is "tell me when I've stepped away from a long
        // agent run". Frontmost → the in-app pill/center already shows
        // it, no need to interrupt.
        guard isForSystem, !NSApp.isActive else { return }
        // Rate-limit banners per tool so a flapping agent can't flood
        // Notification Center.
        let now = Date()
        if let last = lastBannerAt[tool], now.timeIntervalSince(last) < bannerThrottle { return }
        lastBannerAt[tool] = now
        postBanner(id: n.id.uuidString, title: title, message: [message, place].compactMap { $0 }.joined(separator: "\n"), pane: pane)
    }

    /// Routes a banner through UserNotifications when the app holds
    /// authorization, else through the legacy NSUserNotification center.
    /// UserNotifications needs a valid signing identity even to ask for
    /// permission — on an ad-hoc build `requestAuthorization` fails with
    /// UNErrorDomain 1 and never prompts — while a legacy deliver both
    /// presents the banner and raises the system permission prompt. The
    /// fallback is what makes banners exist at all on the shipping
    /// (ad-hoc signed) app.
    private func postBanner(id: String, title: String, message: String, pane: PanePlace?) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let authorized = settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional
            DispatchQueue.main.async {
                guard authorized else {
                    Self.legacyPost(title: title, message: message, pane: pane)
                    return
                }
                let c = UNMutableNotificationContent()
                c.title = title
                c.body = message
                c.sound = .default
                c.userInfo = pane?.userInfo ?? [:]
                UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: id,
                                          content: c, trigger: nil)) { err in
                    guard err != nil else { return }
                    DispatchQueue.main.async {
                        Self.legacyPost(title: title, message: message, pane: pane)
                    }
                }
            }
        }
    }

    private static func legacyPost(title: String, message: String, pane: PanePlace?) {
        (LegacyBanner.self as LegacyBannerPosting.Type)
            .post(title: title, message: message, userInfo: pane?.userInfo ?? [:])
    }

    func hasRead() {
        looked = Date()
        News.shared.hasRead()
    }

    /// What is new stays: it stands above what is cleared.
    func clearEarlier() {
        items.removeAll { $0.date <= looked }
        guard isForSystem else { return }
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        (LegacyBanner.self as LegacyBannerPosting.Type).clearDelivered()
    }
}

/// NSUserNotification is deprecated but remains the only banner path open
/// to a build without a real signing identity. Calls go through this
/// protocol's metatype so the deprecation stays confined to the witness
/// below instead of warning at every call site.
private protocol LegacyBannerPosting {
    static func post(title: String, message: String, userInfo: [String: String])
    static func clearDelivered()
    static func listen(_ clicks: BannerClicks)
}

private enum LegacyBanner: LegacyBannerPosting {}
extension LegacyBanner {
    @available(macOS, deprecated: 11.0)
    static func post(title: String, message: String, userInfo: [String: String]) {
        let n = NSUserNotification()
        n.title = title
        n.informativeText = message
        n.soundName = NSUserNotificationDefaultSoundName
        n.userInfo = userInfo
        NSUserNotificationCenter.default.deliver(n)
    }

    @available(macOS, deprecated: 11.0)
    static func clearDelivered() {
        NSUserNotificationCenter.default.removeAllDeliveredNotifications()
    }

    @available(macOS, deprecated: 11.0)
    static func listen(_ clicks: BannerClicks) {
        NSUserNotificationCenter.default.delegate = clicks
    }
}

/// Hears of a clicked banner from whichever centre showed it. Neither centre
/// keeps its delegate alive.
final class BannerClicks: NSObject, UNUserNotificationCenterDelegate {
    private let open: @MainActor (PanePlace) -> Void
    init(open: @escaping @MainActor (PanePlace) -> Void) { self.open = open }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        go(PanePlace(userInfo: response.notification.request.content.userInfo))
        done()
    }

    fileprivate func go(_ place: PanePlace?) {
        guard let place else { return }
        DispatchQueue.main.async { [open] in MainActor.assumeIsolated { open(place) } }
    }
}

@available(macOS, deprecated: 11.0)
extension BannerClicks: NSUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: NSUserNotificationCenter, didActivate notification: NSUserNotification) {
        go(PanePlace(userInfo: notification.userInfo ?? [:]))
    }
}
