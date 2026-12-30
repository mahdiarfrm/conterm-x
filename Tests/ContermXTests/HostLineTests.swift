@testable import ContermX
import CxCore
import Foundation
import Testing

/// Questions to another machine share a connection for as long as it is good.
@Suite struct HostLineTests {
    /// The other end: answers everything, until it is told not to.
    private final class Far: @unchecked Sendable {
        private let lock = NSLock()
        private var ends: [Int32] = [], heard: [Cx.Request.Op] = [], silent = false
        var made: Int { lock.withLock { ends.count } }
        var asked: [Cx.Request.Op] { lock.withLock { heard } }
        func fallSilent() { lock.withLock { silent = true } }
        func hangUp() { lock.withLock { ends.forEach { shutdown($0, SHUT_RDWR) } } }

        func connect() throws -> Int32 {
            var s: [Int32] = [0, 0]
            guard socketpair(AF_UNIX, SOCK_STREAM, 0, &s) == 0 else { throw CxSocket.Failure("socketpair") }
            let there = s[1]
            lock.withLock { ends.append(there); silent = false }
            Thread.detachNewThread { [self] in
                var parser = Cx.Parser(), buf = [UInt8](repeating: 0, count: 4096)
                while case let n = read(there, &buf, buf.count), n > 0 {
                    parser.push(Data(buf[0..<n]))
                    while let (_, payload) = try? parser.next() {
                        guard let r = try? JSONDecoder().decode(Cx.Request.self, from: payload) else { continue }
                        if lock.withLock({ heard.append(r.op); return silent }) { continue }
                        if let f = try? Cx.frame(json: Cx.Reply(ok: true)) { _ = CxSocket.writeAll(there, f) }
                    }
                }
                close(there)
            }
            return s[0]
        }
    }
    private func ask(_ l: HostLine, _ op: Cx.Request.Op = .list, timeoutMS: Int32 = 2000) async -> Bool {
        await withCheckedContinuation { c in
            l.ask({ try CxSocket.call($0, .init(op: op), timeoutMS: timeoutMS).ok }) { c.resume(returning: (try? $0.get()) == true) }
        }
    }

    @Test func oneConnectionForAll() async {
        let far = Far(), l = HostLine("t") { try far.connect() }
        for _ in 0..<5 { #expect(await ask(l)) }
        #expect(far.made == 1 && far.asked == [.list, .list, .list, .list, .list])
    }

    @Test func oneThatWasClosedIsMadeAgain() async throws {
        let far = Far(), l = HostLine("t") { try far.connect() }
        #expect(await ask(l))
        far.hangUp()
        try await Task.sleep(for: .milliseconds(50))
        #expect(await ask(l))
        #expect(far.made == 2)
    }

    /// Idle for a while, it is asked first; an answer is worth the trip.
    @Test func anIdleOneIsTriedFirst() async throws {
        let far = Far(), l = HostLine("t", trusts: 0) { try far.connect() }
        for _ in 0..<2 { #expect(await ask(l)) }
        #expect(far.made == 1 && far.asked == [.list, .ping, .list])
    }

    /// Its answer may still come, and would be taken for that to the next question.
    @Test func afterAQuestionWithoutAnswerItIsAnother() async {
        let far = Far(), l = HostLine("t") { try far.connect() }
        #expect(await ask(l))
        far.fallSilent()
        #expect(await !ask(l, timeoutMS: 50))
        #expect(await ask(l))
        #expect(far.made == 2)
    }

    /// Who has what it needs without the last answer ends the connection itself.
    @Test func oneThatIsOwedAnAnswerCanBeEnded() async {
        let far = Far(), l = HostLine("t") { try far.connect() }
        let kept = await withCheckedContinuation { c in
            l.ask({ fd in shutdown(fd, SHUT_RDWR); return true }) { c.resume(returning: (try? $0.get()) == true) }
        }
        #expect(kept)
        #expect(await ask(l))
        #expect(far.made == 2)
    }

    @Test func itIsNotKeptForEver() async throws {
        let far = Far(), l = HostLine("t", keeps: 0.1) { try far.connect() }
        #expect(await ask(l))
        try await Task.sleep(for: .milliseconds(400))
        #expect(await ask(l))
        #expect(far.made == 2)
    }

    @Test func aMachineThatWasMissedIsConnectedAnew() async {
        let far = Far(), l = HostLine("t") { try far.connect() }
        #expect(await ask(l))
        l.doubt()
        for _ in 0..<2 { #expect(await ask(l)) }
        #expect(far.made == 2)
    }
}
