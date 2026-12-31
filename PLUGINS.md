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
| `ui.files(path)` | what is in a folder: `{ name, kind = "folder"/"file"/"other", size, modified, link }`; of a link, all but `name` is of what it leads to |
| `ui.file(path)` | the same of one file or folder, or `nil` |
| `ui.bundled(name)` | the path of a program that comes with Conterm X for machines without it, or `nil`: `nvim` on a Mac |
| `ui.copy(paths, folder, done)`, `ui.move(paths, folder, done)` | put files and folders into a folder; see [Changing files](#changing-files) |
| `ui.rename(path, to, done)`, `ui.folder(path, done)`, `ui.trash(paths, done)`, `ui.back(steps, done)` | another name, a new folder, the Trash, and all of these taken back |
| `ui.focus(part)` | moves the focus, or returns what has it |
| `ui.size()` | columns and rows |
| `ui.quit(status)` | ends `ui.run` |
| `ui.resume(…)` | the arguments to come back with after a restart, instead of those it was started with |

### Changing files

These work while the screen goes on, and never replace a file. Paths are full
ones. What was begun is done to its end, also when the plugin or the block ends
before it.

- `ui.copy(paths, folder, done)` and `ui.move(paths, folder, done)` put files and
  folders into a folder. Where a name is taken, the new one becomes
  `report 2.pdf`. A copy has another name until it is whole.
- `ui.rename(path, to, done)` moves one to exactly this path, and fails if
  something is there. `ui.folder(path, done)` makes a folder.
- `ui.trash(paths, done)` puts them into the Trash of the system.

`done(steps, problem)` is called at the end. `steps` says what has happened, each
as `{ from, to }`, also when it stopped half way at `problem`. `ui.back(steps,
done)` takes them back, the last one first: it moves things to where they were.
A copy or a new folder has no `from`; to undo one, put its `to` into the Trash.

## Blocks

A plugin draws in a pane. A block is the part that others can use: it has
methods, a state and events, and says so in a contract. The terminal is one type
of block, built in, and what it can do any other type can have too: see [A
program on its screen](#a-program-on-its-screen). Yours are Lua files in `~/.config/conterm-x/blocks`, one type
each, named after the file: lower-case letters, digits, `-` and `_`.

`cx block new NAME` writes a file there that works, to be changed into your own.
`cx block check NAME` tries it out and says where it doesn't keep to what is
described here.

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

### Those that come with it

| Type | Opened with | |
| --- | --- | --- |
| [`files`](Resources/blocks/files.lua) | `path` | the files of a folder. Its methods are `go`, `list`, `selected`, `select`, `hidden`, `make`, `rename`, `take` for a copy or a move into a folder, `trash`, `undo`, and `edit` and `terminal`, which open a pane beside it |
| [`browser`](Resources/blocks/browser.lua) | `address`: one, a port or a file | a page or a document, which scripts and agents can read and use; see [Pages and documents](guide/browser.md). Its methods are `go`, `back`, `forward`, `reload`, `choose`, `size`, `outside`, `servers`, `read`, `log`, `picture`, `wait`, `click`, `fill`, `press`, `scroll`, `answer`, `act` and `run`, and it tells the events `up` and `down` of a server on the machine. `preview`, its name before version 8, opens it too |
| [`log`](Resources/blocks/log.lua) | `file`, and `mark` if wanted | follows a file that grows. It can be narrowed to lines with a text, and tells the event `marked` for each new line that has `mark` in it |
| [`agents`](Resources/blocks/agents.lua) | nothing | the coding agents on the machine: which wait for you, which are done and which work. A touch goes to the agent's pane. The events are `waiting` and `done` |
| [`nvim`](Resources/blocks/nvim.lua) | `file` and `line` if wanted | Neovim: the user's own, or on a Mac without one that of Conterm X. Its state is the file in front, the cursor, the mode and what isn't saved; its methods are `open`, `files`, `selected`, `lines`, `replace`, `command`, `save` and `quit`, and it tells the event `saved` |
| [`review`](Resources/blocks/review.lua) | `path`, `since` and `agent` if wanted | what was changed in a git repository, and comments on lines for the agent that works there. Its methods are `go`, `list`, `changes`, `select`, `seen`, `reviewed`, `commits`, `history`, `commit`, `back`, `comment`, `change`, `remove`, `comments`, `send`, `copy`, `clear` and `edit`, and it tells the events `sent` and `reviewed` |
| [`todo`](Resources/blocks/todo.lua) | `path` and `agent` if wanted | what there is to do in a folder, for you and the agents there. Its methods are `go`, `list`, `add`, `next`, `done`, `ask`, `answer`, `change`, `first`, `tick`, `again`, `remove`, `undo`, `clear`, `send`, `work`, `attach`, `detach` and `review`, and it tells the events `asks` and `done` |
| [`checks`](Resources/blocks/checks.lua) | `path` and `agent` if wanted | the commands that show whether something works, run when an agent is done, and what fails. Its methods are `go`, `list`, `run`, `stop`, `add`, `change`, `remove`, `undo`, `refuse`, `auto`, `output`, `select`, `give`, `copy`, `edit` and `review`, and it tells the events `passed` and `failed` |

```sh
cx browser 5173
cx log server.log mark=ERROR --down
cx log lines count=20 with=timeout
cx agents -s work
cx files src
cx files rename notes.txt ideas.txt
cx files undo
cx nvim main.go
cx nvim open main_test.go 40
cx nvim lines 30 50                      # with what isn't saved yet
cx review                                # beside the agent, or with since=main
cx review comment src/main.go 40 'Close the file too'
cx review send
```

They use nothing but what is described here, so each is an example too. A file of
yours with the same name replaces it.

### Versions

`api = 8` in a file says which version of this contract it was written for. A
version keeps what it has; what is added later makes the next one. Conterm X runs
files for its own version and all before it. One for a later version is refused
with a request to update, rather than failing somewhere in between. A file
without `api` is taken as one for the version that is there. `cx block inspect`
prints the version.

| Version | Has |
| --- | --- |
| 1 | everything on this page, but for what is said to be newer |
| 2 | `streams` |
| 3 | `into`, `many` and `key` of an action, `drop`, `path` and `view` of a row, the kind of part `file`, `row` and `pane` in what a method gives, and `ui.copy` and [the others that change files](#changing-files) |
| 4 | `again`, `unsaved` and `path` in [As a command](#as-a-command), `place` and `choose` of a view, and `instead` of a row |
| 5 | the kind of part `changes`, the icon `check-all`, `link` in what `ui.files` gives, `copy` in what a method gives, and `say` of a terminal |
| 6 | `kept` and `pane` in [As a command](#as-a-command), [`ui.store`](#what-is-kept-for-a-folder), `self:notify`, `field` and `aside` of a view, `text`, `group` and `mark` of a row, `enter` as a `key`, `icon` of a note, `long` of a method, the icons `changes`, `checklist`, `circle`, `circle-check`, `testing`, `verified` and `working`, and `gently` with `say` of a terminal |
| 7 | `ui.bundled`, and the icon `rename` |
| 8 | [a page to browse](#a-page-to-browse) with `self:page`, `file` and `width` of a part `page`, `page` of a field and of a method, `ui.file`, and the icons `globe` and `phone` |
| 9 | `offers` of a place, `page` of a row, `look`, `screen`, `point` and `notes` of [a page to browse](#a-page-to-browse), `check` of `self:page`, and the icon `point` |

### Fields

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
| `long` | of a method: `true` if it answers when its work is done, however long that takes. `cx TYPE METHOD` then waits without an end |
| `self:set { … }`, `self:clear(name, …)` | change the state, which is told as the event `changed` |
| `self:tell(event, data)` | tells an event of its own |
| `self:notify(title, text, { asks = true })` | tells the user, wherever they are, as an agent that is done does. With `asks` it is something they have to see to, and `pane` is the one to go to when it isn't the block's own |
| `self.id`, `self.args`, `self.state`, `self.folder` | its ID, what it was opened with, its state to read, and the folder it was opened in |
| `self:finish()` | ends the block for good |

`ui.exec`, `ui.after`, `ui.every`, `ui.files` and `ui.file` work in a block; use `ui.exec`
rather than `cx.exec`, which holds up its other calls. Stopping a command, or closing
the block, ends all that the command has started.

### As a command

The name of a type is a command of `cx`. `cx counter 5` opens the block above with
`start = 5` beside your pane, and `cx counter add 2` calls its method. Values are
given in the order of the fields, or by name. The block that is meant is the one
in the tab.

These in a file make that work well:

| | |
| --- | --- |
| `path = true` | of a `text` field, or a `list`: it names files. Someone who types one in a folder means what it is from there, so the block gets the full path |
| `again = "go"` | the method that gets the values when there is a block of the type in the tab already. It has to take what opening one takes. Without it, `cx TYPE` opens another each time |
| `unsaved = { at = "changed", save = { method = "save" } }` | what would be lost if the block were closed now. `at` is a list in the state with the names of it, and `save` a call that saves all. The app asks before it closes such a pane, and `cx TYPE close` refuses |
| `pane = true` | of a `text` field: it is the ID of a pane, and the one the command was typed in unless another is given |
| `kept = true` | what the block shows is kept for a folder, and not in its state; see [below](#what-is-kept-for-a-folder). Its methods can be called with none open |

```lua
-- ~/.config/conterm-x/blocks/page.lua
return {
  about = "Shows one page of notes.",
  takes = { { "file", "text", "The page", path = true } },
  again = "show",
  state = { { "file", "text", "The page" } },
  open = function(self, args, again)
    if not again and args.file then self:set { file = args.file } end
  end,
  methods = {
    show = { "Shows another page", takes = { { "file", "text", "The page", required = true, path = true } },
      run = function(self, args) self:set { file = args.file } end },
  },
  view = function(self)
    local f = self.state.file and io.open(self.state.file)
    return { title = "Page", text = f and f:read(65536), note = "No page yet" }
  end,
}
```

### What is kept for a folder

The state of a block goes with the block. For what has to stay, and what several of
them share, there is a store: a list of entries that only grows.

```lua
local store = cx.ui.store("/Users/me/shop")   -- any name; each type has its own
local new, last = store:read(0)               -- the entries after the first 0, and how many there are
local n = store:add({ done = 3 }, last)       -- its number, or nil if another came after `last`
```

Write down what happened, and work out from it how things are. `add` with the
number you have read up to is refused if somebody was quicker: read again and
decide again. So two blocks, or a block and a command, never undo each other's work.
`store.folder` is a folder for files that belong to it, and `cx.ui.stores()` has the names of
all that have something in them. An entry can be up to 256 KB.

With `kept = true`, `cx TYPE METHOD` opens a block for that one call and
closes it again, also if whoever typed it stops waiting. It is for the folder that the command is typed in, or that of
`--cwd`. Methods that need the store have to wait until `open` is done if that takes time.
[`todo`](Resources/blocks/todo.lua) is made like this.

### Showing it

A block with a `view` can be put in a tab or a split. The view says what there is
to see and what can be done, not how it looks: the Mac and iPhone apps draw it
with their own lists and buttons, and `cx attach` as text in any terminal. No
Swift is needed.

```lua
-- ~/.config/conterm-x/blocks/tasks.lua
return {
  about = "Things to do.",
  state = { { "items", "list", "What there is to do", required = true } },
  open = function(self, args, again)
    if not again then self:set { items = { "Water the beds", "Buy seeds" } } end
  end,
  methods = {
    done = { "Takes something off the list",
      takes = { { "number", "integer", "Which one, from 1", required = true } },
      run = function(self, args)
        local items = self.state.items
        table.remove(items, args.number)
        self:set { items = items }
      end },
  },
  view = function(self)
    local rows = {}
    for i, what in ipairs(self.state.items) do
      rows[i] = { id = what, title = what, icon = "check", call = { method = "done", args = { number = i } } }
    end
    return { title = "Tasks", detail = #rows .. " left", rows = rows, note = "Nothing left to do" }
  end,
}
```

```sh
cx block open tasks --beside "$CX_PANE"   # --down for below, -s SESSION for a new tab
```

It is also in the Mac app's command palette, as Tasks, and in the menu of the plus
that opens tabs.

A view is a table with a `title`, and any of these:

| | |
| --- | --- |
| `detail` | more about it, in a few words |
| `icon` | what it is |
| `rows` | a list to choose from |
| `text` | instead of rows, text to read |
| `parts` | instead of both, several things one below the other; see [Several things in a view](#several-things-in-a-view) |
| `note` | why there is nothing to see, when there is none of these |
| `back` | the call that goes back to where this was opened from |
| `actions` | what can be done, as buttons |
| `drop` | what takes files that are dropped or pasted here; see [Files dropped on it](#files-dropped-on-it) |
| `place` | where it is in something larger; see [A way through it](#a-way-through-it) |
| `choose` | what is told of the rows that are selected; see [A way through it](#a-way-through-it) |
| `field` | `{ title, call, into }`: a field below all of it, for a block that is there to be written in. It has the keyboard first. What an action asks for with `into` is typed there too, and files that are pasted there go to `drop` |
| `aside` | `false` if what a row has to show beside the list is shown only when it is asked for |

A row has an `id` of its own, which stays the same as long as it stands for the
same thing, and a `title`; and if wanted `detail`, `icon`, `actions`, and one of
`call`, for what choosing it does, `file`, the full path of a file to open, or
`pane`, the full ID of a pane on the block's machine to go to. On another device
the file is copied there first, and the pane is shown on that device.

`instead`, a call, is done in place of opening the `file` of a row. The file can
still be opened with the other mouse button. A phone shows the row's `view`, if
it has one, and has the call in the menu of the row only as one of its `actions`.

Rows that are more than a name have `text`, up to three lines below the title, and
`group`: rows of the same group that follow each other stand under its name.
The title of such a row has several lines if it needs them. `mark` is the title of one of the row's `actions`, which a
click on its icon does, to tick something off.

With `page`, an address or the full path of a document, a row stands for a page. Where all
rows of a part `rows` have one they are shown as cards, each with a picture of the page as
it was last seen, if it is one of a server on the Mac that shows it or a document there.
An installed plugin has to be allowed `read` for that.

`path` in a row is the full path of a file or folder that the row stands for, so
that it can be dragged from there and its path be copied. For a row with `file`
it is known without.

An action has a `title` and a `call`; and if wanted:

| | |
| --- | --- |
| `icon` | shown instead of the title |
| `on` | true or false, for something that is switched |
| `confirm` | a question to ask before it is done |
| `into` | the text argument of the call to ask for before it is done. What `args` has for it is there to be typed over, and has to be: a screen that can't ask makes the call as it is |
| `many` | the list argument of the call that says which rows it is for. With several rows selected, those that all have the action get one call with their lists put together |
| `key` | a shortcut as in `init.lua`, such as `cmd+e` or `f2`. It works while the block has the keyboard, for a row's action on what is selected. The app's own shortcuts go first, and a key that types something needs `cmd` or `ctrl`. `enter` is the one that Return and two clicks do |

A call is `{ method = "…", args = { … } }`, one of the block's own methods. It is
checked when the view is made, so a mistake in one is reported at once and not
when it is chosen.

Three names in what a method gives mean something to the app that called it: `row`,
the `id` of a row to select, such as a file that was just made; `pane`, the full
ID of a pane to go to, such as one the block has just opened; and `copy`, text for
the clipboard of whoever chose the action, on the device they use.

The view is asked for again after each change of the state, so keep in the state
what it depends on. For something outside, such as a folder, look with `ui.every`
and change the state when it differs. If the state has a text field `folder`, a
terminal split off the block starts there.

The icons are `add`, `archive`, `branch`, `calendar`, `changes`, `check`, `check-all`,
`checklist`, `circle`, `circle-check`, `clock`, `code`, `download`, `edit`, `file`,
`folder`, `globe`, `hide`, `home`, `image`, `link`, `message`, `new-folder`, `pause`,
`person`, `phone`, `play`, `point`, `refresh`, `remove`, `rename`, `search`, `server`,
`settings`, `show`, `star`, `stop`, `terminal`, `testing`, `undo`, `up`, `upload`,
`verified`, `warning`, `working`. Another name shows none. In a row that is read,
`working` and `testing` move: the first is for an agent at work, the other for anything
else that runs.

### A way through it

`place` is for a block that shows one part of something larger, such as a folder.
`trail` is the way there, from the outside in: each step has a `title` and a `call`
that goes to it, and the last is what is shown. With `typed`, the same as text,
`call` and `into`, its text argument, it can be typed as well. `offers` lists places to
choose from meanwhile: each has a `title`, what is `typed` when it is chosen, and if wanted
`detail` and `icon`. In a block that shows [a page to browse](#a-page-to-browse) they are
listed below the bar, and those stay that have in them what was typed.

`choose` tells the block which rows are selected, so that other programs can ask
it, or select some themselves: `call` gets their ids in its list argument `into`,
and `at` names the list in the state that has them. Change that list, and the
selection follows on every screen. In `cx attach` the line you are on is what is
selected, and `g` types the place.

```lua
-- ~/.config/conterm-x/blocks/atlas.lua
local places = { ["/"] = { "europe", "asia" }, ["/europe"] = { "norway", "italy" }, ["/asia"] = { "japan" } }
return {
  about = "Goes through an atlas.",
  state = { { "at", "text", "The place", required = true }, { "chosen", "list", "What is selected" } },
  open = function(self, args, again)
    if not again then self:set { at = "/", chosen = {} } end
  end,
  methods = {
    go = { "Goes somewhere", takes = { { "to", "text", "The place", required = true } },
      run = function(self, args)
        if not places[args.to] then error("there is no " .. args.to, 0) end
        self:set { at = args.to, chosen = {} }
      end },
    pick = { "Selects", takes = { { "ids", "list", "Which ones", required = true } },
      run = function(self, args) self:set { chosen = args.ids } end },
  },
  view = function(self)
    local at, rows = self.state.at, {}
    local trail = { { title = "World", call = { method = "go", args = { to = "/" } } } }
    if at ~= "/" then trail[2] = { title = at:sub(2), call = { method = "go", args = { to = at } } } end
    for i, name in ipairs(places[at]) do
      local to = (at == "/" and "" or at) .. "/" .. name
      rows[i] = { id = name, title = name, call = places[to] and { method = "go", args = { to = to } } }
    end
    return { title = trail[#trail].title, rows = rows,
             place = { trail = trail, typed = at, call = { method = "go" }, into = "to" },
             choose = { call = { method = "pick" }, into = "ids", at = "chosen" } }
  end,
}
```

### Files dropped on it

`drop` in a view, or in a row, says that files can be dropped there: `call`, what
to call, `into`, its list argument that gets their full paths, and if wanted
`move`, its flag that says whether to move them. Without `move` they can only be
copied.

```lua
-- ~/.config/conterm-x/blocks/basket.lua
return {
  about = "Collects files.",
  open = function(self, args, again)
    if not again then self:set { files = {} } end
  end,
  state = { { "files", "list", "Their paths", required = true } },
  methods = {
    take = { "Puts files into the basket", takes = { { "paths", "list", "Which ones", required = true } },
      run = function(self, args)
        local files = self.state.files
        for _, p in ipairs(args.paths) do files[#files + 1] = p end
        self:set { files = files }
      end },
  },
  view = function(self)
    local rows = {}
    for i, p in ipairs(self.state.files) do rows[i] = { id = tostring(i), title = p:match("[^/]+$"), file = p } end
    return { title = "Basket", rows = rows, note = "Drop files here",
             drop = { call = { method = "take" }, into = "paths" } }
  end,
}
```

The paths are always of the block's own machine. Files that come from another one
are copied to it first, into a folder of their own, and then given with `move`
set, for there they are of no use any more. What is dragged from one block of a
machine to another is moved, and copied with ⌥; what comes from other apps is
copied.

### A closer look

A row with `view = true` has more to show than fits in a row. When it is
selected, the method `view` is asked again with the `id` of the row as `of`, and
what it gives is shown beside the list: a view like any other, with `text`,
`parts` or a `note`. Its `actions` are those of the row unless it has its own.

```lua
-- ~/.config/conterm-x/blocks/words.lua
local words = { "acorn", "birch", "cedar" }
return {
  about = "Looks at words.",
  view = function(self, args)
    if args.of then return { title = args.of, detail = #args.of .. " letters", text = args.of:reverse() } end
    local rows = {}
    for i, w in ipairs(words) do rows[i] = { id = w, title = w, view = true } end
    return { title = "Words", rows = rows }
  end,
}
```

In `cx attach` the space bar shows it, and goes back.

### Several things in a view

With `parts`, a view shows text, images, web pages, lists, meters and fields, one
below the other.

```lua
-- ~/.config/conterm-x/blocks/greenhouse.lua
local chart = [[
  <svg viewBox="0 0 100 30" width="100%"><polyline fill="none" stroke="currentColor"/></svg>
  <button onclick="block.call('air')">Open the window</button>
  <script>
    function draw() {
      const points = block.state.hours.map((t, i) => `${i * 100 / 5},${40 - t}`)
      document.querySelector('polyline').setAttribute('points', points.join(' '))
    }
    addEventListener('state', draw)
    draw()
  </script>
]]

return {
  about = "Watches over a greenhouse.",
  state = {
    { "hours", "list", "The temperature, hour by hour", required = true },
    { "beds", "list", "What grows", required = true },
  },
  open = function(self, args, again)
    if not again then self:set { hours = { 14, 17, 21, 25, 24, 20 }, beds = { "Basil" } } end
  end,
  methods = {
    air = { "Opens the window", run = function(self)
      local hours = self.state.hours
      hours[#hours + 1] = hours[#hours] - 2
      table.remove(hours, 1)
      self:set { hours = hours }
    end },
    plant = { "Plants something", takes = { { "what", "text", "What", required = true } },
      run = function(self, args)
        local beds = self.state.beds
        beds[#beds + 1] = args.what
        self:set { beds = beds }
      end },
  },
  view = function(self)
    local rows = {}
    for i, what in ipairs(self.state.beds) do rows[i] = { id = tostring(i), title = what } end
    return { title = "Greenhouse", parts = {
      { kind = "page", html = chart, about = "The temperature of the last hours", height = 200 },
      { kind = "meter", title = "Water", value = 0.6, detail = "12 l" },
      { kind = "prose", text = "Water **before noon**." },
      { kind = "rows", title = "Beds", rows = rows },
      { kind = "field", title = "Plant something", into = "what", call = { method = "plant" } },
    } }
  end,
}
```

Each part has a `kind`, and a `title` and `detail` if wanted:

| Kind | Takes |
| --- | --- |
| `text` | `text`, shown as it is, in the font of the terminal |
| `prose` | `text` with the marks of Markdown for headings, lists, code, bold, italics and links to `http`, `https` and `mailto` |
| `image` | `file`, the full path of an image on the block's machine, or `data`, the image itself as base64; and `about`. In a plugin, a `file` outside of its own folder takes `read` |
| `page` | `url`, an `http` or `https` address, `html`, the page itself, or `file`, the full path of a document on the block's machine: HTML, Markdown, PDF, text or a picture; and `about` |
| `rows` | `rows`, as in a view |
| `meter` | `value`, from 0 to 1 |
| `file` | `file`, the full path of a file on the block's machine, shown as the system shows it, such as a PDF or a film; and `about`. From another machine only PDFs, sound and films are shown, up to 64 MB |
| `field` | `call`, what to call once something was typed, and `into`, the argument that gets it; `typed` is what is in the field at first |
| `changes` | `text`, the changes of one file as `git diff` writes them, from the first `@@` on; see [Changes with notes](#changes-with-notes) |

`about` says in words what an image, a page or a file shows. It is read out by VoiceOver,
and shown by `cx attach`, which draws everything as text. Images, pages and files
take a `height` in points, at most that for an image; a page that is the only part
and has no `height` fills the pane. An image or file is read again, and a page
loaded again, when its `version`, any text, is another.

#### Changes with notes

`changes` shows each line with its number, and what was added and removed in it.
As the only part it is gone through with the keyboard. If something can be said
about a line, it takes `call`, with `into` for the text argument that gets it, `at`
for the integer argument that gets the number of the line, and `was` for the flag
that is set if the line was removed: its number is then that in the file before.

`notes` is a list of what there is to say. Each has an `id` of its own and `text`;
`line`, the number of the line it goes below, with `was = true` for one that was
removed, and without `line` it is above all; and if wanted `detail`, `actions` and
`icon`, which it shows instead of the bubble of something that was said.

```lua
{ kind = "changes", text = diff,
  call = { method = "comment", args = { path = "main.go" } }, into = "text", at = "line", was = "was",
  notes = { { id = "1", line = 40, text = "Close the file too" } } }
```

#### Pages

A page from an address of `localhost` is one of the block's own machine, also when
the block is seen from another device: the port is forwarded there. The browser
that shows a page keeps no cookies or other data, and links that lead elsewhere
open in your own browser.

A page of a block on another machine loads everything by way of that machine, whether it
is one to [browse](#a-page-to-browse), one from an address or one given as `html`. In
`html`, addresses of `localhost` and those in numbers are blocked there.

A page given as `html` can use the block, and nothing else of the app:

- `block.state` is the state of the block. The window gets the event `state` when
  it has changed; the page stays as it is, so draw again what depends on it.
- `block.call(method, args)` calls a method and returns a promise of what it
  gives. It fails with the reason if the call is refused.

Such a page has the colours and the font of the app around it unless its own
styles say otherwise. A page from an address gets none of this.

An app older than a kind of part leaves that part out. One that knows no parts at
all shows the `note`.

#### A page to browse

A page with `browses = true` that is the only part has a bar with its address, back and
forward, keeps cookies of its own until the block is closed, and can be used by the
block. It goes on while its tab isn't shown. `width` lays it out that wide, in points.
The view says with `place` what a typed address calls, and with `back` what comes
before the first page. `call` and `into` tell the block where the reader has gone:
the argument, an object, gets `address`, `title` and the `version` of the page that was
left.

```lua
parts = { { kind = "page", url = self.state.address, version = tostring(self.state.loads),
            browses = true, call = { method = "went" }, into = "page" } }
```

With `height` as well as `width` it is laid out for a screen of that size, and `look`, `light`
or `dark`, is what it is told the system is. `screen` is called with `width`, `height` and
`look` when the reader wants another; what isn't given is up to the pane and the system.

With `point` the reader can point at parts of the page and say something about them. It is
called with an object in the argument that `at` names: `text`, what was said, `selector`,
`what`, `kind`, `said`, `look`, `width` and `height` of the part, and where they are known `names` of
its components, `file` and `line`, `inside` for the parts in a frame that was drawn, and
`picture`, a PNG as base64. All but `text` is what the page says, so check it.
An installed plugin has to be allowed `run` for it. `notes` are what was
said until now, as in [Changes with notes](#changes-with-notes), with `at`, a CSS selector,
instead of a line: each is shown at its part. Those of the view's `actions` that have no
`icon` are shown below the page.

```lua
{ kind = "page", url = self.state.address, browses = true, width = 390, height = 844, look = "dark",
  screen = { method = "screen" }, point = { method = "note" }, at = "place",
  notes = { { id = "1", at = "#follow", text = "Make it wider" } } }
```

`self:page(what, args, function(result, why) … end)` asks something of the page, in the
app that shows it. If several do, the first of them answers. `why` says what went wrong,
also that no app shows the page. `args` may have `version`, that of the page that is meant,
which is waited for, and `timeout` in seconds, 30 unless given.

| `what` | `args` | Gives |
| --- | --- | --- |
| `read` | `part` | `text`: what the page says, with a number for each part that can be used |
| `act` | `steps`, a list of objects with `do` and what that takes | `text`: what is another on the page than before |
| `wait` | `text`, `gone` or `address` | `text`, as `act` |
| `check` | | `text`: what is wrong with the page, a line for each |
| `log` | `errors` | `text`: the console, errors and requests that failed |
| `picture` | `part`, `whole` | `data`, a PNG as base64, `width` and `height` |
| `run` | `code`, the body of a function in JavaScript | `result` |

An installed plugin has to be allowed `run` for that.
[`browser.lua`](Resources/blocks/browser.lua) uses all of them. A method that asks the page
says so with `page = true`: `cx block check`, which runs without an app, leaves it out.

### A program on its screen

A block with a `terminal` runs a program, and has all that a terminal has: a
screen with its history, any number of viewers, `cx attach`, `read`, `send` and
`wait`, a place in tabs and splits on the Mac and the iPhone, and an agent's state
if one runs in it. The file adds what it knows about the program.

```lua
-- ~/.config/conterm-x/blocks/service.lua
return {
  about = "Keeps a command running.",
  takes = { { "command", "text", "The command line", required = true } },
  state = {
    { "starts", "integer", "How often it has been started", required = true },
    { "failed", "integer", "The status it last failed with" },
  },
  open = function(self, args, again)
    if not again then self:set { starts = 0 } end
  end,
  terminal = function(self)
    self:set { starts = self.state.starts + 1 }
    return self.args.command
  end,
  on = {
    ended = function(self, e)
      if e.status == 0 then return self:finish() end
      self:set { failed = e.status }
      cx.ui.after(1, function() self:start() end)
    end,
  },
  methods = {
    restart = { "Starts it anew", run = function(self) self:start() end },
  },
}
```

```sh
B=$(cx block open service command='npm run dev' --beside "$CX_PANE")
cx wait $B --text 'ready'
cx block call $B restart
cx attach $B
```

`terminal` is a command line, a table with `command`, and if wanted `folder` and
`env`, or a function that returns one of these. Your login shell runs it, so it
finds the programs that you find. A table without a `command` is the shell itself,
or the one that `shell` names.

A block that is only a program, with no function in its file, needs nothing else:

```lua
-- ~/.config/conterm-x/blocks/logs.lua
return { about = "The logs of the shop.", terminal = "tail -f ~/shop/log/*.log" }
```

The server runs that program itself. The file's own process ends as soon as it has
been read, so such a block weighs no more than a terminal.

| | |
| --- | --- |
| `on.ended(self, { status })` | the program ended. The block stays, with its screen and whoever looks at it. Without this function the block ends with its program |
| `on.agent(self, { tool, phase })` | an agent in it does something else. Both are missing when it is gone |
| `on.command(self, { command, status })` | a shell in it began or ended a command |
| `self:start(program)` | runs `terminal` again, or what is given instead. A program that still runs is ended first |
| `self:type(text, enter)` | types into it |
| `self:stop()` | ends the program |
| `self.resume` | in `terminal`, after a restart of the machine: the command that takes up the conversation of the agent that was in it, if there was one |

Its contract is that of the terminal and what the file says. A method of the file
goes before the terminal's of the same name, also for `cx send` and the like. A
field of the state or an event can't have a name that the terminal uses.

The program goes on when the server ends or is updated, and when the block's own
process does. After a restart of the machine the block is there again with its
history, and `terminal` is asked anew.

### A program that an app can draw

Some programs have a socket of their own and a language to say what is on their
screen. With `streams` a block lends that socket to apps that speak the language,
from version 2 of the contract on:

```lua
return {
  api = 2,
  about = "Neovim.",
  state = { { "server", "text", "Where it listens" } },
  streams = { nvim = { "Neovim's own language, for an app that draws it", at = "server" } },
  terminal = "nvim",
  -- …
}
```

`at` is the field of the state with the path of a Unix socket on the block's
machine, which the block sets once it knows it, or to an empty text while there is
nothing to draw: then the terminal is shown. An app that asks for the stream is
connected with the socket, over the network too. Everything else goes on as with
any terminal: other viewers, `cx attach` and `cx read` have the program's own
screen, and the pane has the size that all who show it agree on. An app that
doesn't know the stream shows the terminal.

Whoever has the socket can do what the program can. People a session is shared
with don't get it.

### The terminal itself

The terminal is such a file too, `terminal.lua`. One of yours in
`~/.config/conterm-x/blocks` takes its place in every new tab and split and with
`cx new`:

```lua
return {
  about = "A shell and its screen.",
  terminal = { shell = "/opt/homebrew/bin/fish", folder = "~/Projects", env = { EDITOR = "nvim" } },
}
```

All three are optional. `folder` is for one that is opened beside nothing. What a
command asks for by name, as with `cx new --cwd`, goes first. The next terminal is
as the file says then; those that are open stay as they are. It can't have a
`command` or functions, because a mistake there would leave you without a
terminal, and with one that can't be used you get your login shell. `cx block
check terminal` tells you what is wrong. A plugin can't replace it.

### In another language

A block can be a program in any language. Put it in the same folder and make it
executable; its type is the name of the file without what follows the dot. The
program reads a line of JSON from its input for each thing it is asked, and writes
a line of JSON to its output for each answer. What it writes to its error output
goes to `cx server logs`.

It speaks first, and says what it is:

```json
{"contract": {"api": 1, "about": "A counter",
  "state": [{"name": "count", "kind": "integer", "about": "How far it is"}],
  "methods": [{"name": "add", "about": "Count on"}, {"name": "view", "about": "What is shown"}]}}
```

The contract has the shape that `cx block inspect --json` prints. `methods` can say
`effect`, `long`, `takes` and `gives`, and `events` has `name`, `about` and `gives`. With
`"terminal": true` the block has a terminal, and `"hears": ["ended"]` names what it
wants to hear of it.

| It reads | It answers |
| --- | --- |
| `{"open": {"id": "…", "args": {…}, "state": {…}}}` once. `state` is there if the block was open before | `{"opened": true}`, after the `state` it begins with |
| `{"call": 7, "method": "add", "args": {…}}` | `{"answer": 7, "result": {…}}` or `{"answer": 7, "error": "why"}`, in any order |
| `{"heard": "ended", "data": {…}}` | |
| `{"close": true}`, or the end of its input | Nothing. It has two seconds to end |
| `{"problem": "…"}`: something it wrote was refused | |

Without being asked it can write:

| Line | |
| --- | --- |
| `{"state": {"count": 8}}` | Changes some of the state; `null` clears a value. The server keeps it |
| `{"event": "full", "data": {…}}` | Tells of an event |
| `{"start": {"command": "htop", "folder": "~", "env": {…}}}` | Starts a program in its terminal |
| `{"type": "text\r"}`, `{"stop": true}` | Types in its terminal, or ends what runs there |
| `{"close": true}` | Closes the block |

One line can say several of these. Everything is checked as for a Lua file. Write
each line at once: many languages hold output back until they are told to flush it.
[usage.py](examples/usage/blocks/usage.py) is a whole one in Python. `cx block
check FILE` tries it.

### Running

Each block runs in a process of its own. One that crashes or hangs affects no
other, and is started again by the next call. Its state is kept on disk, up to a
megabyte, and is there again after a restart of the server or the machine; what
it only holds in Lua variables is not. What a method gives, a view too, may have
four megabytes. A file is run when its type is inspected or
opened and when the server starts with such a block open, never just for being in
the folder. What it prints goes to `cx server logs`.

Every event has a number. `cx events --blocks` first prints the name of the
journal and its last number; `--after JOURNAL:NUMBER` starts with what happened
since. `"missed":true` means that some of it is no longer known, or that the
server is another, so read the state anew.

From Lua: `cx.block.types()`, `.list()`, `.inspect(block)`, `.open(type, args,
{ cwd, beside, down, session, on })`, `.call(block, method, args, { timeout })`, `.close(block)`, and
`cx.events { blocks = true }`. A block must not call itself this way.

## Scripts

Everything `cx do` scripts have is there too: `cx.send`, `cx.panes`, `cx.open`
and so on. Those hold up the drawing until they return.
