import CxCore
import Foundation

/// The machine that a pane shows, and with it where what is opened beside the
/// pane belongs.
enum Whereabouts: Equatable {
    /// The one its shell was started on.
    case own
    /// The one an `ssh` in it leads to, by an address that is good from here, and
    /// the folder there if it said.
    case reached(String, folder: String?)
    /// Known only by its name.
    case outOfReach(String)
}

extension Pane {
    /// On the way to a machine to open something there. `opens`: its connection
    /// is there already, and `name` is what is opened.
    struct Reaching: Equatable {
        let name: String
        var installs = false, opens = false
        var words: String { opens ? "Opening \(name)…" : installs ? "Installing on \(name)…" : "Connecting to \(name)…" }
    }

    /// What the other end of an `ssh` has said of itself.
    struct FarEnd: Equatable {
        /// What the machine it leads to calls itself; the name that `ssh` has for
        /// it is often another.
        var first: String?
        /// The one that spoke last. It is another if somebody went on from there.
        var now: String?
        /// Its shell reports each folder, which says more than its title does.
        var reports = false
    }

    /// The name of a machine further on than the one its `ssh` leads to.
    var wentOn: String? { far.now == far.first ? nil : far.now }

    func hear(farName: String) {
        if far.first == nil { far.first = farName }
        far.now = farName
    }

    /// An `ssh` was seen to start. In one that goes on already, it goes further.
    func dials(_ dial: SSHDial) {
        guard remoteDial != dial else { return }
        if remoteDial != nil {
            far.first = far.first ?? remoteHost
            far.now = dial.host
            far.reports = false
        }
        remoteDial = dial
    }

    /// `bob@box: ~/work`, which the shell of many a server has for a title where
    /// it reports nothing else.
    ///
    /// The first one may come from an `ssh` that no command line told of, as by an
    /// alias; or from a container, which is no other machine.
    func hear(farPrompt host: String, _ folder: String) {
        guard remoteHost != nil else {
            return CxServer.send(.way(self)) { [weak self] a in
                guard let self, remoteHost == nil, let dial = (try? a.get())?.text.flatMap(SSHDial.init(address:)) else { return }
                dials(dial)
                remoteHost = dial.host
                hear(farPrompt: host, folder)
            }
        }
        hear(farName: host)
        guard !far.reports else { return }
        if !cwdIsRemote { home = cwd }
        let name = wentOn ?? remoteDial?.host ?? host
        if remoteHost != name { remoteHost = name }
        if cwd != folder { cwd = folder }
        if !cwdIsRemote { cwdIsRemote = true }
    }

    /// A command has ended. If that was the `ssh`, its machine goes with it, also
    /// where the shell here says nothing new of its folder. But a shell over there
    /// tells of its commands as well, so the server is asked if the `ssh` still runs.
    func looksHome(then: @escaping @MainActor () -> Void) {
        guard site == nil, host == nil, remoteHost != nil else { return }
        CxServer.send(.way(self)) { [weak self] a in if let self, comesHome(try? a.get()) { then() } }
    }

    /// Whether the answer says so, and there was anything to take back.
    func comesHome(_ answer: Cx.Reply?) -> Bool {
        guard answer?.ok == true, answer?.text == nil, host == nil, remoteHost != nil else { return false }
        if cwdIsRemote { cwd = home }
        (remoteHost, remoteDial, cwdIsRemote) = (nil, nil, false)
        return true
    }
}

private extension Cx.Request {
    @MainActor static func way(_ pane: Pane) -> Cx.Request {
        var r = Cx.Request(op: .way)
        r.id = pane.id.uuidString
        return r
    }
}

extension AppState {
    /// Asks the pane's server, which can look at the `ssh` that runs. What the
    /// pane shows of it is less: an alias has a name of its own.
    func whereabouts(of pane: Pane, then: @escaping @MainActor (Whereabouts) -> Void) {
        guard type(of: pane) == nil else { return then(.own) }
        if let host = host(of: pane) {
            // Not worth the time to ask unless it is seen to have gone on.
            guard let d = pane.remoteDial, d != SSHDial(machine: host) else { return then(.own) }
            RemoteHosts.shared.send(.way(pane), to: host, now: true) { a in
                let went = (try? a.get())?.text != nil
                then(went ? .outOfReach("\(d.name) is reached from \(CxRemote.display(host)), not from this Mac") : .own)
            }
            return
        }
        CxServer.send(.way(pane)) { a in
            let folder = pane.cwdIsRemote ? pane.cwd : nil
            guard let way = Self.wayOut(of: pane, try? a.get()) else { return then(.own) }
            if let there = pane.wentOn { return then(.outOfReach("\(there) is reached from \(CxRemote.display(way)), not from this Mac")) }
            then(.reached(way, folder: folder))
        }
    }

