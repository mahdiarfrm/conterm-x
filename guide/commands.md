# Commands

Every command of `cx`, with its options, what it prints and how it ends. How
panes are named, what `--json`, `-S` and `--` do, and what the common exit
statuses mean is under [The command line](cx.md).

In the syntax, square brackets mean that a part can be left out, `|` stands
between choices, and `...` means that there can be more. `PANE` and `SESSION`
are an ID, the start of one, or a name, and `SESSION` can be its number as well,
as `2` or `#2`. Examples keep the ID of a pane in `P`.

Unless something else is said, a command ends with 0 when it is done, 1 when it
was refused, 2 when there is no such thing, 3 when a name fits several and 64
when it was written wrong. "Prints nothing" is meant without `--json`; with it
such a command prints `{"ok": true, "v": 1}`.

## Look

### cx ls

```
cx ls
```

One line for each pane with a program in it, the oldest first: its ID, its name if
it has one, its type if that is not `terminal`, whether a terminal shows it, its size, the shell's process, what it does,
and its title or folder.

```
3F2A9C10-6B1E-4D27-9A55-0C7E81D4B2F6  attached  120x40  pid 6719  [idle]  /Users/you/app
7C1D52E8-04AB-4B0E-8F33-D2A96E17C5B4  web  detached  100x30  pid 6731  [running npm run dev]  /Users/you/app
A94E0B67-5D3C-4F81-B2C8-613FD7E09A25  attached  120x40  pid 6750  [claude working]  /Users/you/site
```

The part in brackets is `idle`, `idle, last exit 1`, `running` with the command,
or an agent and its state. With `--json` it is a list with these fields; those
without a value are left out:

| Field | |
| --- | --- |
| `id`, `label`, `session` | the pane's ID, its name, and the ID of its session |
| `cwd`, `title` | the shell's folder, and the title the program set |
| `running` | whether a command runs rather than the prompt waiting |
| `command`, `exitCode` | the last command the shell reported, and how it ended |
| `did` | what was last done in it that says what it is for, which its tab shows beside the name: `swift build`, or what an agent was asked for |
| `from` | the folder it was opened in |
| `began` | when the command that runs was started, in seconds since 1970 |
| `work` | the command that has gone on for two seconds or longer, and for how many it `ran`. With `isFar` it was typed in an `ssh` |
| `agent` | `tool` and `phase`, which is `working`, `attention` or `ready`, with `stopped` if its last turn was broken off |
| `line` | the last line of output on its screen, at most 120 characters |
| `changed` | when it last printed something, in seconds since 1970 |
| `unsaved` | how many files in it have changes that aren't saved, for one that knows, such as Neovim |
| `created` | when it was opened |
| `size` | `cols`, `rows`, and `xpix`, `ypix` in pixels |
| `attached`, `viewers` | whether a terminal shows it, and how many do |
| `pid` | the shell's process |

When no server runs, there are no panes: it prints nothing and ends with 0.
Panes of a session here that run on another machine aren't in the list.

### cx sessions

```
cx sessions
```

One line for each session, the last changed first: its ID, whether it is open in
a window, how many tabs it has, how many of its panes are running, its number and
its name.

```
B81D07E4-2C3F-4A90-8E16-5F9A3D60C7B2  open  tabs 2  running 3/3  #2 build
```

With `--json`: `id`, `number`, `label` (the name it was given), `title` (what it is called
otherwise), `cwd`, `tabs`, `panes` (IDs), `hosts` (the machine of each pane that
runs elsewhere), `open`, `live` and `attached` (how many panes run, and how many
are shown), `agent` (the one that most wants you), `updated`, and `revision`,
which goes up with each change to the layout. A session that is on another
machine and that a window here has shown has its `host`.

### cx read

```
cx read [PANE] [--lines N]
```

Prints the screen of a pane with its history, as plain text. `--lines` keeps the
last `N` lines, not counting empty ones at the end. With `--json` the text is in
`text`. In a pane where a full-screen program runs, you get what that shows.
A pane without a terminal, such as Files, gives what it shows in words; there
`--lines` keeps the first `N` lines.

```sh
cx read web --lines 20
cx read $P | grep -i error
```

### cx commands

```
cx commands [PANE]
```

Lists what the shell in a pane ran, the oldest first: a number, when it began,
the line, how it ended and how long it took. The number is the command's own and
goes up in a pane, not always by one.

```
$ cx commands web
    3  Dec 27 14:02  $ npm install  (done, 0m48s)
    4  Dec 27 14:03  $ npm test  (status 1, 3.2s)
    6  Dec 27 14:05  $ npm run dev  (running, 2m5s)
```

`--json` prints a list of objects with `number`, `command`, `folder`, `began` in
seconds since 1970, `seconds`, `running` and, once it has ended, `status`. There
is no `folder` if the shell is on another machine, and no `command` if the line
isn't known.

