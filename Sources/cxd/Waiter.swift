import CxCore
import Foundation

/// Calls answered later: `wait` and `run`. Looked at a few times a second
/// while there are any, less often when looking is itself slow.
final class Waiters {
    private struct Waiter {
        weak var client: Client?
        let check: () -> Result<JSON, BlockFailure>?
        let answer: BlockAnswer
    }
    private var all: [Waiter] = []
    private var scheduled = false
    func count(_ c: Client) -> Int { all.count { $0.client === c } }
    var isEmpty: Bool { all.allSatisfy { $0.client == nil } }

    /// `check` returns the answer once there is one.
    func add(_ client: Client, _ check: @escaping () -> Result<JSON, BlockFailure>?, _ answer: @escaping BlockAnswer) {
        if let r = check() { answer(r); return }
        all.append(Waiter(client: client, check: check, answer: answer))
        schedule(0.05)
    }

    func drop(_ c: Client) { all.removeAll { $0.client == nil || $0.client === c } }

    private func schedule(_ delay: Double) {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.look() }
    }

    private func look() {
        scheduled = false
        let start = DispatchTime.now()
        // Answered once the list is whole again: an answer can add to it.
        var done: [() -> Void] = []
        all.removeAll { w in
            guard w.client != nil else { return true }
            guard let r = w.check() else { return false }
            done.append { w.answer(r) }
            return true
        }
        for answer in done { answer() }
        guard !all.isEmpty else { return }
        let took = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e9
        schedule(max(0.05, took * 10))
    }
}
