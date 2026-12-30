import AppKit
import CxCore
import SwiftUI
import Testing
@testable import ContermX

/// What lies over a pane, and what is told there.
@MainActor @Suite struct PaneChromeTests {
    init() { _ = NSApplication.shared }

    private struct Placed: NSViewRepresentable {
        let view: NSView
        func makeNSView(context: Context) -> NSView { view }
        func updateNSView(_ view: NSView, context: Context) {}
    }

    /// It covers the whole pane, so a click that it keeps is lost to the pane.
    @Test func onlyTheChipsTakeThePointer() throws {
        let size = NSRect(x: 0, y: 0, width: 500, height: 400), reach = PaneChrome.Reach(), prefs = Preferences()
        prefs.showPaneTitleBar = true
        let window = NSWindow(contentRect: size, styleMask: [.titled], backing: .buffered, defer: false)
        let content = NSView(frame: size), below = NSView(frame: size)
        let chrome = PaneChromeHost(rootView: PaneChrome(pane: Pane(), prefs: prefs, isActive: true, isAlone: false, isZoomed: false, isHovered: false,
                                                         index: 1, dropTargeted: false, reach: reach, recomputeAgentPhase: {}))
        chrome.safeAreaRegions = []
        chrome.frame = size
        content.addSubview(below)
        content.addSubview(chrome)
        // It gets the window's state from the view it is in.
        let state = AppState(prefs: prefs, ghostty: nil, showLaunchOverlay: false)
        let outer = NSHostingView(rootView: Placed(view: content).environmentObject(state))
        outer.safeAreaRegions = []
        window.contentView = outer
        let end = Date() + 3
        while reach.row.isEmpty, Date() < end { RunLoop.main.run(until: Date() + 0.02) }
        // In the middle at the top, in the strip that a pane leaves free.
        #expect(!reach.row.isEmpty && reach.row.width < 300 && reach.row.maxY <= CGFloat(Glass.paneTop) && abs(reach.row.midX - 250) < 2)
        func hit(_ x: Double, _ fromTop: Double) -> NSView? { content.hitTest(NSPoint(x: x, y: 400 - fromTop)) }
        #expect(hit(reach.row.midX, reach.row.midY)?.isDescendant(of: chrome) == true)
        for (x, y) in [(20, Double(reach.row.midY)), (480, reach.row.midY), (250, CGFloat(Glass.paneTop) + 14), (250, 200), (20, 390)] as [(Double, Double)] {
            #expect(hit(x, y) === below, "\(x), \(y)")
        }
    }
}

@MainActor @Suite struct HeldRowTests {
    private final class Seen { var at: CGFloat = 0 }
    private struct Row: View {
        let words: CGFloat, held: CGFloat?, seen: Seen
        var body: some View {
            HeldRow(at: held) {
                // As it is in a pane.
                ViewThatFits(in: .horizontal) {
                    GlassGroup(spacing: 6) {
                        HStack(spacing: 8) {
                            Color.red.frame(width: words, height: 20)
                            HStack(spacing: 2) { Color.blue.frame(width: 90, height: 20) }.modifier(HeldRow.First(placed: { seen.at = $0 }, reached: {}))
                            Color.green.frame(width: 20, height: 20)
                        }
                    }
                }
            }
            .coordinateSpace(.named(HeldRow.space))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    @Test func theButtonsStayUnderThePointer() {
        _ = NSApplication.shared
        let seen = Seen(), host = NSHostingView(rootView: Row(words: 60, held: nil, seen: seen))
        host.sizingOptions = []
        host.frame = NSRect(x: 0, y: 0, width: 400, height: 60)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        func first(_ words: CGFloat, _ held: CGFloat?, within: TimeInterval = 2) -> CGFloat {
            seen.at = -1
            host.rootView = Row(words: words, held: held, seen: seen)
            let end = Date() + within
            repeat { RunLoop.main.run(until: Date() + 0.03) } while seen.at < 0 && Date() < end
            return seen.at < 0 ? .nan : seen.at
        }
        // In the middle: 400 less 187, halved, and the words and a gap before it.
        #expect(first(61, nil) == 175.5)
        #expect(first(121, nil) == 205.5)
        // With another width of the words it doesn't move; `placed` isn't called then.
        // Not waited for long, as other tests need the main thread meanwhile.
        #expect(first(61, 180) == 180)
        #expect(first(121, 180, within: 0.2).isNaN && first(20, 180, within: 0.2).isNaN)
        // As far as there is room for the rest.
        #expect(first(200, 180) == 208)
        #expect(first(20, 390) == 282)
    }
}

/// Which of all that goes on in a pane its pill tells.
@MainActor @Suite struct PillStateTests {
    private func result(_ code: Int, _ seconds: Double) -> Pane.CommandResult { .init(exitCode: code, durationNs: UInt64(seconds * 1e9), at: Date()) }
    private func state(_ p: Pane, _ ended: Pane.CommandResult? = nil) -> PillState { .of(p, ended: ended, machine: "box") }

    @Test func theMostImportantComesFirst() {
        let p = Pane()
        #expect(state(p) == .place)
        #expect(state(p, result(0, 12)).kind.hasPrefix("ended"))
        p.hear(.init(command: "make all", ran: 3))
        #expect(state(p).kind == "work Building")
        // The next command goes on already; one that failed is still told.
        #expect(state(p, result(0, 12)).kind == "work Building")
        #expect(state(p, result(2, 12)).kind.hasPrefix("ended"))
        p.agent = .init(phase: .working)
        #expect(state(p).kind == "agent claude")
        #expect(state(p, result(2, 12)).kind.hasPrefix("ended"))
        p.agent = .init(phase: .attention)
        #expect(state(p, result(2, 12)).kind == "agent claude")
        p.drawn = Date()
        p.link = .lost
        #expect(state(p, result(2, 12)) == .cutOff("Not connected"))
        p.link = .quiet
        #expect(state(p) == .cutOff("No answer from box"))
    }

    @Test func whatSomebodySitsAtIsNoWork() {
        let p = Pane()
        p.hear(.init(command: "vim notes.txt", ran: 3))
        #expect(p.work != nil && state(p) == .place && p.satAtLast)
        var over = Cx.Work(command: "vim notes.txt", ran: 9)
        over.isOver = true
        p.hear(over)
        #expect(p.work == nil && p.satAtLast)
        p.hear(.init(command: "make", ran: 3))
        p.hear(nil)
        #expect(p.work == nil && !p.satAtLast)
    }

    /// A list says again what an event said, and may be older than one.
    @Test func aListIsNoNewStart() {
        let p = Pane()
        p.hear(.init(command: "make", ran: 3))
        let first = p.work
        p.hear(.init(command: "make", ran: 3.4), listed: Pulse.now + 1)
        #expect(p.work == first)
        p.hear(nil, listed: 0)
        #expect(p.work == first)
        p.hear(nil, listed: Pulse.now + 1)
        #expect(p.work == nil)
    }

    @Test func onlyWhatIsWrongIsAnAlarm() {
        let p = Pane()
        #expect(state(p).alarm == nil && state(p, result(0, 90)).alarm == nil)
        #expect(state(p, result(1, 0.1)).alarm == nil, "as a search without a match")
        #expect(state(p, result(1, 9)).alarm != nil)
    }
}
