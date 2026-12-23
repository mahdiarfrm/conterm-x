import AppKit
import Sparkle

/// Updates over the air. Sparkle checks the feed, downloads, verifies and
/// swaps the app; this is what the user sees of it, in the app's own pill and
/// panels. A check never interrupts, and nothing is installed unasked.
///
/// The app isn't notarized, so what makes an update trustworthy is the EdDSA
/// signature over it, checked against the key in Info.plist. Without a key
/// there are no updates and nothing in the interface offers any.
@MainActor
final class UpdateChecker: NSObject, ObservableObject {
    static let shared = UpdateChecker()

    struct Release: Equatable {
        let version: String
        let notes: String
        /// The page about it.
        let page: URL?
        /// Nothing to install, only something to read.
        let isOnlyNews: Bool
    }

    enum Phase: Equatable {
        case idle
        case checking
        case available          // `latest` is set
        case downloading
        case installing
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var latest: Release?

    /// There is an update to offer, or one under way.
    var wantsAttention: Bool {
        switch phase {
        case .available, .downloading, .installing: true
        default: false
        }
    }

    /// Whether this copy updates itself. One that runs beside the real app,
    /// for a test, only does with a feed of its own.
    static let isOffered = offers(key: Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
                                  isTest: InstanceState.isolated || AppDelegate.inBackground, testFeed: testFeed)

    nonisolated static func offers(key: String?, isTest: Bool, testFeed: String?) -> Bool {
        guard let key, Data(base64Encoded: key)?.count == 32 else { return false }
        return !isTest || testFeed != nil
    }

    private nonisolated static let testFeed: String? = InstanceState.isolated
        ? ProcessInfo.processInfo.environment["CONTERM_UPDATE_FEED"] : nil

    /// The installer is about to quit the app: that takes no question.
    private(set) var isRelaunching = false

    /// Whether what opens after the update is the same instance. A copy with a
    /// state of its own, given by the environment, would open as the real app;
    /// unless its bundle sets that environment.
    private static let keepsIsolation = !InstanceState.isolated
        || (Bundle.main.object(forInfoDictionaryKey: "LSEnvironment") as? [String: String])?["CONTERM_STATE_HOME"] != nil

    private var updater: SPUUpdater?
    /// What Sparkle waits for while an update is on offer.
    private var answer: ((SPUUserUpdateChoice) -> Void)?
    private var offered = Date.distantPast
    private var staleTimer: Timer?
    /// The user asked for this check, so its result is worth a panel.
    private var isAsked = false

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0"
    }

    /// Starts Sparkle, which checks once a day while `automatic`.
    func start(automatic: Bool) {
        guard Self.isOffered, updater == nil else { return }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        do { try updater.start() } catch { return clog("updates are off: \(error.localizedDescription)") }
        updater.automaticallyDownloadsUpdates = false
        updater.automaticallyChecksForUpdates = automatic
        self.updater = updater
        // An offer nobody answers would keep Sparkle from looking further.
        let timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            MainActor.assumeIsolated { UpdateChecker.shared.dropStaleOffer() }
        }
        timer.tolerance = 600
        staleTimer = timer
    }

    var checksAutomatically: Bool {
        get { updater?.automaticallyChecksForUpdates ?? false }
        set { updater?.automaticallyChecksForUpdates = newValue }
    }

    /// The command in the menu and in Settings: always says what it found.
    func check() {
        switch phase {
        case .available: promptInstall()
        case .idle: updater?.checkForUpdates()
        default: break
        }
    }

    private func dropStaleOffer() {
        guard phase == .available, Date().timeIntervalSince(offered) > 86_400 else { return }
        reply(.dismiss)
        phase = .idle
    }

    private func reply(_ choice: SPUUserUpdateChoice) {
        let answer = answer
        self.answer = nil
        answer?(choice)
    }

    /// Shown by the toolbar pill, and by a check the user asked for.
    func promptInstall() {
        guard let latest else { return }
        let install = latest.isOnlyNews ? "Read More" : "Install"
        DropAlert(
            topic: "Update",
            title: "Conterm X \(latest.version) is available",
            message: "You have \(currentVersion). The app opens again by itself, and your shells keep running.",
            detail: latest.notes.isEmpty ? nil : String(latest.notes.prefix(600)),
            buttons: latest.page == nil || latest.isOnlyNews ? [install, "Later"] : [install, "Release Notes", "Later"]
        ).ask { [weak self] choice in
            guard let self else { return }
            if choice == 0, !latest.isOnlyNews {
                // The offer in the panel may have gone since.
                guard self.phase == .available, self.answer != nil else { return self.check() }
                self.phase = .downloading
                self.reply(.install)
            } else if choice == 0 || choice == 1, let page = latest.page {
                NSWorkspace.shared.open(page)
            }
        }
    }

    /// CONTERM_PREVIEW_UPDATE shows the pill without a release: nothing is
    /// downloaded or replaced.
    func showPreview(phase: Phase = .available) {
        latest = Release(version: currentVersion, notes: "", page: URL(string: "https://github.com/mahdiarfrm/conterm-x/releases"), isOnlyNews: false)
        self.phase = phase
    }

    private func alert(_ title: String, _ message: String, tone: DropAlert.Tone = .neutral) {
        DropAlert(topic: "Updates", title: title, message: message, tone: tone).ask()
    }
}

extension UpdateChecker: SPUUpdaterDelegate {
    func feedURLString(for updater: SPUUpdater) -> String? { Self.testFeed }
}

extension UpdateChecker: SPUUserDriver {
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(.init(automaticUpdateChecks: checksAutomatically, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        isAsked = true
        phase = .checking
    }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        latest = Release(version: item.displayVersionString, notes: item.itemDescription ?? "", page: item.infoURL,
                         isOnlyNews: item.isInformationOnlyUpdate)
        answer = reply
        offered = Date()
        phase = .available
        if isAsked { isAsked = false; promptInstall() }
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        acknowledgement()
        if isAsked { alert("You're up to date", "Conterm X \(currentVersion) is the latest version.") }
        settle()
    }

    /// Of a check that runs by itself, Sparkle says nothing here.
    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        acknowledgement()
        clog("update: \(error)")
        if Self.isForged(error) {
            alert("Update blocked", "It isn't signed with Conterm X's key, so nothing was installed.", tone: .bad)
        } else if isAsked {
            alert("Couldn't check for updates", error.localizedDescription, tone: .warn)
        } else {
            alert("Update failed", error.localizedDescription, tone: .bad)
        }
        settle()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) { phase = .downloading }
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showDownloadDidStartExtractingUpdate() { phase = .installing }
    func showExtractionReceivedProgress(_ progress: Double) {}

    /// The user agreed to both before the download.
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        phase = .installing
        isRelaunching = true
        guard Self.keepsIsolation else {
            // Dismissed, it is installed once the app has quit.
            reply(.dismiss)
            isRelaunching = true
            return NSApp.terminate(nil)
        }
        reply(.install)
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        phase = .installing
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func dismissUpdateInstallation() { settle() }
    func showUpdateInFocus() { if phase == .available { promptInstall() } }

    /// Sparkle wraps the reason in the step that failed.
    nonisolated static func isForged(_ error: any Error) -> Bool {
        let e = error as NSError
        if e.domain == SUSparkleErrorDomain, [SUError.signatureError, .validationError].contains(where: { Int($0.rawValue) == e.code }) { return true }
        return e.underlyingErrors.contains(where: isForged)
    }

    private func settle() {
        answer = nil
        isAsked = false
        isRelaunching = false
        phase = .idle
    }
}
