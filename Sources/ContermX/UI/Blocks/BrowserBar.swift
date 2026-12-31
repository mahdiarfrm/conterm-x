import AppKit
import CxCore
import SwiftUI

/// The line above a page: back, forward, where it is, and what can be done.
struct BrowserBar<Tools: View>: View {
    @ObservedObject var model: BlockModel
    @ObservedObject var page: WebPage
    @ViewBuilder let tools: Tools
    @State private var showsLog = false
    @FocusState private var typing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: Theme.ui(8)) {
            GlassGroup {
                HStack(spacing: Theme.ui(2)) {
                    GlassButton(symbol: "chevron.left", help: page.canGoBack ? "Back (⌘[)" : "Choose Another Page", size: Glass.chip) { model.pageBack() }
                    GlassButton(symbol: "chevron.right", help: "Forward (⌘])", size: Glass.chip) { page.forward() }
                        .disabled(!page.canGoForward).opacity(page.canGoForward ? 1 : 0.35)
                }
                .padding(.horizontal, Theme.ui(3))
                .paneChip()
            }
            .fixedSize()
            place
            if page.log.problems > 0 { problems }
            tools
        }
        .onChange(of: model.focused) { typing = model.filter != nil }
    }

    // MARK: Where it is

    private var place: some View {
        HStack(spacing: Theme.ui(6)) {
            if model.filter != nil { finder } else if model.going != nil { field } else { said }
        }
        .padding(.leading, Theme.ui(10)).padding(.trailing, Theme.ui(3))
        .frame(maxWidth: .infinity).frame(height: Glass.chip)
        .background(.primary.opacity(0.07), in: .capsule)
        .overlay(alignment: .bottomLeading) { progress }
        .clipShape(.capsule)
    }

    private var said: some View {
        Group {
            Button { model.going = page.address } label: {
                HStack(spacing: Theme.ui(6)) {
                    Image(systemName: page.address.hasPrefix("/") ? "doc" : "globe").foregroundStyle(.secondary).font(.system(size: Theme.ui(10.5)))
                    words
                    Spacer(minLength: 0)
                    if let detail = model.view?.detail { Text(detail).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1) }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).help(page.address + "\nType where to go (⌘L)")
            .accessibilityLabel("Address").accessibilityValue(page.address)
            GlassButton(symbol: page.isLoading ? "xmark" : "arrow.clockwise", help: page.isLoading ? "Stop" : "Reload (⌘R)", size: Glass.chip - 4) {
                if page.isLoading { page.stop() } else { page.reload() }
            }
        }
    }
    /// The host stands out, for that is who one talks to. Its end says whose it is,
    /// so that is never what gives way.
    @ViewBuilder private var words: some View {
        let a = page.address.isEmpty ? model.view?.place?.typed ?? "" : page.address
        if !a.hasPrefix("/"), let c = URLComponents(string: a), let host = c.host {
            let rest = (c.percentEncodedPath == "/" ? "" : c.percentEncodedPath) + (c.percentEncodedQuery.map { "?" + $0 } ?? "") + (c.percentEncodedFragment.map { "#" + $0 } ?? "")
            HStack(spacing: 0) {
                Text(host + (c.port.map { ":\($0)" } ?? "")).lineLimit(1).truncationMode(.head).layoutPriority(1)
                Text(rest).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            }
        } else {
            Text(a.hasPrefix("/") ? (a as NSString).lastPathComponent : a).lineLimit(1).truncationMode(.middle)
        }
    }

    private var field: some View {
        NeonCaretField(text: .init(get: { model.going ?? "" }, set: { if model.going != nil { model.going = $0 } }), placeholder: "Address, port or file", fontSize: Theme.ui(12), lightBackground: scheme == .light, startsSelected: true,
                       onSubmit: { model.go(toTyped: model.going ?? ""); model.toPage() },
                       onLeave: { byEscape in
                           model.going = nil
                           if byEscape { model.toPage() }
                       })
            .frame(height: Glass.chip)
    }

    private var finder: some View {
        Group {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.system(size: Theme.ui(10.5)))
            TextField("Find on Page", text: .init(get: { model.filter ?? "" }, set: { model.filter = $0 }))
                .textFieldStyle(.plain).focused($typing)
                .onAppear { typing = true }
                .onChange(of: model.filter) { _, now in if let now, !now.isEmpty { Task { _ = await page.find(now) } } }
                .onKeyPress(.return, phases: .down) { press in
                    let back = press.modifiers.contains(.shift), what = model.filter ?? ""
                    Task { if !(await page.find(what, forward: !back)) { NSSound.beep() } }
                    return .handled
                }
                .onExitCommand { model.filter = nil; model.toPage() }
            GlassButton(symbol: "xmark", help: "Done (esc)", size: Glass.chip - 4) { model.filter = nil; model.toPage() }
        }
    }

    @ViewBuilder private var progress: some View {
        if page.isLoading {
            GeometryReader { g in
                Rectangle().fill(.primary.opacity(0.55)).frame(width: g.size.width * max(page.progress, 0.08), height: Theme.ui(1.5))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: page.progress)
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    // MARK: What went wrong

    private var problems: some View {
        Button { showsLog.toggle() } label: {
            HStack(spacing: Theme.ui(4)) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: Theme.ui(10.5)))
                Text("\(page.log.problems)").monospacedDigit().contentTransition(.numericText())
            }
            .foregroundStyle(Theme.warning).padding(.horizontal, Theme.ui(9)).frame(height: Glass.chip).contentShape(.capsule)
        }
        .buttonStyle(.plain).paneChip()
        .help("What went wrong on the page")
        .accessibilityLabel("\(page.log.problems) problems on the page")
        .popover(isPresented: $showsLog, arrowEdge: .bottom) { PageLogList(log: page.log) }
    }
}

