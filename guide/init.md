# Actions and keys

In the file `init.lua` you give the app actions of your own and put them, or the
app's own, on keys. It is a file in Lua, a small programming language; the
examples here can be copied and changed without knowing it.

```lua
cx.action("Run tests", { icon = "checkmark.seal" }, function(ctx)
  cx.run(ctx.pane, "make test")
end)

cx.bind("cmd+shift+y", "Run tests")
```

Now `⌘K` finds **Run tests** under Commands, and `⇧⌘Y` runs it.

## The file

It is `~/.config/conterm-x/init.lua` on the Mac where the app runs. Make it if
it isn't there. The app reads it when it starts and again each time you save it.
The shells you have open aren't touched.

If something is wrong, the app keeps what it can. A mistake in one key leaves
the others in use. If the file can't be read as Lua at all, the actions and keys
from before stay until you have mended it.

Only `cx.action`, `cx.bind` and `cx.mode` can be used while the file is read.
The other [functions](lua-reference.md) go inside an action, where they run when
you use it. `require("tools")` loads `tools.lua` from the same folder, for
functions you want in a file of their own.

## Check the file

```sh
cx config check
```

```
/Users/you/.config/conterm-x/init.lua: 3 actions, 10 keys, no problems
```

It runs no action. If there are problems it prints each with its line and ends
with status 1:

```
init.lua:2: there is no action “Run test”
init.lua:3: y alone would get in the way of typing; start with cmd, ctrl or a function key
init.lua:4: “hyper” is not a modifier (cmd, ctrl, opt, shift)
```

## Actions

```
cx.action(NAME, FUNCTION)
cx.action(NAME, { icon = ICON, detail = TEXT }, FUNCTION)
```

| | |
| --- | --- |
| `NAME` | what `⌘K` shows and what `cx.bind` takes. No two may have the same |
| `icon` | the name of an SF Symbol, Apple's set of icons, such as `bolt`. A scroll unless given |
| `detail` | a line under the name |
| `FUNCTION` | what it does. It gets one argument, called `ctx` here |

`ctx` says where you were when you started it:

| Field | |
| --- | --- |
| `ctx.pane` | the ID of the pane that had the keyboard |
| `ctx.session` | the ID of its session |
| `ctx.cwd` | the folder it is in |
| `ctx.host` | the other machine, if the window shows a session of one |

When the window shows another machine, the `cx` functions in the action work on
that machine too, since that is where the pane is. `cx.host("local")` gives you
those for this one. `cx.app` always means the app in front of you.

Each run is a process of its own with your home folder as its folder, so give
`cwd = ctx.cwd` to what you open. An action can take as long as it likes, and
several can run at once. What it prints isn't shown. If it fails, the last line
of the error appears on the pane.

An action with the name of one of the app's own [actions](actions.md) goes
before it.

### Try one in a shell

```sh
cx do --action "Run tests"
```

This prints what the action prints, and errors in full. Run in a pane, `ctx` is
that of this pane.

## Keys

```
cx.bind(KEYS, ACTION)
```

