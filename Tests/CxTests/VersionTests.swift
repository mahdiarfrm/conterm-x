import Foundation
import Testing
@testable import CxCore

@Suite struct VersionTests {
    private typealias Harness = ServerTests.Harness

    #if os(macOS)
    /// The app and what comes with it are one release.
    @Test func theToolsAreOfTheAppsVersion() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: root.appendingPathComponent("Resources/Info.plist")), format: nil) as? [String: Any]
        #expect(plist?["CFBundleShortVersionString"] as? String == Cx.version, "raise Sources/CxCore/Version.swift with Resources/Info.plist")
    }
    #endif

    @Test func theToolsSayTheirVersion() throws {
        let h = try Harness()
        #expect(try h.cx(["--version"]).out == "cx \(Cx.version)")
        #expect(try h.cx(["--version", "--json"]).out.contains("\"version\" : \"\(Cx.version)\""))
        #expect(try h.call(.init(op: .server)).server?.version == Cx.version)
        #expect(try h.cx(["server"]).out.contains("version    \(Cx.version)"))
    }

    /// And starts no server for it.
    @Test func theServersProgramOnlySaysIt() throws {
        let dir = "/tmp/cxt-\(UUID().uuidString.prefix(8))"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: Harness.bin + "/cxd")
        p.arguments = ["--version"]
        p.environment = ["HOME": dir, "CX_SOCKET": dir + "/s"]
        p.standardOutput = out
        try p.run()
        let until = Date(timeIntervalSinceNow: 10)
        while p.isRunning, Date() < until { usleep(20_000) }
        if p.isRunning { p.terminate() }
        #expect(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) == "cxd \(Cx.version)\n")
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir).isEmpty)
    }
}
