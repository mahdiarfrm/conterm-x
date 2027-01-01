# The server

`cxd` is the program that runs your shells. There is one on every machine that
has Conterm X, and it runs as you, not as root. The app, `cx` and your phone
only show what it holds, so closing any of them ends nothing.

You rarely have to think about it: it starts when something needs it and leaves
when there is nothing left to do.

## The programs

| Program | What it does |
| --- | --- |
| `cxd` | The server. It keeps sessions, panes and their history, and answers the app, `cx` and phones. One runs for each user |
| `cx-hold` | Holds one shell and its terminal. One runs for each pane, so that a shell outlives the server |
| `cx-tailnet` | Joins your [Tailscale](tailscale.md) network, and listens for [paired devices](phone.md). It runs only when one of these is used |
| `cx` | The [command line](cx.md) |

All four are in one folder: `Contents/Helpers` in the app,
`~/.local/share/conterm-x/Helpers` or `/usr/lib/conterm-x/Helpers` on Linux.

## See what it does

```sh
cx server
```

```
running    pid 4182, for 2 d 5 h 12 min
holds      9 shells in 4 sessions, 3 connected
at login   no; cx server install
tailscale  open to your own machines, as ts://mini
program    /Applications/ContermX.app/Contents/Helpers/cxd
```

| Line | Says |
| --- | --- |
| `running` | Its process, and since when. `not running` with status 3 if there is none |
| `holds` | Shells, sessions, and connections: apps, phones and `cx` itself |
| `at login` | Whether it starts at login. Over `-S` it says `ask there` |
| `tailscale` | Whether other machines can reach it, and who |
| `program` | Which file runs. After an update it adds that the new one takes over soon |

`cx server --json` gives the same for scripts.

### Who is connected

```sh
cx clients
```

```
app  this machine  -
cx   studio        12127B8C-8561-41E7-B536-7C6EA8621C95
```

Each line has the kind of program, where it is, and the pane it shows, or `-`.

## When it starts and leaves

The app and `cx` start the server when there is none. Over SSH, `cx` on the
other side does it.

It leaves after a minute in which it held no pane and nobody was connected. It
stays, though, when it has to be reachable:

