# Other machines

You can work on another computer the way you work on this one: its shells in
your windows, its panes beside yours, its files a command away. The other
computer needs Conterm X too, because its own [server](server.md) runs the
shells there. They go on when you close the lid.

```sh
P=$(cx -S ts://studio new build)     # a session on the machine studio
cx -S ts://studio run $P 'make'      # run something in it, and see the output
cx -S ts://studio open build         # show it in a window here
```

## Choose a way

| | Tailscale | SSH | Pairing |
| --- | --- | --- | --- |
| For | Your own computers, phones and tablets, wherever they are | Any host you can log in to | A phone or tablet without the other two |
| Needs | A Tailscale account. The app isn't needed | A login on the host | One look at both screens |
| Written as | `ts://studio` | `myhost`, as `ssh` knows it | Only the phone uses it |
| Who gets in | Your own devices, and whom you name | Whoever can log in as you | Each device you said yes to |
| What listens | Port 4279, inside the Tailscale network only | Nothing of Conterm X's; the host's `sshd` | Port 4280 on every network, while a device is paired or a code is out |
| Turn it on | `cx tailscale on` | `cx -S myhost install` | `cx pair` |
| More | [Tailscale](tailscale.md) | [SSH](ssh.md), [Linux hosts](linux.md) | [iPhone and iPad](phone.md) |

You can use all three at once. Whichever you use, the one who gets in can do
there what you can do in a terminal; [Security and privacy](security.md) says
more.

## A session on another machine

