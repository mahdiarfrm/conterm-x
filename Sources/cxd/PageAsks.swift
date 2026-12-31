import CxCore
import Foundation

/// What blocks ask of the pages that apps show for them. The same page may be
/// open in several: the first that has it takes the ask, and only that is told
/// what it is, so nothing is done twice and nobody else sees what is typed.
/// On the main queue.
final class PageAsks {
    private struct One { let block: String, what: JSON, within: Double, answer: BlockAnswer; var isTaken = false }
    private var all: [String: One] = [:]
    /// For an app on another machine to say that it has the page.
    private let patience: Double
    /// Whatever a page is waited for.
    private static let most = 3600.0
    static let nobody = BlockFailure("no app has this page open; show the session it is in with `cx open`")

    init(patience: Double = 5) { self.patience = patience }

    func add(_ what: JSON, of block: String, within: Double, _ answer: @escaping BlockAnswer) -> String {
        let id = UUID().uuidString
        all[id] = One(block: block, what: what, within: min(max(within, 1), Self.most), answer: answer)
        DispatchQueue.main.asyncAfter(deadline: .now() + patience) { [weak self] in
            if let self, all[id]?.isTaken == false { settle(id, of: block, .failure(Self.nobody)) }
        }
        return id
    }

    /// Those that no app has taken yet.
    var open: [(id: String, block: String)] { all.compactMap { $1.isTaken ? nil : ($0, $1.block) } }

    func take(_ id: String, of block: String) throws -> JSON {
        guard let one = all[id], one.block == block, !one.isTaken else { throw BlockFailure("another app has it, or it is over") }
        all[id]?.isTaken = true
        // An app that quits in the middle of it says nothing.
        DispatchQueue.main.asyncAfter(deadline: .now() + one.within + patience) { [weak self] in
            self?.settle(id, of: block, .failure(.init("the page gave no answer")))
        }
        return one.what
    }

    func settle(_ id: String, of block: String, _ r: Result<JSON, BlockFailure>) {
        guard all[id]?.block == block, let one = all.removeValue(forKey: id) else { return }
        one.answer(r)
    }

    func drop(of block: String) {
        for (id, one) in all where one.block == block { settle(id, of: block, .failure(.init("the block was closed"))) }
    }
}
