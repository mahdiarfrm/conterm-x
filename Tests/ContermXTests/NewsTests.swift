import CxCore
import Foundation
import Testing
@testable import ContermX

@Suite("News until it is looked at")
@MainActor struct NewsTests {
    private func word(_ pane: UUID, _ tone: News.Word.Tone, _ about: String = "") -> News.Word {
        .init(place: .init(pane: pane, session: "S", host: nil), tool: .claude, title: "Claude", about: about, tone: tone)
    }

    @Test func aQuestionMattersMostAndThenWhatIsNew() {
        let a = word(UUID(), .asks), c = word(UUID(), .failed)
        var b = word(UUID(), .done), d = word(UUID(), .done)
        (b.date, d.date) = (Date(timeIntervalSince1970: 1), Date(timeIntervalSince1970: 2))
        #expect(News.first([b, a, c, d]) == a)
        #expect(News.first([b, c, d]) == c)
        #expect(News.first([b, d]) == d)
        #expect(News.first([]) == nil)
    }

    /// The lists of agents are asked for, and still have it at work when it says
    /// that it has finished.
    @Test func aListThatIsBehindTakesNothingBack() {
        let news = News(), pane = UUID()
        news.keep(word(pane, .done))
        news.settle(known: [pane], waits: [], works: [pane])
        #expect(news.unseen[pane] != nil)
        news.settle(known: [pane], waits: [], works: [])
        #expect(news.unseen[pane] != nil)
        news.settle(known: [pane], waits: [], works: [pane])
        #expect(news.unseen[pane] == nil)
    }

    @Test func aQuestionAnsweredElsewhereIsNoNewsAnyMore() {
        let news = News(), pane = UUID()
        news.keep(word(pane, .asks))
        news.settle(known: [], waits: [], works: [])
        news.settle(known: [pane], waits: [pane], works: [])
        #expect(news.unseen[pane] != nil)
        news.settle(known: [pane], waits: [], works: [pane])
        #expect(news.unseen[pane] == nil)
    }

    @Test func aPaneThatHasEndedIsForgotten() {
        let news = News(), pane = UUID()
        news.keep(word(pane, .failed))
        news.settle(known: [pane], waits: [], works: [])
        news.settle(known: [], waits: [], works: [])
        #expect(news.unseen.isEmpty)
    }

    /// It ended, or was answered, before any list had it.
    @Test func whatNoListEverBearsOutIsForgotten() {
        let news = News(), pane = UUID()
        news.keep(word(pane, .asks))
        news.settle(known: [pane], waits: [], works: [], now: Date(timeIntervalSinceNow: News.patience - 1))
        #expect(news.unseen[pane] != nil)
        news.settle(known: [pane], waits: [], works: [], now: Date(timeIntervalSinceNow: News.patience + 1))
        #expect(news.unseen.isEmpty)
    }

    /// A Mac that wakes up finds its network a moment later.
    @Test func aMachineThatCantBeReachedKeepsItsNews() {
        let news = News(), pane = UUID()
        news.keep(.init(place: .init(pane: pane, session: "S", host: "box"), tool: .claude, title: "", about: "", tone: .done))
        news.settle(known: [pane], waits: [], works: [])
        news.settle(known: [], waits: [], works: [], silent: ["box"])
        #expect(news.unseen[pane] != nil)
        news.settle(known: [], waits: [], works: [], silent: ["other"])
        #expect(news.unseen.isEmpty)
    }

    /// Found at the start, or as a session is gone to. Nothing is told twice.
    @Test func whoWaitedAlreadyIsShownToo() {
        let news = News(), pane = UUID()
        let agent = NeedsYou.Agent(place: .init(pane: pane, session: "S", host: "box"), tool: .claude, about: "Claude", whereabouts: "api")
        news.found(waiting: [agent])
        let word = news.unseen[pane]
        #expect(word?.tone == .asks && word?.title == "Claude needs you" && word?.about == "")
        news.found(waiting: [agent])
        #expect(news.unseen[pane] == word)
    }

    @Test func readingTheListLeavesTheQuestions() {
        let news = News(), asks = UUID(), done = UUID()
        news.keep(word(asks, .asks))
        news.keep(word(done, .done))
        news.hasRead()
        #expect(Set(news.unseen.keys) == [asks])
        #expect(news.word(of: [done.uuidString, asks.uuidString, "not an ID"])?.place?.pane == asks)
    }
}

/// The words at the top of the window stay until they can have been read.
@Suite("How long a word is said")
struct SignalTimeTests {
    private func word(_ tone: News.Word.Tone, _ about: Int, _ whereabouts: String? = nil) -> News.Word {
        .init(place: nil, tool: .claude, title: "Claude finished", about: String(repeating: "a", count: about), whereabouts: whereabouts, tone: tone)
    }

    @Test func longerTextStaysLonger() {
        #expect(SignalModel.rest(word(.done, 0)) == 4)
        #expect(SignalModel.rest(word(.done, 45)) == 6)
        #expect(SignalModel.rest(word(.failed, 42, "")) < SignalModel.rest(word(.failed, 42, "api")))
        #expect(SignalModel.rest(word(.done, 900)) == 9)
    }

    @Test func aQuestionStaysLongest() {
        for n in [0, 45, 900] { #expect(SignalModel.rest(word(.asks, n)) == SignalModel.rest(word(.done, n)) + 3) }
    }

    @Test func itMakesWayForThoseThatWait() {
        #expect(SignalModel.rest(word(.done, 90), othersWait: true) == 3)
        #expect(SignalModel.rest(word(.asks, 90), othersWait: true) == 5)
        let words = [word(.done, 1), word(.asks, 2), word(.asks, 3)]
        #expect(SignalModel.first(of: words) == 1)
        #expect(SignalModel.first(of: [words[0], word(.failed, 1)]) == 0)
    }
}

@Suite("The bell's list")
struct BellListTests {
    private let now = Date()
    private func note(_ title: String, _ ago: TimeInterval, asks: Bool = false, _ pane: UUID? = nil) -> AppNotification {
        .init(tool: .claude, title: title, message: "", pane: pane.map { .init(pane: $0) }, date: now - ago, asks: asks)
    }
    private func agent(_ ago: TimeInterval, _ pane: UUID = UUID()) -> NeedsYou.Agent {
        .init(place: .init(pane: pane), tool: .claude, about: "", whereabouts: "", since: now - ago)
    }

    /// Whatever made the last sound is on top.
    @Test func theNewestIsFirstWhateverItIs() {
        let waits = agent(30), before = note("before", 20), last = note("last", 10)
        let list = BellList([last, before], waiting: [waits], since: now - 60)
        #expect(list.new.map(\.id) == [last.id, before.id, waits.id])
        #expect(list.waiting.isEmpty && list.earlier.isEmpty)
    }

    @Test func whatWasSeenComesAfterWhatIsNew() {
        let old = agent(50), older = agent(90), new = agent(5), seen = note("seen", 40), last = note("last", 10)
        let list = BellList([last, seen], waiting: [new, old, older], since: now - 30)
        #expect(list.new.map(\.id) == [new.id, last.id])
        #expect(list.waiting.map(\.id) == [old.id, older.id])
        #expect(list.earlier.map(\.id) == [seen.id])
    }

    @Test func oneThatWaitsIsThereOnce() {
        let pane = UUID(), other = UUID()
        let items = [note("needs you", 5, asks: true, pane), note("finished", 9, pane), note("needed you", 12, asks: true, other)]
        let list = BellList(items, waiting: [agent(5, pane)], since: now - 60)
        #expect(list.new.map(\.id) == [pane, items[1].id, items[2].id])
    }
}
