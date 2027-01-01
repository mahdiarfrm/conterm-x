import CxCore
import SwiftUI

/// Tailscale's mark in one colour, the text's: three rows of three dots, the
/// middle row and the one under its middle at full strength. For beside the
/// word, which is what VoiceOver reads.
struct TailscaleMark: View {
    /// As high as a capital, unless told otherwise.
    @ScaledMetric(relativeTo: .body) var size: CGFloat = 13
    /// How many of its four strong dots are.
    var strong = 4
    /// How far a line is drawn through it, as through a symbol of what is off.
    var slash = 0.0

    var body: some View {
        Canvas { context, area in
            let dot = min(area.width, area.height) / 4
            let step = (min(area.width, area.height) - dot) / 2
            for row in 0..<3 {
                for column in 0..<3 {
                    let isFull = row == 1 && column < strong || row == 2 && column == 1 && strong == 4
                    var context = context
                    context.opacity = isFull ? 1 : 0.3
                    context.fill(Path(ellipseIn: CGRect(x: CGFloat(column) * step, y: CGFloat(row) * step, width: dot, height: dot)),
                                 with: .foreground)
                }
            }
        }
        .modifier(Slash(drawn: slash))
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A line from corner to corner, with a gap cut on both sides of it as Apple's
/// `.slash` symbols have. Tailscale's mark is no symbol, so it has to be drawn.
private struct Slash: ViewModifier {
    let drawn: Double

    func body(content: Content) -> some View {
        content
            .overlay { line(3.2).foregroundStyle(.black).blendMode(.destinationOut) }
            .compositingGroup()
            .overlay { line(1) }
    }
    private func line(_ thickness: CGFloat) -> some View {
        GeometryReader { area in
            let side = area.size.width, over = side * 0.08
            Path { p in
                p.move(to: CGPoint(x: -over, y: -over))
                p.addLine(to: CGPoint(x: side + over, y: side + over))
            }
            .trim(from: 0, to: drawn)
            .stroke(style: StrokeStyle(lineWidth: side * 0.115 * thickness, lineCap: .round))
        }
        .opacity(drawn > 0 ? 1 : 0)
    }
}

/// Signing in to Tailscale, and then letting other devices in: all there is to
/// set up, by itself. Settings shows the same two rows among its own.
struct TailscaleSetup: View {
    @ObservedObject private var net = TailnetModel.shared

    var body: some View {
        Form {
            Section { TailscaleAccountRow() } footer: { TailscaleAccountProblem() }
            if net.canOpen {
                Section { AutoConnectRow() }
                Section { TailscaleOpenRow() } footer: { TailscaleOpenProblem() }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .keepsTailscaleCurrent()
    }
}

/// Who is signed in, or the way to it, in every state there is.
struct TailscaleAccountRow: View {
    @ObservedObject private var net = TailnetModel.shared

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) { controls }.disabled(CxServer.toolPath == nil)
        } label: {
            Label { Text(SettingsEntry.entry(.tailscaleAccount).title) } icon: { TailscaleMark() }
                .labelStyle(MarkBeside())
            Text(note)
        }
    }

    private var note: String {
        switch net.signIn {
        case .missing where net.hasApp: "Using the Tailscale app on this Mac."
        case .missing: "Install Tailscale to reach your other machines, and this Mac from them."
        case .out where !net.hasApp: "Reach your other machines from here, and this Mac from them. There is nothing else to install."
        case .out where !net.wasAsked: "Looking for the Tailscale app…"
        case .out where net.isReachable: "Using the Tailscale app on this Mac. You don't have to sign in again."
        case .out where net.link == .signedOut: "The Tailscale app on this Mac is signed out. Sign in there, or sign in here and do without it."
        case .out: "Tailscale on this Mac is off. Turn it on, or sign in here and do without it."
        case .starting: "Getting the sign-in page…"
        case .browser: "Finish signing in in your browser."
        case .approval: "Signed in\(asWhom). An admin of your Tailscale network has to approve this Mac."
        case .connecting: "Signed in. Connecting…"
        case .signedIn: "Signed in\(asWhom). This Mac is \(net.node?.name ?? "on your network")."
        case .ended: "Your sign-in has ended. Sign in again to reach your machines."
        }
    }

    private var asWhom: String { net.node?.account.map { " as \($0)" } ?? "" }

    @ViewBuilder private var controls: some View {
        switch net.signIn {
        case .missing: EmptyView()
        case .out:
            if net.hasApp && !net.wasAsked { EmptyView() }
            else if net.hasApp && net.isReachable { Button("Sign In Here Instead") { net.startSignIn() } }
            else {
                if net.link == .off { Button("Turn On") { net.turnOn() }.disabled(net.isTurningOn) }
                signIn
            }
        case .starting: waiting
        case .browser:
            Button("Open Page Again") { net.openPageAgain() }
            waiting
        case .approval, .signedIn: signOut
        case .connecting:
            signOut
            DotMark(label: "Connecting")
        case .ended:
            signOut
            signIn
        }
    }

    private var signIn: some View {
        Button { net.startSignIn() } label: {
            Label { Text("Sign in with Tailscale") } icon: { TailscaleMark(size: 11) }.labelStyle(MarkBeside())
        }
        .disabled(net.changing)
    }
    @ViewBuilder private var waiting: some View {
        Button("Cancel") { net.cancelSignIn() }.disabled(net.changing)
        DotMark(label: "Waiting for you to sign in")
    }
    private var signOut: some View {
        Button("Sign Out…") { net.asksSignOut = true }.disabled(net.changing)
    }
}

/// For those whose VPN is to carry everything, or who have to see to that.
struct InsideVPNRow: View {
    @ObservedObject private var net = TailnetModel.shared

