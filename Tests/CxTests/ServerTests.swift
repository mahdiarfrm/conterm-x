import CxCore
import Foundation
import Testing

/// Drives a real `cxd` on a private socket, the way `cx` and the app do.
@Suite struct ServerTests {
    final class Harness {
        let dir: URL
        let socket: String
        private(set) var process = Process()
        static let bin = ProcessInfo.processInfo.environment["CX_TEST_BIN"]
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent(".build/debug").path

        private let more: [String: String], tools: String?, log: String?, says: String
        /// `home`: the server too has its settings in the folder of the test.
        init(idle: String = "60", finish: String = "0.1", home: Bool = false, env: [String: String] = [:], bin: String? = nil, log: String? = nil) throws {
            tools = bin
            self.log = log
            says = "/tmp/cxt-says-\(UUID().uuidString.prefix(8))"
            dir = URL(fileURLWithPath: "/tmp/cxt-\(UUID().uuidString.prefix(8))")
            more = home ? env.merging(["CONTERM_STATE_HOME": dir.path]) { $1 } : env
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: says, contents: nil)
            socket = dir.path + "/s"
            try start(idle: idle, finish: finish)
        }
        /// Ends the server and every shell as a restart of the Mac would and
        /// brings up another server.
        func restart(_ how: Int32 = SIGTERM, meanwhile: () throws -> Void = {}) throws {
            try replaceServer(how) { self.endShells(); try meanwhile() }
        }
        /// The same, and the next server finds that the machine has restarted.
        func reboot(_ how: Int32 = SIGKILL, meanwhile: () throws -> Void = {}) throws {
            if how == SIGKILL { settle() }
            boots += 1
            try restart(how, meanwhile: meanwhile)
        }
        private var boots = 1
        /// A server that is killed keeps what it has written, which it does a
        /// moment after it has answered.
        func waitForDisk(_ kind: String, _ id: String, has text: String = "") throws {
            try wait("\(id) in \(kind)") {
                guard let s = try? String(contentsOfFile: "\(self.socket)-\(kind)/\(id).json", encoding: .utf8) else { return false }
                return text.isEmpty || s.contains(text)
            }
        }
        /// The records as they are on disk, until they rest.
        private func settle() {
            func records() -> [String: Date] {
                var all: [String: Date] = [:]
                for kind in ["sessions", "panes", "blocks"] {
                    let d = "\(socket)-\(kind)"
                    for f in (try? FileManager.default.contentsOfDirectory(atPath: d)) ?? [] {
                        all[d + "/" + f] = (try? FileManager.default.attributesOfItem(atPath: d + "/" + f))?[.modificationDate] as? Date
                    }
                }
                return all
            }
            var was = records(), since = Date()
            let end = Date(timeIntervalSinceNow: 3)
            while since.timeIntervalSinceNow > -0.25, Date() < end {
                usleep(30_000)
                let now = records()
                if now != was { was = now; since = Date() }
            }
        }
        /// Ends only the server and brings up another. One that is killed may
        /// lose what it did a moment ago, which is waited for unless `abrupt`.
        func replaceServer(_ how: Int32 = SIGKILL, abrupt: Bool = false, meanwhile: () throws -> Void = {}) throws {
            if how == SIGKILL, !abrupt { settle() }
            sysKill(process.processIdentifier, how); process.waitUntilExit()
            try meanwhile()
            process = Process()
            try start(idle: "60", finish: "0.1")
        }
        private func start(idle: String, finish: String) throws {
            process.executableURL = URL(fileURLWithPath: Self.bin + "/cxd")
            if let tools {
                // One that is replaced by an update closes what it inherited.
                // Foundation on Linux takes that for its end and then waits for
                // it, and for no other process, so a shell stands between them.
                process.executableURL = URL(fileURLWithPath: "/bin/sh")
                process.arguments = ["-c", "\"$0\"; exit", tools + "/cxd"]
            }
            process.environment = ["HOME": dir.path, "SWIFT_BACKTRACE": ProcessInfo.processInfo.environment["SWIFT_BACKTRACE"] ?? "", "CX_SOCKET": socket, "CX_IDLE_EXIT": idle, "CX_FINISH_DELAY": finish, "CX_SAVE_EVERY": "0.3", "CX_BOOT": "\(boots)", "PATH": "/usr/bin:/bin"].merging(more) { $1 }
            process.standardError = FileHandle(forUpdatingAtPath: log ?? says)
            try process.run()
            try wait("server up") { (try? CxSocket.connect(self.socket)).flatMap { $0 }.map { close($0); return true } ?? false }
        }
        deinit {
            if process.isRunning {
                // The shell in between may have been started deaf to it.
                if tools != nil, let pid = try? call(.init(op: .server)).server?.pid { sysKill(pid, SIGTERM) } else { process.terminate() }
                process.waitUntilExit()
            } else if process.terminationReason == .uncaughtSignal {
                // No test ends the last one like that.
                let said = (try? String(contentsOfFile: log ?? says, encoding: .utf8)) ?? ""
                Issue.record("the server ended by signal \(process.terminationStatus): \(said.suffix(6000))")
            }
            try? FileManager.default.removeItem(atPath: says)
            endShells()
            // A shell that is still ending may write its history into it, just
            // before it goes.
            for _ in 0..<50 where FileManager.default.fileExists(atPath: dir.path) {
                do { try FileManager.default.removeItem(at: dir) } catch { usleep(10_000) }
            }
        }
        /// Those of this server only: a holder is started with its socket's path.
        private func endShells() {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            p.arguments = ["-9", "-f", "cx-hold \(socket)-h/"]
            try? p.run(); p.waitUntilExit()
        }
        func call(_ r: Cx.Request) throws -> Cx.Reply {
            guard let fd = try CxSocket.connect(socket) else {
                throw CxSocket.Failure("no server: " + (process.isRunning ? "it runs, but its socket is \(access(socket, F_OK) == 0 ? "closed" : "gone")"
                    : "it ended with \(process.terminationStatus), \(process.terminationReason == .exit ? "by itself" : "by a signal")"))
            }
            defer { close(fd) }
            do { return try CxSocket.call(fd, r) } catch let e as CxSocket.Failure {
                let why = errno
                usleep(200_000)
                throw CxSocket.Failure("\(e) at \(r.op), errno \(why); the server " + (process.isRunning ? "runs" : "ended with \(process.terminationStatus)"))
            }
        }
        /// Written by another process: a program that this one starts at the
        /// same time would inherit the open file, and Linux runs none that is
        /// open for writing.
        static func script(_ text: String, at path: String) throws {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", "printf %s \"$1\" > \"$0\" && chmod 755 \"$0\"", path, text]
            try p.run()
            p.waitUntilExit()
            #expect(p.terminationStatus == 0)
        }
        /// The folder as a program in it sees it.
        var real: String { String(cString: realpath(dir.path, nil)) }
        func text(_ id: String) throws -> String { try call(.init(op: .read, id: id)).text ?? "" }
        func send(_ id: String, _ s: String) throws {
            var r = Cx.Request(op: .send, id: id); r.text = s
            #expect(try call(r).ok)
        }
        func waitText(_ id: String, _ s: String, timeout: Int = 20) throws { try wait("'\(s)' in \(id)", timeout: timeout) { try self.text(id).contains(s) } }
        /// Only what goes wrong takes that long, and a busy computer is no error.
        func wait(_ what: String, timeout: Int = 20, _ body: () throws -> Bool) throws {
            for _ in 0..<timeout * 100 { if try body() { return }; usleep(10_000) }
            throw CxSocket.Failure("timed out waiting for \(what)")
        }
        var env: [String: String] {
            ["SHELL": "/bin/sh", "PS1": "$ ", "TERM": "xterm-256color", "HOME": dir.path,
             "CONTERM_STATE_HOME": dir.path, "PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8"]
        }
        /// zsh with Ghostty's integration, which reports prompts and commands.
        var zsh: [String: String] {
            env.merging(["SHELL": "/bin/zsh", "GHOSTTY_RESOURCES_DIR": Self.resources]) { $1 }
        }
        static let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/ghostty").path
        /// Runs the real `cx`; its output, and its exit status.
        func cx(_ args: [String], pane: String? = nil, env more: [String: String] = [:]) throws -> (out: String, code: Int32) {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: Self.bin + "/cx")
            p.arguments = args
            p.environment = zsh.merging(["CX_SOCKET": socket]) { $1 }.merging(more) { $1 }
            if let pane { p.environment?["CX_PANE"] = pane }
            p.currentDirectoryURL = dir
            p.standardOutput = pipe
            p.standardError = pipe
            try p.run()
            let d = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (String(decoding: d, as: UTF8.self).trimmingCharacters(in: .newlines), p.terminationStatus)
        }
        func start(_ command: String? = nil) throws -> (pane: String, session: String) {
            var r = Cx.Request(op: .new); r.env = zsh; r.cwd = dir.path; r.text = command
            let reply = try call(r)
            return (try #require(reply.pane), try #require(reply.session))
        }
        func attach(_ id: String, _ size: Cx.Size = .init(cols: 80, rows: 24)) throws -> Attached {
            let fd = try #require(try CxSocket.connect(socket))
            var r = Cx.Request(op: .attach, id: id)
            r.size = size; r.env = env; r.cwd = dir.path
            let a = Attached(fd: fd)
            _ = CxSocket.writeAll(fd, try Cx.frame(json: r))
            guard let (_, p) = try a.next() else { throw CxSocket.Failure("no reply") }
            a.reply = try JSONDecoder().decode(Cx.Reply.self, from: p)
            #expect(a.reply?.ok == true)
            return a
        }
    }

    final class Attached {
        let fd: Int32
        var reply: Cx.Reply?
        private var parser = Cx.Parser()
        init(fd: Int32) { self.fd = fd }
        deinit { close(fd) }
        func type(_ s: String) { _ = CxSocket.writeAll(fd, Cx.frame(.input, Data(s.utf8))) }
        func next(timeoutMS: Int32 = 5000) throws -> (Cx.Kind, Data)? {
            var buf = [UInt8](repeating: 0, count: 65536)
            while true {
                if let f = try parser.next() { return f }
                var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                guard poll(&p, 1, timeoutMS) > 0 else { return nil }
                let n = read(fd, &buf, buf.count)
                guard n > 0 else { return nil }
                parser.push(Data(buf[0..<n]))
            }
        }
        func until(_ s: String) throws -> Data {
            var all = Data()
            while let (k, d) = try next() {
                guard k == .output else { continue }
                all.append(d)
                if all.suffix(d.count + s.utf8.count).range(of: Data(s.utf8)) != nil { return all }
            }
            throw CxSocket.Failure("never saw \(s)")
        }
    }

    /// Each terminal takes files of the server's; its shell isn't to notice.
    /// The app keeps connections ready that it may never use. Nobody is there.
    @Test func aConnectionThatNeverAskedIsNobody() throws {
        let h = try Harness(), ready = try #require(try CxSocket.connect(h.socket))
        defer { close(ready) }
        func count() throws -> Int? { try h.call(.init(op: .clients)).clients?.count }
        #expect(try count() == 1, "only the one that asks")
        _ = try CxSocket.call(ready, .init(op: .list), timeoutMS: 5000)
        #expect(try count() == 2)
    }

    @Test func theServerMayOpenMoreFilesThanItsShells() throws {
        let h = try Harness()
        _ = try h.attach("P")
        try h.send("P", "echo limit=$(ulimit -n)=\r")
        try h.waitText("P", "limit=")
        var l = rlimit()
        #if canImport(Darwin)
        getrlimit(RLIMIT_NOFILE, &l)
        #else
        getrlimit(__rlimit_resource_t(RLIMIT_NOFILE.rawValue), &l)
        #endif
        try h.wait("the limit") { try h.text("P").contains("limit=\(l.rlim_cur)=") }
        #expect(try !h.text("P").contains("CX_FILES"))
        try h.send("P", "echo files=${CX_FILES:-none}\r")
        try h.waitText("P", "files=none")
    }

    /// What is asked in one go is answered in that order, the wrong ones too.
    @Test func manyQuestionsTakeOneTrip() throws {
        let h = try Harness()
        _ = try h.attach("P")
        _ = try h.attach("Q")
        try h.send("P", "echo in''P\r")
        try h.send("Q", "echo in''Q\r")
        try h.waitText("P", "inP")
        try h.waitText("Q", "inQ")
        let fd = try #require(try CxSocket.connect(h.socket))
        defer { close(fd) }
        let r = try CxSocket.calls(fd, ["P", "nobody", "Q", "P"].map { .init(op: .read, id: $0) })
        #expect(r.map(\.ok) == [true, false, true, true])
        #expect(r[0].text?.contains("inP") == true && r[2].text?.contains("inQ") == true && r[3].text == r[0].text)
        #expect(try CxSocket.calls(fd, []).isEmpty)
    }

    /// More than its program reads for now. Nobody else waits for it, and all
    /// of it arrives.
    @Test func aLargePasteHoldsUpOnlyWhoMadeIt() throws {
        let h = try Harness()
        let a = try h.attach("P"), b = try h.attach("Q")
        _ = b
        try h.send("P", "stty raw -echo; echo READ''Y; sleep 2; head -c 12000000 | wc -c; stty sane\r")
        try h.waitText("P", "READY")
        let piece = Data(repeating: 0x78, count: 60_000)
        let done = DispatchSemaphore(value: 0), fd = a.fd
        Thread.detachNewThread { for _ in 0..<200 { _ = CxSocket.writeAll(fd, Cx.frame(.input, piece)) }; done.signal() }
        var slowest = 0.0
        for _ in 0..<40 {
            let t = Date()
            #expect(try h.call(.init(op: .ping)).ok)
            slowest = max(slowest, -t.timeIntervalSinceNow)
            usleep(50_000)
        }
        #expect(slowest < 0.5, "\(slowest) s")
        #expect(done.wait(timeout: .now() + 30) == .success)
        try h.wait("all of it") { try h.text("P").contains("12000000") }
        _ = a
    }

    /// The terminal of one who left while their paste was waited for.
    @Test func whoLeavesWhileHeldIsMissed() throws {
        let h = try Harness()
        var a: Attached? = try h.attach("P")
        try h.send("P", "stty raw -echo; echo READ''Y; sleep 60\r")
        try h.waitText("P", "READY")
        let fd = a!.fd
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        let f = Cx.frame(.input, Data(repeating: 0x78, count: 60_000))
        for _ in 0..<60 { _ = f.withUnsafeBytes { write(fd, $0.baseAddress!, $0.count) }; usleep(5000) }
        a = nil
        try h.wait("the terminal to be gone") { try h.call(.init(op: .list)).panes?.first { $0.id == "P" }?.attached == false }
    }

    @Test func readsOnlyTheScreen() throws {
        let h = try Harness()
        let a = try h.attach("P", .init(cols: 40, rows: 10))
        try h.send("P", "for i in $(seq 1 50); do echo row$i; done; echo end\n")
        try h.waitText("P", "\nend")
        var r = Cx.Request(op: .read, id: "P")
        r.lines = 3
        let few = try #require(try h.call(r).text)
        #expect(few.components(separatedBy: "\n").count == 3 && few.contains("row50"), "\(few)")
        r.lines = 500
        let screen = try #require(try h.call(r).text)
        #expect(!screen.contains("row30") && screen.contains("row45"), "\(screen)")
        #expect(try h.text("P").contains("row30"))
        withExtendedLifetime(a) {}
    }
    @Test func readsTheScreenWithItsColours() throws {
        let h = try Harness()
        let a = try h.attach("P", .init(cols: 40, rows: 10))
        try h.send("P", "clear; printf 'plain\\n\\033[31mred\\033[0m\\nend\\n'\n")
        try h.waitText("P", "\nend")
        var r = Cx.Request(op: .read, id: "P")
        r.lines = 60
        #expect(try h.call(r).text?.contains("\u{1b}") == false)
        r.on = true
        let lines = try #require(try h.call(r).text).components(separatedBy: "\n")
        let red = try #require(lines.first { $0.contains("red") && !$0.contains("printf") })
        #expect(red.contains("\u{1b}["), "\(red.debugDescription)")
        #expect(lines.contains { $0.contains("plain") && !$0.contains("printf") })
        withExtendedLifetime(a) {}
    }
    /// Prints more than fits, then waits with the cursor above its last line,
    /// as an agent does with its prompt over a status line.
    private static let agent = "stty -echo; clear; for i in $(seq 1 30); do echo row$i; done; printf 'box\\nstatus\\033[1A\\r'; read x; printf typed; sleep 30\n"

    @Test func aTallerScreenIsFilledFromTheHistory() throws {
        let h = try Harness()
        let a = try h.attach("P", .init(cols: 40, rows: 10))
        try h.send("P", Self.agent)
        try h.waitText("P", "\nbox\nstatus")
        for size in [Cx.Size(cols: 40, rows: 20), .init(cols: 40, rows: 8), .init(cols: 36, rows: 24)] {
            _ = CxSocket.writeAll(a.fd, Cx.frame(.resize, size.data))
            try h.wait("\(size.rows) rows") { try h.call(.init(op: .list)).panes?.first?.size == size }
            var r = Cx.Request(op: .read, id: "P")
            r.lines = 500
            let lines = try #require(try h.call(r).text).components(separatedBy: "\n")
            #expect(lines.count == Int(size.rows) && lines.last == "status", "\(size.rows): \(lines)")
        }
        try h.send("P", "\n")
        try h.waitText("P", "\ntyped")
        #expect(try h.text("P").contains("row30\ntyped\nstatus"))
    }

    @Test func aClearedScreenStaysClear() throws {
        let h = try Harness()
        let a = try h.attach("P", .init(cols: 40, rows: 10))
        try h.send("P", "stty -echo; for i in $(seq 1 30); do echo row$i; done; printf '\\033[H\\033[2Jalone'; sleep 30\n")
        var r = Cx.Request(op: .read, id: "P")
        r.lines = 500
        try h.wait("cleared") { try h.call(r).text == "alone" }
        _ = CxSocket.writeAll(a.fd, Cx.frame(.resize, Cx.Size(cols: 40, rows: 20).data))
        try h.wait("20 rows") { try h.call(.init(op: .list)).panes?.first?.size.rows == 20 }
        #expect(try h.call(r).text == "alone")
    }

    /// A program that fills the screen, on a pane that a lower and a higher
    /// terminal show: the one in use sets the height.
    @Test func theTerminalInUseSetsTheHeight() throws {
        let h = try Harness()
        let mac = try h.attach("P", .init(cols: 80, rows: 10))
        let draw = #"$|=1; sub d { my ($r)=split " ",`stty size`; print "\e[H\e[2J",join("\r\n",map{"line$_ of $r"}1..$r) } print "\e[?1049h\e[?1003h\e[?1006h"; $SIG{WINCH}=\&d; d(); sleep 1 while 1;"#
        try draw.write(to: h.dir.appendingPathComponent("draw.pl"), atomically: true, encoding: .utf8)
        try h.send("P", "exec perl draw.pl\n")
        try h.waitText("P", "line10 of 10")
        func rows() throws -> UInt16? { try h.call(.init(op: .list)).panes?.first?.size.rows }

        let phone = try h.attach("P", .init(cols: 40, rows: 20))
        #expect(try rows() == 20)
        try h.waitText("P", "line20 of 20")
        // The lower one sees the end of it, and tells the server of clicks only.
        let all = String(decoding: try mac.until("line20 of 20"), as: UTF8.self), seen = all[try #require(all.range(of: "\u{1b}c\u{1b}[3J")).lowerBound...]
        #expect(seen.hasPrefix("\u{1b}c\u{1b}[3J\u{1b}[?7l\u{1b}[?1000h\u{1b}[?1006h") && !seen.contains("?1003h") && seen.contains("\u{1b}[10Hline20 of 20") && seen.contains("\u{1b}[1Hline11 of 20"))

        // The mouse over it, or its focus, is not using it.
        mac.type("\u{1b}[<35;4;4M"); mac.type("\u{1b}[I")
        _ = try h.call(.init(op: .ping))
        #expect(try rows() == 20)
        mac.type("x")
        try h.wait("the lower one's height") { try rows() == 10 }
        let back = String(decoding: try mac.until("line10 of 10"), as: UTF8.self)
        #expect(back.contains("\u{1b}[?1049h") && back.contains("\u{1b}[?1003h"), "all of it again")

        // Scrolling on the phone is.
        phone.type("\u{1b}[<64;4;4M")
        try h.wait("the phone's height") { try rows() == 20 }
        _ = CxSocket.writeAll(phone.fd, Cx.frame(.resize, Cx.Size(cols: 40, rows: 8).data))
        try h.wait("its keyboard") { try rows() == 8 }
        _ = CxSocket.writeAll(phone.fd, Cx.frame(.resize, Cx.Size(cols: 40, rows: 20).data))
        try h.wait("and without") { try rows() == 20 }
        shutdown(phone.fd, Int32(SHUT_RDWR))
        try h.wait("alone again") { try h.call(.init(op: .list)).panes?.first?.size == .init(cols: 80, rows: 10) }
    }

    /// A lower window that isn't the one in use has nothing to scroll. To turn the
    /// wheel over it, or to click, says that somebody is at it, and what it reports
    /// of the mouse until it has heard is not typed into a shell.
    @Test(arguments: ["\u{1b}[<64;4;4M", "\u{1b}[<0;4;4M"]) func theWheelAndAClickTakeThePane(_ deed: String) throws {
        let h = try Harness()
        let low = try h.attach("P", .init(cols: 80, rows: 10)), tall = try h.attach("P", .init(cols: 80, rows: 20))
        func rows() throws -> UInt16? { try h.call(.init(op: .list)).panes?.first?.size.rows }
        try h.send("P", "stty -echo; seq 1 40; cat -v\n")
        try h.waitText("P", "\n40")
        #expect(try rows() == 20)
        _ = try low.until("?1006h")
        // A button that goes up says nothing.
        low.type("\u{1b}[<0;4;4m")
        _ = try h.call(.init(op: .ping))
        #expect(try rows() == 20)
        low.type(deed + "\u{1b}[<64;4;4M")
        try h.wait("the low one's height") { try rows() == 10 }
        // All of it, to scroll in, and the mouse is as the program has it.
        let all = String(decoding: try low.until("\u{1b}c\u{1b}[3J"), as: UTF8.self)
        #expect(all.contains("\r\n12\r\n13\r\n"), "the history")
        low.type("\u{1b}[<64;4;4M"); low.type("\u{1b}[<65;4;4Mab\u{1b}[<65;4;4Mc\n")
        try h.waitText("P", "abc")
        let text = try h.text("P")
        #expect(!text.contains("[<"), "\(text)")
        withExtendedLifetime(tall) {}
    }

    /// The click that takes the pane is for the window: a program that uses the
    /// mouse hears of it neither how it moved nor that it ended, but of the next.
    @Test func theProgramHearsNothingOfTheClickThatTakesThePane() throws {
        let h = try Harness()
        let low = try h.attach("P", .init(cols: 80, rows: 10)), tall = try h.attach("P", .init(cols: 80, rows: 20))
        func rows() throws -> UInt16? { try h.call(.init(op: .list)).panes?.first?.size.rows }
        try h.send("P", "stty -echo; printf '\\033[?1002h\\033[?1006h'; echo $((40 + 2)); cat -v\n")
        try h.waitText("P", "\n42")
        _ = try low.until("?1006h")
        low.type("\u{1b}[<0;4;4M")
        try h.wait("the low one's height") { try rows() == 10 }
        low.type("\u{1b}[<32;5;4M"); low.type("k\u{1b}[<0;5;4m"); low.type("\u{1b}[<0;6;4M\u{1b}[<0;6;4m\n")
        try h.waitText("P", "6;4m")
        let text = try h.text("P")
        #expect(text.contains("k^[[<0;6;4M^[[<0;6;4m") && !text.contains("5;4"), "\(text)")
        withExtendedLifetime(tall) {}
    }

    /// A window that is out of sight for a while stays connected, and the pane is
    /// as if it weren't there.
    @Test func aTerminalOutOfSightHasNoSay() throws {
        let h = try Harness()
        let narrow = try h.attach("P", .init(cols: 40, rows: 10)), wide = try h.attach("P", .init(cols: 80, rows: 20))
        func pane() throws -> Cx.PaneInfo { try #require(try h.call(.init(op: .list)).panes?.first) }
        /// What it was sent before the answer.
        @discardableResult func rest(_ a: Attached, _ on: Bool, _ size: Cx.Size? = nil) throws -> Data {
            var r = Cx.Request(op: .rest); r.on = on; r.size = size
            _ = CxSocket.writeAll(a.fd, try Cx.frame(json: r))
            var sent = Data()
            while let (k, d) = try a.next() {
                if k == .output { sent += d }
                if k == .json { #expect(try JSONDecoder().decode(Cx.Reply.self, from: d).ok); return sent }
            }
            throw CxSocket.Failure("no reply")
        }
        #expect(try pane().size.cols == 40)
        try rest(narrow, true)
        #expect(try pane().size == .init(cols: 80, rows: 20) && pane().viewers == 1)
        try h.send("P", "echo one-$((1 + 1))\n")
        _ = try wide.until("one-2")
        #expect(try narrow.next(timeoutMS: 200) == nil, "nothing is sent to it")
        // What it missed comes over what it has.
        let seen = String(decoding: try rest(narrow, false, .init(cols: 60, rows: 10)), as: UTF8.self)
        #expect(seen.hasPrefix("\u{1b}c\u{1b}[3J\u{1b}[?2026h") && seen.contains("one-2"))
        #expect(try pane().size == .init(cols: 60, rows: 10) && pane().viewers == 2)

        // With nothing missed it has everything already.
        shutdown(wide.fd, Int32(SHUT_RDWR))
        try h.wait("the wide one to go") { try pane().viewers == 1 }
        while try narrow.next(timeoutMS: 400) != nil {}
        try rest(narrow, true)
        #expect(try pane().attached == false)
        #expect(try rest(narrow, false, .init(cols: 60, rows: 10)).isEmpty)
        #expect(try narrow.next(timeoutMS: 300) == nil && pane().viewers == 1)

        // That the shell has ended is told there too.
        try rest(narrow, true)
        try h.send("P", "exit 3\n")
        while let (k, d) = try narrow.next() { if k == .exit { return #expect(d.first == 3) } }
        Issue.record("never heard that it ended")
    }

    /// A taller terminal that isn't in use still has its cursor in the right
    /// line.
    @Test func aTallerTerminalIsSentItsOwnScreen() throws {
        let h = try Harness()
        let tall = try h.attach("P", .init(cols: 40, rows: 20))
        try h.send("P", Self.agent)
        try h.waitText("P", "\nbox\nstatus")
        // Lower and lower again: it is shown to the taller one from the start.
        let small = try h.attach("P", .init(cols: 40, rows: 10))
        #expect(try h.call(.init(op: .list)).panes?.first?.size.rows == 10)
        _ = CxSocket.writeAll(tall.fd, Cx.frame(.resize, Cx.Size(cols: 40, rows: 20).data))
        try h.wait("the taller one") { try h.call(.init(op: .list)).panes?.first?.size.rows == 20 }
        let all = try tall.until("\u{1b}c")
        let from = try #require(all.range(of: Data("\u{1b}c".utf8))).lowerBound
        let screen = h.dir.appendingPathComponent("screen")
        try Data(all[from...]).write(to: screen)
        // Drawn in a terminal of that size, and written to from there.
        let other = try h.attach("Q", .init(cols: 40, rows: 20))
        try h.send("Q", "stty -echo; cat '\(screen.path)'; printf typed; sleep 30\n")
        try h.waitText("Q", "\ntyped")
        var r = Cx.Request(op: .read, id: "Q")
        r.lines = 500
        let lines = try #require(try h.call(r).text).components(separatedBy: "\n")
        #expect(lines.count == 20 && lines.suffix(3) == ["row30", "typed", "status"], "\(lines)")
        withExtendedLifetime((small, other)) {}
    }

    @Test func shellOutlivesItsClient() throws {
        let h = try Harness()
        do {
            let a = try h.attach("one")
            #expect(a.reply?.created == true)
            a.type("X=kept; echo ready-$X\n")
            _ = try a.until("ready-kept")
        }
        try h.wait("detach") { try h.call(.init(op: .list)).panes?.first?.attached == false }
        let pid = try h.call(.init(op: .list)).panes?.first?.pid
        let b = try h.attach("one")
        #expect(b.reply?.created == false)
        _ = try b.until("ready-kept")
        b.type("echo again-$X\n")
        _ = try b.until("again-kept")
        #expect(try h.call(.init(op: .list)).panes?.first?.pid == pid)
    }

    /// An app that was started in a pane of another copy has that one's tools.
    @Test func aShellFindsTheToolsOfItsOwnServer() throws {
        let h = try Harness(), other = h.dir.path + "/other"
        try FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
        for tool in ["cx", "cxd"] { try Harness.script("#!/bin/sh\n", at: other + "/" + tool) }
        var r = Cx.Request(op: .new)
        r.size = .init(cols: 200, rows: 24); r.cwd = h.dir.path
        r.env = h.env.merging(["PATH": "/usr/bin:\(other):/bin"]) { $1 }
        let id = try #require(try h.call(r).pane), a = try h.attach(id, .init(cols: 200, rows: 24))
        a.type("echo \"is:$(command -v cx).\"\n")
        _ = try a.until("is:\(URL(fileURLWithPath: Harness.bin).resolvingSymlinksInPath().path)/cx.")
    }

    /// Output that arrives while nobody is attached is in the next replay.
    @Test func workContinuesDetached() throws {
        let h = try Harness()
        do { let a = try h.attach("job"); a.type("sleep 0.5; echo fin$((40+2))\n"); _ = try a.until("sleep") }
        try h.waitText("job", "fin42")
        _ = try h.attach("job").until("fin42")
    }

    /// Replays `id` into a second terminal and compares what each shows.
    private func mirror(_ h: Harness, _ id: String, _ size: Cx.Size = .init(cols: 80, rows: 24), settle: String) throws -> String {
        let b = try h.attach("mirror-\(UUID().uuidString.prefix(4))-\(id)", size)
        let mid = try #require(try h.call(.init(op: .list)).panes?.last?.id)
        b.type("exec \(Harness.bin)/cx attach \(id)\n")
        try h.waitText(mid, settle)
        usleep(200_000)
        return mid
    }

    @Test func replayMatchesScreenAndHistory() throws {
        let h = try Harness()
        let a = try h.attach("src")
        a.type("i=0; while [ $i -lt 300 ]; do printf '\\033[3%dmline %d\\033[0m déjà 漢字\\n' $((i%8)) $i; i=$((i+1)); done; echo end$((1+1))\n")
        _ = try a.until("end2")
        let mid = try mirror(h, "src", settle: "end2")
        let (x, y) = (try h.text("src"), try h.text(mid))
        #expect(x == y)
        #expect(x.contains("line 0 déjà 漢字") && x.contains("line 299"))
    }

    /// The case the formatter alone gets wrong: history behind vim.
    @Test func replayKeepsHistoryBehindVim() throws {
        let h = try Harness()
        try "alpha\nbeta\n".write(toFile: h.dir.path + "/f.txt", atomically: true, encoding: .utf8)
        let a = try h.attach("v")
        a.type("echo before$((3+4)); vim -u NONE f.txt\n")
        try h.waitText("v", "beta")
        #expect(!(try h.text("v").contains("before7")))
        let mid = try mirror(h, "v", settle: "beta")
        // Each may be a moment ahead of the other.
        try h.wait("both the same") { try h.text(mid) == h.text("v") }
        try h.send(mid, "Ogamma\u{1b}")
        try h.waitText("v", "gamma")
        try h.send(mid, ":wq\r")
        try h.waitText(mid, "before7")
        // Each may be a moment ahead of the other.
        try h.wait("both the same") { try h.text(mid) == h.text("v") }
        #expect(try String(contentsOfFile: h.dir.path + "/f.txt", encoding: .utf8).hasPrefix("gamma\nalpha"))
    }

    @Test func exitStatusReachesTheClient() throws {
        let h = try Harness()
        let a = try h.attach("x")
        a.type("exit 7\n")
        var code: Data?
        while let (k, d) = try a.next() { if k == .exit { code = d; break } }
        #expect(code == Data([7, 0, 0, 0]))
        #expect(try h.call(.init(op: .list)).panes?.isEmpty == true)
    }

    @Test func resizeReachesTheProgram() throws {
        let h = try Harness()
        let a = try h.attach("r")
        _ = CxSocket.writeAll(a.fd, Cx.frame(.resize, Cx.Size(cols: 132, rows: 50).data))
        a.type("stty size\n")
        _ = try a.until("50 132")
    }

    /// With no terminal attached the server answers; attached, it stays quiet.
    @Test func queriesAreAnsweredExactlyOnce() throws {
        let h = try Harness()
        func ask(_ n: Int) -> String { "stty -echo raw min 0 time 5; printf '\\033[6n'; dd bs=64 count=1 2>/dev/null | od -c | head -1; stty sane; echo done$((\(n)+0))\n" }
        do { let a = try h.attach("q"); a.type("echo hi$((1+1))\n"); _ = try a.until("hi2")
            a.type(ask(8))
            let seen = String(decoding: try a.until("done8"), as: UTF8.self)
            #expect(!seen.contains(";   1   R"))
        }
        try h.wait("detach") { try h.call(.init(op: .list)).panes?.first?.attached == false }
        try h.send("q", ask(9))
        try h.waitText("q", "done9")
        #expect(try h.text("q").contains("033   ["))
    }

    /// A client that stops reading must not grow the server without bound,
    /// nor stop it serving others.
    @Test func stalledClientIsBounded() throws {
        let h = try Harness()
        let a = try h.attach("y")
        a.type("yes 0123456789012345678901234567890123456789\n")
        usleep(1_500_000)
        #expect(try h.attach("other").reply?.ok == true)
        let ps = Process(), out = Pipe()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-o", "rss=", "-p", "\(h.process.processIdentifier)"]
        ps.standardOutput = out
        try ps.run(); ps.waitUntilExit()
        let kb = Int(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)) ?? .max
        #expect(kb < 200_000, "server grew to \(kb) KB")
        #expect(try h.call(.init(op: .kill, id: "y")).ok)
        try h.wait("kill") { try h.call(.init(op: .list)).panes?.contains { $0.id == "y" } == false }
    }

    /// More than the sockets and the server hold for a terminal.
    private static let flood = "yes 0123456789012345678901234567890123456789 | head -c 20000000; echo END$((40+2))\n"

    @Test func aStalledTerminalDoesNotHoldUpAnother() throws {
        let h = try Harness()
        let stalled = try h.attach("P"), good = try h.attach("P")
        good.type(Self.flood)
        let seen = try good.until("END42")
        #expect(seen.count > 20_000_000, "it missed output: \(seen.count) bytes")
        withExtendedLifetime(stalled) {}
    }

    @Test func aStalledTerminalAloneDoesNotStopTheProgram() throws {
        let h = try Harness(), a = try h.attach("P")
        a.type(Self.flood)
        try h.waitText("P", "END42")
    }

    @Test func aTerminalThatWasBehindEndsUpWithEverything() throws {
        let h = try Harness()
        let late = try h.attach("P"), good = try h.attach("P")
        good.type("echo FIRST$((40+2)); " + Self.flood)
        _ = try good.until("END42")
        // Reading again, it is reset and sent the screen with its history.
        var all = Data()
        let reset = Data("\u{1b}c\u{1b}[3J".utf8), whole = Data("\u{1b}[H\u{1b}[2J\u{1b}[3J".utf8)
        while let (k, d) = try late.next(timeoutMS: 1500) { if k == .output { all.append(d) } }
        let last = try #require(all.range(of: reset + whole, options: .backwards))
        let screen = all[last.lowerBound...]
        #expect(screen.range(of: Data("END42".utf8)) != nil)
        #expect(screen.count > 200_000, "no history: \(screen.count) bytes")
        #expect(all.count < 20_000_000, "nothing was left out")
        // And follows along from then on.
        good.type("echo NEXT$((40+2))\n")
        _ = try late.until("NEXT42")
    }

    @Test func idleServerLeavesAndBusyOneStays() throws {
        let idle = try Harness(idle: "0.3"), busy = try Harness(idle: "0.3")
        do { _ = try busy.attach("b") }
        try idle.wait("exit") { !idle.process.isRunning }
        #expect(busy.process.isRunning)
    }

    @Test func foreignProtocolIsRefusedPolitely() throws {
        let h = try Harness()
        var r = Cx.Request(op: .ping); r.v = 99
        let reply = try h.call(r)
        #expect(!reply.ok && reply.error?.contains("99") == true)
        #expect(try h.call(.init(op: .ping)).serverPID == h.process.processIdentifier)
    }

    // MARK: Sessions

    private func session(_ panes: [String], open: Bool, id: String = UUID().uuidString) -> Cx.SessionInfo {
        .init(id: id, label: nil, title: "work", cwd: "/tmp", tabs: 1, panes: panes, open: open,
              layout: Data("layout".utf8))
    }
    private func put(_ h: Harness, _ s: Cx.SessionInfo) throws -> Cx.Reply {
        var r = Cx.Request(op: .put); r.session = s
        return try h.call(r)
    }
    private func list(_ h: Harness) throws -> [Cx.SessionInfo] { try h.call(.init(op: .sessions)).sessions ?? [] }

    @Test func sessionsAreListedWithTheirShells() throws {
        let h = try Harness()
        let a = try h.attach("p1")
        do { _ = try h.attach("p2") }
        let s = session(["p1", "p2", "gone"], open: false)
        #expect(try put(h, s).ok)
        try h.wait("detach") { try list(h).first?.attached == 1 }
        let got = try #require(try list(h).first)
        #expect(got.live == 2 && got.layout == nil && got.name == "work")
        #expect(try h.call(.init(op: .session, id: s.id)).sessions?.first?.layout == s.layout)
        #expect(try !h.call(.init(op: .session, id: UUID().uuidString)).ok)
        _ = a
    }

    @Test func sessionsSurviveTheServer() throws {
        let h = try Harness()
        let s = session(["p"], open: true)
        #expect(try put(h, s).ok)
        let file = h.dir.path + "/s-sessions/\(s.id).json"
        // Written on a queue of its own.
        try h.wait("the file") { FileManager.default.fileExists(atPath: file) }
        let mode = try FileManager.default.attributesOfItem(atPath: file)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        try h.restart()
        #expect(try list(h).map(\.id) == [s.id])
        #expect(try list(h).first?.live == 0)
    }

    @Test func endingASessionEndsItsShells() throws {
        let h = try Harness()
        for p in ["a", "b", "other"] { _ = try h.attach(p) }
        let s = session(["a"], open: true)
        #expect(try put(h, s).ok)
        var soft = Cx.Request(op: .end, id: s.id); soft.onlyIfDead = true
        #expect(try h.call(soft).ok)
        #expect(try list(h).count == 1)
        var end = Cx.Request(op: .end, id: s.id); end.panes = ["b"]
        #expect(try h.call(end).ok)
        try h.wait("both gone") { try h.call(.init(op: .list)).panes?.map(\.id) == ["other"] }
        #expect(try list(h).isEmpty)
    }

    @Test func detachedSessionEndsWithItsLastShell() throws {
        let h = try Harness()
        for p in ["d1", "d2", "o1"] { _ = try h.attach(p) }
        let gone = session(["d1", "d2"], open: false), kept = session(["o1"], open: true)
        #expect(try put(h, gone).ok && put(h, kept).ok)
        try h.send("d1", "exit\n"); try h.send("o1", "exit\n")
        try h.wait("two exits") { try h.call(.init(op: .list)).panes?.count == 1 }
        usleep(300_000)
        #expect(try list(h).count == 2)
        try h.send("d2", "exit\n")
        try h.wait("dropped") { try list(h).map(\.id) == [kept.id] }
    }

    @Test func sessionIDsCannotNameOtherFiles() throws {
        let h = try Harness()
        #expect(try !put(h, session([], open: true, id: "../../escape")).ok)
        #expect(try list(h).isEmpty)
    }

    @Test func theLogDoesNotGrowWithoutEnd() throws {
        let log = "/tmp/cxt-log-\(UUID().uuidString.prefix(8))"
        FileManager.default.createFile(atPath: log, contents: Data((0..<4000).map { "line \($0)\n" }.joined().utf8))
        defer { try? FileManager.default.removeItem(atPath: log) }
        let h = try Harness(env: ["CX_LOG_SIZE": "8000"], log: log)
        func size() -> Int { (try? FileManager.default.attributesOfItem(atPath: log)[.size] as? Int) ?? 0 }
        try h.wait("a shorter log") { size() < 8000 }
        // Its end is kept, in whole lines, and what comes is added to it.
        _ = try h.start()
        let text = try String(contentsOfFile: log, encoding: .utf8)
        #expect(text.hasPrefix("line ") && text.contains("line 3999\n") && text.contains(" open "), "\(text.suffix(300))")
    }
}
