# The command line

`cx` does from a shell or a script what you can do in the app: open panes, type
into them, read them, wait for them. It talks to the server, `cxd`, that keeps
your shells, so most of it works with the app closed too.

```sh
P=$(cx split --down)                 # a pane below this one; prints its ID
cx run $P 'npm test'                 # run, print the output, return its status
cx send $P 'npm run dev' --enter     # start something that keeps running
cx wait $P --text 'ready in' --timeout 60
cx read $P --lines 20
```

This page says how `cx` works in general. [Commands](commands.md) has every
command with its options, [Shell recipes](recipes.md) has complete scripts, and
[Lua scripts](lua.md) is for when a shell script gets long.

## Getting cx

In a Conterm X pane there is nothing to do: the folder with `cx` is added to the
end of the shell's `PATH`. Another program named `cx` that comes earlier in the
`PATH` is found first; `command -v cx` says which one you get.

In another terminal, or for a script that something else starts, add the folder
yourself. On a Mac it is inside the app:

For zsh, in `~/.zprofile`:

```sh
path+=(/Applications/ContermX.app/Contents/Helpers)
```

For bash, in `~/.bash_profile`:

```sh
export PATH="$PATH:/Applications/ContermX.app/Contents/Helpers"
```

For fish, once at the prompt:

```sh
fish_add_path --append /Applications/ContermX.app/Contents/Helpers
```

Or link it into a folder that is on the `PATH` already:

```sh
ln -s /Applications/ContermX.app/Contents/Helpers/cx ~/.local/bin/cx
```

A link works, a copy doesn't: `cx` looks for `cxd` beside its own file. On a
Linux machine where you installed it with `cx -S HOST install`, the folder is
`~/.local/share/conterm-x/Helpers`.

`cx help` prints the short list of commands, and `cx help COMMAND` what it says of
one. When the server isn't running,
commands that open something start it, and commands that only look answer that
there is nothing.

## Panes, sessions and blocks

A **pane** is one shell and its screen. A **session** is a set of tabs and
splits that belong together. A **block** is anything the server keeps; a pane is
the type of block called `terminal`. [How it works](concepts.md) says more.

Every one of them has an ID, such as `3F2A9C10-6B1E-4D27-9A55-0C7E81D4B2F6`.
Wherever a command wants one you can give:

- **The full ID.** It never means anything else, so use it in scripts. `cx new`,
  `cx tab` and `cx split` print it.
- **The start of the ID**, at least four characters, in either case. If it fits
  more than one, `cx` refuses with status 3.
- **A name.** For a session, the one given with `cx new NAME` or `cx rename`;
  for a pane, the one given with `cx label`. Names are matched exactly.

Two panes can't have the same name. Two sessions can, and a name that fits both
is refused with status 3:

```
cx: 2 sessions are named build
```

### The current pane

In a pane, the variable `CX_PANE` holds its ID. `read`, `split`, `link` and
`report` use it when you name no pane, and `tab` uses the session that pane is
in. Outside of a pane they say so and end with status 64:

```
cx: not inside a pane; name one
```

## Commands and their arguments

A command for a new pane comes after `--`. One argument is taken as a command
line, several as the words of one:

```sh
cx new build -- 'make && make install'
cx new build -- make install
```

An option that a command doesn't have is refused with 64. The same `--` tells
`cx` where its own options end. Use it when a text begins with two dashes, or
contains `--json`:

```sh
cx send $P -- '--verbose'
cx run $P -- ls --color
```

`cx run` and `cx send` also take the text as ordinary arguments. Quote it, so
that your own shell leaves it alone: `cx run $P 'echo $HOME'` is expanded in the
pane, `cx run $P "echo $HOME"` before it gets there.

## JSON

With `--json`, a command that answers something prints it as JSON, with the keys
sorted and dates in ISO 8601:

```sh
cx split --json
```

```json
{
  "pane" : "3F2A9C10-6B1E-4D27-9A55-0C7E81D4B2F6",
  "session" : "B81D07E4-2C3F-4A90-8E16-5F9A3D60C7B2"
}
```

It can stand anywhere after the command's name and before `--`. A field that has
no value is left out rather than being `null`. Commands with nothing to tell but
that it is done print `{"ok": true, "v": 1}`. `events`, `layout` and `api` always
print JSON. `attach`, `forward`, `pair`, `mcp` and `help` have none, and refuse
`--json`. An error is text on standard error with `--json`
too, so check the exit status before you read the output.