The last 200 of a pane are there, as the shell reports them: one that
[can't](cx.md#shells-that-can-t-report) has none. Left out are

- a line that opens another shell, such as `ssh HOST`, `bash` or `sudo -i`. What
  you type there is in the list if that shell reports it.
- an agent that [says what it does](agent-status.md): Claude Code, Codex, Gemini
  CLI and opencode, with the hooks of Conterm X. Without them it is a command like
  any other.
- a program that had the whole screen to itself, such as `vim` or `less`, unless
  it left text behind when it ended.

A command goes from the list when its output does: when you clear the screen or
the history, or when newer output has pushed it out. The commands live in the
server's memory. They are still there after an update of Conterm X, but not after
the machine restarts.

### cx output

```
cx output [PANE] [--at NUMBER] [--lines N] [--colors]
```

Prints what a command printed, as it reads in the pane: the last one that ended,
or with `--at` the one with that number in `cx commands`, also while it runs.
Without a pane it is the one `cx` runs in, so after a failed build this gives its
last lines to another program:

```sh
cx output --lines 40 | pbcopy
cx output web --at 4
```

`--lines` keeps the last `N` lines, not counting empty ones at the end.
`--colors` leaves the sequences that colour the text in it. `--json` prints an
object with the fields of `cx commands` and the `text`. If the output was longer
than the pane's history, its end is printed, and `cut` is `true`.

What was typed while the command ran is part of its output, as on the screen. A
line that a program draws again and again is there once, as it was last.

### cx events

```
cx events [--blocks] [--after JOURNAL:NUMBER]
```

Prints a JSON object a line for what happens, as it happens, until it is stopped
or the server leaves. It opens nothing itself: with no server it ends with 1 and
`no server is running`. The options and every event are under
[Events](events.md).

### cx layout

```
cx layout SESSION
```

Prints the tabs of a session and how each is split, always as JSON. A pane is
`{"pane": ID}`, with `type` if it can't be attached to and `host` if it runs on
another machine. A split has its direction, `horizontal` for side by side and
`vertical` for one below the other, the share of the first part, and the two
parts. A tab in a group has the group's name in `group`.

```json
[
  {
    "title" : "app",
    "tree" : {
      "first" : { "pane" : "3F2A9C10-6B1E-4D27-9A55-0C7E81D4B2F6" },
      "fraction" : 0.5,
      "second" : { "pane" : "7C1D52E8-04AB-4B0E-8F33-D2A96E17C5B4" },
      "split" : "horizontal"
    }
  }
]
```

## Start

`new`, `tab` and `split` print the ID of the new pane. With `--json` they print
`pane` and `session`. They have these options in common:

| Option | |
| --- | --- |
| `-- COMMAND` | typed at the prompt once the shell is ready. The shell stays when it ends |
| `--cwd DIR` | the folder it starts in. Status 2 if there is none |
| `-e NAME=VALUE` | a variable for the new shell. Can be given more than once |

The shell gets the settings of your terminal, not every variable of the shell
that ran `cx`; pass what it needs with `-e`.

### cx new

```
cx new [NAME] [--cwd DIR] [-e NAME=VALUE]... [-- COMMAND]
```

Starts a session with one pane, without a window. `NAME` can be several words.
Without `--cwd` it starts where `cx` was run, or in the home folder with `-S`.

```sh
P=$(cx new build --cwd ~/app -- make)
cx open build
```

A session that no window has open ends when its last shell does.

### cx tab

```
cx tab [-s SESSION] [--on HOST] [--cwd DIR] [-e NAME=VALUE]... [-- COMMAND]
```

Opens a tab in a session, or in the one this pane is in. It starts where `cx`
was run. `--on` runs it on another machine, and keeps its place in the session
here.

```sh
cx tab -s build -- 'tail -f build.log'
```

### cx split

```
cx split [PANE] [--down | --right] [--on HOST] [--cwd DIR] [-e NAME=VALUE]... [-- COMMAND]
```

Splits a pane, or this one: the new pane goes to the right, or below with
`--down`. Without `--cwd` it starts in the folder that the other pane is in.
`--on` runs it on another machine. Beside a pane that runs on another machine,
the new one runs there too.

```sh
P=$(cx split --down -- npm run dev)
```

If the server that keeps the session refuses the place, the shell that was
opened with `--on` is ended again.

## Drive

### cx run

```
cx run PANE COMMAND [--timeout SECONDS]
cx run PANE [--timeout SECONDS] -- COMMAND
```

Types a command at the prompt of a pane, waits until it has ended, prints its
output and ends with its status. Colours are left out, and of more than 4 MB of
output only the end is kept. Standard output and standard error of the command
come together, as they do on the screen.

With `--json` it prints `text` and `exitCode`, and still ends with that status.

A pane where something runs is refused:

```
cx: the pane is busy: npm run dev
```

With `--timeout`, `cx` gives up after that time with status 124. The command
isn't stopped; do that with `cx key PANE ctrl-c`. Without it, `cx run` waits for
as long as it takes. Status 125 means that the command has ended but that the
shell [can't say how](cx.md#shells-that-can-t-report).

```sh
if cx run $P 'npm test' --timeout 600; then echo passed; fi
```

### cx send

```
cx send PANE TEXT [--enter]
cx send PANE [--enter] -- TEXT
```

Types text into a pane, whatever runs there. `--enter` presses return after it.
`TEXT` has to be one argument, so quote it; after `--` several are joined.
Prints nothing, and doesn't wait for an effect.

```sh
cx send $P 'npm run dev' --enter
```

### cx key

```
cx key PANE KEY...
```

Presses keys, in order. Prints nothing. The names are `enter`, `tab`,
`shift-tab`, `esc`, `space`, `backspace`, `delete`, `up`, `down`, `left`,
`right`, `home`, `end`, `pageup`, `pagedown`, and `ctrl-a` to `ctrl-z`. For
letters use `cx send`. Another name is refused with 64, and nothing is pressed.

```sh
cx key $P ctrl-c
cx key $P up enter          # the last command again
```

### cx wait

```
cx wait PANE [--idle | --agent | --exit | --text TEXT] [--status] [--timeout SECONDS]
```

Waits for something in a pane.

| Option | Waits until |
| --- | --- |
| `--idle` | the prompt is back. This is what it does without an option |
| `--agent` | the agent in it stops working. Prints `ready`, `attention`, or `ended` when there is no agent any more |
| `--exit` | the shell has ended. Ends with the shell's status |
| `--text TEXT` | the text is on the screen or in the history, exactly as given. It may be there already |
| `--status` | with `--idle`: ends with the status of the last command instead of 0 |
| `--timeout SECONDS` | the time is up, with status 124. Without it, it waits without end |

If several are given, `--text` goes before `--agent`, and that before `--exit`.
With `--json` it prints `exitCode` for `--idle` and `--exit`, and the agent's
state in `text` for `--agent`.

When the shell ends while you wait for something else, it says `the pane ended`
with status 1. `--exit` can be asked for afterwards too, with the full ID: the
server remembers how the last 200 panes ended. For an ID that nobody knows it
ends with 2.

```sh
P=$(cx new nightly -- './backup.sh')
cx wait $P --status || echo "the backup failed"
```

### cx report

```
cx report working | attention | ready | end [PANE] [--tool NAME]
```

Shows a state on a pane, this one unless another is named, as an
[agent](agent-status.md) does. `end` takes it away. `--tool` says who reports;
letters, digits and `-` are kept of it, and without it the name is `generic`.
Prints nothing. The state goes when a new command starts in the pane.

```sh
cx report working --tool deploy; ./deploy.sh; cx report ready --tool deploy
```

## Script

### cx do

```
cx do FILE.lua [ARGUMENT]...
cx do -e CODE [ARGUMENT]...
cx do --action NAME
```

Runs a Lua script, a line of Lua, or an action, of your `init.lua` or [of the
app](actions.md). Everything after the file belongs to the script, options too. It ends with the number that
the script returns, or 0; 1 after an error, and 2 if the file can't be read. See
[Lua scripts](lua.md) and [Actions and keys](init.md).

```sh
cx do -e 'for _, p in ipairs(cx.panes()) do print(p.id, p.cwd) end'
```

### cx config check

```
cx config check
```

Reads `init.lua` without running an action and says what is wrong in it, a line
each, on standard error. Ends with 1 if there is something. `--json` changes
nothing. See [Actions and keys](init.md#check-the-file).

### cx plugin

```
cx plugin list
cx plugin run NAME | FILE.lua [ARGUMENT]...
cx plugin new NAME
cx plugin look ADDRESS | NAME [--ref TAG] [--path FOLDER]
cx plugin install ADDRESS [--ref TAG] [--path FOLDER] [--allow NEEDS] [--commit HASH]
cx plugin update [NAME]... [--allow NEEDS] [--commit HASH]
cx plugin remove NAME
cx plugin show [NAME]
```

`list` prints the name and the file of each plugin, with `included` for those
that came with Conterm X; with `--json` it has `name`, `path` and `included`.
`run` runs one in this terminal and ends with its status, or 2 if there is no
such plugin. It can't be combined with `-S`: run it in a pane on that machine.
See [Plugins](plugins.md).

`install` fetches a plugin with git and asks before it may do more than draw.
`ADDRESS` is `https://…`, `ssh://…`, `git@host:path` or a folder. `--ref` names a
branch or tag, `--path` the folder of the plugin in the repository. `--allow`
answers beforehand, with any of `look`, `read`, `web` and `run`, separated by
commas; what it doesn't cover ends the command with status 1. `update` fetches
what is new for all plugins or those named, and `show` prints where each is from,
its commit and what it may do. `look` fetches a plugin, or the newest of an
installed one, and prints what it is, its commit and what it asks for; nothing is
installed. With `--commit` an install or update goes ahead only if that is still
the commit it gets. `new` makes the folder of a plugin of your own.
All but `run` take `--json`. See [Find and install plugins](find-plugins.md).

## Files and editor

### cx files

```
cx files [FOLDER | FILE] [--new] [--down] [--beside PANE | -s SESSION] [--on HOST]
cx files METHOD [VALUE]...
```

Shows a folder in the files block of the tab, or in a new one beside the pane; a
file is selected in its folder. The methods are `list`, `selected`, `select`, `go`,
`make`, `rename`, `take`, `trash`, `undo`, `edit`, `terminal` and `hidden`; [Files,
ports and links](files.md#from-the-command-line) shows them. It is short for
[`cx TYPE`](#cx-type).

```sh
cx files src
cx files selected
```

### cx review

```
cx review [FOLDER] [since=COMMIT] [agent=PANE] [--new] [--down] [--beside PANE | -s SESSION] [--on HOST]
cx review METHOD [VALUE]...
```

Shows what was changed in a git repository in the review block of the tab, or in
a new one beside the pane: everything since the agent that runs there began, or
since `COMMIT`. The methods are `list`, `changes`, `comment`, `comments`, `send`, `copy`,
`change`, `remove`, `clear`, `select`, `seen`, `reviewed`, `commits`, `history`,
`commit`, `back`, `edit` and `go`. See [Review what an agent changed](agent-status.md#review-what-an-agent-changed).

```sh
cx review since=main
cx review comment src/main.go 40 'Close the file too'
cx review send
```

### cx todo

```
cx todo [FOLDER] [agent=PANE] [--new] [--down] [--beside PANE | -s SESSION] [--on HOST]
cx todo METHOD [VALUE]... [--cwd FOLDER] [--on HOST]
```

Shows the [list of what there is to do](todo.md) in a folder. A method works on the
list of the folder it is typed in, or of `--cwd`, whether it is shown anywhere or
not.

| Method | |
| --- | --- |
| `add TEXT...` | puts something on the list and prints its number. `files=PATH` adds a file |
| `list` | what is left. With `all` also what is done |
| `next` | takes the next one and prints it, with what to run when it is done |
| `done N [TEXT...]` | says that one is done, and what was done |
| `ask N TEXT...` | asks what has to be known first |
| `answer N TEXT...` | answers that. The one is the next then |
| `change N TEXT...` | puts it in other words |
| `first N...`, `tick N...`, `again N...`, `remove N...` | puts some before the others, marks them as done, puts them back among those to do, or takes them off |
| `undo`, `clear` | puts back what was taken off last; takes off all that is done |

With the list open, `cx block call ID send id=N` gives one to the agent, and
`cx block call ID work` begins to give it one after the other.

### cx browser

```
cx browser [ADDRESS] [--new] [--down] [--beside PANE | -s SESSION] [--on HOST]
cx browser METHOD [VALUE]...
```

Shows [a page or a document](browser.md): an address, a port of the machine, or a file.
A method works on the page that is shown in the tab, or on the only one there is.

| Method | |
| --- | --- |
| `read`, `log`, `picture` | what the page says, what it wrote to its console, and how it looks |
| `check`, `notes` | what is wrong with it, and what the user has said about its parts |
| `click`, `fill`, `press`, `hover`, `drag`, `scroll`, `answer`, `act` | use it, and print what changed |
| `wait` | waits until it says something or has gone somewhere |
| `go`, `back`, `forward`, `reload`, `screen`, `size`, `run` | another page, another screen, JavaScript |

[Let an agent use it](browser.md#let-an-agent-use-it) has what each takes. `cx preview`,
the name of the block that was here before, opens the same.

### cx checks

```
cx checks [FOLDER] [agent=PANE] [--new] [--down] [--beside PANE | -s SESSION] [--on HOST]
cx checks METHOD [VALUE]... [--cwd FOLDER] [--on HOST]
```

Shows the [commands that say whether it works](checks.md) in a folder. A method works
on those of the folder it is typed in, or of `--cwd`, whether they are shown anywhere
or not.

| Method | |
| --- | --- |
| `run [N...]` | runs all of them, or these, waits, and prints what fails. Its status is 1 if one does. If Checks is open for the folder, they run there. `--timeout S` waits no longer than that |
| `list` | how each went the last time, with what fails |
| `add COMMAND` | adds one and prints its number. With `run=true` it runs too |
| `change N COMMAND`, `remove N...`, `undo` | changes one, takes some away, puts back what was taken away last |
| `output N` | the end of what one printed |
| `stop` | stops what runs |
| `auto on=false` | doesn't run them when an agent is done; `auto` alone does again |

### cx edit

```
cx edit [FILE[:LINE]]... [--wait] [--new] [--down] [--beside PANE | -s SESSION] [--on HOST]
```

Opens files in the Neovim of the tab, or in a new one beside the pane. The first
is in front, at the line. With `--wait` it always opens a new one, takes the
keyboard there, and exits with Neovim's status when that has ended. Where no pane
can be opened, over ssh for example, it runs Neovim in the terminal it was typed
in. `+LINE` before a file works too.

```sh
cx edit main.go:40
EDITOR='cx edit --wait' git commit
```

### cx nvim

```
cx nvim METHOD [VALUE]...
```

Uses the Neovim of the tab, or the only one there is: `open`, `files`, `selected`, `lines`, `replace`, `command`,
`save` and `quit`. See [Neovim](neovim.md#from-a-script).

## Blocks

What blocks are and how to write one is under [Blocks](blocks.md).

### cx TYPE

```
cx TYPE [VALUE]... [--new] [--down] [--beside PANE | -s SESSION] [--on HOST]
cx TYPE METHOD [VALUE]...
cx TYPE close
```

The name of a type of block is a command, also of your own types. A command of
`cx` with the same name goes first.

With a method, it is called on the block of that type in the tab, or else on the
only one there is. If there are several and none is in the tab, they are listed
and the status is 3. Everything else opens a block beside the pane, or gives the
values to the one in the tab, if the type can take [others](blocks.md#as-a-command).

Values stand in the order in which the contract has them, or by name as
`NAME=VALUE`. A flag is written by its name alone, or as `on` and `off`. Paths are
seen from the folder of your shell. What follows `--` is a value, with a dash or a
`=` in it too. With `--on HOST` a method is called on the block that is open there.
The keyboard goes to the block when you type
the command yourself; for a script or an agent it stays where it is, and the
block's ID is printed.

```sh
cx browser 5173
cx log server.log mark=ERROR --down
cx agents
```

### cx block types

```
cx block types
```

The types that can be opened, with the file of each, or `built in`. With
`--json`: `type` and `path`.

### cx block list

```
cx block list
```

All blocks that are there, terminals too: ID, type, and its name, title or
state. One that can't be used says `not working:` and why. With `--json`: `id`,
`type`, `created`, `session`, `state` and `problem`.

### cx block inspect

```
cx block inspect TYPE | BLOCK
```

Prints what a type takes, its state, methods and events; for a block also its
state now. With `--json` it is the contract as an object. `TYPE` can be the path
of a file. To look at a type means to run its file, so read it first.

```sh
cx block inspect terminal
```

### cx block open

```
cx block open TYPE [NAME=VALUE]... [--cwd DIR] [--beside PANE [--down] | -s SESSION] [--on HOST]
```

Opens a block and prints its ID; with `--json` in `block`. The values are those
that the type takes; one argument that begins with `{` is read as JSON instead.
With `--beside` it is shown beside a pane, or below it with `--down`; with `-s`
in a new tab. Only a type that has a view or runs a program can be shown.

`--on` opens it on another machine, a terminal like any other type. With
`--beside` or `-s` it is shown in a session kept here; without them it is that
machine's own, as with `-S`.

```sh
cx block open files --beside "$CX_PANE"
cx block open terminal name=logs command='tail -f build.log'
```

### cx block call

```
cx block call BLOCK METHOD [NAME=VALUE]... [--timeout SECONDS]
```

`BLOCK` is an ID, or a type for the nearest of it, as in [`cx TYPE`](#cx-type).

Calls a method and prints what it gives: one value by itself, several a line
each as `name: value`, and with `--json` an object. Values are read as the
method declares them; text needs no quotes of its own, and a list or an object
is written as JSON. Without `--timeout` it waits until there is an answer. A
wrong name is answered with the right ones:

```
cx: send has no txt; it has text, enter
```

```sh
cx block call $P read lines=1
cx block call $P keys 'keys=["up","enter"]'
```

### cx block close

```
cx block close BLOCK
```

Ends a block for good. Prints nothing.

### cx block check

```
cx block check TYPE | FILE.lua [NAME=VALUE]...
```

Tries a block out and says where it doesn't keep to its contract. It is opened
with the values given on a server of its own, away from your sessions, asked for
its state, its view and all else that only looks, brought back as after a
restart of the machine, and closed. Methods that do something are named and not
called. Ends with 1 if something is wrong; with `--json` it is a list with
`check`, `ok` and `text`. Not with `-S`.

```
$ cx block check counter
ok    contract  version 1
ok    open
ok    state
ok    restart
ok    again: state
ok    close

Not called, since they do something or need arguments: add
```

The block itself is not kept from anything: what its file does when it is
opened, it does here too.

### cx block new

```
cx block new NAME
```

Writes a file that works to `~/.config/conterm-x/blocks/NAME.lua`, to be changed
into a type of your own, and prints its path. A name has `a`-`z`, `0`-`9`, `-`
and `_`, and begins with a letter. A file that is there is left alone, with
status 1.

## Manage

### cx open

```
cx open SESSION
cx open [--on phone | mac] PAGE | FILE
cx open LINK
```

Shows a session in the app, which is started on a Mac if it isn't running. With
`-S`, it shows a session of the other machine in the app here.

An address with `http://` or `https://`, a path that begins with `/`, `./` or
`~/`, or the name of a file with a dot in it is opened where you are looking: in
the app that shows this machine, or offered on the phone you typed on last. It
then says `offered on the user's phone`. A phone takes one file, not a folder.
`--on` names the device instead. For a phone that isn't connected, for instance
because it is locked, the page or file waits for up to a day, while the server
runs, and is offered once Conterm X is open there. The command says so and ends
with 0.
Without an app a Mac opens it itself; on Linux it ends with 1 and
`no app is showing this machine`.

A link made by `cx link` shows its session. If that isn't here, the status is 3.

Prints nothing else.

### cx focus

```
cx focus PANE
```

Brings a pane to the front in the app, with its window and tab. Starts the app
as `open` does. Prints nothing.

### cx attach

```
cx attach PANE [--existing] [--retry] [--cwd DIR]
```

Shows a pane in this terminal, with its screen and history as they are. What you
type goes to it, ctrl-c too, so there is no key to leave: close the terminal,
and the shell goes on. Several terminals can show one pane. When the shell ends,
`cx attach` ends with its status.

| Option | |
| --- | --- |
| `--existing` | only a pane that is running; without it, a full ID that isn't there gets a new shell |
| `--retry` | with `-S`: if the machine can't be reached, wait and try again. Return tries at once |
| `--cwd DIR` | where such a new shell starts |

With `-S`, it connects again by itself when the network was gone, until you
press ctrl-c; the status is then 253, as when the machine can't be reached in
the first place. It needs a terminal, so it can't be used in a pipe. A block
that isn't a terminal is drawn as text.

```sh
cx -S myhost attach $P --existing
```

### cx link

```
cx link [PANE | SESSION]
```

Prints a link to a pane or a session, or to this pane, that opens it on your
other devices. With `--json` in `link`. It holds no secret; see [Other
machines](machines.md).

```
conterm-x://session/B81D07E4-2C3F-4A90-8E16-5F9A3D60C7B2?on=studio
```

### cx rename

```
cx rename SESSION NAME
```

Names a session. `NAME` can be several words; `''` takes the name away. Prints
nothing.

### cx timeline

```
cx timeline [SESSION] [--lines N]
```

What happened in a session, the oldest first: changes to its layout, commands
that finished with their status and how long they took, agents that were done or
waited, and programs that ended. Without a session, the one this pane is in. `N`
is 50 unless you say otherwise.

```sh
$ cx timeline build --lines 3
    7  Dec 27 14:02  1B4E28BA  $ swift build  (done, 48.0s)
    8  Dec 27 14:05  resized 1B4E28BA
    9  Dec 27 14:06  closed 6FA459EA
```

The number in front is that of the layout from then on. `--json` prints a list
of objects with `at`, `number`, `pane` and either `change` or `event` with
`text`, `status` and `seconds`. Commands are listed for shells that report them,
which zsh, fish and bash 4 or later do, but not one typed after a space.

### cx undo

```
cx undo [SESSION]
cx redo [SESSION]
```

Takes back the last change to a session's layout, whoever made it: a pane moved
or closed, a divider, a name. What a window did at once is one change. `redo`
makes it again, until something new is done. Prints what was done.

A closed pane starts again in its place, with its folder, its history and its
agent's conversation; the program that ran in it was ended. That is possible for
a day after it was closed, for the last 100 of them. Undoing the opening of a
pane closes it, but not while a program runs in it.

### cx branch

```
cx branch [SESSION] [--at N|TIME]
```

Starts another session that begins as this one is, or with `--at` as it was: at
a number from `cx timeline`, or some time ago, such as `10m`, `2h` or `1d`. Its
panes are new and have what was last in the old ones, not what was in them at
that time. A conversation with Claude Code goes on in a copy of its own. Prints
the ID of the new session.

```sh
cx show $(cx branch build --at 1h)
```

### cx share

```
cx share SESSION --with LOGIN [--type] [--for TIME]
cx share --stop [SESSION] [--with LOGIN] [--all]
cx share
```

Lets somebody in your tailnet watch a session, and with `--type` type in it.
`TIME` is `45m`, `2h` or `3d`. Without arguments it lists what is shared. Only at
the machine itself, so not with `-S`. See [Share a session](share.md).

### cx clone

```
cx clone SESSION --to HOST
cx -S HOST clone SESSION
```

Puts a copy of a session on another machine, or fetches one from it, and prints
the ID of the copy. See [Take a session along](machines.md#take-a-session-along).

### cx mirror

```
cx mirror SESSION --to HOST
cx mirror --stop SESSION [--to HOST]
cx mirror
cx mirror --open COPY
cx mirror --remove COPY
```

Keeps a copy of a session up to date on another machine, until `--stop`. Without
arguments it lists the sessions that are kept elsewhere, with how recent each copy
is or why it isn't, and those that other machines keep here. `--open` makes such
a copy, by its name or ID, a session of this machine and prints its ID;
`--remove` deletes it. See
[Keep a copy on another machine](machines.md#keep-a-copy-on-another-machine).

### cx label

```
cx label PANE [NAME]
```

Names a pane, to use instead of its ID. Without `NAME` it has none any more. A
name that another pane has is refused with 1. Prints nothing.

```sh
cx label $P web
cx read web
```

### cx zoom

```
cx zoom PANE [--off]
```

Lets a pane fill its tab, or gives the others their places back. This is up to
the window, so it needs an app that shows this machine. Prints nothing.

### cx resize

```
cx resize PANE left | right | up | down [PERCENT]
```

Makes a pane larger in that direction by moving the divider there; where the
pane is at the edge of the tab, the divider on its other side moves that way.
`PERCENT` is of the split, more than 0 and less than 100, and 10 unless given.
No part gets smaller than a tenth. Ends with 1 if
`there is no divider to move that way`. Prints nothing.

### cx swap

```
cx swap PANE PANE
```

Lets two panes of one tab trade places. Prints nothing.

### cx move

```
cx move PANE [PANE [--down]]
```

Puts the first pane to the right of the second, or below it, in whichever tab of
the session that is. With one pane, it gets a tab of its own; if it has one
already, the status is 1. Prints nothing.

### cx kill

```
cx kill PANE
```

Ends a pane's shell and what runs in it. The shell is told to hang up, and is
ended by force if it is still there after three seconds. Prints nothing. For a
pane that runs on another machine it is ended there, and its place here is taken
away.

### cx end

```
cx end SESSION
```

Ends a session and all its shells, those on other machines too. If one of these
can't be reached, the status is 1 and it is named after
`ended here, but still running:`. Prints nothing.

## Machines

### cx cp

```
cx cp [-r] [--wait] [--keep] FROM... TO
```

Copies files. Each side is a path here, or `HOST:PATH` on another machine, also
from one machine to another. With `-S HOST`, `:PATH` is on that one. A path
there is counted from the home folder unless it is a full one.

| Option | |
| --- | --- |
| `-r` | copy folders too. Without it a folder is refused |
| `--wait` | when the connection is lost, wait to be resumed instead of failing |
| `--keep` | never replace a file that is there: the copy gets a number in its name. Not with `-r` |

If `TO` ends with `/`, or there are several files, it is a folder and is made if
needed. Prints the full path of each copy; with `--json` a list of them. A file
takes its place only once it is whole. It replaces one of the same name without
asking, unless `--keep` is given. A path here with a colon in it needs `./` in front.

Standard error, if it is a terminal, shows how far a longer copy is. If the
connection is lost, the status is 1 and `cx transfers resume` goes on with what
has arrived. ⌃C stops it and removes that.

```sh
cx cp report.pdf ts://studio:Desktop/
cx cp -r myhost:logs .
```

### cx transfers

```
cx transfers
cx transfers pause | resume | stop | remove [ID]
cx transfers clear
```

Files on their way between this machine and another, and the last ones that are
over: one a line, with ID, state, how far it is, name and the other machine.
`--json` has all there is to know. Copies that take less than about a second are
not listed.

`pause` holds one and `resume` goes on with it, also after the connection was
lost, or begins one anew that failed or was stopped. `stop` gives it up and
removes what has arrived. `remove` takes one that is over off the list, and
`clear` all of them. The ID can be left out if only one can be meant; if none or
several can, the status is 2 or 3. With `-S HOST` it is the list of that machine.
See [Transfers](files.md#transfers).

### cx forward

```
cx -S HOST forward [NAME:]PORT [--to PORT] [--open]
cx -S HOST forward PORT --share [--to [NAME:]PORT]
```

Makes a port of the other machine usable here, until you stop it with ctrl-c.
`NAME` is a machine as that one sees it, itself unless given. It listens on this
machine only.

| Option | |
| --- | --- |
| `--to PORT` | the port here. Without it the same number is used, or any free one if that is taken |
| `--open` | open `http://localhost:PORT` in the browser |
| `--share` | the other way round: `PORT` on that machine leads to the same port here, or to the one given with `--to` |

```
$ cx -S ts://studio forward 3000
http://localhost:3000 is localhost:3000 on studio
```

### cx tailscale

```
cx tailscale [status]
cx tailscale on [--allow WHO]...
cx tailscale off
cx tailscale inside-vpn [on | off]
cx tailscale qr
cx tailscale login [--no-open]
cx tailscale logout
```

| | |
| --- | --- |
| `status` | how this machine is on your tailnet, and your other computers, each `ready`, `offline`, or `online` without a server that lets you in. With `--json` only the others: `host`, `os`, `via` and `state`, which is `ready`, `closed` or `offline`, and then `lastSeen` if it is known |
| `on` | lets your own machines in over Tailscale. `--allow` lets someone else in too, and can be given more than once; `'*'` is everyone on the tailnet. Each `on` replaces who was allowed before |
| `off` | nothing listens any more |
| `inside-vpn` | `on` keeps the Tailscale built in from [going around a VPN](tailscale.md#with-a-vpn); `off`, as it is at first, lets it. Without either it says which. With `--json` the same as `login` |
| `qr` | a code that adds this machine to a phone; with `--json` its `link` |
| `login` | signs in to the Tailscale built in, and waits until you have. `--no-open` only prints the page's address. ctrl-c gives up, with status 130 |
| `logout` | leaves the network |

See [Tailscale](tailscale.md).

### cx pair

```
cx pair [--host ADDRESS]...
```

Shows a code that lets a phone in without Tailscale, and asks whether the number
on the phone is the one here. The code works once, for five minutes. `--host`
gives the address the phone is to use, instead of those of this machine. It asks
a question, so it needs a terminal. Ends with 1 if nothing was paired. See
[iPhone and iPad](phone.md).

### cx devices

```
cx devices [remove NAME]
```

The paired devices: name, when last seen, ID. With `--json`: `id`, `name`,
`added` and `seen`. `remove` cuts one off at once.

### cx server

```
cx server [status]
cx server start
cx server stop [--force]
cx server logs [--lines N]
cx server install
cx server uninstall
```

| | |
| --- | --- |
| `status` | what the server holds, who may connect, and which program it is. With `--json` as an object. Ends with 3 and `not running` when there is none |
| `start` | starts it if it isn't running |
| `stop` | stops it, but not while shells run. With `--force` it ends them; they come back as new shells in their folders. It returns once the server has ended |
| `logs` | the end of its log, 50 lines unless `--lines` says otherwise. The log is cut to its last megabyte whenever it is larger than four. Not with `-S` |
| `install`, `uninstall` | start it at login, or no longer. Not with `-S` |

```
$ cx server
running    pid 6717, for 2 d 4 h 10 min
holds      3 shells in 2 sessions, 2 connected
at login   no; cx server install
tailscale  off; cx tailscale on
program    /Applications/ContermX.app/Contents/Helpers/cxd
version    0.32.0
```

See [The server](server.md).

### cx clients

```
cx clients
```

Who is connected: `app` or `cx`, who it is or `this machine`, and the pane it
shows or `-`. With `--json`: `app`, `who`, `pane` and `since`.

### cx install

```
cx -S HOST install [ARCHIVE]
```

Puts Conterm X on a Linux machine over ssh, or a newer version. Shells that run
there go on. `ARCHIVE` is used instead of the build that came with the app. See
[Linux hosts](linux.md).

### cx api

```
cx api JSON
```

Sends a request to the server as it is and prints the answer. It ends with 1
when the answer is a refusal, with `"ok" : false`, and with 64 when the JSON is
no request. See [Server requests](api.md).

```sh
cx api '{"v":1,"op":"list"}'
```

### cx mcp

```
cx mcp [--read-only]
```

Offers these commands as tools to an app that speaks the Model Context Protocol.
The app starts it. See [MCP](mcp.md).

### cx skill

```
cx skill [--brief [--subagent] | --check]
cx skill --install | --remove
```

Prints the guide for AI agents, or its short form with the machines and phones
there are now. `--subagent` prints an even shorter one as JSON, for the hook of
Claude Code that wants it so. `--install` adds the guide to Claude Code and Codex
and prints each file it wrote; `--remove` takes it away. See [AI
agents](agents.md).

`--check` is for the hook that `--install` adds to Claude Code: it reads the call of
a skill and answers only to refuse one that drives another terminal.

### cx doctor

```
cx doctor [FILE]
```

Prints what is installed here and what answers, to put into a report: the
versions of the app, `cx` and the server, the system, whether the server answers
and what it can reach, the last lines of its log and the names of its crash
reports. With a file it is written there, unless there is one already. Not with
`-S`.

It has versions, numbers and words of Conterm X only. Names of people, machines,
sessions and panes, addresses, paths and what is on a screen are left out, and
in the lines of the log a `…` stands for them.

### cx help

```
cx help [COMMAND]
cx COMMAND --help
```

Prints the list of commands. So do `cx`, `cx -h` and `cx --help`. An unknown
command prints it on standard error and ends with 64.

With a command it prints only what the list says of that one, and with two words of
that alone, as in `cx help block open`. After the name of a script or a plugin,
`--help` is for the script or the plugin.

### cx --version

```
cx --version
```

Prints `cx` and the version, as `cx 0.32.0`, and with `--json` an object with
`version`. `cxd --version` does the same for the server's program. The server that
runs can be of another version until it has been replaced: `cx server` says which.