`ACTION` is the name of an action in this file, the name of [one of the
app's](actions.md) such as `"split-right"`, a function, or a [mode](#modes).

```lua
cx.bind("cmd+shift+y", "Run tests")
cx.bind("f5", "next-agent")
cx.bind("ctrl+a > n", "new-tab")
cx.bind("cmd+shift+u", function(ctx) cx.split(ctx.pane, { down = true }) end)
```

A function gets the same `ctx`. It isn't listed in `⌘K`.

### How keys are written

Modifiers first, then the key, with `+` between them. Capitals make no
difference.

| | |
| --- | --- |
| Modifiers | `cmd` (or `command`, `super`), `ctrl` (`control`), `opt` (`option`, `alt`), `shift` |
| Named keys | `enter` (`return`), `esc` (`escape`), `tab`, `space`, `backspace`, `delete`, `up`, `down`, `left`, `right`, `home`, `end`, `pageup`, `pagedown`, `f1` to `f20` |
| Others | the character on the key: `a`, `7`, `/`, `[` |
| The key `+` | `plus`, since `+` stands between keys |
| The key `>` | `shift+.`, since `>` stands between the steps of a sequence |

The first key needs `cmd` or `ctrl`, or has to be a function key. Any other
would be missing when you type. `opt` is enough for the arrows, `home`, `end`,
`pageup` and `pagedown`.

### Sequences

With `>` between them, keys are pressed one after the other:

```lua
cx.bind("ctrl+a > n", "new-tab")
cx.bind("ctrl+a > |", "split-right")
cx.bind("ctrl+a > -", "split-down")
```

- You have a second and a half for each next key. After that, it is as if
  nothing was pressed.
- `esc` gives up, so it can't be part of a sequence.
- The first key twice sends it to the program once. With the keys above,
  `ctrl+a` `ctrl+a` goes to the start of the line in the shell.
- A key that doesn't go on the sequence is dropped, unless `cmd` is held with
  it.
- A key that does something by itself can't also begin a sequence.

### Modes

A mode changes what single keys do until you press `esc`. It is useful for
something you do several times in a row:

```lua
cx.bind("ctrl+a > r", cx.mode("resize", {
  h = "resize-left",
  j = "resize-down",
  k = "resize-up",
  l = "resize-right",
}))
```

After `ctrl+a`, `r`, the pane shows **resize · esc to leave**, and `h` moves the
divider to the left as often as you press it. `cx.mode` takes a name and a table
of keys. Plain letters are fine here, because no typing gets through. Your other
keys still work, and so do those with `cmd`. Every other key is dropped. A mode
takes no sequences, and `esc` always leaves.

### Which key wins

1. A sequence you have begun, or the mode you are in.
2. Your keys in `init.lua`. Of two for the same key, the later one in the file.
3. The app's [shortcuts](shortcuts.md).
4. The program in the terminal.

Your keys count while a terminal has the keyboard. In a text field, in Settings
or in `⌘K` they don't.

A shortcut of the app can't be deleted, but you can take its key. Bind it to a
function that does nothing, and pressing it has no effect:

```lua
cx.bind("cmd+k", function() end)
```

The key doesn't reach the program in the terminal either.

## A complete file

`cx config check` finds no problem in this one. Most of its keys follow one
pattern: `ctrl+a`, then another key.

```lua
local function here(ctx, more)
  local o = { cwd = ctx.cwd }
  for k, v in pairs(more or {}) do o[k] = v end
  return o
end

-- Runs the tests below, and closes the pane when they pass.
cx.action("Run tests", { icon = "checkmark.seal", detail = "make test, below" }, function(ctx)
  local pane = cx.split(ctx.pane, here(ctx, { down = true }))
  local status = cx.run(pane, "make test")
  if status == 0 then cx.kill(pane) else cx.focus(pane) end
end)

-- One session for each project: shown if it is there, made if not.
cx.action("Open project", { icon = "folder" }, function(ctx)
  local name = ctx.cwd:match("([^/]+)/?$")
  for _, s in ipairs(cx.sessions()) do
    if s.label == name then return cx.open(name) end
  end
  local edit = cx.new(name, here(ctx, { command = "vi ." }))
  cx.split(edit, here(ctx, { command = "git status" }))
  cx.open(name)
end)

-- Stops whatever runs in the other panes of this session.
cx.action("Stop the others", { icon = "stop.circle" }, function(ctx)
  for _, p in ipairs(cx.panes()) do
    if p.session == ctx.session and p.id ~= ctx.pane and p.running then
      cx.key(p.id, "ctrl-c")
    end
  end
end)

cx.bind("cmd+shift+y", "Run tests")
cx.bind("ctrl+a > o", "Open project")
cx.bind("ctrl+a > x", "Stop the others")
cx.bind("ctrl+a > |", "split-right")
cx.bind("ctrl+a > -", "split-down")
cx.bind("ctrl+a > r", cx.mode("resize", {
  h = "resize-left", j = "resize-down", k = "resize-up", l = "resize-right",
}))
```

`here` at the top is an ordinary function. It saves writing `cwd = ctx.cwd` each
time.

## When it doesn't work

| You see | What to do |
| --- | --- |
| Nothing happens on a key | Run `cx config check`. Click into the terminal first; the key does nothing while a list or a text field has the keyboard |
| `there is no PATH` from `cx config check` | The file is elsewhere. `CX_INIT` says where, if it is set |
| `there is no action “…”` | The name in `cx.bind` has to be the same as in `cx.action`, capitals too |
| `there are two actions named “…”` | The second isn't used. Rename one |
| `… is already bound, so nothing can follow it` | The key does something by itself and begins a sequence. Keep one |
| `… already begins a longer sequence` | The same, the other way round |
| `“cmd++” is not a key; for + write plus` | Write `cmd+plus` |
| `cx.new can't be used while init.lua is read; put it inside an action` | Move the line into a function |
| `took too long to read` | Reading has ten seconds. Something in the file waits or loops outside an action |
| An action opens panes in the home folder | Pass `cwd = ctx.cwd` |
| A program isn't found | The action doesn't have the `PATH` of your shell. Run it in a pane, with `cx.run` or `command`, or give the full path |
