import CxCore
import Testing
@testable import ContermX

struct AgentQuestionTests {
    @Test func aNumberedQuestionWithTheCommandItIsAbout() throws {
        let q = try #require(AgentQuestion(screen: """
        ● I'll run the tests now.

        ────────────────────────────────────────
         Bash command

           npm test
           Run the test suite

         Do you want to proceed?
         ❯ 1. Yes
           2. Yes, and don’t ask again for npm test
           3. No, and tell Claude what to do differently (esc)

         enter to confirm · esc to cancel
        """))
        #expect(q.title == "Do you want to proceed?")
        #expect(q.about == ["Bash command", "npm test", "Run the test suite"])
        #expect(q.options == ["Yes", "Yes, and don’t ask again for npm test", "No, and tell Claude what to do differently (esc)"])
        #expect(q.marked == 0 && !q.isCut)
        #expect(q.keys(to: 0) == ["\r"])
        #expect(q.keys(to: 2) == ["\u{1b}[B", "\u{1b}[B", "\r"])
    }

    /// As Claude Code 2.1.358 draws them.
    @Test func answersWithWordsUnderThemOrOverTwoLines() throws {
        let q = try #require(AgentQuestion(screen: """
        ────────────────────────────────────────────────────────────────
          Ask · Drink

          Tea or coffee?
            1. Tea
               A cup of tea
          ❯ 2. Coffee
               A cup of coffee
            3. Type something else

          ↑/↓ to navigate · enter to select · esc to cancel
        """))
        #expect(q.title == "Tea or coffee?" && q.options == ["Tea", "Coffee", "Type something else"])
        #expect(q.marked == 1 && q.isAsked)
        let p = try #require(AgentQuestion(screen: """
        ────────────────────────────────────────────────────────────────
         Do you want to proceed?
         ❯ 1. Yes
           2. Yes, and always allow access to /private/tmp/a/folder/work
              from this project
           3. No

         tab to amend · esc to cancel
        """))
        #expect(p.options == ["Yes", "Yes, and always allow access to /private/tmp/a/folder/work from this project", "No"])
        #expect(p.keys(to: 2) == ["\u{1b}[B", "\u{1b}[B", "\r"])
    }

    @Test func whatTheUserTypedIsNotAsked() {
        let q = AgentQuestion(screen: """
        earlier
        ❯ first do this
          and then that

          Interrupted
        """)
        #expect(q?.isAsked != true)
    }

    /// Return alone would refuse here.
    @Test func theCursorMayStandOnNo() throws {
        let q = try #require(AgentQuestion(screen: """
        ──────────────────────
         Trust this folder?

         /tmp/work

         Files here can run code without asking. Learn more

         ❯ No, exit
           Yes, I trust this folder

         enter to confirm · esc to cancel
        """))
        #expect(q.options == ["No, exit", "Yes, I trust this folder"] && q.marked == 0)
        #expect(q.keys(to: 1) == ["\u{1b}[B", "\r"])
    }

    @Test func aFramedQuestionWithTheCursorFurtherDown() throws {
        let q = try #require(AgentQuestion(screen: """
        ╭──────────────────────╮
        │ Edit cart.ts?        │
        │   1. Yes             │
        │ › 2. No              │
        ╰──────────────────────╯
        """))
        #expect(q.title == "Edit cart.ts?" && q.marked == 1)
        #expect(q.keys(to: 0) == ["\u{1b}[A", "\r"])
    }

    @Test(arguments: ["", "~/shop ❯ npm test\n ✓ 25 passed", "❯ ", "> Add shipping\n\n● Read a.ts", "❯ ls\n  a.txt"])
    func whatIsNoQuestionOffersNoAnswer(_ screen: String) {
        #expect(AgentQuestion(screen: screen) == nil)
    }

    @Test func aLongQuestionSaysThatItIsCut() throws {
        let q = try #require(AgentQuestion(screen: (1...8).map { "line \($0)" }.joined(separator: "\n") + "\nRun it?\n❯ Yes\n  No"))
        #expect(q.isCut && q.about == ["line 5", "line 6", "line 7", "line 8"])
    }

    @Test func itIsTheSameQuestionWhereverItsCursorIs() throws {
        let a = try #require(AgentQuestion(screen: "Run it?\n❯ Yes\n  No")), b = try #require(AgentQuestion(screen: "Run it?\n  Yes\n❯ No"))
        #expect(a != b && a.isSame(as: b))
        #expect(try !a.isSame(as: #require(AgentQuestion(screen: "Delete it?\n❯ Yes\n  No"))))
    }
}