    var body: some View {
        Toggle(isOn: Binding(get: { net.node?.insideVPN ?? false }, set: { net.setInsideVPN($0) })) {
            SettingLabel(.insideVPN, note)
        }
        .disabled(net.changing || CxServer.toolPath == nil)
    }

    private var note: String {
        if net.signIn == .out, net.hasApp { return "Applies once you sign in here. It doesn't change what the Tailscale app does." }
        return net.node?.insideVPN == true
            ? "While a VPN is on, Conterm X connects to your machines only through it. If it fails, they are out of reach."
            : "Conterm X goes around a VPN where it can, so your machines stay in reach if it fails."
    }
}

struct TailscaleAccountProblem: View {
    @ObservedObject private var net = TailnetModel.shared
    var body: some View {
        if let p = net.problem ?? net.node?.problem.map(TailnetModel.sentence) { Text(p).foregroundStyle(.red) }
    }
}

/// Whether other devices may come in. Off until it is turned on.
struct AutoConnectRow: View {
    @ObservedObject private var net = TailnetModel.shared
    @ObservedObject private var auto = AutoConnect.shared

    var body: some View {
        Toggle(isOn: Binding(get: { auto.isOn }, set: { auto.set($0) })) {
            SettingLabel(.connectMachines, note)
        }
        .disabled(!net.canOpen && !auto.isOn || CxServer.toolPath == nil)
    }

    private var note: String {
        guard net.canOpen else { return "Your machines find each other once Tailscale is set up." }
        if auto.isOn, net.here?.on == false { return "Shows the sessions of the machines signed in as you. They can't reach this Mac: it isn't open to them." }
        return "Finds the machines signed in as you, shows their sessions here, and opens this Mac to them."
    }
}

struct TailscaleOpenRow: View {
    @ObservedObject private var net = TailnetModel.shared

    var body: some View {
        Toggle(isOn: Binding(get: { net.here?.on ?? false }, set: { net.setOpen($0) })) {
            SettingLabel(.tailscale, note)
        }
        .disabled(!net.canOpen && net.here?.on != true || net.changing || CxServer.toolPath == nil)
    }