In the app, press `⌘K`, choose **Machines** and pick one under **With Conterm X**.
For a host under **Over SSH**, `↩` runs `ssh` in a new tab and `⌥↩` goes to its
sessions. One that isn't listed can be typed. The window goes over
to what is going on there: the session you last left on that machine, else the
one that is open in a window there or has the most panes, and a new one only if
there is none. The machine and all
its sessions are then in the [list of sessions](sessions.md#find-and-open-one),
where you switch between them and those of this Mac.

A session shown on two Macs stays open on both. Closing its window on one, or
quitting the app there, changes nothing on the other.

In a terminal, put `-S` and the machine in front of a command:

```sh
cx -S myhost sessions                # what runs there
cx -S myhost attach $P               # show a pane in this terminal
cx -S myhost new web --cwd /srv/web -- npm start
```

- `-S` comes first, before the command. `cx ls -S myhost` doesn't work.
- `--cwd` takes a full path there, starting with `/` or `~`. A relative one is
  refused with `--cwd needs a full path on myhost`.
- With `-S`, name the pane. The one you are in belongs to this machine.
- Of your own environment only `LANG` and the `LC_` variables go along.
- A few commands work on the machine itself and refuse `-S`: `cx mcp`,
  `cx server logs`, `cx server install` and `cx server uninstall`. Run them
  there.

The app remembers each machine you have used, and connects to it in the
background to list its sessions. It can also [find your machines by
itself](tailscale.md#connect-them-automatically). While one can't be reached, the command palette
says so; right-click that line for **Try Again** and **Forget This Host**.

## Several machines in one session

One tab can hold panes of several machines. `--on` says where a new one runs:

```sh
P=$(cx split --on ts://studio)       # beside this pane, a shell on studio
cx run $P 'uname -n'                 # use it by its ID, like any other
cx block open files --beside $P      # the files of studio, beside it
cx tab -s work --on myhost           # a new tab of the session work
```

`cx tab`, `cx split` and `cx block open` take it. A pane beside one on another
machine also runs there, unless `--on` says otherwise. In the app, the command
palette has **Split Right on** for each machine that can be reached.

The session itself is kept on one machine. That machine only knows where its
panes are; it never connects to the others. Your `cx` or your app does, with
your own access. From this follows:

- Shells on other machines go on when the one that keeps the session is off.
- `cx kill` ends a shell where it runs and removes its place in the session.
- `cx end` ends all of them, and names those it couldn't reach.
- A shell that ends over there while no window shows the session keeps its
  place. A new one is started when the session is opened.

If a machine is out of reach when you end the session, `cx` tells you what is
left there:

```
ended here, but still running:
4F1C22A0-6A0B-4B52-9C57-2E8D1B7F3A10 on ts://studio: studio is offline
```

## Take a session along

```sh
cx clone work --to studio     # from here to there
cx -S studio clone work       # from there to here
```

The copy has the tabs and splits, the name, the history of each terminal and the
state of each block. The session it was made from goes on as before; end it with
`cx end` if you don't need it.

**Running programs don't move.** A process can't leave its machine. When you open
the copy, each terminal starts a new shell in the same folder, and programs that
can be [taken up again](resume.md) are started again, as after a restart of the
machine. In a session fetched from there to here only agents are, since the other
machine would otherwise choose a command that runs on this one. An agent goes on with its conversation only if its files are on the
other machine as well.

Your home folder is translated, so `/Users/ann/shop` becomes `/home/ann/shop`. The
files in it are not copied: use git or [`cx cp`](commands.md#cx-cp). A folder that
isn't there is replaced by your home folder. A block needs its type installed on
the other machine, and shows an error until it is. Panes that ran on a third
machine stay there, and the copy shows them if it knows that machine by the same
name.

Both machines need Conterm X 0.20 or later.

In the app, **File ▸ Copy to Another Machine** lists your machines, with **Copy**
to do this and **Keep** for what comes next. **Stop** ends a copy that is kept up
to date and, after asking, deletes it there.

## Keep a copy on another machine

`cx clone` makes one copy, once. To be able to go on elsewhere when this machine
is off, lost or out of reach, keep a copy up to date there:

```sh
cx mirror work --to studio     # from now on
cx mirror                      # how it is going, on either machine
```

Every 15 seconds the server sends what is new: the layout, and what terminals
printed since. It goes on after an update or a restart of this machine, and tries
again when the network is back.

Over there the copy sleeps. Nothing in it runs, and it is in no list of sessions,
until you open it on that machine:

```sh
cx mirror --open work          # prints the ID of the session
```

From then on it is a session of its own, with the same limits as one that was
[taken along](#take-a-session-along): programs start anew, files are not copied,
and only agents are taken up again. The first machine is told and sends no more,
so what you did there is never overwritten.

The copy is removed with `cx mirror --stop work`, and also when the session ends.

The other machine must let this one in without a question, so with SSH use a key.
What was on your screens is stored there, readable only by you. Both machines
need Conterm X 0.21 or later.

## When the network drops

Nothing happens to the shells. When a machine has been silent for a while,
Conterm X asks it for a word: 1 second after a key that got no answer, 15 seconds
after anything else, and at once when this computer wakes from sleep.

In the app, the pane first says **No answer from** the machine, with a red light
behind the words until it is back. When that lasts, 10 seconds or 3 after sleep,
the app makes a new connection. Every pane that waits for the machine is dimmed and
its pill says **Reconnecting…**; so do its tab and the name of the machine in the
window's bar. One banner at the bottom of the window says which machine it is and,
as soon as that is known, why it can't be reached. Its ✕ hides it until the next
time.

What agents there do isn't known then, so none is shown at work. When the connection
is back, each pane shows what has happened meanwhile. It looks the same when you
open a window while its machine can't be reached.

In a terminal, `cx attach` prints this and tries again by itself:

```
[lost myhost, reconnecting; ctrl-c to stop]
```

Both try every 2 seconds at first, then less often: up to 20 seconds apart on your
tailnet, and up to 2 minutes over `ssh`. Any key makes it try at once. On a Mac, all
panes that wait for a machine try as soon as one gets through. What you
type while it reconnects isn't sent. `ctrl-c` gives up, with status 253; the
shell keeps running.

To wait for a machine that isn't there yet, add `--retry`:

```sh
cx -S myhost attach $P --retry
```

A command that waits for an answer, such as `cx run`, ends with an error when
the connection is lost. What it started keeps running; look with `cx read`.

## Files, ports and links

```sh
cx cp shot.png ts://studio:Desktop/       # copy there
cx -S ts://studio forward 3000 --open     # its localhost:3000, in your browser
cx link                                   # a link to this session, for another device
```

[Files, ports and links](files.md) has the details, dropped files and pasted
pictures included.

## Versions that differ

The two sides need not have the same version. What both know works. Where one is
too old for something, it says so:

| Message | Update |
| --- | --- |
| `that machine has an older Conterm X` | The other machine |
| `the server that keeps this session is too old for --on; update it` | The machine that keeps the session |
| `the server is older than this cx; it is replaced once its shells have ended` | Already done on disk; the old server still runs. See [updates](server.md#updates) |

On a Mac, update the app. On Linux, see [Linux hosts](linux.md#updating).

## When it doesn't work

Start with the shortest command that uses the connection:

```sh
cx -S myhost server
```

| What you see | What to do |
| --- | --- |
| `running`, and more | The connection is fine. Look at the command you ran. Asking over SSH starts the server there if it wasn't running |
| `Conterm X is not installed on …` | Install it: `cx -S myhost install`, or the app on a Mac |
| A line from `ssh` | See [SSH](ssh.md#when-it-doesn-t-work) |
| `… isn't open to Tailscale`, `… is offline` | See [Tailscale](tailscale.md#when-it-doesn-t-work) |
| `ports: turned off on this machine by …` | An administrator did. See [the policy file](security.md#the-policy-file) |
| `cx: timed out` | The machine answers too slowly or not at all. Try again |
