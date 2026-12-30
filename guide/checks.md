# Whether it works

⇧⌘U opens Checks beside the pane: the commands that show whether what is in this
folder works, such as `npm test` or `swift build`. They run each time an agent ends
its turn, and what fails is listed with the reason and its place. Pressed again,
⇧⌘U goes back to the pane. It is also in Tools › Checks and in the command palette.

## Say what to run

Type a command at the bottom and press Return. It is added and runs at once. If the
folder has a file that says how it is tested, that is suggested under **Found Here**:

| File | Suggested |
| --- | --- |
| `Package.swift` | `swift test`, or `swift build` without tests |
| `package.json` | the scripts `test`, `typecheck` and `lint`, with npm, pnpm, Yarn or Bun |
| `pyproject.toml`, `pytest.ini`, `tox.ini`, `setup.cfg` | `pytest`, with uv, Poetry or a virtual environment if there is one |
| `go.mod` | `go test ./...` |
| `Cargo.toml` | `cargo test` |
| `Makefile`, `justfile` | the target `test`, or `check` |

A suggestion is only text until you click its plus or press Return on it: nothing
that a repository brings runs by itself. Any other command works too, also a script
of your own or several joined with `&&`.

A git repository has one set of commands, which its worktrees share. How they went is
kept for each worktree. Both stay on the machine the folder is on, and nothing is
written into the repository.

## When they run

- When an agent that works in the folder has ended its turn, three seconds later. If
  it goes on meanwhile, they stop.
- When Checks is opened and the files are others than at the last run.
- With **Run** or **Run Again** (⌘R), or Return on one of them.

One runs after the other. By themselves they don't run again for files that are the
same as at the last run, also if those have been committed since. If something changes
while they run or later, it says **changed since**. In a folder without git they run
after each turn.

Checks has to be open in a pane for this. **Run When Claude Is Done** switches it off
for the folder and on again. **Stop** ends a command with all that it has started.

A command runs in your shell with what your startup files set, as in a terminal, but
without a keyboard, and with `CI=true` and `NO_COLOR=1`.

## What fails

Whether a command failed is decided by its exit status. From what it printed, Checks
lists each failure of these tools with its name, reason, file and line:

- Swift Testing, XCTest and the Swift compiler
- Jest, Vitest and the TypeScript compiler
- pytest
- `go test`, `go vet` and the Go compiler
- `cargo test` and the Rust compiler
- C and C++ compilers

They may be called by a script or by `make`. Of any other command you see that it
failed, and the end of what it printed.

| | |
| --- | --- |
| See the lines around a failure, with the reason below | select it, or Space |
| Open the line in [Neovim](neovim.md) | Return, or two clicks |
| Give it to the agent | ⌘Return, or **Give All to Claude** for all of them |
| Read what a command printed | select the command |
| Change or remove a command, and put it back | the menu of its row; ⌘⌫ and ⌘Z |

What failed before and still does is under **Still Failing**. If something fails after
an agent's turn, you get a notification. **Review What Changed Since It Passed** opens
[Review](agent-status.md#review-what-an-agent-changed) with the changes since the last
run in which everything passed.

## With To Do

While an agent works through [To Do](todo.md) and Checks is open for the same folder, the
next thing waits until the checks have run, and longer if they fail. **Send to Claude
Now** gives it all the same.

## In a shell, and for agents

```sh
cx checks run              # runs them, waits, and fails if one does
cx checks run 2            # only the second
cx checks list             # how each went the last time
cx checks add 'npm test'
cx checks output 1         # the end of what the first one printed
```

`cx checks run` needs no open pane, and ⌃C stops what it runs. If Checks is open for
the folder, they run there, and go on after ⌃C. An agent with the [skill](agents.md)
uses it when you ask whether something works. All commands are in the
[reference](commands.md#cx-checks).
