import Foundation
import Testing
@testable import CxCore

/// What a first build downloads and links into the app.
@Suite(.enabled(if: CxTools.isMac)) struct SetupTests {
    /// Runs scripts/setup.sh in an empty folder, with a `curl` that has `archive`
    /// for every address.
    private func setUp(expecting sum: (String) -> String?) throws -> (unpacked: Bool, left: [String], said: String) {
        let dir = "/tmp/cxt-\(UUID().uuidString.prefix(8))", root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
        defer { try? FileManager.default.removeItem(atPath: dir) }
        func sh(_ line: String, _ env: [String: String] = [:]) throws -> String {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = ["-c", line]
            p.environment = ["PATH": "\(dir)/bin:/usr/bin:/bin", "HOME": dir].merging(env) { $1 }
            p.standardOutput = out
            p.standardError = out
            try p.run()
            let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            return said
        }
        let made = try sh("""
            mkdir -p \(dir)/scripts \(dir)/bin \(dir)/from/GhosttyKit.xcframework/macos-arm64 && cp '\(root)'/scripts/{setup,ghostty-pin}.sh \(dir)/scripts/
            echo other > \(dir)/from/GhosttyKit.xcframework/macos-arm64/libghostty.a && tar czf \(dir)/archive -C \(dir)/from GhosttyKit.xcframework
            printf '#!/bin/sh\nwhile [ "$1" != -o ]; do shift; done\ncp \(dir)/archive "$2"\n' > \(dir)/bin/curl
            printf '#!/bin/sh\nexit 1\n' > \(dir)/bin/git && chmod +x \(dir)/bin/*
            shasum -a 256 \(dir)/archive | cut -c1-64
            """)
        var env = ["GHOSTTY_APP": "\(dir)/none"]
        env["GHOSTTY_KIT_SHA256"] = sum(made.trimmingCharacters(in: .whitespacesAndNewlines))
        let said = try sh("bash \(dir)/scripts/setup.sh", env)
        let left = try FileManager.default.contentsOfDirectory(atPath: dir)
        return (left.contains("GhosttyKit.xcframework"), left, said)
    }

    @Test func aTerminalLibraryThatIsNotThePinnedOneIsRefused() throws {
        let (unpacked, left, said) = try setUp { _ in nil }
        #expect(!unpacked && !left.contains("GhosttyKit.xcframework.tar.gz"), "\(said)")
        #expect(said.contains("no source has the pinned build"), "\(said)")
    }

    @Test func thePinnedOneIsUnpacked() throws {
        let (unpacked, left, said) = try setUp { $0 }
        #expect(unpacked && !left.contains("GhosttyKit.xcframework.tar.gz"), "\(said)")
    }
}
