import AppKit
import CxCore
import SwiftUI

/// Who has the keyboard, and which terminals are drawn at all.
extension AppState {
    /// Test copies are looked at in pictures, also while the display is off.
    static let isAlwaysSeen = ProcessInfo.processInfo.environment["CONTERM_SEEN"] != nil
    private var isWindowSeen: Bool { Self.isAlwaysSeen || ownWindow?.occlusionState.contains(.visible) ?? true }

    func syncSurfaceOcclusion() {
        let windowVisible = isWindowSeen
        occlusionGeneration &+= 1
        if windowVisible {
            applySurfaceVisibility(windowVisible: true)
            return
        }
        // occlusionState briefly drops `.visible` for transient system
        // overlays — notably the green traffic-light tiling menu's
        // full-window preview. Pausing the renderer there blanks the
        // active terminal (translucent panes show the desktop through the
        // glass). Defer the pause and re-check: only a window that's still
        // hidden after a short settle is genuinely occluded (covered,
        // minimized, off-space) and worth pausing for battery.
        clog("conterm: window occluded — pause deferred 0.35s")
        let gen = occlusionGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.occlusionGeneration == gen else { return }
                let stillHidden = !self.isWindowSeen
                clog("conterm: occlusion re-check stillHidden=\(stillHidden)")
                self.applySurfaceVisibility(windowVisible: !stillHidden)
            }
        }
    }

    func applySurfaceVisibility(windowVisible: Bool) {
        logVisibilityInputs(windowVisible: windowVisible)
        // Those of a tab that is out are for its own window to say.
        for tab in tabs where !isAway(tab) {
            let visible = windowVisible && tab.id == selectedID
            let zoomed = tab.paneTree.zoomed
            for pane in tab.paneTree.root.leaves() {
                pane.content?.setVisible(visible && (zoomed == nil || zoomed == pane.id))
            }
        }
    }

    /// Record what this sync is about to decide from, but only when it
    /// changes at least one pane. Every pause of a visible pane has a
    /// reason among these inputs; the log line pairs with the
    /// `surface PAUSED` line each controller writes.
    func logVisibilityInputs(windowVisible: Bool) {
        guard DiagnosticLog.isEnabled else { return }
        let changes = tabs.contains { tab in
            guard !isAway(tab) else { return false }
            let visible = windowVisible && tab.id == selectedID
            return tab.paneTree.root.leaves().contains { pane in
                guard let ctrl = pane.controller else { return false }
                let zoomed = tab.paneTree.zoomed
                return (visible && (zoomed == nil || zoomed == pane.id)) != ctrl.isVisible
            }
        }
        guard changes else { return }
        clog("conterm: visibility sync window=\(windowVisible) "
             + "selected=\(selectedID.map { String($0.uuidString.prefix(8)) } ?? "none") "
             + "asleep=\(PowerState.shared.isAsleep)")
    }

    /// Force a fresh frame for every on-screen surface. Used on wake:
    /// the renderer was paused across sleep, so its last presented frame
    /// is stale until cell content next changes.
    func forceRedrawVisibleSurfaces() {
        guard isWindowSeen else { return }
        for tab in tabs {
            // The selected tab, plus any pane mounted away in a dock or a
            // floating window — a terminal docked from another tab is on
            // screen too, and leaving it out of the post-wake redraw left it
            // holding a frame from before the machine slept.
            let onScreen = tab.id == selectedID && !isAway(tab)
            for pane in tab.paneTree.root.leaves()
            where onScreen {
                pane.controller?.draw()
            }
        }
    }

    /// Walks down to the active tab → active pane → SurfaceView and
    /// pulls AppKit's first-responder there. After a split, the new
    /// pane's SurfaceView may not be mounted in the window yet by the
    /// time we first run, so we retry frequently for the first 300ms,
    /// then sparser checks at
    /// 500ms / 800ms / 1200ms to re-claim focus if something steals
    /// it (e.g. a stray becomeFirstResponder during the rebuild).
    /// Without these guards, typing immediately after ⌘D sometimes
    /// produces the macOS no-first-responder "blip" sound.
    func focusActiveSurface() {
        // Capture the current activePaneID so we can verify it
        // hasn't changed by the time a delayed verification fires
        // (otherwise we'd fight focus changes from selectTab,
        // tap-on-pane, etc.).
        guard let tab = selectedTab else { return }
        let targetPaneID = tab.paneTree.activePaneID
        // Tight burst for the first ~300ms covering SwiftUI rebuild,
        // then sparser verifications to catch stolen focus.
        let checkpoints: [TimeInterval] = [
            0, 0.03, 0.06, 0.10, 0.15, 0.22, 0.30,
            0.50, 0.80, 1.20,
        ]
        for delay in checkpoints {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.tryClaimFocus(targetPaneID: targetPaneID)
            }
        }
    }

    /// Something lies over the terminals and has the keyboard. Whatever is new
    /// belongs here, or what is typed goes on into the shell under it.
    var isCovered: Bool {
        paletteOpen || searchOpen || setupWizardVisible || settingsOpen || notificationsOpen || tailnetOpen || briefingOpen
            || agentCenterOpen || switcher.isOpen || tabOverview.isOpen || crossing.way != nil
            || sessionPanel != nil || agentTools != nil || dropAlert != nil
            || renameTarget != nil || renameGroupID != nil || renameSession != nil
    }

    /// The terminal gives the keyboard up; a field that has it already keeps it.
    func releaseTerminal() {
        // Or the text of a command's output in an editor, which can be selected.
        var view = ownWindow?.firstResponder as? NSView
        while let v = view, !(v is Ghostty.SurfaceView || v is EditorView) { view = v.superview }
        if view != nil { ownWindow?.makeFirstResponder(nil) }
    }

    func tryClaimFocus(targetPaneID: UUID) {
        // A retry of the last close can come after something else has opened.
        if isCovered { return }
        // With its session over, the keyboard is the next one's by now.
        guard closeOutcome == .detach else { return }
        guard let tab = selectedTab,
              // Bail if the active pane changed mid-retry — don't
              // fight against legitimate focus changes.
              tab.paneTree.activePaneID == targetPaneID,
              let pane = tab.paneTree.activePane else { return }
        guard let content = pane.content, content.paneView.window?.isKeyWindow == true || AppDelegate.inBackground else { return }
        content.takeFocus()
    }
}
