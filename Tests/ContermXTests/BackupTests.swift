import Foundation
import Testing
@testable import ContermX

@MainActor struct BackupTests {
    private func folder() throws -> String {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("cxb-" + UUID().uuidString).path
        try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        return d
    }
    private func write(_ s: String, _ path: String) throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try s.write(toFile: path, atomically: true, encoding: .utf8)
    }

    @Test func onlyABackupIsAskedAbout() throws {
        #expect(BackupStore.read(Data("hello".utf8)) == nil)
        #expect(BackupStore.read(try PropertyListSerialization.data(fromPropertyList: ["other": 1], format: .xml, options: 0)) == nil)
        let made = try #require(BackupStore.makeBackupData()), root = try #require(BackupStore.read(made))
        let q = BackupStore.question(root)
        #expect(q.message.contains(Date().formatted(date: .long, time: .omitted)))
        // Esc and a click outside leave everything as it is.
        #expect(q.buttons.last == "Cancel" && !q.returnAnswers)
    }

    @Test func whatTheUserWroteComesBack() throws {
        let fm = FileManager.default, a = try folder(), b = try folder(), dots = try folder()
        defer { for d in [a, b, dots] { try? fm.removeItem(atPath: d) } }
        for p in ["init.lua", "tools.lua", "blocks/counter.lua", "plugins/git/main.lua", "plugins/git/go.sh", "plugins/.git/config", "config", "socket.txt"] {
            try write(p, a + "/" + p)
        }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: a + "/plugins/git/go.sh")
        // Kept elsewhere, with a link where the app looks.
        try write("night", dots + "/night")
        try fm.createSymbolicLink(atPath: a + "/themes", withDestinationPath: dots)

        let own = BackupStore.ownFiles(in: a)
        #expect(own.keys.sorted() == ["blocks/counter.lua", "init.lua", "plugins/git/go.sh", "plugins/git/main.lua", "themes/night", "tools.lua"])
        // As the file has it.
        let data = try PropertyListSerialization.data(fromPropertyList: own, format: .xml, options: 0)
        BackupStore.putBack(try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: [String: Any]]), in: b)
        for p in own.keys where !p.hasPrefix("themes") { #expect(try String(contentsOfFile: b + "/" + p, encoding: .utf8) == p) }
        #expect(try String(contentsOfFile: b + "/themes/night", encoding: .utf8) == "night")
        #expect(fm.isExecutableFile(atPath: b + "/plugins/git/go.sh") && !fm.isExecutableFile(atPath: b + "/init.lua"))
    }

    @Test(arguments: ["../x.lua", "plugins/../../x", "/etc/x.lua", ".zshrc", "plugins//x", "plugins/.x", "config", "themes", "other/x.lua", ""])
    func nothingElseIsWritten(_ path: String) throws {
        let d = try folder()
        defer { try? FileManager.default.removeItem(atPath: d) }
        BackupStore.putBack([path: ["data": Data("x".utf8)]], in: d + "/in")
        #expect(!BackupStore.isOwn(path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: d).isEmpty)
    }
}
