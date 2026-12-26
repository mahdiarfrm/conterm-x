# Plugins

A plugin is a Lua file that draws its own screen in a pane. It is experimental:
functions may still change between versions.

`cx plugin run NAME` runs `~/.config/conterm-x/plugins/NAME.lua`, or a file if
given a path. It is a program like any other in a terminal, so it also works on
Linux hosts, over SSH and in terminals other than Conterm X, and its pane comes
back after a restart. A plugin can do whatever you can in a shell. None is
installed or started by itself; read one before you run it.

Two come with Conterm X. Their sources are in
[`Resources/plugins`](Resources/plugins).

- `cx plugin run files [folder]`: a file browser with a preview. `t` types the
  path into the pane it was opened beside, `o` opens the file in the app.
- `cx plugin run git [folder]`: staged, changed and untracked files with their
  diffs. `enter` stages or unstages one.

A plugin of yours with the same name is used instead of the one included.

## A first one

```lua
-- ~/.config/conterm-x/plugins/todo.lua
local ui = cx.ui
local list = ui.list { items = { "Write it", "Test it" } }

ui.run {
  title = "To do",
  view = function()
    return ui.column {
      ui.text { #list.items .. " left", bold = true },
      ui.rule(),
      list,
      ui.text { "d done  q quit", dim = true },
    }
  end,
  key = function(k)
    if k == "d" then table.remove(list.items, list.selected) return true end
    if k == "q" then ui.quit() return true end
  end,
}
```

To open it with a key, in `init.lua`:

```lua
cx.action("To do", { icon = "checklist" }, function(ctx)
  cx.plugin("todo", { pane = ctx.pane, cwd = ctx.cwd })
end)
cx.bind("cmd+shift+d", "To do")
```

`cx.plugin(name, { pane, cwd, down, args })` opens a plugin beside a pane and
returns the new pane. The plugin finds the other one in `CX_PLUGIN_PANE`. It
also works in `cx do` scripts.

## Running

`cx.ui.run(options)` takes the terminal until `cx.ui.quit(status)`, and returns
the status. The view is drawn again after every event.

| Option | |
| --- | --- |
| `view()` | returns what to show |
| `key(k)` | gets each key first; return `true` to keep it from the focused list |
| `paste(text)` | pasted text |
| `title` | the pane's title |

Keys are named `a`, `enter`, `esc`, `space`, `tab`, `up`, `pagedown`, `ctrl-r`,
`alt-x`, `shift-tab`. `ctrl-c` always ends the plugin. What it prints is shown
after it has ended.

## The view

| | |
| --- | --- |
| `ui.text(content, o)` | text; `wrap = true` breaks lines at words, `fill = true` colours the whole area, `click = function(button)` |
| `ui.row { … }`, `ui.column { … }` | children side by side or below each other; `nil` and `false` are skipped |
| `ui.rule()` | a line between them |
| `ui.list { … }` | rows to select from |
| `ui.pager { … }` | text to scroll |

Content is text, or a list of contents with a style they share:
`{ "3 files ", { "changed", fg = "red" }, bold = true }`. Styles are `fg`, `bg`,
`bold`, `dim`, `italic`, `underline` and `reverse`. Colours are the terminal's
own: `black`, `red`, `green`, `yellow`, `blue`, `magenta`, `cyan`, `white`, each
also as `bright-…`, and `default`. Escape sequences in text are shown, never
carried out.

Every part takes `width` or `height` as cells or as a share (`"40%"`), or
`grow` for its part of what is left. Lists and pagers grow by themselves.

Make lists and pagers once and keep them; they hold their place. They get the
keys while focused: arrows or `j` and `k`, page up and down, home, end. `tab`
and a click move the focus.

- `ui.list { items, row = function(item, i), select = function(item, i),
  open = function(item, i), heading = function(item), empty }`. `row` returns
  the content of a row, `open` is enter or a click on the selected row, and rows
  for which `heading` returns true can't be selected. `list.items` and
  `list.selected` can be changed at any time; `list:current()` returns the item
  and its place.
- `ui.pager { text, row = function(line, i) }`. `pager:show(text)` replaces the
  text and goes to its start.

