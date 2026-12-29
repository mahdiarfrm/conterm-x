import AppKit
import Combine
import SwiftUI

/// What was said since the user last looked, by the pane that said it: an agent
/// asks something or has finished, a long command has ended. A sound alone
/// doesn't tell where it came from, so the place of the pane shows it until the
/// pane is looked at.
@MainActor
final class News: ObservableObject {
    static let shared = News()

    struct Word: Identifiable, Equatable {
        /// By what it matters to the user.
        enum Tone: Int { case done, failed, asks }
        let id = UUID()
        var date = Date()
        let place: PanePlace?
        let tool: AgentTool
        /// "Claude needs you", and what it was asked for.
        let title: String, about: String
        /// Where, in words.
        var whereabouts: String?
        let tone: Tone
        /// What stands under the title.
        var more: String { [about, whereabouts ?? ""].filter { !$0.isEmpty }.joined(separator: " · ") }
    }

    @Published private(set) var unseen: [UUID: Word] = [:]
    /// On their way there across the window: the place lights up as they land.
    @Published private(set) var arriving: Set<UUID> = []
    /// Those the lists of agents have caught up with. Until then these show what
    /// was before, which would take a word back as soon as it is said.
    private var confirmed: Set<UUID> = []
    /// How long they may take for it. What they don't bear out by then has ended or
    /// was answered at once.
    nonisolated static let patience = 6.0
    private var watch: Set<AnyCancellable> = []
    private var glance: Task<Void, Never>?

    init() {
        for name in [NSApplication.didBecomeActiveNotification, NSWindow.didBecomeKeyNotification] {
            NotificationCenter.default.publisher(for: name).sink { [weak self] _ in MainActor.assumeIsolated { self?.look() } }.store(in: &watch)
        }
    }

    /// Whether someone is there to see it. A test copy in the background says so
    /// itself.
    var isWatched = { NSApp?.isActive == true }
    private var front: AppState? { isWatched() ? (NSApp?.delegate as? AppDelegate)?.frontTerminal?.state : nil }

    func isOnShow(_ pane: UUID) -> Bool { front?.panesOnShow.contains { $0.id == pane } == true }

    func tell(_ n: AppNotification, _ tone: Word.Tone) {
        let front = front
        if let pane = front?.panesOnShow.first(where: { $0.id == n.pane?.pane }) { return pane.ring = .init(tone: tone) }
        let word = Word(place: n.pane, tool: n.tool, title: n.title, about: n.message, whereabouts: n.place, tone: tone)
        keep(word)
        guard let front, !front.isQuick else { return }
        if let pane = word.place?.pane { arriving.insert(pane) }
        front.signals.show(word, in: front)
        AccessibilityNotification.Announcement([word.title, word.about, word.whereabouts].compactMap { $0 }.joined(separator: ", ")).post()
    }

    /// They waited before anybody was there to be told: it is shown and not said.
    func found(waiting agents: [NeedsYou.Agent]) {
        for a in agents where unseen[a.id] == nil && !isOnShow(a.id) {
            keep(Word(place: a.place, tool: a.tool, title: "\(a.tool.displayName) needs you", about: a.about == a.tool.displayName ? "" : a.about,
                      whereabouts: a.whereabouts, tone: .asks))
        }
    }

    func keep(_ word: Word) {
        guard let pane = word.place?.pane else { return }
        unseen[pane] = word
        confirmed.remove(pane)
        // Nothing else may change for long.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.patience))
            if let self, unseen[pane] == word, !confirmed.contains(pane) { NeedsYou.shared.refresh() }
        }
    }

    func arrived(_ word: Word) {
        if let pane = word.place?.pane { arriving.remove(pane) }
        look()
    }

    // MARK: Seen

    /// What the front window shows is seen, once it has been there for a moment.
    func look() {
        guard !unseen.isEmpty else { return }
        glance?.cancel()
        glance = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, let front = self.front else { return }
            for pane in front.panesOnShow {
                guard let word = self.unseen[pane.id], !self.arriving.contains(pane.id) else { continue }
                self.forget(pane.id)
                pane.ring = .init(tone: word.tone)
            }
        }
    }

    /// The list of all has been read. A question stays until it is answered or
    /// its pane is looked at.
    func hasRead() {
        for (pane, word) in unseen where word.tone != .asks { forget(pane) }
    }

    /// Takes back what no longer holds: the question was answered somewhere else,
    /// the agent works again, or the pane has ended. Of `silent` machines, which
    /// can't be reached now, nothing is known.
    func settle(known: Set<UUID>, waits: Set<UUID>, works: Set<UUID>, silent: Set<String> = [], now: Date = Date()) {
        for (pane, word) in unseen where word.place?.host.map(silent.contains) != true {
            if known.contains(pane) && (word.tone == .asks ? waits.contains(pane) : !works.contains(pane)) { confirmed.insert(pane) }
            else if confirmed.contains(pane) || now.timeIntervalSince(word.date) >= Self.patience { forget(pane) }
        }
    }

    private func forget(_ pane: UUID) {
        unseen[pane] = nil
        confirmed.remove(pane)
    }

    // MARK: Asking

    /// The word of these panes that matters most, and of those the newest.
    func word(of panes: some Sequence<UUID>) -> Word? { Self.first(panes.compactMap { unseen[$0] }) }
    func word(of s: [String]) -> Word? { word(of: s.compactMap(UUID.init(uuidString:))) }

    /// Of what isn't in this window.
    func elsewhere(than state: AppState) -> Word? {
        guard !unseen.isEmpty else { return nil }
        let here = Set(state.keeper.tabs.flatMap { $0.paneTree.root.leaves().map(\.id) })
        return word(of: unseen.keys.filter { !here.contains($0) && !arriving.contains($0) })
    }

    nonisolated static func first(_ words: [Word]) -> Word? { words.max { ($0.tone.rawValue, $0.date) < ($1.tone.rawValue, $1.date) } }
}

extension AppState {
    /// The panes that can be seen in this window now.
    var panesOnShow: [Pane] {
        guard !(setupWizardVisible || launchOverlayVisible || settingsOpen || tabOverview.isOpen || crossing.way != nil),
              let tab = selectedTab, !isAway(tab) else { return [] }
        let tree = tab.paneTree
        return tree.root.leaves().filter { tree.zoomed == nil || tree.zoomed == $0.id }
    }
}