## Exit status

| Status | Meaning |
| --- | --- |
| 0 | Done |
| 1 | Refused, or it failed. The reason is on standard error |
| 2 | There is no such pane, session, block, file or folder |
| 3 | A name or the start of an ID fits more than one. Also: `cx server` when none is running, and `cx open` with a link to another machine |
| 64 | The command was written wrong: an unknown command or option, or something is missing |
| 124 | The time was up, with `--timeout`; or the server didn't answer in time |
| 125 | `cx run`: the command has ended, but the shell can't say how |
| 130 | Ended with ctrl-c while waiting in `cx pair` or `cx tailscale login` |
| 253 | `cx -S HOST attach`: the machine can't be reached |

Four commands end with a status that isn't their own. `cx run` ends with that of
the command it ran, `cx wait --status` with that of the last command in the
pane, `cx wait --exit` and `cx attach` with that of the shell. So a status of 1
from `cx run` may be the command's or `cx`'s; an error of `cx` itself is a line
on standard error that begins with `cx:`.

## Other machines

`-S HOST` before the command does the whole command on another machine that has
Conterm X. `HOST` is what you would give `ssh`, or `ts://NAME` for a machine on
your tailnet:

```sh
cx -S myhost ls
P=$(cx -S ts://studio new build --cwd ~/app)
cx -S ts://studio run $P 'make'
```

`-S` has to come first, before the name of the command. The panes, sessions and
names are then those of that machine, `--cwd` needs a full path or one that
begins with `~`, and there is no current pane, so name one.

`--on HOST` is something else. It belongs to `split`, `tab` and `block open`,
and puts a pane that runs on the other machine into a session that is kept on
this one:

```sh
P=$(cx split --on ts://studio)
cx run $P 'uname -n'                 # no -S needed: cx knows where it runs
```

`cx` finds such a pane by its ID as long as you ask on the machine that keeps
the session. `cx ls` doesn't list it, since it runs elsewhere;
`cx sessions --json` has it, with its machine under `hosts`. A split beside such
a pane runs on the same machine as the pane, unless `--on` says otherwise.
[Other machines](machines.md) has the rest.

## What needs the app

| | |
| --- | --- |
| Needs only the server | everything not named below |
| Starts the app on a Mac if it isn't running | `open` with a session, `focus` |
| Needs an app that is showing this machine | `zoom`, and `cx.app` in Lua |
| Uses the app if there is one | `open` with a page or file: without an app, a Mac opens it itself |

`resize`, `swap`, `move`, `tab` and `split` change the session on the server. A
window that shows it follows at once; without one, the next window that opens
the session has the change. A new pane never takes the keyboard from where you
are typing; `cx focus` does.

On a Linux machine there is no app to start. `cx open` and `cx focus` there
reach the app on your Mac while it shows that machine.

## Shells that can't report

`cx run`, `cx ls` and `cx wait` know from the shell itself when a command begins
and ends and what its status is. Conterm X sets that up by itself in zsh, fish
and bash 4 or later. In others, such as `sh` or the bash 3.2 that comes with
macOS, `cx` can only see whether a program is running in front of the shell.
Then `cx run` prints no output and ends with 125:

```
cx: the command has ended, but this shell doesn't report output or status; zsh, fish and bash 4 or later do
```

The output is on the screen, so `cx read` still has it. `cx commands` and
`cx output` have nothing of such a pane.

## When it doesn't work

| You see | What to do |
| --- | --- |
| `command not found: cx` | Add its folder to the `PATH`, as above |
| `cx: no server is running` | Nothing is open. Any command that opens a pane starts the server |
| `cx: cxd did not start; see …/cxd.log` | Read that file; `cx server logs` prints its end |
| `cx: no such pane: …` | The pane has ended, or runs on another machine. Look with `cx ls`, or `cx -S HOST ls` |
| `cx: the pane is busy: npm run dev` | `cx run` needs a prompt. Wait with `cx wait`, stop it with `cx key PANE ctrl-c`, or use another pane |
| `cx: unknown option --color` | The option was meant for your command. Quote the command, or put `--` before it |
| `cx: Conterm X is not installed on myhost; to install it: cx -S myhost install` | See [Linux hosts](linux.md) |
| `cx: missing argument; see cx help` | Often an empty variable, such as `$P` after a `cx split` that failed |
