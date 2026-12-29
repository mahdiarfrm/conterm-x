import AppKit
import CBloodPane
import CxCore

extension Ghostty {
    /// One terminal: a pane of Blood's, the program that writes to it, and the view it is drawn in.
    ///
    /// The library is called on the main thread only. What it wants done waits in it as actions,
    /// which are taken after every call that can leave some.
    @MainActor
    final class SurfaceController: ObservableObject {
        let app: App
        /// Held here, since SwiftUI lets go of it whenever the panes are arranged anew.
        var view: SurfaceView?
        /// What SwiftUI moves about; `view` stays in it.
        var hostView: SurfaceHostView?
        /// 0 before `start(view:)` and after `forceFreeSurface()`.
        private(set) var pane: UInt64 = 0
        private var process: PaneProcess?
        /// Written before there was a program to read it.
        private var early: [UInt8] = []

        @Published var title = ""
        @Published var pwd = ""
        @Published var processExited = false

        var onClose: (() -> Void)?
        var onPwdChange: ((String) -> Void)?
        var onTitleChange: ((String) -> Void)?
        /// It took the keyboard.
        var onActivate: (() -> Void)?
        var onSplit: ((SplitAxis) -> Void)?
        /// A path in its text was ⌘-clicked, with the machine it is said to be on.
        var onPath: ((String, String?) -> Void)?
        /// Esc was pressed. An agent that is stopped with it doesn't say so.
        var onInterrupt: (() -> Void)?
        /// OSC 9;4: state and per cent, -1 without one.
        var onAgentProgress: ((Int, Int) -> Void)?
        /// OSC 9, 777 and 99: title and body.
        var onAgentNotify: ((String, String) -> Void)?
        /// OSC 133: exit code, -1 without one, and nanoseconds.
        var onCommandFinished: ((Int, UInt64) -> Void)?
        /// Nil when nothing is searched for.
        var onSearchTotal: ((Int?) -> Void)?
        /// From 1.
        var onSearchSelected: ((Int?) -> Void)?
        /// The search field is wanted, with this in it.
        var onStartSearch: ((String?) -> Void)?
        var onEndSearch: (() -> Void)?
        /// Rows there are, the first that shows, and how many show. All of them do without a history.
        var onScrollbar: ((UInt64, UInt64, UInt64) -> Void)?
        /// True if the paths were dealt with, and not to be pasted.
        var onFileDrop: ((Cargo) -> Bool)?
        /// Something was typed or pasted here.
        var wasUsed = false
        var onClip: ((_ pasted: Bool, _ text: String) -> Void)?

        // Read by `start(view:)`.
        var startingDir: String?
        var surfaceContext: SurfaceContext = .window
        var paneID: UUID?
        /// The machine its shell is on, when not this one.
        var host: String?
        /// A restored pane's variable (`RestoreHandoff`).
        var restoreEnvironment: (String, String)?
        /// 0 for the config's.
        var fontSize: Double = 0

        var logID: String { paneID.map { String($0.uuidString.prefix(8)) } ?? "?" }