- it is [open on Tailscale](tailscale.md#open-a-machine), or signed in there,
- a [device is paired](phone.md#pair-without-either), or a code is out,
- it is set to start at login.

You can also start and stop it yourself:

```sh
cx server start
cx server stop
```

```
cx: 9 shells would end; they come back as new shells in their folders. To stop it anyway: cx server stop --force
```

With `--force` every shell ends. The next server brings each pane back when it is
shown, the way it does after a
[restart of the machine](restore.md#when-the-machine-restarts).

## Start at login

```sh
cx server install      # start at login, and now
cx server uninstall    # no longer
```

In the app: Settings › Machines, **Start the server at login**. You need this to
reach a machine that nobody has opened Conterm X on since it started.

On a Mac this makes a launch agent, on Linux a user service of systemd. Both
start the server again if it crashes. `uninstall` removes the entry and leaves
the running server alone. On Linux, "at login" can also mean at startup; see [at
login and after logout](linux.md#at-login-and-after-logout).

## Updates

A new version of the app or package replaces the files on disk. The running
server notices within about half a minute, waits until nobody is typing, no
`cx run` or `cx wait` is going on and nothing is being copied, saves its state
and becomes the new version. Shells stay where they are, and what shows them
connects again. There is nothing to restart.

`cx server` shows whether that is still to come:

```
program    /Applications/ContermX.app/Contents/Helpers/cxd (an update takes over as soon as nobody is typing)
```

The message
`the server is older than this cx; it is replaced once its shells have ended`
means a server from before this was possible. End its shells, or stop it with
`--force`.

## When it crashes

`cx-hold` keeps the shell and the last 4 MB of its output. The next server finds
the holders, reads what it missed and goes on. Your programs notice nothing,
unless one writes more than 4 MB meanwhile: it then waits.

A server that starts at login is started again at once. Any other is started by
the app or the next `cx`.

If you end a `cx-hold` yourself, its shell ends.

[Restarts and crashes](restore.md) lists what comes back after what.

## One pane in several places

The app, a phone and `cx attach` can show the same pane at once. All see the
same screen, and all can type. A terminal has only one size, though:

- It is as wide as the narrowest of them.
- It is as high as the one used last. The others see the end of the screen.
- Typing and changing the size count as use; moving the mouse doesn't.

So a pane gets narrower while a phone shows it, and wide again when the phone
goes. A phone that puts the app in the background doesn't count. `cx clients`
tells who shows what.

A viewer on a slow connection doesn't hold up the others for long. If it falls
too far behind, it skips output and gets the present screen.

## Logs

```sh
cx server logs --lines 100
```

```
2026-05-04T09:12:31Z listening on /Users/sam/Library/Application Support/ContermX/cx.sock as pid 4182
2026-05-04T09:12:31Z open 12127B8C-8561-41E7-B536-7C6EA8621C95 pid 4185
```

| Line | Means |
| --- | --- |
| `listening on … as pid …` | It started |
| `open … pid …` | A pane was opened, with its shell |
| `took over … pid …` | It found a running shell of the server before it |
| `session … finished` | The last pane of a session ended |
| `replaced by a newer version, with … shells` | An update took over |
| `idle, leaving` | Nothing was left to do |
| `told to stop; saved … panes` | `cx server stop --force`, or the system shut down |
| `tailnet: refused, …` | Someone on your tailnet wasn't let in |
| `pairing: … was paired` | A device was added |

Without `--lines` you see the last 50. The file is `cxd.log` beside the socket.
It holds no output of your shells. Nothing shortens it; you may delete it while
the server isn't running. Where systemd starts the server on Linux, the lines
are in the journal instead:

```sh
journalctl --user -u conterm-x -n 100
```

## Limits

| What | Limit |
| --- | --- |
| Panes and blocks together | 512; more with `CX_MAX_PANES` |
| History of a pane while the server runs | 10 MB |
| [Commands](commands.md#cx-commands) of a pane | The last 200 |
| History that outlives a restart of the machine | The last 2 MB of each pane, saved every 30 seconds |
| Output kept while no server runs | 4 MB for each pane; then the program waits |
| Output that `cx run` returns | 4 MB; of more, the end |
| Size of a pane that nothing shows yet | 100 columns, 30 rows |
| Exit statuses that `cx wait` can still ask for | Those of the last 200 panes |
| Name of a tab group | 80 characters |
| Time for a [block](blocks.md) to get ready | 10 seconds |
| Time between hangup and kill when you close a pane | 3 seconds |
| Path of the socket | About 100 characters |

Past the limit of panes, a new one is refused:
`512 panes are open, which is the limit`.

## A second server

For tests you can run a server apart from your real one. `CX_SOCKET` gives it
another socket, and everything it stores goes beside that:

```sh
mkdir -p /tmp/try && export CX_SOCKET=/tmp/try/s
P=$(cx new test)
cx run $P 'echo hello'
cx server stop --force
rm -r /tmp/try
```

- Keep the path short. A long one fails with `socket path is too long`.
- Every command needs the same `CX_SOCKET`. In a pane of that server it is set.
- `CX_IDLE_EXIT=5` makes it leave after five idle seconds instead of 60.
- It can't start at login:
  `CX_SOCKET is set: only the usual server starts at login`.
- `init.lua` and plugins are still yours, unless you set `CX_INIT` too.

## When it doesn't work

| Message | What to do |
| --- | --- |
| `cxd did not start; see …/cxd.log` | Read the end of that file |
| `cannot start …` | The program is missing or can't be run. Install Conterm X again |
| `no server is running` | The command needs one. `cx server start`, then try again |
| `launchd did not take it` | macOS refused the launch agent `app.conterm-x.server`. `cx server start` starts it once, without that |
| `systemd did not take it` | The host has no user services. See [Linux hosts](linux.md#at-login-and-after-logout) |
| `cx: timed out` | It didn't answer in time. Try again; if it stays so, replace it as below |

To replace a server that hangs without ending any shell, end its process. The
next `cx` starts another, which takes the shells over:

```sh
kill PID          # the number that the log shows; kill -9 if it stays
cx ls
```