    private var note: String {
        guard net.canOpen else { return "Your other devices can open this Mac's sessions once Tailscale is set up." }
        guard let h = net.here, h.on, h.listening else { return "Your other devices can open this Mac's sessions, with no ssh to set up." }
        let more = h.allow.isEmpty ? "Only you can connect." : "Also let in: \(h.allow.joined(separator: ", "))."
        return "Open as \(Tailscale.scheme)\(h.name ?? "") to your own devices. \(more)"
    }
}

/// The code a phone scans to add this Mac.
struct AddPhoneRow: View {
    @ObservedObject private var net = TailnetModel.shared
    @State private var shown = false

    private var code: QRCode? {
        guard let h = net.here, h.on, h.listening, let name = h.name else { return nil }
        return QRCode(MachineLink(name: Tailscale.plain(name), host: name, port: Tailscale.port).text)
    }

    var body: some View {
        LabeledContent {
            Button("Show Code") { shown = true }
                .disabled(code == nil)
                .popover(isPresented: $shown) {
                    if let code { QRCodeView(code: code).frame(width: 220, height: 220).padding(16) }
                }
        } label: {
            SettingLabel(.addPhone, code == nil ? "Open this Mac to your devices first." : "Scan the code in Conterm X there. The device has to be on your Tailscale network.")
        }
    }
}

private struct QRCodeView: View {
    let code: QRCode
    var body: some View {
        Canvas { c, s in
            // Readers want it dark on light, with a margin, in either look.
            let step = s.width / CGFloat(code.size + 6)
            c.fill(Path(CGRect(origin: .zero, size: s)), with: .color(.white))
            var p = Path()
            for y in 0..<code.size { for x in 0..<code.size where code[x, y] {
                p.addRect(CGRect(x: CGFloat(x + 3) * step, y: CGFloat(y + 3) * step, width: step, height: step))
            } }
            c.fill(p, with: .color(.black), style: FillStyle(antialiased: false))
        }
        .clipShape(.rect(cornerRadius: 12, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel("Code that adds this Mac to a phone")
    }
}

struct TailscaleOpenProblem: View {
    @ObservedObject private var net = TailnetModel.shared
    var body: some View {
        if let p = net.here?.problem, net.canOpen { Text(TailnetModel.sentence(p)).foregroundStyle(.red) }
    }
}

/// The mark as close to its word as a letter would be.
struct MarkBeside: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) { configuration.icon; configuration.title }
    }
}

extension View {
    /// What the rows above need of the page they are on, once.
    func keepsTailscaleCurrent() -> some View { modifier(TailscaleCurrent()) }
}

private struct TailscaleCurrent: ViewModifier {
    @ObservedObject private var net = TailnetModel.shared
    @ObservedObject private var auto = AutoConnect.shared

    func body(content: Content) -> some View {
        content
            .onAppear { net.refresh() }
            // What comes next here happens elsewhere, so it is asked after.
            .task(id: net.signIn) {
                guard [.approval, .connecting].contains(net.signIn) else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(3))
                    net.refreshNode()
                }
            }
            // Beside the other one: a view shows only one of its own.
            .background(Color.clear.confirmationDialog("Connect your machines automatically?", isPresented: $auto.asks) {
                Button("Connect Automatically") { auto.set(true) }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text("This Mac and your other machines with Conterm X then open to each other, with full access to their terminals. Only devices signed in to Tailscale as you get in. You can change this in Settings › Machines.")
            })
            .confirmationDialog("Sign out of Tailscale?", isPresented: $net.asksSignOut) {
                Button("Sign Out", role: .destructive) { net.signOut() }
            } message: {
                Text("Conterm X on this Mac leaves your Tailscale network. Sessions on other machines keep running there, but you can't reach them from here until you sign in again.")
            }
    }
}
