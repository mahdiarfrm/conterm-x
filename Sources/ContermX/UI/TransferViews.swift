import CxCore
import SwiftUI

/// What there is to say about a transfer in one line.
enum TransferDetail {
    static func text(_ t: Cx.Transfer) -> String {
        func joined(_ p: String?...) -> String { p.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
        let sizes = t.bytes == nil && t.moved == 0 ? nil : TransferWords.sizes(t.moved, of: t.bytes)
        switch t.state {
        case .running: return joined(sizes, t.speed.map { TransferWords.size(Int64($0)) + "/s" }, t.secondsLeft.map { TransferWords.left($0) + " left" })
        case .paused: return joined("Paused", t.reason, sizes)
        case .stopped: return "Stopped"
        case .failed: return t.reason ?? "Failed"
        case .done: return joined(t.bytes.map(TransferWords.size), t.isIncoming ? "Received" : "Sent")
        }
    }
    static func symbol(_ t: Cx.Transfer) -> String {
        if t.isFolder == true { return "folder" }
        return switch (t.name as NSString).pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "heic", "gif", "tiff", "webp", "svg", "raw", "dng": "photo"
        case "mov", "mp4", "m4v", "mkv", "avi", "webm": "film"
        case "mp3", "m4a", "wav", "aiff", "flac": "waveform"
        case "zip", "gz", "tgz", "xz", "bz2", "zst", "tar", "7z", "dmg", "pkg": "shippingbox"
        case "pdf", "txt", "md", "log", "csv", "json": "doc.text"
        default: t.name.hasSuffix(" files") ? "doc.on.doc" : "doc"
        }
    }
}

/// How far it is. Without an end known, only that it is going on.
struct TransferBar: View {
    let transfer: Cx.Transfer
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Capsule().fill(Theme.ink(0.1, strong: 0.3))
            .overlay(alignment: .leading) {
                GeometryReader { g in
                    Capsule().fill(Drop.sheen.opacity(transfer.state == .running ? 1 : 0.5))
                        .frame(width: max(g.size.height, g.size.width * (transfer.fraction ?? 1)))
                        .opacity(transfer.fraction == nil ? 0.35 : 1)
                }
            }
            .frame(height: Theme.ui(4))
            .animation(still ? nil : .linear(duration: 0.25), value: transfer.fraction)
            .accessibilityHidden(true)
    }
}

/// One transfer: what it is, how far, and what can be done with it.
struct TransferRow: View {
    let transfer: Cx.Transfer
    /// Sends it off the terminal, where it shows itself.
    var dismiss: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var still
    private var all: Transfers { .shared }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if transfer.state == .running { DotMotion(.handover, size: Theme.ui(38)) }
                else { Image(systemName: TransferDetail.symbol(transfer)).font(.system(size: Theme.ui(20), weight: .regular)) }
            }
                .foregroundStyle(.secondary)
                .frame(width: Theme.ui(38), height: Theme.ui(38))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(transfer.name).font(Drop.display(13, .medium)).lineLimit(1).truncationMode(.middle).help(transfer.name)
                        Text(place).font(Drop.display(11, .regular)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(transfer.name), \(place)")
                    .accessibilityValue([transfer.fraction.map { "\(Int($0 * 100)) percent" }, TransferDetail.text(transfer)].compactMap { $0 }.joined(separator: ", "))
                    HStack(spacing: 6) { actions }
                }
                // Under the buttons too: beside them there is no room for how
                // long it still takes.
                Group {
                    if transfer.isActive { TransferBar(transfer: transfer).padding(.vertical, 2) }
                    Text(TransferDetail.text(transfer))
                        .font(Drop.display(11, .regular)).monospacedDigit()
                        .foregroundStyle(transfer.state == .failed ? AnyShapeStyle(Drop.bad) : AnyShapeStyle(.secondary))
                        .lineLimit(transfer.isActive ? 1 : 3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .animation(still ? nil : Theme.Spring.snappy, value: transfer.state)
        .contextMenu { menu }
    }

    private var place: String {
        let p = TransferWords.place(transfer)
        return p.prefix(1).uppercased() + p.dropFirst()
    }

    @ViewBuilder private var actions: some View {
        switch transfer.state {
        case .running:
            DropIconButton(symbol: "pause.fill", help: "Pause") { all.pause(transfer) }
            DropIconButton(symbol: "stop.fill", help: "Stop") { all.stop(transfer) }
        case .paused:
            DropIconButton(symbol: "play.fill", help: "Resume") { all.resume(transfer) }
            DropIconButton(symbol: "stop.fill", help: "Stop") { all.stop(transfer) }
        case .stopped, .failed:
            if transfer.canRestart == true { DropIconButton(symbol: "arrow.clockwise", help: "Try Again") { all.resume(transfer) } }
        case .done:
            let here = Transfers.arrived(transfer)
            if !here.isEmpty { DropIconButton(symbol: "magnifyingglass", help: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(here) } }
            if let u = Transfers.toOpen(transfer) { Button("Open") { NSWorkspace.shared.open(u) }.buttonStyle(.drop) }
        }
        if let dismiss { DropIconButton(symbol: "minus", help: transfer.isActive ? "Hide. It goes on" : "Hide", action: dismiss) }
    }

    @ViewBuilder private var menu: some View {
        if transfer.state == .running { Button("Pause") { all.pause(transfer) } }
        if transfer.state == .paused { Button("Resume") { all.resume(transfer) } }
        if transfer.isActive { Button("Stop") { all.stop(transfer) } }
        else {
            let here = Transfers.arrived(transfer)
            if let u = Transfers.toOpen(transfer) { Button("Open") { NSWorkspace.shared.open(u) } }
            if !here.isEmpty { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(here) } }
            if transfer.canRestart == true { Button("Try Again") { all.resume(transfer) } }
            Divider()
            Button("Remove from List") { all.remove(transfer) }
        }
    }
}