    /// What the pane shows counts only if its server doesn't know the question,
    /// as an older one: whatever prints a title there could name any machine.
    static func wayOut(of pane: Pane, _ answer: Cx.Reply?) -> String? {
        answer?.ok == true ? answer?.text : pane.remoteDial?.address ?? pane.awayHost.map(Upload.recentTarget)
    }

    /// Something can't be opened on a machine that an `ssh` leads to. If Conterm X
    /// is all that is missing there, it is offered.
    func cannotOpen(_ type: String, on address: String, for pane: Pane, _ e: any Error, again: @escaping @MainActor () -> Void) {
        let name = CxRemote.display(address), what = BlockModel.name(of: type)
        guard CxRemote.isNotInstalled(e) else {
            guard Self.isDenied(e) else { return DropAlert(topic: what, title: "Can’t reach \(name)", message: "\(e)", tone: .warn).ask { _ in } }
            return DropAlert(topic: what, title: "\(name) doesn’t take your key", message: """
                \(what) opens a connection of its own, which can’t ask for a password. Give \(name) your key once, with the password, and it \
                opens. If it has your key, load that with ssh-add.
                """, tone: .warn, buttons: ["Give It My Key", "Not Now"]).ask { [weak self, weak pane] answer in
                guard answer == 0, let pane else { return }
                self?.giveKey(to: address, below: pane)
            }
        }
        install(for: pane, on: address, .init(topic: what, title: "Install Conterm X on \(name)?",
                                              message: "\(what) needs it there. It goes into your home folder, without root, and answers only through your own ssh.",
                                              buttons: ["Install", "Not Now"]), then: again)
    }

    /// The Conterm X there is from before there was a block of this type.
    nonisolated static func isTooOld(_ why: String?) -> Bool {
        guard let why else { return false }
        return why.hasPrefix("there is no type of block") || why.contains("of the block contract, and this Conterm X has")
    }
    func offerUpdate(for type: String, on address: String, pane: Pane, again: @escaping @MainActor () -> Void) {
        let name = CxRemote.display(address), what = BlockModel.name(of: type)
        install(for: pane, on: address, .init(topic: what, title: "Update Conterm X on \(name)?",
                                              message: "The one there is older and has no \(what). What runs in it goes on.",
                                              buttons: ["Update", "Not Now"]), then: again)
    }

    private func install(for pane: Pane, on address: String, _ question: DropAlert, then again: @escaping @MainActor () -> Void) {
        question.ask { [weak pane] answer in
            guard answer == 0, let pane else { return }
            let name = CxRemote.display(address), what = question.topic
            pane.reaching = .init(name: name, installs: true)
            Task {
                let r = await Task.detached { Result { try CxInstall.install(on: address, archive: nil) } }.value
                pane.reaching = nil
                switch r {
                case .success: again()
                case .failure(let e): DropAlert(topic: what, title: "Conterm X wasn’t installed", message: "\(e)", tone: .bad).ask { _ in }
                }
            }
        }
    }

    /// What `ssh` says when it would have had to ask.
    nonisolated static func isDenied(_ e: any Error) -> Bool {
        let said = "\(e)".lowercased()
        return ["permission denied", "publickey", "too many authentication"].contains(where: said.contains)
    }

    /// In a pane, as it asks for the password. It closes if all went well, and the
    /// keyboard is back in the one above.
    private func giveKey(to address: String, below pane: Pane) {
        guard let line = Self.keyLine(address) else { return Sounds.play(.error) }
        var r = Cx.Request(op: .split)
        r.id = pane.id.uuidString
        r.axis = .vertical
        r.text = line
        CxServer.send(r) { [weak self] a in
            switch a.map({ $0.pane.flatMap(UUID.init(uuidString:)) }) {
            case .success(let id?): if self?.pane(id: id) != nil { self?.goTo(id) } else { self?.awaited = id }
            case .success: Sounds.play(.error)
            case .failure(let e): pane.clip = .init(note: "\(e)", symbol: "exclamationmark.triangle", failed: true)
            }
        }
    }
    nonisolated static func keyLine(_ address: String) -> String? {
        SSHDial(address: address).map { (["ssh-copy-id"] + $0.copyIDWords.map(Upload.quoted)).joined(separator: " ") + " && exit" }
    }
}
