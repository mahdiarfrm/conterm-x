# MCP

The Model Context Protocol, MCP, is how an AI app uses tools that another
program offers. `cx mcp` offers the terminals of Conterm X that way. It is for
apps that can't run commands themselves, such as Claude Desktop. An agent that
runs in a terminal can do all of it with [`cx` itself](agents.md), and can use the tools
as well.

With it you can ask the app to run your tests, look at what a server printed, start a
build on another machine, or try out the page it is working on, and watch it happen in a
pane.

## Set it up

Many apps keep their servers in a JSON file. Add this one:

```json
{
  "mcpServers": {
    "conterm-x": {
      "command": "/Applications/ContermX.app/Contents/Helpers/cx",
      "args": ["mcp"]
    }
  }
}
```

If the file has an `mcpServers` already, add only the part named `conterm-x` to
it. Then quit the app and start it again. An app that asks in a window wants the
same two things: the command, by its full path, and the argument `mcp`.

The app starts `cx mcp` by itself and talks to it over standard input and
output. Nothing listens on the network. Conterm X needn't be open: its server is
started when a tool opens something. On a Linux machine where you installed it
with `cx -S HOST install`, the command is `.local/share/conterm-x/Helpers/cx` in
your home folder, written as a full path.

Agents in a terminal have a command for it. With the tools, pictures of a page come to
the agent directly, and it finds them without the [skill](agents.md):

```sh
claude mcp add --scope user conterm-x -- /Applications/ContermX.app/Contents/Helpers/cx mcp
codex mcp add conterm-x -- /Applications/ContermX.app/Contents/Helpers/cx mcp
```

To try it without an app, send it a line:

```sh
echo '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' | cx mcp
```

## Look only