private struct PageLogList: View {
    let log: PageLog
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.ui(8)) {
                    ForEach(log.all) { l in
                        HStack(alignment: .firstTextBaseline, spacing: Theme.ui(6)) {
                            Image(systemName: l.isWrong ? "exclamationmark.triangle" : "circle.fill")
                                .font(.system(size: Theme.ui(l.isWrong ? 10 : 4))).foregroundStyle(l.isWrong ? AnyShapeStyle(Theme.warning) : AnyShapeStyle(.tertiary)).frame(width: Theme.ui(12))
                            Text(l.text + (l.times > 1 ? "  ×\(l.times)" : "")).foregroundStyle(l.isWrong ? .primary : .secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .font(.system(size: Theme.ui(11.5), design: .monospaced)).textSelection(.enabled).padding(Theme.ui(14))
            }
            .defaultScrollAnchor(.bottom)
            Divider()
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(log.lines(onlyErrors: false).joined(separator: "\n"), forType: .string)
            }
            .buttonStyle(.plain).padding(.horizontal, Theme.ui(14)).padding(.vertical, Theme.ui(9))
        }
        .frame(width: Theme.ui(420)).frame(maxHeight: Theme.ui(320))
    }
}

/// The page itself, what it asks, and why there is none.
struct BrowsingPart: View {
    @ObservedObject var model: BlockModel
    @ObservedObject var page: WebPage
    let about: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PageView(page: page, about: about)
            .overlay { if let failure = page.failure { failed(failure) } }
            .overlay {
                if let q = page.question {
                    PageQuestion(question: q, asker: asker, hasKeyboard: hasKeyboard) { yes, text in
                        let back = hasKeyboard
                        page.answer(yes, text)
                        if back { model.toPage() }
                    }
                    .id(q.id).transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: page.question?.id)
    }

    private var asker: String {
        page.address.hasPrefix("/") ? (page.address as NSString).lastPathComponent : URLComponents(string: page.address).flatMap { c in c.host.map { $0 + (c.port.map { ":\($0)" } ?? "") } } ?? "The page"
    }
    /// Whether the keyboard is in what shows the page.
    private var hasKeyboard: Bool {
        var v = page.view.window?.firstResponder as? NSView
        while let now = v, !(now is BlockHost) { v = now.superview }
        return v.map(page.view.isDescendant) ?? false
    }

    private func failed(_ why: String) -> some View {
        VStack(spacing: Theme.ui(10)) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: Theme.ui(20)))
            Text(why).font(.system(size: Theme.ui(12.5))).multilineTextAlignment(.center)
            Button("Try Again") { page.reload() }
        }
        .foregroundStyle(.secondary).padding(Theme.ui(20))
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(.background)
    }
}
