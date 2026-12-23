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

Everything `cx do` scripts have is there too: `cx.send`, `cx.panes`, `cx.open`
and so on. Those hold up the drawing until they return.
