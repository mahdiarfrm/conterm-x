import Foundation
import Testing
@testable import CxCore

/// `cx doctor`, which users put where everybody can read it.
@Suite struct DoctorTests {
    private typealias Harness = ServerTests.Harness

    @Test func theReportHasTheVersionsAndNothingPrivate() throws {
        let h = try Harness(home: true), s = try h.start()
        #expect(try h.cx(["label", s.pane, "wedding-plans"]).code == 0 && h.cx(["rename", s.session, "acme-merger"]).code == 0)
        #expect(try h.cx(["run", s.pane, "echo SEEN-$((40+2)); export TOKEN=hunter2"]).code == 0)
        try """
            2026-12-30T10:00:00Z listening on \(h.socket) as pid 41
            2026-12-30T10:00:01Z tailnet: refused, eve@example.com at atlas.tail1a2b.ts.net (100.64.0.9)
            2026-12-30T10:00:02Z cannot save /Users/eve/notes: No space left on device
            2026-12-30T10:00:03Z pairing: Eve's iPhone was paired
            eve's own block says hello
            """.write(toFile: h.dir.path + "/cxd.log", atomically: true, encoding: .utf8)
        let crashes = h.dir.path + "/Library/Logs/DiagnosticReports"
        try FileManager.default.createDirectory(atPath: crashes, withIntermediateDirectories: true)
        for f in ["cxd-2026-12-30-101112.ips", "ContermX-2026-12-29-101112.ips", "cxd_2026-12-28-101112_atlas.crash", "Safari-2026-12-30-101112.ips"] {
            FileManager.default.createFile(atPath: crashes + "/" + f, contents: nil)
        }

        let (out, code) = try h.cx(["doctor"], pane: s.pane)
        #expect(code == 0)
        for line in ["cx              \(Cx.version)", "server          \(Cx.version)", "holders         1 shell, version 1", "holds           1 shell in 1 session",
                     "run in a pane   yes", "2026-12-30T10:00:00Z listening on … as pid 41", "2026-12-30T10:00:01Z tailnet: refused, … at …",
                     "2026-12-30T10:00:02Z cannot save … No space left on device", "2026-12-30T10:00:03Z pairing: … was paired",
                     "  ContermX-2026-12-29-101112.ips\n  cxd-2026-12-30-101112.ips"] {
            #expect(out.contains(line), "\(line) is not in\n\(out)")
        }
        var name = [CChar](repeating: 0, count: 256)
        gethostname(&name, 255)
        let machine = String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self).split(separator: ".").first.map(String.init) ?? ""
        // A short name of a machine or a user can be part of any word.
        let own = [machine, NSUserName()].filter { $0.count > 4 }
        for word in [h.dir.path, h.dir.lastPathComponent, s.pane, s.session, "wedding", "acme", "SEEN", "hunter2", "eve", "Eve", "example", "atlas", "100.64", "/", "Safari", "hello"] + own {
            #expect(!out.contains(word), "\(word) is in\n\(out)")
        }
    }

    /// The trouble may be that nothing runs, and asking doesn't change that.
    @Test func itIsMadeWithoutAServerToo() throws {
        let h = try Harness(home: true), none = h.dir.path + "/none"
        let (out, code) = try h.cx(["doctor"], env: ["CX_SOCKET": none + "/s"])
        #expect(code == 0 && out.contains("server          not running") && !FileManager.default.fileExists(atPath: none))
    }

    @Test func itGoesIntoAFileThatIsNotThereYet() throws {
        let h = try Harness(home: true), file = h.dir.path + "/report.txt"
        #expect(try h.cx(["doctor", "report.txt"]) == ("written to report.txt", 0))
        let first = try String(contentsOfFile: file, encoding: .utf8)
        #expect(first.contains("Versions\n") && first.hasSuffix("\n"))
        let again = try h.cx(["doctor", "report.txt"])
        #expect(again == ("cx: report.txt is there already", 1))
        #expect(try String(contentsOfFile: file, encoding: .utf8) == first)
        #expect(try h.cx(["doctor", "--json"]).out.contains("\"text\" : "))
    }

    @Test func aDistributionIsNamedOnlyIfManyHaveIt() {
        #expect(Diagnosis.distribution("PRETTY_NAME=\"Ubuntu 24.04.1 LTS\"\nID=ubuntu\nVERSION_ID=\"24.04\"\n") == "ubuntu 24.04")
        #expect(Diagnosis.distribution("NAME=\"Acme Linux for Jo\"\nID=acme\nVERSION_ID=\"7 (jo)\"\nPRETTY_NAME=\"Acme Linux for Jo\"\n") == "another distribution 7")
        #expect(Diagnosis.distribution("") == "another distribution")
    }

    @Test func onlyWordsOfOurOwnAreLeftOfALine() {
        #expect(Diagnosis.plain(line: "2026-12-30T10:00:00Z open 3F2A9C10-6B1E pid 41") == "2026-12-30T10:00:00Z open … pid 41")
        #expect(Diagnosis.plain(line: "2026-12-30T10:00:00Z cannot reach the holder at /Users/me/a b/s: Connection refused")
            == "2026-12-30T10:00:00Z cannot reach the holder at … Connection refused")
        #expect(Diagnosis.plain("Listening 192.168.1.20 12345678901 me@home \u{1b}[31mred") == "…")
        // A number is told only where the server counts: a device or a file can be named with one.
        #expect(Diagnosis.plain("pairing: 2 was paired, ticket 493021 refused on port 80 with 3 shells") == "pairing: … was paired, … refused on port 80 with 3 shells")
        #expect(Diagnosis.plain("removed the upload 20261230, unchanged for a month; shares: 4") == "removed the upload … unchanged for a month; shares: 4")
        for other in ["", "hello", "/Users/me/block.lua: listening on it", "2026-12-30 10:00:00 listening"] { #expect(Diagnosis.plain(line: other) == nil) }
    }

    #if os(macOS)
    /// One that is missing would be left out of the reports.
    @Test func itKnowsTheWordsOfTheLog() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/cxd")
        var messages: [String] = []
        for f in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) where f.pathExtension == "swift" {
            for m in try String(contentsOf: f, encoding: .utf8).matches(of: /\blog\("((?:[^"\\]|\\\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)|\\.)*)"\)/) {
                messages.append(String(m.1).replacing(/\\\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)/, with: "/"))
            }
        }
        #expect(messages.count > 50)
        for m in messages {
            let unknown = Diagnosis.unknown(in: m).filter { !$0.contains("/") }
            #expect(unknown.isEmpty, "add to Diagnosis.words: \(unknown.joined(separator: " "))")
        }
    }
    #endif
}
