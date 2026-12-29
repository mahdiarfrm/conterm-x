@testable import CxNvim
import Foundation
import Testing

/// A Neovim of its own, without the user's settings, on two pipes.
final class RealNvim {
    static let path: String? = {
        let named = ProcessInfo.processInfo.environment["CX_TEST_NVIM"]
        return ([named].compactMap { $0 } + ["/opt/homebrew/bin/nvim", "/usr/local/bin/nvim", "/usr/bin/nvim"]).first { access($0, X_OK) == 0 }
    }()
    let screen = NvimScreen()
    private let process = Process(), up = Pipe(), down = Pipe()
    private var reader = NvimWire.Reader(), number = 0, answers: [Int: Result<NvimValue, NvimFailure>] = [:]

    init(_ arguments: [String] = []) throws {
        process.executableURL = URL(fileURLWithPath: Self.path!)
        process.arguments = ["--embed", "--clean", "-n"] + arguments
        process.standardInput = up; process.standardOutput = down
        try process.run()
    }
    deinit { process.terminate() }

    /// Reads until `done` is so.
    func read(_ done: () -> Bool) throws {
        let end = Date(timeIntervalSinceNow: 10), fd = down.fileHandleForReading.fileDescriptor
        while !done() {
            guard Date() < end else { throw NvimFailure("nothing more came") }
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&p, 1, 100) > 0 else { continue }
            for said in try reader.push(down.fileHandleForReading.availableData) {
                switch said {
                case .answer(let n, let r): answers[n] = r
                case .events(let all): all.forEach(screen.apply)
                default: break
                }
            }
        }
    }
    @discardableResult func call(_ method: String, _ a: NvimValue...) throws -> NvimValue {
        number += 1
        let n = number
        up.fileHandleForWriting.write(NvimWire.call(n, method, a))
        try read { answers[n] != nil }
        return try answers.removeValue(forKey: n)!.get()
    }
    func attach(_ columns: Int, _ rows: Int, _ more: [String: NvimValue] = [:]) throws {
        try call("nvim_ui_attach", .integer(columns), .integer(rows), .map(["rgb": true, "ext_linegrid": true].merging(more) { $1 }))
        try settle()
    }
    /// Until it has drawn what it was asked.
    func settle() throws {
        _ = screen.take()
        try call("nvim_command", "redraw")
        try call("nvim_eval", "1")
    }
}

/// The model against the real one, where there is one.
@Suite(.enabled(if: RealNvim.path != nil)) struct RealTests {
    /// What Neovim itself has at every cell.
    private func truth(_ n: RealNvim) throws -> [String] {
        try n.call("nvim_exec_lua", """
            local all = {}
            for r = 1, vim.o.lines do
              local line = {}
              for c = 1, vim.o.columns do line[c] = vim.fn.screenstring(r, c) end
              all[r] = table.concat(line)
            end
            return all
            """, []).list.map { $0.text ?? "" }
    }
    private func shown(_ n: RealNvim) -> [String] {
        let s = n.screen
        var all = Array(repeating: Array(repeating: " ", count: s.grids[1]!.columns), count: s.grids[1]!.rows.count)
        for id in s.stack {
            let o = s.origin(of: id), g = s.grids[id]!
            for (r, row) in g.rows.enumerated() where all.indices.contains(r + Int(o.row)) {
                for (c, cell) in row.cells.enumerated() where all[0].indices.contains(c + Int(o.column)) { all[r + Int(o.row)][c + Int(o.column)] = cell.text }
            }
        }
        return all.map { $0.joined() }
    }

    /// The same edits as anyone's, with a look at the whole screen after each.
    @Test func itShowsWhatNeovimHas() throws {
        let one = try RealNvim(), many = try RealNvim()
        try one.attach(70, 24)
        try many.attach(70, 24, ["ext_multigrid": true])
        for n in [one, many] {
            try n.call("nvim_exec_lua", """
                local lines = {}
                for i = 1, 400 do lines[i] = ("%d "):format(i):rep(i % 9 + 1) .. (i % 7 == 0 and "漢字 ünï 👩‍💻 " or "") .. ("·"):rep(i % 5) end
                vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
                vim.wo.winbar = "bar %l"
                """, [])
        }
        for keys in ["", "<C-e><C-e>", "<C-d>", "<C-u>", "5dd", "P", "G", "gg", ":vsplit<CR>", "<C-d>", "<C-w>l", "ihello<CR>there<Esc>", ":split<CR>", "zz", "<C-w>w100Gzt",
                     ":set number relativenumber<CR>", "jjjjj", "u", ":close<CR>", ":set nowrap<CR>", "30zl", "ggVGd", "u", ":tabnew<CR>", "ihi<Esc>", "gt", ":only<CR>"] {
            for n in [one, many] { try n.call("nvim_input", .text(keys)); try n.settle() }
            // With several grids, older versions can't say what is on the screen.
            // The last row has the command, which a UI may be behind with.
            for (what, a, b) in [("one grid", shown(one), try truth(one)), ("many", shown(many), shown(one))] {
                let other = zip(a, b).dropLast().enumerated().filter { $1.0 != $1.1 }.map { "\($0): \($1.0)\n   \($1.1)" }
                #expect(other.isEmpty, "\(what), after \(keys)")
                if !other.isEmpty { return }
            }
        }
    }

    @Test func aWindowThatFloats() throws {
        let n = try RealNvim()
        try n.attach(60, 20, ["ext_multigrid": true])
        try n.call("nvim_exec_lua", """
            local b = vim.api.nvim_create_buf(false, true)
            vim.api.nvim_buf_set_lines(b, 0, -1, false, { "over", "it" })
            vim.api.nvim_open_win(b, false, { relative = "editor", anchor = "SE", row = 12, col = 40, width = 10, height = 3, border = "rounded", zindex = 70 })
            """, [])
        try n.settle()
        let id = try #require(n.screen.stack.last { if case .float = n.screen.grids[$0]?.place { true } else { false } }), g = n.screen.grids[id]!
        #expect(g.columns == 12 && g.rows.count == 5 && g.top == 1 && g.bottom == 1)
        #expect(g.text[1].contains("over"))
        // Its corner is at row 12 and column 40, and it is 5 high and 12 wide.
        #expect(n.screen.origin(of: id) == (7, 28) && shown(n)[8].dropFirst(28).hasPrefix("│over      │"))
        #expect(n.screen.style(of: "NormalFloat") != nil)
    }

    @Test func itsCommandLineAndMessages() throws {
        let n = try RealNvim()
        try n.attach(60, 20, ["ext_cmdline": true, "ext_messages": true, "ext_popupmenu": true])
        try n.call("nvim_input", ":echo 'fine'")
        try n.read { n.screen.commandLines.last?.text.plain == "echo 'fine'" }
        #expect(n.screen.commandLines.last?.kind == ":" && n.screen.commandLines.last?.cursor == 11)
        try n.call("nvim_input", "<CR>")
        try n.read { n.screen.notes.last?.message.text.plain == "fine" }
        #expect(n.screen.commandLines.isEmpty)
        try n.call("nvim_input", ":nosuch<CR>")
        try n.read { n.screen.notes.last?.message.isError == true }
        try n.call("nvim_input", "ihello help<CR>he<C-n>")
        try n.read { n.screen.menu?.items.count == 2 }
        #expect(n.screen.menu?.items.map(\.word).sorted() == ["hello", "help"] && n.screen.mode.name == "insert" && n.screen.shape.shape == .beam)
        try n.call("nvim_input", "<Esc>")
        try n.read { n.screen.menu == nil }
    }
}