/// All of them, from the button in the bar.
struct TransfersPanel: View {
    @ObservedObject private var transfers = Transfers.shared
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Transfers").font(Drop.title(15))
                Spacer()
                if transfers.all.contains(where: { !$0.isActive }) { Button("Clear") { transfers.clear() }.buttonStyle(.drop).help("Take those that are over off the list") }
                DropIconButton(symbol: "xmark", help: "Close") { transfers.close() }
            }
            .frame(height: 28)
            .padding(.leading, Drop.inset)
            .padding(.trailing, 12)
            .padding(.vertical, 12)
            if transfers.all.isEmpty {
                DropStatement(symbol: "arrow.up.arrow.down", title: "No transfers",
                              message: "Files that go to another machine, or come from one, are listed here.")
            } else {
                DropScroll(maxHeight: 400) {
                    VStack(spacing: 0) {
                        // What is still to be dealt with comes first.
                        ForEach(transfers.unfinished + transfers.all.filter { !$0.isActive }) { TransferRow(transfer: $0) }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 10)
                    .animation(still ? nil : Theme.Spring.snappy, value: transfers.all.map(\.id))
                }
            }
        }
        .frame(width: Theme.ui(380))
        .glassPanel()
    }
}

/// Those that have just begun or need the user, over the terminal. The keyboard
/// stays where it is.
private struct FreshTransfers: View {
    @ObservedObject private var transfers = Transfers.shared
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(spacing: 0) {
            ForEach(transfers.fresh.compactMap { id in transfers.all.first { $0.id == id } }) { t in
                TransferRow(transfer: t) { transfers.dismiss(t.id) }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .frame(width: Theme.ui(380))
        .glassPanel()
        .animation(still ? nil : Theme.Spring.snappy, value: transfers.fresh)
        .onHover { transfers.isHovered = $0 }
        .onDisappear { transfers.isHovered = false }
    }
}

/// The transfers of a window: the list when it was asked for, else in the front
/// window those that show themselves. Nothing lies over the terminal but them.
struct TransfersOverlay: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var transfers = Transfers.shared
    @EnvironmentObject private var prefs: Preferences

    private enum Shown { case list, fresh }
    private var shown: Shown? {
        if state.isCovered { return nil }
        if transfers.isOpen(in: state) { return .list }
        return state.isFrontWindow() && !transfers.fresh.isEmpty ? .fresh : nil
    }

    var body: some View {
        let sidebar = prefs.tabOrientation != .horizontal
        PanelPresenter(item: shown, alignment: sidebar ? .bottomLeading : .topTrailing,
                       insets: sidebar ? PanelInsets.sidebarPopover : PanelInsets.popover, dim: nil,
                       onDismiss: { transfers.close() }) { what in
            switch what {
            case .list: TransfersPanel()
            case .fresh: FreshTransfers()
            }
        }
    }
}

/// Opens the list, with a ring for how far all of them are. In the bar only
/// while something is on its way or has just come to its end.
struct TransfersButton: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var transfers = Transfers.shared
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var still
    private let size = Glass.bar

    var body: some View {
        if transfers.isWorthAButton {
            Button { transfers.toggle(in: state) } label: { face }
            .buttonStyle(.pressIcon)
            .onHover { hovering = $0 }
            .help(help)
            .accessibilityLabel(help)
            .transition(still ? .opacity : AnyTransition.scale(scale: 0.6).combined(with: .opacity))
        }
    }

    private var now: [Cx.Transfer] { transfers.unfinished }
    private var face: some View {
        let rests = now.isEmpty
        return Image(systemName: symbol)
            .font(.system(size: size * (rests ? 0.42 : 0.3), weight: rests ? .medium : .bold))
            .contentTransition(still ? .identity : .symbolEffect(.replace))
            .foregroundStyle(hasFailed ? Drop.bad : Color.primary.opacity(hovering ? 1 : 0.75))
            .frame(width: size - 4, height: size - 4)
            .overlay { if !rests { ring.padding(size * 0.12) } }
            .glassFill(transfers.isOpen(in: state), hovering: hovering)
            .padding(2)
            .contentShape(Capsule())
    }

    private var ring: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.18), lineWidth: 2)
            Circle().trim(from: 0, to: transfers.fraction ?? 0.25)
                .stroke(Drop.sheen, style: .init(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(still ? nil : .linear(duration: 0.25), value: transfers.fraction)
    }
    private var hasFailed: Bool { now.isEmpty && transfers.all.first?.state == .failed }
    private var symbol: String {
        if now.isEmpty { return "arrow.up.arrow.down" }
        if now.allSatisfy({ $0.state == .paused }) { return "pause.fill" }
        return now.allSatisfy(\.isIncoming) ? "arrow.down" : now.contains(where: \.isIncoming) ? "arrow.up.arrow.down" : "arrow.up"
    }
    private var help: String {
        guard !now.isEmpty else { return "Transfers" }
        return "Transfers, \(now.count) under way" + (transfers.fraction.map { ", \(Int($0 * 100))%" } ?? "")
    }
}
