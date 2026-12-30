# Lua functions

Every function that `cx` has in Lua. [Lua scripts](lua.md) explains how they are
used, and [Commands](commands.md) says more about what each one does.

They work in a script run with `cx do`, in the actions of [init.lua](init.md),
and in [plugins](plugins.md) and [blocks](blocks.md), which have further ones of
their own described there. The exceptions are in [In init.lua
only](#in-init-lua-only).

What holds for all of them:

- `PANE` is an ID, its first four characters or more, or the name it was given.
  Left out or `nil`, it is the pane the script runs in.
- `SESSION` is an ID, the start of one, or a name.
- `OPTIONS` is a table, and can be left out.
- One that fails raises an error, which `pcall` catches.

## Open

`command` is typed once the shell is ready, `cwd` is the folder it starts in,
and `env` is a table of variables: `{ PORT = "8000" }`. `on` is another machine
to run it on.

| Function | Options | Returns |
| --- | --- | --- |
| `cx.new(NAME, OPTIONS)` | `command`, `cwd`, `env` | the pane and the session. A session of its own, without a window |
| `cx.tab(SESSION, OPTIONS)` | `command`, `cwd`, `env`, `on` | the pane and the session. A new tab in the session, or in this one |
| `cx.split(PANE, OPTIONS)` | `down`, `command`, `cwd`, `env`, `on` | the pane and the session. To the right, or below with `down = true` |
| `cx.plugin(NAME, OPTIONS)` | `args`, `pane`, `down`, `cwd` | the pane and the session. Runs a [plugin](plugins.md) beside `pane`; `args` is a list |

The first three also take one table for everything, with the first argument as
`name`, `session` or `pane`:

```lua
local pane, session = cx.new { name = "build", cwd = "/tmp", command = "make" }
cx.split { pane = pane, down = true }
```

## Drive

| Function | Options | Returns |
| --- | --- | --- |
| `cx.run(PANE, COMMAND, OPTIONS)` | `timeout` | the exit status and the output. Both can be `nil` if the shell can't report them. An error when the time is up or the pane is busy |
| `cx.send(PANE, TEXT, OPTIONS)` | `enter` | nothing. Types the text, and return with `enter = true` |
| `cx.key(PANE, KEY, ...)` | | nothing. Presses the [keys](commands.md#cx-key) in order |
| `cx.read(PANE, OPTIONS)` | `lines` | the screen and history as text |
| `cx.wait(PANE, OPTIONS)` | `text`, `agent`, `exit`, `timeout` | `true`, or `false` when the time is up |
| `cx.report(STATE, OPTIONS)` | `pane`, `tool` | nothing. `STATE` is `"working"`, `"attention"`, `"ready"` or `"end"` |
| `cx.exec(COMMAND, OPTIONS)` | `cwd` | the exit status and the output of a command run by `sh`, without a pane |

`cx.wait` waits for the prompt unless one of these is given: `text = "ready"`
for a text on the screen or in the history, `agent = true` for an agent that
stops working, `exit = true` for the end of the shell. With `agent` it returns
`"ready"`, `"attention"` or `"ended"`.

`cx.exec` gives standard output and standard error together, without the
newlines at the end. The command gets no input. If a signal ended it, the status
is 128 and the number of the signal.

```lua
local status, branch = cx.exec("git branch --show-current", { cwd = "/tmp/app" })
```

Times are in seconds, and can have a fraction.

## Look

| Function | Returns |
| --- | --- |
| `cx.panes()` | a list of the running panes, each a table with the fields of [`cx ls --json`](commands.md#cx-ls) |
| `cx.agents(OPTIONS)` | a list of the agents that run, each with `pane`, `tool`, `phase`, `title`, `folder`, `began`, `since`, when it came to that phase, and `changed`, when it last printed something. The most likely one is first: `meant`, a pane; those in the tab of `near`, a pane or block; the one that printed last. With `folder` only those that work in it |
| `cx.sessions()` | a list of the sessions, with the fields of [`cx sessions --json`](commands.md#cx-sessions) |
| `cx.layout(SESSION)` | a list of the tabs with their splits, as [`cx layout`](commands.md#cx-layout) prints it |
| `cx.timeline(SESSION, LINES)` | what happened in a session, as [`cx timeline --json`](commands.md#cx-timeline) prints it |
| `cx.events(OPTIONS)` | what happens, one event at a time, for a `for` loop |

The options of `cx.events` are `event`, `pane`, `session`, `block` and `name`,
of which each leaves only events with that value; `timeout`, after which the
loop ends if none has come; and `blocks = true` for the events that
`cx events --blocks` prints. See [Events](events.md).

```lua
for _, p in ipairs(cx.panes()) do
  if p.running then print(p.id, p.command) end
end
```

## Arrange

These return nothing.

| Function | |
| --- | --- |
| `cx.rename(SESSION, NAME)` | names a session |
| `cx.undo(SESSION)` | takes back the last change to its layout; see [`cx undo`](commands.md#cx-undo) |
| `cx.redo(SESSION)` | makes it again |
| `cx.branch(SESSION, NUMBER)` | starts another session that begins as this one is, or was at that number of its timeline, and returns its ID |
| `cx.label(PANE, NAME)` | names a pane, to use instead of its ID. Without a name it has none any more |
| `cx.zoom(PANE, ON)` | lets a pane fill its tab, or no longer if `ON` is `false` |
| `cx.resize(PANE, DIRECTION, PERCENT)` | moves a divider `"left"`, `"right"`, `"up"` or `"down"`, by 10 percent unless given |
| `cx.swap(PANE, PANE)` | lets two panes of one tab trade places |
| `cx.move(PANE, PANE, OPTIONS)` | puts the first beside the second, or below it with `down = true`. Without the second, in a tab of its own |
| `cx.kill(PANE)` | ends a pane's shell |
| `cx.finish(SESSION)` | ends a session and all its shells. The session has to be named |

## In the app

These return nothing.

| Function | |
| --- | --- |
| `cx.open(WHAT)` | shows a session, or opens a page or a file, as [`cx open`](commands.md#cx-open) |
| `cx.focus(PANE)` | brings a pane to the front |
| `cx.app(NAME)` | does one of the app's own [actions](actions.md), such as `"split-right"`. An error if the app isn't running |

## Machines and time

| Function | |
| --- | --- |
| `cx.host(NAME)` | returns a table with all these functions for another machine, named as for `cx -S`. `nil` or `"local"` is this machine |
| `cx.sleep(SECONDS)` | waits |

## Blocks

For [blocks](blocks.md) of every type, terminals too. `BLOCK` is an ID, its first
four characters or more, or the name of a terminal.

| Function | Returns |
| --- | --- |
| `cx.block.types()` | a list of what can be opened, each with `type`, and `path` if it comes from a file |
| `cx.block.list()` | a list of the open ones: `id`, `type`, `created`, `session`, `state`, `problem` |
| `cx.block.open(TYPE, VALUES, OPTIONS)` | the ID of a new block. `VALUES` is a table with what the type takes. Options are `beside`, `down`, `session`, `cwd`, and `on`, the name of another machine to open it on |
| `cx.block.inspect(BLOCK)` | what a block that is open takes, its state, methods and events, as a table. What its state is now is in `cx.block.list()` |
| `cx.block.call(BLOCK, METHOD, VALUES, OPTIONS)` | what the method gives, as a table. The option is `timeout`; without it, it waits as long as it takes |
| `cx.block.close(BLOCK)` | nothing. Ends the block for good |

```lua
local screen = cx.block.call(pane, "read", { lines = 5 })
print(screen.text)
```

## In init.lua only

Elsewhere these raise an error such as `cx.action belongs in init.lua`. They are
explained under [Actions and keys](init.md).

| Function | |
| --- | --- |
| `cx.action(NAME, OPTIONS, FUNCTION)` | adds an action. Options are `icon` and `detail` |
| `cx.bind(KEYS, ACTION)` | puts an action, a function or a mode on a key |
| `cx.mode(NAME, KEYS)` | returns a mode, to be given to `cx.bind`. `KEYS` is a table of keys and actions |

## Without a function

`cx cp`, `transfers`, `forward`, `tailscale`, `server`, `attach` and `block check`
have none.
Run the command itself: `cx.exec("cx cp notes.txt myhost:")`. For that, `cx` has
to be on the `PATH`, as it is in a pane.
