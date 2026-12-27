import CxCore
import Foundation

/// How many files the server may have open. Each terminal takes a few, and what
/// a program is given at login is enough for some eighty of them.
enum Files {
    /// What it was started with, which its shells are to have too. In the
    /// environment, so that a server that takes over knows it as well.
    private static let name = "CX_FILES"
    static var given: String? { ProcessInfo.processInfo.environment[name] }

    static func raise() {
        #if canImport(Darwin)
        let what = RLIMIT_NOFILE
        #else
        let what = __rlimit_resource_t(RLIMIT_NOFILE.rawValue)
        #endif
        var l = rlimit()
        guard getrlimit(what, &l) == 0 else { return }
        if given == nil { setenv(name, String(l.rlim_cur), 1) }
        let wanted: rlim_t = 10240
        guard l.rlim_cur < wanted else { return }
        l.rlim_cur = min(wanted, l.rlim_max)
        if setrlimit(what, &l) != 0 { log("only \(given ?? "?") files can be open: \(String(cString: strerror(errno)))") }
    }
}
