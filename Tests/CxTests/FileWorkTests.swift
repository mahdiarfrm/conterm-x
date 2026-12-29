import CxCore
import Foundation
import Testing

@Suite struct FileWorkTests {
    private final class Folder {
        let path = "/tmp/cxt-work-\(UUID().uuidString.prefix(8))"
        init(_ files: [String: String] = [:]) throws {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            for (name, text) in files {
                let p = path + "/" + name
                try FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try text.write(toFile: p, atomically: true, encoding: .utf8)
            }
        }
        deinit { try? FileManager.default.removeItem(atPath: path) }
        func text(_ name: String) -> String? { try? String(contentsOfFile: path + "/" + name, encoding: .utf8) }
        var all: [String] { ((try? FileManager.default.subpathsOfDirectory(atPath: path)) ?? []).sorted() }
        subscript(_ names: String...) -> [String] { names.map { path + "/" + $0 } }
    }

    @Test func nothingIsReplaced() throws {
        let f = try Folder(["a.txt": "one", "to/a.txt": "two", "to/a 2.txt": "three", "to/plain": "x", "plain": "y"])
        let r = FileWork.put(f["a.txt", "plain"], in: f.path + "/to", moving: true)
        #expect(r.problem == nil && r.steps == [.init(from: f.path + "/a.txt", to: f.path + "/to/a 3.txt"), .init(from: f.path + "/plain", to: f.path + "/to/plain 2")])
        #expect(f.text("to/a.txt") == "two" && f.text("to/a 2.txt") == "three" && f.text("to/a 3.txt") == "one" && f.text("a.txt") == nil)
        #expect(FileWork.back(r.steps).problem == nil)
        #expect(f.text("a.txt") == "one" && f.text("plain") == "y" && f.all.count == 6)
        // Where it was is taken by now.
        let again = FileWork.put(f["a.txt"], in: f.path + "/to", moving: true)
        try "new".write(toFile: f.path + "/a.txt", atomically: true, encoding: .utf8)
        #expect(FileWork.back(again.steps) == .init(steps: [], problem: "there is a “a.txt” already"))
        #expect(f.text("a.txt") == "new" && f.text("to/a 3.txt") == "one")
    }

    @Test func aFolderIsCopiedWithAllInIt() throws {
        let f = try Folder(["it.is/deep/a": "one", "to/x": ""])
        try FileManager.default.createSymbolicLink(atPath: f.path + "/it.is/link", withDestinationPath: "deep/a")
        #expect(FileWork.put(f["it.is"], in: f.path + "/to", moving: false).problem == nil)
        // What follows a dot is no extension in the name of a folder.
        #expect(FileWork.put(f["it.is"], in: f.path + "/to", moving: false).steps.map(\.to) == [f.path + "/to/it.is 2"])
        #expect(f.text("to/it.is/deep/a") == "one" && f.text("it.is/deep/a") == "one")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: f.path + "/to/it.is 2/link") == "deep/a")
        // Beside itself it is a second one.
        #expect(FileWork.put(f["it.is"], in: f.path, moving: false).steps.map(\.to) == [f.path + "/it.is 2"])
        #expect(!f.all.contains { $0.contains(".part-") })
    }

    @Test func whatCannotBeIsRefused() throws {
        let f = try Folder(["d/in/a": "one", "b": "two"])
        #expect(FileWork.put(f["d"], in: f.path + "/d/in", moving: true).problem == "d can't go into itself")
        #expect(FileWork.put(f["d"], in: f.path + "/d", moving: false).problem == "d can't go into itself")
        #expect(FileWork.put(f["b"], in: f.path + "/b", moving: false).problem == "b is no folder")
        #expect(FileWork.put(["b"], in: f.path, moving: false).problem == "b is no full path")
        // It is in there already.
        #expect(FileWork.put(f["b"], in: f.path, moving: true) == .init(steps: [], problem: nil))
        #expect(FileWork.makeFolder(f.path + "/d").problem == "there is a “d” already")
        #expect(FileWork.makeFolder(f.path + "/no/d").problem?.hasPrefix("d: No such file") == true)
        #expect(FileWork.move(f.path + "/b", to: f.path + "/d").problem == "there is a “d” already")
        #expect(f.all == ["b", "d", "d/in", "d/in/a"])
        // What came before the mistake is done, and said to be.
        let r = FileWork.put(f["b", "gone", "d"], in: f.path + "/d/in", moving: false)
        #expect(r.steps.map(\.to) == [f.path + "/d/in/b"] && r.problem?.hasPrefix("gone: ") == true)
    }

    @Test func aNameCanChangeOnlyItsCase() throws {
        let f = try Folder(["readme": "one"])
        #expect(FileWork.move(f.path + "/readme", to: f.path + "/README") == .init(steps: [.init(from: f.path + "/readme", to: f.path + "/README")], problem: nil))
        #expect(f.all == ["README"])
    }
}
