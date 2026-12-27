import AppKit

/// Whether ⌘ is held down by itself, long enough to be a question: which number
/// goes where. A shortcut is over before anything appears.
@MainActor
final class CommandKey: ObservableObject {
    static let shared = CommandKey()
    @Published private(set) var isHeld = false
    private var pending: Task<Void, Never>?
    private var monitor: Any?

    private init() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            self?.note(event)
            return event
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.release() }
        }
    }

    private func note(_ event: NSEvent) {
        guard event.type == .flagsChanged, event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) == .command
        else { return release() }
        pending?.cancel()
        pending = Task { [weak self] in
            guard (try? await Task.sleep(for: .milliseconds(350))) != nil else { return }
            self?.isHeld = true
        }
    }

    private func release() {
        pending?.cancel()
        if isHeld { isHeld = false }
    }
}
