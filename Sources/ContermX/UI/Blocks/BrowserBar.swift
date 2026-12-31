import AppKit
import CxCore
import SwiftUI

/// The line above a page: back, forward, where it is, and what can be done.
struct BrowserBar: View {
    @ObservedObject var model: BlockModel
    @ObservedObject var page: WebPage
    @ObservedObject var pointer: PagePointer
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
            place.overlay(alignment: .top) {
                if model.going != nil, !model.offers.isEmpty { OfferList(model: model).offset(y: Glass.chip + Theme.ui(8)).transition(.opacity) }
            }
            if page.log.problems > 0 { problems }
            GlassGroup {
                HStack(spacing: Theme.ui(2)) {
                    if part?.screen != nil { ScreenMenu(model: model, page: page) }
                    if pointer.canPoint {
                        GlassButton(symbol: "cursorarrow.rays", help: "Point at Something for the Agent (⇧⌘C)", size: Glass.chip) { model.point() }
                            .background(Circle().fill(Color.primary.opacity(pointer.isOn ? 0.18 : 0)).padding(2))
                            .accessibilityAddTraits(pointer.isOn ? .isSelected : [])
                    }
                    PageMenu(model: model, page: page)
                }
                .padding(.horizontal, Theme.ui(3))
                .paneChip()
            }
            .fixedSize()
        }
        .onChange(of: model.focused) { typing = model.filter != nil }
    }

    private var part: BlockView.Part? { model.view?.parts?.first }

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
                    if let icon = page.icon, page.failure == nil { Image(nsImage: icon).resizable().interpolation(.high).frame(width: Theme.ui(14), height: Theme.ui(14)).clipShape(.rect(cornerRadius: 3, style: .continuous)) }
                    else { Image(systemName: page.address.hasPrefix("/") ? "doc" : "globe").foregroundStyle(.secondary).font(.system(size: Theme.ui(10.5))) }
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
        NeonCaretField(text: .init(get: { model.going ?? "" }, set: { if model.going != nil { model.going = $0 } }), placeholder: "Address, port, file or words to search for", fontSize: Theme.ui(12), lightBackground: scheme == .light, startsSelected: true,
                       onSubmit: { model.goToOffer() ?? model.go(toTyped: model.going ?? ""); model.toPage() },
                       onUp: { model.stepOffer(-1) }, onDown: { model.stepOffer(1) },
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

/// The screens that a page can be laid out for.
private struct ScreenMenu: View {
    @ObservedObject var model: BlockModel
    @ObservedObject var page: WebPage

    var body: some View {
        Menu {
            Picker("Screen", selection: .init(get: { page.sides == nil ? page.screen : nil }, set: { page.showSides(false); lay($0, page.look) })) {
                Label("As Large as the Pane", systemImage: "rectangle.split.2x1").tag(PageScreen?.none)
                ForEach([PageScreen.phone, .tablet, .laptop, .desktop], id: \.self) { s in Label("\(s.name), \(s.size)", systemImage: s.symbol).tag(PageScreen?.some(s)) }
                if let s = page.screen, !s.isKnown || s != s.turned && [PageScreen.phone, .tablet].map(\.turned).contains(s) { Label("\(s.name), \(s.size)", systemImage: s.symbol).tag(PageScreen?.some(s)) }
            }
            .pickerStyle(.inline).labelsHidden()
            Divider()
            Button("Turn It", systemImage: "rotate.right") { if let s = page.screen { lay(s.turned, page.look) } }.disabled(page.screen?.height == nil || page.sides != nil)
            Toggle(isOn: .init(get: { page.sides != nil }, set: { page.showSides($0) })) { Label("Phone, Tablet and Laptop Side by Side", systemImage: "rectangle.split.3x1") }
            Divider()
            Picker("Appearance", selection: .init(get: { page.look }, set: { lay(page.screen, $0) })) {
                Label("As the App", systemImage: "circle.lefthalf.filled").tag(String?.none)
                Label("Light", systemImage: "sun.max").tag(String?.some("light"))
                Label("Dark", systemImage: "moon").tag(String?.some("dark"))
            }
            .pickerStyle(.inline).labelsHidden()
        } label: {
            BarSymbol(symbol: page.sides != nil ? "rectangle.split.3x1" : page.screen?.symbol ?? "macbook.and.iphone", isOn: page.screen != nil || page.sides != nil || page.look != nil)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("Screen and Appearance").accessibilityLabel("Screen and Appearance").accessibilityValue(page.sides != nil ? "Side by side" : page.screen?.name ?? "As large as the pane")
    }
    private func lay(_ s: PageScreen?, _ look: String?) { model.lay(out: s, look) }
}

/// What is wanted less often.
private struct PageMenu: View {
    @ObservedObject var model: BlockModel
    @ObservedObject var page: WebPage

    var body: some View {
        Menu {
            Button("Copy Address", systemImage: "link") { copy { $0.setString(page.address, forType: .string) } }
            ForEach((model.view?.actions ?? []).filter { $0.icon != nil }.numbered, id: \.id) { _, a in
                Button(a.title, systemImage: BlockView.symbol(a.icon) ?? "ellipsis") { model.perform(a) }
            }
            Divider()
            Button("Copy a Picture", systemImage: "camera") { Task { if let i = await page.wholePicture() { copy { $0.writeObjects([i]) }; model.tell("Copied a picture of the page") } } }
            Button("Save as PDF…", systemImage: "arrow.down.doc") { savePDF() }
            Divider()
            Button("Developer Tools", systemImage: "hammer") { page.showTools() }.keyboardShortcut("i", modifiers: [.command, .option])
            Button("Reload Without Its Cache", systemImage: "arrow.clockwise") { page.reloadAnew() }.keyboardShortcut("r", modifiers: [.command, .option])
            Button("Clear Its Cookies and Data", systemImage: "eraser") { Task { await page.clear(); model.tell("Cookies and data are gone") } }
            Divider()
            Section("Size, \(Int((page.zoom * 100).rounded())) %") {
                ControlGroup {
                    Button("Smaller", systemImage: "minus") { page.enlarge(by: -1) }
                    Button("As It Is", systemImage: "equal") { page.enlarge(by: nil) }
                    Button("Larger", systemImage: "plus") { page.enlarge(by: 1) }
                }
                .controlGroupStyle(.palette)
            }
        } label: { BarSymbol(symbol: "ellipsis") }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("More").accessibilityLabel("More")
    }
    private func copy(_ into: (NSPasteboard) -> Void) { NSPasteboard.general.clearContents(); into(.general) }
    private func savePDF() {
        guard let window = page.view.window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = (page.title.isEmpty ? "Page" : page.title.replacingOccurrences(of: "/", with: "-")) + ".pdf"
        panel.beginSheetModal(for: window) { r in
            guard r == .OK, let to = panel.url else { return }
            Task { do { try await page.pdf().write(to: to); model.tell("Saved \(to.lastPathComponent)") } catch { model.say("It couldn't be saved: \(error.localizedDescription)") } }
        }
    }
}

/// Looks like a `GlassButton`, for what opens a menu.
private struct BarSymbol: View {
    let symbol: String
    var isOn = false
    @State private var isOver = false
    var body: some View {
        let size = Glass.chip
        Image(systemName: symbol).font(.system(size: size * 0.42, weight: .medium)).foregroundStyle(isOver ? Color.primary : Color.primary.opacity(0.75))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: size - 4, height: size - 4)
            .background(Circle().fill(Color.primary.opacity(isOn ? 0.14 : 0)))
            .glassFill(false, hovering: isOver).padding(2).contentShape(.capsule)
            .onHover { isOver = $0 }
    }
}

/// Where one can go while an address is typed, below it.
struct OfferList: View {
    @ObservedObject var model: BlockModel
    var body: some View {
        let all = model.offers
        VStack(alignment: .leading, spacing: Theme.ui(1)) {
            ForEach(Array(all.enumerated()), id: \.offset) { i, o in
                Button { model.take(o) } label: {
                    HStack(spacing: Theme.ui(9)) {
                        Image(systemName: BlockView.symbol(o.icon) ?? "globe").font(.system(size: Theme.ui(11))).foregroundStyle(.secondary).frame(width: Theme.ui(16))
                        Text(o.title).lineLimit(1).truncationMode(.middle).layoutPriority(1)
                        Spacer(minLength: Theme.ui(8))
                        if let d = o.detail { Text(d).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                    }
                    .font(.system(size: Theme.ui(12))).padding(.horizontal, Theme.ui(10)).frame(height: Theme.ui(30))
                    .glassFill(model.offerAt == i, in: RoundedRectangle(cornerRadius: Theme.ui(10), style: .continuous)).contentShape(.rect)
                }
                .buttonStyle(.plain).onHover { if $0 { model.offerAt = i } }
                .accessibilityAddTraits(model.offerAt == i ? .isSelected : [])
            }
        }
        .padding(Theme.ui(6)).frame(minWidth: Theme.ui(280))
        .glassPanel(corner: Theme.ui(16))
        .overPage(corner: Theme.ui(16))
    }
}
