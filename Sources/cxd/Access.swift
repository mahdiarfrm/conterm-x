import CxCore
import Foundation

/// What macOS lets this server's shells do. A process keeps the answer it got
/// first, so each look is by a new one, which counts as the server's own.
enum Access {
    static let argument = "--access"

    static func look(then: @escaping (Cx.Access?) -> Void) {
        #if os(macOS)
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: CxTools.directory + "/cxd")
        p.arguments = [argument]
        p.standardOutput = out
        p.standardInput = FileHandle.nullDevice
        p.terminationHandler = { _ in
            let said = String(decoding: out.fileHandleForReading.availableData, as: UTF8.self).split(separator: " ")
            let program = p.executableURL?.path ?? ""
            DispatchQueue.main.async {
                then(said.count == 2 ? .init(files: said[0] == "1", screen: said[1] == "1", program: program) : nil)
            }
        }
        do { try p.run() } catch { then(nil) }
        #else
        then(nil)
        #endif
    }

    static func answer() -> Never {
        #if os(macOS)
        // Only Full Disk Access opens this one, and trying it asks nothing.
        let fd = open(NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        // Looked up here: the server has no other use for the framework.
        let graphics = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY)
        let screen = dlsym(graphics, "CGPreflightScreenCaptureAccess").map { unsafeBitCast($0, to: (@convention(c) () -> Bool).self)() }
        print(fd >= 0 ? 1 : 0, screen == true ? 1 : 0, terminator: "")
        #endif
        exit(0)
    }
}