        init(app: App) {
            self.app = app
            config = app.config
            clock = DispatchSource.makeTimerSource(queue: .main)
            clock.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.frame() } }
            clock.schedule(deadline: .distantFuture)
            clock.activate()
        }
        isolated deinit {
            forceFreeSurface()
            clock.cancel()
        }

        /// The app's, or that of a window with a theme of its own.
        var config: TerminalConfig { didSet { dress() } }

        // MARK: Beginning and end

        @discardableResult
        func start(view: SurfaceView) -> Bool {
            self.view = view
            view.controller = self
            return createSurfaceIfNeeded()
        }

        @discardableResult
        func createSurfaceIfNeeded() -> Bool {
            if pane != 0 { return true }
            guard let view else { return false }
            scale = view.window?.backingScaleFactor ?? 2
            size = view.bounds.size
            // A cell of a hundred columns, which is how the config has it: in bytes.
            let history = min(max(config.history / 800, 1000), 100_000)
            pane = cbp_new(UInt64(UInt(bitPattern: Unmanaged.passUnretained(view.paneLayer).toOpaque())),
                           Float(size.width), Float(size.height), Float(scale), UInt64(history))
            guard pane != 0 else { clog("conterm: no renderer for a pane"); return false }
            SurfaceRegistry.register(self)
            dress()
            // The program starts with the size the pane will have, as soon as that is known. One that
            // isn't shown gets none, and starts all the same.
            DispatchQueue.main.async { [weak self] in
                guard let self, let view = self.view, let window = view.window else { return }
                view.pushSizeToSurface()
                if window.isKeyWindow { window.makeFirstResponder(view) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.startProgram() }
            return true
        }

        private func startProgram() {
            guard pane != 0, process == nil, !hasEnded else { return }
            var env = ProcessInfo.processInfo.environment
            env["GHOSTTY_BIN_DIR"] = Bundle.main.executableURL?.deletingLastPathComponent().path
            env["GHOSTTY_SHELL_FEATURES"] = "cursor:\(config.cursorBlinks ? "blink" : "steady"),ssh-env,sudo,title"
            if let paneID { env["CONTERM_PANE_ID"] = paneID.uuidString }
            if let (k, v) = restoreEnvironment { env[k] = v }
            // The shell and the app have to agree on where the user's files are.
            if InstanceState.stagedUserHome { env["CONTERM_USER_HOME"] = InstanceState.userHome }

            let words: [String], path: String
            // The pane shows a shell the server owns, when there is one.
            if let command = paneID.flatMap({ CxServer.attachCommand(for: $0, on: host, cwd: startingDir) }) {
                (path, words) = ("/bin/sh", ["sh", "-c", "exec \(command)"])
                if host == nil { env["CX_SOCKET"] = CxServer.socketPath }
            } else {
                path = env["SHELL"] ?? "/bin/zsh"
                let name = (path as NSString).lastPathComponent
                words = ["-" + name]
                if name == "zsh", let resources = env["GHOSTTY_RESOURCES_DIR"] {
                    env["GHOSTTY_ZSH_ZDOTDIR"] = env["ZDOTDIR"]
                    env["ZDOTDIR"] = resources + "/shell-integration/zsh"
                }
            }
            // The app has a folder of its own only when a shell has started it.
            let own = FileManager.default.currentDirectoryPath
            let folder = host != nil ? nil : startingDir?.isEmpty == false ? startingDir : own == "/" ? nil : own
            let grid = self.grid
            process = PaneProcess(words, path: path, environment: env, folder: folder,
                                  columns: grid.columns, rows: grid.rows, pixels: pixels(grid.columns, grid.rows),
                                  onOutput: { [weak self] in self?.feed($0) }, onEnd: { [weak self] in self?.programEnded() })
            guard let process else {
                clog("conterm: pane=\(logID) has no program: \(String(cString: strerror(errno)))")
                return show("The shell couldn't be started: \(String(cString: strerror(errno)))\r\n")
            }
            process.write(early)
            early = []
        }

        private var hasEnded = false
        private func programEnded() {
            hasEnded = true
            process?.close()
            process = nil
            childExited()
            if !processExited { show("\r\nThe shell has ended. Press any key to close this pane.\r\n") }
        }

        /// The program is hung up at once. The pane stays until its view has left the window: while a
        /// split closes, Core Animation still shows the layer it draws into.
        func forceFreeSurface() {
            guard pane != 0 else { return }
            let last = pane
            pane = 0
            view?.paneLayer.pane = 0
            due = .max
            clock.schedule(deadline: .distantFuture)
            SurfaceRegistry.unregister(self)
            process?.close()
            process = nil
            Self.free(last, with: (view, hostView), attempt: 0)
            view = nil
            hostView = nil
        }

        private static func free(_ pane: UInt64, with views: (SurfaceView?, SurfaceHostView?), attempt: Int) {
            let isShown = views.0?.window != nil || views.1?.window != nil
            if isShown, attempt < 20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    MainActor.assumeIsolated { free(pane, with: views, attempt: attempt + 1) }
                }
                return
            }
            views.1?.removeFromSuperview()
            // After the transaction that takes the layer away.
            DispatchQueue.main.async {
                cbp_free(pane)
                _ = views
            }
        }

        // MARK: Looks

        private(set) var font: EditorFont?
        /// Points added with ⌘+ and taken with ⌘-.
        private var enlarged = 0.0
        private var scale: CGFloat = 2
        private var size = CGSize.zero

        /// Takes font, colours and the rest from the config.
        private func dress() {
            guard pane != 0 else { return }
            let font = config.font(size: min(max((fontSize > 0 ? fontSize : config.size) + enlarged, 5), 120), scale: scale)
            if self.font?.choice != font.choice {
                for (i, d) in config.faces(font).enumerated() {
                    _ = cbp_font(pane, UInt32(i), UInt64(UInt(bitPattern: Unmanaged.passUnretained(d).toOpaque())))
                }
            }
            self.font = font
            var style = config.style(font)
            _ = cbp_set_style(pane, &style)
            _ = cbp_set_colors(pane, config.colors.bytes, 75, config.colors.isLight ? 1 : 0)
            fit()
        }

        /// The library has the same room on both sides. What is at the bottom and on the right in
        /// excess or in want of that goes into the size.
        private func fit() {
            guard pane != 0, size.width >= 1, size.height >= 1 else { return }
            let p = config.padding
            _ = cbp_resize(pane, Float(size.width), Float(size.height), Float(p.left - p.right), Float(p.top - p.bottom), Float(scale), now)
            took()
            if view?.window != nil { frame(CBP_FRAME_FORCE | CBP_FRAME_LAYOUT) }
        }

        private var grid: (columns: Int, rows: Int) {
            guard let cell = font?.cellSize, size.width >= 1 else { return (80, 24) }
            let p = config.padding
            return (max(1, Int((size.width - p.left - p.right) / cell.width)), max(1, Int((size.height - p.top - p.bottom) / cell.height)))
        }
        private func pixels(_ columns: Int, _ rows: Int) -> (Int, Int) {
            guard let cell = font?.cell else { return (0, 0) }
            return (columns * cell.width, rows * cell.height)
        }

        /// In points. Nothing happens if it is that already.
        func setSize(_ new: CGSize, scale newScale: CGFloat) {
            guard pane != 0, new != size || newScale != scale else { return startProgram() }
            size = new
            if newScale != scale { scale = newScale; dress() } else { fit() }
            startProgram()
        }

        // MARK: Frames

        /// One timer for all that is due later: the next frame of a stream, the cursor's blink, a
        /// size that has settled.
        private let clock: DispatchSourceTimer
        private var due: UInt64 = .max
        private var drawn: UInt64 = 0
        private var touched: UInt64 = 0
        private(set) var isVisible = true
        private var now: UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

        /// Hidden, it still hears its program and keeps its screen; it only isn't drawn.
        func setVisible(_ visible: Bool) {
            guard pane != 0, visible != isVisible else { return }
            isVisible = visible
            clog("conterm: surface \(visible ? "resumed" : "PAUSED") pane=\(logID) title=\(title)")
            // The layer can have lost what it showed.
            if visible { draw() }
        }

        func draw() { frame(CBP_FRAME_FORCE) }
        func refresh() { draw() }

        private func wake(at t: UInt64) {
            guard t < due else { return }
            due = t
            clock.schedule(deadline: DispatchTime(uptimeNanoseconds: t), leeway: .milliseconds(1))
        }

        /// Something has changed. While the user is at it, every frame of the display is worth
        /// having; what runs by itself gets sixty a second.
        private func changed() {
            let now = now, most = view?.window?.screen?.maximumFramesPerSecond ?? 60
            let gap = 1_000_000_000 / UInt64(now - touched < 500_000_000 ? max(most, 60) : 60)
            // A screen is often written in several pieces, a moment apart.
            wake(at: max(now + 1_000_000, drawn + gap))
        }

        private func frame(_ how: UInt32 = 0) {
            guard pane != 0 else { return }
            due = .max
            let isShown = isVisible && !PowerState.shared.isAsleep
            let now = now, next = cbp_frame(pane, now, isShown ? how : CBP_FRAME_HIDDEN)
            if isShown {
                drawn = now
                view?.paneLayer.pane = pane
                if VoiceOver.shared.isOn { view?.screenReader.screenChanged() }
            }
            took()
            report()
            guard pane != 0, next != 0 else { return }
            wake(at: max(next, now + 1_000_000_000 / 120))
        }

        // MARK: What it says

        private func feed(_ bytes: UnsafeRawBufferPointer) {
            guard pane != 0 else { return }
            _ = cbp_feed(pane, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, now)
            took()
            changed()
        }
        private func show(_ s: String) { Array(s.utf8).withUnsafeBytes { feed($0) } }

        private var startedAt: UInt64?

        /// Takes what waits. Anything called from here can end the pane.
        private func took() {
            var kind: Int32 = 0, value: Int32 = 0
            while pane != 0 {
                let n = cbp_action(pane, &kind, &value)
                guard n >= 0 else { break }
                act(kind, value, taken(n))
            }
            let trap = cbp_rt_last_trap_code()
            if trap != 0, trap != Self.told { Self.told = trap; clog("conterm: Blood stopped a call: \(trap) \(cbp_rt_last_trap_msg().map { String(cString: $0) } ?? "")") }
        }
        private static var told: Int32 = 0

        private func taken(_ n: Int64) -> [UInt8] {
            guard n > 0 else { return [] }
            var bytes = [UInt8](repeating: 0, count: Int(n))
            return cbp_take(pane, &bytes, bytes.count) == n ? bytes : []
        }

        private func act(_ kind: Int32, _ value: Int32, _ bytes: [UInt8]) {
            var text: String { String(decoding: bytes, as: UTF8.self) }
            switch kind {
            case CBP_ACTION_SEND: write(bytes)
            case CBP_ACTION_RESIZE:
                let columns = Int(value) / 65536, rows = Int(value) % 65536
                process?.resize(columns: columns, rows: rows, pixels: pixels(columns, rows))
            case CBP_ACTION_COPY: copy(text)
            case CBP_ACTION_CLIPBOARD: if config.isClipboardWritable { copy(text) }
            // An empty answer, for nobody to wait. What is in the clipboard isn't the program's.
            case CBP_ACTION_CLIPBOARD_ASKED: write(Array("\u{1b}]52;c;\u{1b}\\".utf8))
            case CBP_ACTION_LINK:
                if value == 0 { openDetectedURL(text, from: self) } else { onPath?(value > 1 ? "\(text):\(value - 1)" : text, nil) }
            case CBP_ACTION_TITLE: took(title: text)
            case CBP_ACTION_FOLDER: took(folder: text)
            case CBP_ACTION_NOTIFY:
                let part = bytes.split(separator: 0, maxSplits: 1, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
                onAgentNotify?(part.first ?? "", part.count > 1 ? part[1] : "")
            case CBP_ACTION_PROGRESS: onAgentProgress?(Int(value) / 1000, Int(value) % 1000)
            case CBP_ACTION_STARTED: startedAt = now
            case CBP_ACTION_FINISHED:
                guard let from = startedAt else { return }
                startedAt = nil
                onCommandFinished?(value == .min ? -1 : Int(value), now - from)
            default: break
            }
        }

        private func copy(_ text: String) {
            guard !text.isEmpty else { return }
            onClip?(false, text)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            ClipboardHistory.shared.record(text)
        }

        private var told: (total: UInt64, offset: UInt64, rows: UInt64)?
        private var found: (total: Int, shown: Int)?
        private var isSearching = false
        /// The rows the program writes to are below what shows.
        private(set) var isScrolledBack = false

        /// Tells whoever shows it how far it is scrolled and what was found.
        private func report() {
            guard let i = info else { return }
            let history = i.flags & CBP_ALTERNATE != 0 ? 0 : i.history, rows = UInt64(i.rows)
            let bar = (history + rows, history - min(i.offset, history), rows)
            isScrolledBack = i.offset > 0
            if told == nil || told! != bar { told = bar; onScrollbar?(bar.0, bar.1, bar.2) }
            view?.isOverLink = i.flags & CBP_LINK != 0
            guard isSearching else { return }
            let new = (Int(i.matches), Int(i.active_match))
            if found?.total != new.0 { onSearchTotal?(new.0) }
            if found?.shown != new.1 { onSearchSelected?(new.1 > 0 ? new.1 : nil) }
            found = new
        }

        // MARK: Reading

        var info: cbp_info? {
            guard pane != 0 else { return nil }
            var i = cbp_info()
            return cbp_get_info(pane, &i) == 0 ? i : nil
        }

        /// `from` counts from the start of the history. `joins` makes a line of those the width broke.
        func text(from: UInt64, rows: UInt64, joins: Bool) -> String {
            guard pane != 0 else { return "" }
            return String(decoding: taken(cbp_rows(pane, from, rows, joins)), as: UTF8.self)
        }

        func hasSelection() -> Bool { info.map { $0.flags & CBP_SELECTION != 0 } ?? false }
        var selectedText: String { pane == 0 ? "" : String(decoding: taken(cbp_selected(pane)), as: UTF8.self) }
        /// The first and the last cell, with rows from the start of the history.
        var selectedCells: (from: (row: Int64, column: Int), to: (row: Int64, column: Int))? {
            guard let i = info, i.flags & CBP_SELECTION != 0 else { return nil }
            return ((Int64(i.from_row), Int(i.from_col)), (Int64(i.to_row), Int(i.to_col)))
        }

        /// The last rows as text, for a session to be restored. Nil without any.
        func captureScrollback(maxBytes: Int = 16_384, maxRows: UInt64 = 600) -> String? {
            guard let i = info else { return nil }
            let total = i.history + UInt64(i.rows), first = total > maxRows ? total - maxRows : 0
            let s = text(from: first, rows: maxRows, joins: true).trimmingCharacters(in: .newlines)
            return s.isEmpty ? nil : s.utf8.count > maxBytes ? String(s.suffix(maxBytes)) : s
        }

        /// There is a program, and it hasn't ended.
        var hasLiveProcess: Bool { pane != 0 && !hasEnded && process?.hasExited != true }
        /// `zsh` at a prompt, `vim` or `claude` while one runs.
        var foregroundProcessName: String? { process?.foregroundName }

        // MARK: Input

        /// To the program as it is.
        private func write(_ bytes: [UInt8]) {
            if let process { process.write(bytes) } else if !hasEnded { early += bytes }
        }

        /// The user did something here: what follows is for them, and shows at the end.
        private func touch() { touched = now }

        /// Runs a call of the library that takes input.
        private func input(_ call: (UInt64, UInt64) -> Int64) {
            guard pane != 0 else { return }
            touch()
            _ = call(pane, now)
            took()
            changed()
        }

        func setFocus(_ focused: Bool) {
            hasKeyboard = focused
            focusChanged()
        }
        private var hasKeyboard = false
        private var isFocused = false
        func focusChanged() {
            let new = hasKeyboard && app.isActive
            guard pane != 0, new != isFocused else { return }
            isFocused = new
            _ = cbp_focus(pane, new, now)
            took()
            changed()
        }

        /// `action`: 0 pressed, 1 held, 2 let go.
        func key(_ key: UInt32, mods: UInt32, action: UInt32, text: String, shifted: UInt32) {
            if hasEnded, action == 0, mods & CBP_COMMAND == 0 { return requestedClose() }
            input { cbp_key($0, key, mods, action, Array(text.utf8), text.utf8.count, shifted, 0, $1) }
        }
        /// From an input method.
        func compose(_ text: String, cursor: Int, isDone: Bool) {
            input { cbp_text($0, Array(text.utf8), text.utf8.count, isDone ? 1 : 3, UInt32(cursor), $1) }
        }
        func pointer(_ what: UInt32, button: UInt32, at p: CGPoint, clicks: Int, mods: UInt32) {
            input { cbp_pointer($0, what, button, Float(p.x), Float(p.y), UInt32(clamping: clicks), mods, $1) }
        }
        func scroll(lines: Int, at p: CGPoint, mods: UInt32) {
            input { cbp_scroll($0, Int32(clamping: lines), Float(p.x), Float(p.y), mods, $1) }
        }

        /// As a paste: in brackets if the program asks for that.
        func sendText(_ s: String) {
            wasUsed = true
            input { cbp_text($0, Array(s.utf8), s.utf8.count, 2, 0, $1) }
        }
        /// As if typed: a paste could be taken for one, and its line breaks wouldn't run anything.
        func typeText(_ s: String) {
            guard pane != 0, !s.isEmpty else { return }
            wasUsed = true
            type(Array(s.utf8))
        }
        private func type(_ bytes: [UInt8]) {
            write(bytes)
            input { cbp_go($0, 1, 0, $1) }
        }
        /// Agents send off what was written only on a key of its own.
        func sendReturn() {
            wasUsed = true
            key(CBP_KEYS + CBP_KEY_ENTER, mods: 0, action: 0, text: "", shifted: 0)
        }

        func copySelection() { performBindingAction("copy_to_clipboard") }

        func paste() {
            wasUsed = true
            let board = NSPasteboard.general
            var text = board.string(forType: .string) ?? ""
            // Some copy an image and nothing else. An agent reads it from its path; for a shell on
            // another machine it is sent there first.
            if text.isEmpty, let path = ImagePaste.materializePNG(from: board, prefix: "paste"), onFileDrop?(.init(paths: [path])) != true {
                text = ImagePaste.shellQuote(path) + " "
            }
            guard !text.isEmpty else { return }
            guard config.asksBeforePaste, !isSafe(text) else { return paste(text) }
            guard !Self.isAsking else { return }
            Self.isAsking = true
            PasteQuestion.ask(text) { [weak self] yes in
                Self.isAsking = false
                if yes { self?.paste(text) }
            }
        }
        private static var isAsking = false
        private func paste(_ text: String) {
            sendText(text)
            onClip?(true, text)
        }
        /// Without brackets a line break runs what is before it; with them, only their end can.
        private func isSafe(_ text: String) -> Bool {
            if let i = info, i.flags & CBP_BRACKETS != 0 { return !text.contains("\u{1b}[201~") }
            return !text.contains("\n") && !text.contains("\r")
        }

        // MARK: Search

        func search(_ needle: String) {
            isSearching = !needle.isEmpty
            jump { _ = cbp_find($0, Array(needle.utf8), needle.utf8.count) }
            if !isSearching { found = nil; onSearchTotal?(nil); onSearchSelected?(nil) }
        }
        func navigateSearch(next: Bool) { jump { _ = cbp_find_next($0, next ? 1 : -1) } }
        func endSearch() {
            search("")
            onEndSearch?()
        }

        private func jump(_ call: (UInt64) -> Void) {
            guard pane != 0 else { return }
            touch()
            call(pane)
            took()
            changed()
        }

        // MARK: Actions by name

        /// Those of the config's `keybind`, as far as they are a terminal's. False if it isn't one, or
        /// there was nothing to do.
        @discardableResult
        func performBindingAction(_ action: String) -> Bool {
            guard pane != 0 else { return false }
            let part = action.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let what = part[0], arg = part.count > 1 ? part[1] : "", number = Double(arg)
            let rows = Double(info?.rows ?? 24)
            func go(_ to: UInt32, _ n: Double = 0) { input { cbp_go($0, to, Int32(clamping: Int(n.rounded())), $1) } }
            switch what {
            case "copy_to_clipboard":
                guard hasSelection() else { return false }
                copy(selectedText)
            case "paste_from_clipboard": paste()
            case "select_all": input { p, _ in cbp_do(p, 0) }
            case "clear_screen": clear()
            case "reset": input { p, _ in cbp_do(p, 3) }
            case "search": search(arg)
            case "search_selection":
                let s = selectedText
                guard !s.isEmpty else { return false }
                onStartSearch?(s)
            case "start_search": onStartSearch?(nil)
            case "navigate_search": navigateSearch(next: arg != "previous")
            case "end_search":
                guard isSearching else { return false }
                endSearch()
            case "scroll_to_top": go(0)
            case "scroll_to_bottom": go(1)
            case "scroll_page_up": go(2, rows)
            case "scroll_page_down": go(2, -rows)
            case "scroll_page_fractional": go(2, -(number ?? 0) * rows)
            case "scroll_page_lines": go(2, -(number ?? 0))
            case "jump_to_prompt": go(3, number ?? 0)
            case "increase_font_size": enlarge(number ?? 1)
            case "decrease_font_size": enlarge(-(number ?? 1))
            case "reset_font_size": enlarge(nil)
            case "set_font_size": enlarge(nil); enlarge((number ?? config.size) - config.size)
            case "text": type(Self.unescaped(arg))
            case "csi": type([0x1b, 0x5b] + arg.utf8)
            case "esc": type([0x1b] + arg.utf8)
            case "ignore": break
            case "reload_config": (NSApp.delegate as? AppDelegate)?.reloadConfigAndReapplyBlur()
            default: return false
            }
            return true
        }

        private func enlarge(_ points: Double?) {
            enlarged = points.map { enlarged + $0 } ?? 0
            dress()
        }

        /// At a prompt the shell draws its line again. A program that runs would take the form feed
        /// for something typed, so there only what shows is cleared.
        private func clear() {
            guard let i = info, i.flags & CBP_ALTERNATE == 0 else { return }
            input { p, _ in cbp_do(p, 2) }
            if startedAt == nil { type([0x0c]) } else { show("\u{1b}[H\u{1b}[2J\u{1b}[3J") }
        }

        /// `\x1b`, `\n` and the like, as in a string of Zig.
        static func unescaped(_ s: String) -> [UInt8] {
            var out: [UInt8] = [], rest = Array(s.utf8)[...]
            while let c = rest.popFirst() {
                guard c == UInt8(ascii: "\\"), let e = rest.popFirst() else { out.append(c); continue }
                switch e {
                case UInt8(ascii: "n"): out.append(0x0a)
                case UInt8(ascii: "r"): out.append(0x0d)
                case UInt8(ascii: "t"): out.append(0x09)
                case UInt8(ascii: "x"):
                    if let b = UInt8(String(decoding: rest.prefix(2), as: UTF8.self), radix: 16) { out.append(b); rest = rest.dropFirst(2) }
                default: out.append(e)
                }
            }
            return out
        }
    }
}
