import AppKit
import SwiftUI

/// What a page asks in a dialog, over that page only: an agent may be using it
/// while somebody types in the pane beside it.
struct PageQuestion: View {
    let question: WebPage.Question
    /// Who asks, for a page can put any words into its mouth.
    let asker: String
    /// Whether the pane had the keyboard when it was asked. Otherwise it stays
    /// where it is.
    let hasKeyboard: Bool
    let answer: (Bool, String) -> Void
    @State private var typed = ""
    @FocusState private var typing: Bool

    var body: some View {
        ZStack {
            Color.black.opacity(0.25)
            VStack(alignment: .leading, spacing: Theme.ui(12)) {
                VStack(alignment: .leading, spacing: Theme.ui(4)) {
                    Text(asker).font(.system(size: Theme.ui(11))).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    Text(question.text).font(.system(size: Theme.ui(13))).lineLimit(12).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if case .wants = question.kind {
                    TextField("", text: $typed).textFieldStyle(.roundedBorder).focused($typing)
                        .onSubmit { answer(true, typed) }.onExitCommand { answer(false, "") }
                        .accessibilityLabel(question.text)
                }
                HStack(spacing: Theme.ui(8)) {
                    Spacer(minLength: 0)
                    if question.kind != .tells { DropButton(title: "Cancel") { answer(false, "") } }
                    DropButton(title: question.kind == .saves ? "Save" : "OK", prominent: true) { answer(true, typed) }
                }
            }
            .padding(Theme.ui(16)).frame(maxWidth: Theme.ui(320), alignment: .leading)
            .glassPanel()
            .padding(Theme.ui(16))
            .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
        }
        .background { Keys(wantsText: wantsText, takes: hasKeyboard && !wantsText) { answer($0, typed) } }
        .onAppear {
            if case .wants(let first) = question.kind { typed = first }
            if wantsText, hasKeyboard { typing = true }
            AccessibilityNotification.Announcement("\(asker): \(question.text)").post()
        }
    }
    private var wantsText: Bool { if case .wants = question.kind { true } else { false } }

    /// Return and Escape, but only while the pane has the keyboard: a shortcut of
    /// a button would take them from the whole window.
    struct Keys: NSViewRepresentable {
        let wantsText: Bool, takes: Bool
        let answer: (Bool) -> Void

        func makeNSView(context: Context) -> Catcher { let v = Catcher(); v.takes = takes; return v }
        func updateNSView(_ v: Catcher, context: Context) { v.answer = answer; v.wantsText = wantsText }

        final class Catcher: NSView {
            var answer: (Bool) -> Void = { _ in }
            var wantsText = false, takes = false
            override var acceptsFirstResponder: Bool { true }
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                if takes, let window { window.makeFirstResponder(self) }
                takes = false
            }
            override func keyDown(with e: NSEvent) {
                switch e.keyCode {
                case 36, 76: answer(true)
                case 53: answer(false)
                default: super.keyDown(with: e)
                }
            }
        }
    }
}