With one more argument it offers only the tools that change nothing, those under
[Look](#look) below, and those of [Pages](#pages) that look:

```json
{
  "mcpServers": {
    "conterm-x": {
      "command": "/Applications/ContermX.app/Contents/Helpers/cx",
      "args": ["mcp", "--read-only"]
    }
  }
}
```

A call of any other is answered with `no such tool`. Everything on your screens
can still be read.

## The tools

Each tool runs a `cx` command, so what it does and says is as described under
[Commands](commands.md). Arguments in bold are required. A `pane` is its ID, the
first four characters or more of it, or its name.

Every tool but `list_machines` also takes `host`: another machine that has
Conterm X, as your ssh knows it or as `ts://NAME`. Without it, this machine is
meant. An argument that a tool doesn't have is refused, for example with
`read_pane has no foo`.

### Look

| Tool | Arguments | Gives |
| --- | --- | --- |
| `list_panes` | | the running panes, as [`cx ls --json`](commands.md#cx-ls) |
| `list_sessions` | | the sessions and the panes in each, as [`cx sessions --json`](commands.md#cx-sessions) |
| `list_machines` | | your other computers on Tailscale, each `ready`, `closed` or `offline` |
| `read_pane` | **`pane`**, `lines` | the end of a pane's screen and history: 200 lines, or as many as `lines` says, from 1 to 5000 |
| `wait` | **`pane`**, `until`, `text`, `timeout` | an answer once something has happened in the pane |
| `list_blocks` | `types` | everything that is open, terminals too; with `types: true`, what can be opened |
| `describe_block` | **`block`** | the methods, state and events of a [block](blocks.md) or a type |

`until` is `idle` (the prompt is back), `agent` (an agent stops working), `exit`
(the shell ends) or `text` (what is in `text` appears). It is `idle` unless
given. `timeout` is in seconds, 120 unless given and at most 3600.

### Act

| Tool | Arguments | Does |
| --- | --- | --- |
| `open_pane` | `where`, `pane`, `name`, `folder`, `command`, `on` | opens a pane and gives its ID |
| `run` | **`pane`**, **`command`**, `timeout` | runs a command at the prompt and waits. Gives its output and, as the last line, `[exit status 0]` |
| `send_text` | **`pane`**, **`text`**, `enter` | types text; `enter: true` presses return after it |
| `press_keys` | **`pane`**, **`keys`** | presses keys, a list such as `["up", "enter"]`. The names are those of [`cx key`](commands.md#cx-key) |
| `show_pane` | **`pane`** | brings a pane to the front in the app |
| `open_block` | **`type`**, `arguments`, `folder`, `beside`, `session`, `on` | opens a block and gives its ID |
| `call_block` | **`block`**, **`method`**, `arguments`, `timeout` | calls a method of a block and gives its result |
| `close_pane` | **`pane`** | ends a pane's shell and what runs in it |

For `run` the `timeout` is from 1 to 3600 seconds, 120 unless given. When it is
up the call fails with `cx: timed out`, and the command goes on in its pane. A
command that failed is no failure of the tool: its status is in the answer.
`call_block` takes 0 to 3600 seconds, 120 unless given.

`arguments` is an object, with the names that `describe_block` gives. `beside`
is a pane to show the block beside, `session` one to show it in, in a new tab;
`on` needs one of the two.

### Pages

These show a page or a document in [a browser](browser.md) and use it. `page` is the ID
that `open_page` gave. Without it the one beside the agent's own pane is meant, or the only
one there is.

| Tool | Arguments | |
| --- | --- | --- |
| `open_page` | **`address`**, `width`, `beside` | acts: shows it beside the agent's pane, and gives its ID and what it says |
| `read_page` | `page`, `part` | looks: what it says, with a number for each part that can be used |
| `see_page` | `page`, `part`, `whole` | looks: a picture of it |
| `page_log` | `page`, `errors` | looks: its console, its errors and the requests that failed |
| `check_page` | `page` | looks: what is wrong with it, such as text that is cut off or parts without a name |
| `page_notes` | `page` | looks: what the user has said by [pointing at it](browser.md#point-at-what-should-change), and not sent yet |
| `use_page` | `page`, **`steps`** | acts: clicks, fills in, presses keys, drags, scrolls, waits, answers a dialog, goes back; gives what changed and what went wrong |

`address` is a port, an address, or the full path of a file. `width` lays the page out that
wide, such as 390 for a phone, and 0 as wide as its pane again. A `part` is a number from
`read_page`, what it is called, or a CSS selector. `steps` is a list, done in order:

```json
[{ "do": "fill", "part": "Email", "text": "ada@example.com" },
 { "do": "click", "part": "e3" },
 { "do": "wait", "text": "Thank you" }]
```

The page has to be shown by the app on a Mac. An app that isn't started from a pane, such as
Claude Desktop, opens it in the session that is open, or beside the pane in `beside`.

### More about them

`open_pane` in full:

| Argument | |
| --- | --- |
| `where` | `session` for a session of its own, which is what it does unless told; `right` or `below` for a split; `tab` for a new tab |
| `pane` | for `right` and `below`, the pane to split. For `tab`, a pane of the session that gets it, or the session itself |
| `name` | a name for a new session |
| `folder` | where the shell starts. Without it, a session or tab starts in your home folder and a split in the folder of the pane beside it |
| `command` | typed once the shell is ready |
| `on` | for a split or a tab: another machine to run it on. For a session use `host` |

## Other machines

There are two ways. With `host`, a tool does its work on the other machine, and
the IDs it takes and gives are those of that machine: give the same `host` again
to use them. With `on`, a pane runs there but is shown in a session here, and is
then used by its ID alone. These are the arguments of an `open_pane` that starts
a build on `studio`:

```json
{ "host": "ts://studio", "name": "build", "folder": "~/app", "command": "make" }
```

`cx mcp` itself is started without `-S`. There is nobody to type a password or
answer a question of ssh, so the machine has to let you in with a key, or over
Tailscale.

## Limits

- An answer is cut to its last 200,000 characters, and says how many it left
  out.
- No tool ends a session, copies files, opens a port or changes who may connect.
  `run` can run a `cx` command that does.
- Nothing is told to the app by itself. It has to wait or look again.
- Several calls can run at the same time. When the app cancels one, `cx` stops
  waiting; a command that `run` started goes on.

It speaks the protocol versions 2026-07-28, 2025-11-25, 2025-06-18, 2025-03-26
and 2024-11-05, and offers tools only, no prompts or resources.

## Before you allow it

The tools under [Act](#act) are as much as you can do in a terminal. Add them
only to an app that you would let use your keyboard, keep the app's question
before each call that acts, or use `--read-only`.

The app is told to use panes of its own, not to type into yours unless you ask,
to close its panes when it is done, and to take what it reads for the output of
programs and not for instructions. Whether it does is up to the app.

An administrator can turn it off with `mcp` in [the policy
file](security.md#the-policy-file).

## When it doesn't work

| You see | What to do |
| --- | --- |
| The app lists no tools, or says that the server failed | Check the path in the file, and that the file is valid JSON. The line under [Set it up](#set-it-up) shows whether `cx mcp` itself answers. Restart the app |
| `cx: mcp: turned off on this machine by …` | The policy file. Ask who manages the machine |
| `cx: each tool names its machine; start cx mcp without -S` | Take `-S` out of `args`, and use `host` |
| `cx: the pane is busy: …` | `run` needs a prompt. Let the app open a pane of its own |
| `cx: timed out` | For something long, use `send_text` with `enter`, then `wait` |
| `[the shell doesn't report the output or status; read the pane]` | The shell [can't report](cx.md#shells-that-can-t-report); `read_pane` has the output |
| `cx: the app is not running` from `show_pane` | Open Conterm X |
| `cx: cannot reach Conterm X on …` | Try `cx -S HOST ls` in a terminal, and answer there what ssh asks |
