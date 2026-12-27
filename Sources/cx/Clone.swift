import CxCore
import Foundation

/// `cx clone`: a session as it is now, on another machine too.
func cloneCommand(_ a: Arguments) throws {
    let to = a.values["--to"]?.last
    guard to != nil || host != nil else { fail("say where to: cx clone SESSION --to HOST, or cx -S HOST clone SESSION to have it here", 64) }
    guard to != host else { fail("it is there already", 64) }
    let id = try resolveSession(a.word(0))
    guard let parcel = try ask(.init(op: .pack, id: id), timeout: 30).parcel else { fail("the server gave nothing") }
    let fd = try to.map { try CxRemote.connect($0) } ?? CxSocket.connectOrStart(server: serverPath())
    defer { close(fd) }
    var r = Cx.Request(op: .unpack)
    r.parcel = parcel
    r.elsewhere = host != nil ? true : nil
    let reply = try CxSocket.call(fd, r, timeoutMS: 60_000)
    guard reply.ok, let new = reply.session else {
        let why = reply.error ?? "refused"
        fail(why == "unreadable request" ? "the Conterm X there is too old for it; update it" : why)
    }
    if json { try printJSON(["session": new]) } else { print(new) }
}
