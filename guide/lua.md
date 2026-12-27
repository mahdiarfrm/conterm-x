# Scripts and keys

`cx do script.lua` runs Lua with the same commands as functions, and
`cx do -e '…'` a line of it:

```lua
local pane = cx.split({ down = true })
local status, output = cx.run(pane, "npm test", { timeout = 120 })
if status ~= 0 then cx.focus(pane) end

for e in cx.events { event = "command", timeout = 60 } do print(e.pane, e.exitCode) end
print(cx.host("studio").exec("uptime"))
```

## Actions and keys

`~/.config/conterm-x/init.lua` adds actions to `⌘K` → Commands, and keys:

```lua
cx.action("Run tests", { icon = "checkmark.seal" }, function(ctx)
  cx.run(cx.split(ctx.pane, { cwd = ctx.cwd }), "make test")
end)

cx.bind("cmd+shift+y", "Run tests")
cx.bind("ctrl+a > n", "new-tab")            -- one key, then another
cx.bind("cmd+shift+m", cx.mode("move", {    -- keys of its own until esc
  h = "previous-tab", l = "next-tab", s = "split-right",
}))
```

A key outside a mode has to start with `cmd`, `ctrl` or a function key, so none
can get in the way of typing. The app reads the file again when it changes, and
`cx config check` says what is wrong in it. `cx.app(name)` does what the menus
do; a wrong name lists the right ones.

## Functions

A pane is its ID, or the start of it; left out, it is the one the script runs in.
What goes wrong is a Lua error that says what. Options are a table, and all of
them can be left out.

| | |
| --- | --- |
| `cx.new(name, { command, cwd, env })` | a new session, detached. Gives the pane and the session |
| `cx.tab(session, { command, cwd, env, on })` | a new tab; `on` names another machine to run it on |
| `cx.split(pane, { down, command, cwd, env, on })` | a pane beside another |
| `cx.plugin(name, { args, pane, down, cwd })` | opens a [plugin](plugins.md) beside a pane |
| `cx.run(pane, command, { timeout })` | runs a command at the prompt. Gives its status and output |
| `cx.send(pane, text, { enter })` | types text |
| `cx.key(pane, key, …)` | presses keys, such as `"ctrl-c"` or `"enter"` |
| `cx.read(pane, { lines })` | the screen and its history, as text |
| `cx.wait(pane, { text, agent, exit, timeout })` | waits for the prompt, or for what is named. False when the time is up |
| `cx.report(state, { pane, tool })` | shows `"working"`, `"attention"`, `"ready"` or `"end"` on a pane |
| `cx.panes()`, `cx.sessions()` | what there is, as lists of tables |
| `cx.layout(session)` | its tabs, and how each is split |
| `cx.swap(pane, other)`, `cx.move(pane, other, { down })` | rearrange panes |
| `cx.resize(pane, direction, percent)` | moves the divider beside a pane |
| `cx.rename(session, name)` | names a session |
| `cx.focus(pane)`, `cx.open(what)` | show a pane, or a session, page or file |
| `cx.kill(pane)`, `cx.finish(session)` | end a pane, or a session with its panes |
| `cx.exec(command, { cwd })` | runs a command outside of any pane. Gives its status and output |
| `cx.events({ event, pane, session, block, name, blocks, timeout })` | for a `for` loop: what happens, as it happens |
| `cx.host(name)` | the same functions on another machine |
| `cx.app(name)` | does what the app's menus do |
| `cx.sleep(seconds)` | waits |

`cx.block` has `types`, `list`, `inspect`, `open`, `call` and `close`; see
[Blocks](blocks.md). `cx.action`, `cx.bind` and `cx.mode` belong in `init.lua`.
What draws on the screen is under [Plugins](plugins.md).
