import AppKit
@testable import ContermX
import SwiftUI
import Testing

@MainActor @Suite struct PanelPresenterTests {
    final class Model: ObservableObject {
        @ContermX.Published var item: Bool?
        var built = 0, here = 0
        init(_ item: Bool? = nil) { self.item = item }
    }
    private struct Host: View {
        @ObservedObject var model: Model
        var body: some View {
            PanelPresenter(item: model.item, onDismiss: {}) { _ in
                Text("panel").onAppear { model.built += 1; model.here += 1 }.onDisappear { model.here -= 1 }
            }
            .frame(width: 200, height: 200)
        }
    }
    private func show(_ m: Model) -> NSWindow {
        let w = NSWindow(contentRect: .init(x: 0, y: 0, width: 200, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: Host(model: m))
        return w
    }
    private func pass(_ w: NSWindow, _ ms: Int) async throws {
        for _ in 0..<(ms / 10) {
            w.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func aPanelIsBuiltOnceEachTime() async throws {
        let m = Model(), w = show(m)
        try await pass(w, 50)
        #expect(m.built == 0)
        m.item = true
        try await pass(w, 200)
        #expect(m.built == 1 && m.here == 1)
        m.item = nil
        try await pass(w, 400)
        #expect(m.here == 0)
        m.item = true
        try await pass(w, 200)
        #expect(m.built == 2 && m.here == 1)
    }

    @Test func oneThatIsWantedFromTheStartIsThere() async throws {
        let m = Model(true), w = show(m)
        try await pass(w, 200)
        #expect(m.built == 1 && m.here == 1)
    }

    /// Back again while the last one is on its way out.
    @Test func reopeningDuringTheWayOutStays() async throws {
        let m = Model(), w = show(m)
        m.item = true
        try await pass(w, 150)
        m.item = nil
        try await pass(w, 50)
        m.item = true
        try await pass(w, 400)
        #expect(m.here == 1)
    }
}
