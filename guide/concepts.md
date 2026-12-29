# How it works

Four things are worth telling apart: the server that runs shells, the sessions
it keeps, the panes in them, and the apps that show them.

## The server

Every machine has a server of its own, `cxd`, which runs as you. It starts when
something first needs it and leaves when nothing is left to keep. The app on that
machine, `cx` in a terminal and your phone are all its clients. They ask it for
the same things in the same way, so none can do what another can't.

Each shell is held by a small process of its own, `cx-hold`. The server can crash
or be replaced by an update and the shell doesn't notice. [The server](server.md)
has the details.

```
Mac app ──────┐             ┌── cx-hold ── zsh
cx ───────────┼──── cxd ────┼── cx-hold ── zsh ── claude
iPhone app ───┘             └── files (a block)
```

## Sessions

A session is a named set of tabs and splits. A window shows one session, and a
session needs no window: it can be started with `cx new`, or left behind by a
window that was closed.

A session is **open** while a window shows it, and **detached** otherwise. Open
ones come back with the app. Detached ones wait until you open or end them.

The server keeps the arrangement as well as the shells. When `cx split` or a
phone changes it while no window is there, the next window has the change.

## Panes and blocks

A pane is one part of a tab. What is in it is a block. A terminal is one type of
block, a list of files and [Neovim](neovim.md) are others, and you can
[write your own](blocks.md). Every block has an ID, a state, and methods that
anyone with access can call. One that runs a program can also be attached to and typed into, whatever its type. Another
can show text, images, web pages and fields instead:

```sh
cx block inspect terminal     # what a terminal can do
cx block list                 # all that are open here
```

An ID is a UUID that stays the same for as long as the pane exists, over
restarts too. The first four characters or more will do wherever one is asked
for.

## Machines

A machine is a computer that runs a server. You reach another one by its name in
front of any command, or with `⌘K` **Machines** in the app:

```sh
cx -S ts://studio ls          # over Tailscale
cx -S myhost ls               # over SSH
```

Its server does the work there. Your app or your `cx` talks to it, as you. A
server goes to another by itself only to [keep a copy](machines.md#keep-a-copy-on-another-machine)
of a session up to date, once you have asked for that.

A session is kept on one machine. Its panes can run on
[several](machines.md#several-machines-in-one-session).

## What belongs to what

| | Is kept by | Ends when |
| --- | --- | --- |
| A window | The app | You close it |
| A session | The server of one machine | Its last pane ends, or you end it |
| A pane | The server of the machine it runs on | Its shell exits, or you close it |
| Settings and themes | The app | |
| Your scripts, plugins and blocks | Files in `~/.config/conterm-x` | |

## The words in commands

| Word | Means |
| --- | --- |
| attach | To show a pane in a terminal. Several can show one at once |
| detach | To stop showing it. It goes on running |
| kill | To end a pane |
| end | To end a session with all its panes |
| host | Another machine, as `ts://name` or a name your own `ssh` knows |