## The rest

| | |
| --- | --- |
| `ui.exec(command, { cwd }, function(status, output, cut) end)` | runs a command while the screen goes on; returns a function that stops it. A table is taken as separate words, text as a shell line. Output is cut at 8 MB |
| `ui.after(seconds, f)`, `ui.every(seconds, f)` | timers; both return a function that stops them |
| `ui.files(path)` | what is in a folder: `{ name, kind = "folder"/"file"/"other", size }` |
| `ui.focus(part)` | moves the focus, or returns what has it |
| `ui.size()` | columns and rows |
| `ui.quit(status)` | ends `ui.run` |
| `ui.resume(…)` | the arguments to come back with after a restart, instead of those it was started with |

## Blocks

A plugin draws in a pane. A block is the part that others can use: it has
methods, a state and events, and says so in a contract. The terminal is one type
of block, built in. Yours are Lua files in `~/.config/conterm-x/blocks`, one type
each, named after the file: lower-case letters, digits, `-` and `_`.

A block of your own has no window yet: it is used with `cx block`, from scripts
and by AI agents.

```lua
-- ~/.config/conterm-x/blocks/counter.lua
return {
  about = "Counts.",
  takes = { { "start", "integer", "Where it begins" } },
  state = { { "count", "integer", "How far it is", required = true } },
  methods = {
    add = { "Adds to it",
      takes = { { "by", "integer", "How much", required = true } },
      gives = { { "count", "integer", "How far it is now" } },
      run = function(self, args)
        self:set { count = self.state.count + args.by }
        if self.state.count >= 10 then self:tell("full") end
        return { count = self.state.count }
      end },
  },
  events = { full = { "It has reached ten" } },
  open = function(self, args, again)
    if not again then self:set { count = args.start or 0 } end
  end,
}
```

```sh
cx block inspect counter             # its contract, also with --json
B=$(cx block open counter start=5)
cx block call $B add by=2            # prints 7
cx events --blocks                   # what happens, as it happens
cx block close $B
```

`takes`, `gives` and `state` are lists of fields: a name, a kind, what it is, and
if wanted `required = true` or, for text, `options = { … }`. The kinds are
`text`, `integer`, `number`, `flag`, `list`, `object` and `any`. Whatever goes in
or out is held to them, and a mistake is reported with the line it was made on.

| | |
| --- | --- |
| `open(self, args, again)` | runs first. `again` is true when the block comes back with the state it had |
| `close(self)` | runs when it is closed for good |
| `run(self, args, done)` | a method. It returns its result, or `self.later` and calls `done(result)` or `done(nil, "why not")` afterwards |
| `effect` | of a method: `"look"` if it changes nothing, `"end"` if it ends something, `"act"` unless given |
| `self:set { … }`, `self:clear(name, …)` | change the state, which is told as the event `changed` |
| `self:tell(event, data)` | tells an event of its own |
| `self.id`, `self.state` | its ID, and its state to read |

`ui.exec`, `ui.after`, `ui.every` and `ui.files` work in a block; use `ui.exec`
rather than `cx.exec`, which holds up its other calls.

Each block runs in a process of its own. One that crashes or hangs affects no
other, and is started again by the next call. Its state is kept on disk, up to a
megabyte, and is there again after a restart of the server or the machine; what
it only holds in Lua variables is not. A file is run when its type is inspected or
opened and when the server starts with such a block open, never just for being in
the folder. What it prints goes to `cx server logs`.

Every event has a number. `cx events --blocks` first prints the name of the
journal and its last number; `--after JOURNAL:NUMBER` starts with what happened
since. `"missed":true` means that some of it is no longer known, or that the
server is another, so read the state anew.

From Lua: `cx.block.types()`, `.list()`, `.inspect(block)`, `.open(type, args,
{ cwd })`, `.call(block, method, args, { timeout })`, `.close(block)`, and
`cx.events { blocks = true }`. A block must not call itself this way.

## Scripts

Everything `cx do` scripts have is there too: `cx.send`, `cx.panes`, `cx.open`
and so on. Those hold up the drawing until they return.
