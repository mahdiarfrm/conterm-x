# Troubleshooting

Three commands show most of what goes wrong. Run them on the machine that has
the trouble:

```sh
cx server                     # is it running, since when, what does it hold
cx server logs --lines 100    # what it did, and what it couldn't do
cx ls                         # the panes, and whether something runs in them
```

## What cx says

| Message | What it means and what to do |
| --- | --- |
| `not inside a pane; name one` | The command works on the pane you are in, and this shell isn't in one. Give an ID from `cx ls` |
| `no such pane: …` | It has ended, or is on another machine: put `-S HOST` before the command |
| `… matches 2 panes` | The short ID isn't enough. Give more characters |
| `cxd did not start; see …` | The server failed at once. The log it names says why |
| `the app is not running` | The command needs the Mac app, such as `cx open`. Start it |
| `no app is showing this machine` | On a Linux host: no app has it open. From your Mac, use `cx -S HOST` |
| `Conterm X is not installed on …` | Run the command that the message gives, `cx -S HOST install` |
| `cannot reach Conterm X on …` | The connection failed without a reason given. See [SSH](ssh.md) or [Tailscale](tailscale.md) |
| `that machine has an older Conterm X` | Update it there |
| `the server is older than this cx; …` | The server that runs is from a version that can't hand its shells over. End the shells, or restart the machine |
| `the command has ended, but this shell doesn't report output or status; …` | `cx run` needs a shell that marks its prompt: zsh, fish, or bash 4 or later |

[The command line](cx.md) lists the exit codes.

## Shells

**A shell ended with its window.** It was closed with `⌘W`, which ends the last
pane's shell; `⇧⌘W` closes the window only. For ten seconds
`⇧⌘T` brings back what you closed.

**A session isn't there any more.** It is gone when its last shell has ended. Look
at every machine: `cx sessions` lists those of this one only.

**A pane is narrower than the window.** Something narrower shows it too, such as a
phone. `cx clients` lists who. Close it there, or detach.

**A program didn't come back after a restart.** See
[When one doesn't come back](restore.md#when-one-doesn-t-come-back).

**`cx` isn't found.** Every pane has it. For other terminals, see
[The command line](cx.md).

## The app

**macOS won't open it.** It isn't notarized by Apple. Click **Done**, then choose
**Open Anyway** in System Settings › Privacy & Security.

**A shortcut does nothing.** Another app may have taken it, or a key of your own
stands in its place. See [Keyboard shortcuts](shortcuts.md) and
[Actions and keys](init.md).

**A change to the configuration has no effect.** Check `init.lua` first:

```sh
cx config check
```

**A tab shows no sign of an agent.** See [Agents at work](agent-status.md).

## Other machines

| It concerns | Read |
| --- | --- |
| Signing in to Tailscale, or a machine that isn't listed | [Tailscale](tailscale.md) |
| Passwords, keys, a connection that ends at once | [SSH](ssh.md) |
| The iPhone app | [iPhone and iPad](phone.md) |
| Installing on Linux, or a server that ends at logout | [Linux hosts](linux.md) |

## Report a problem

Choose Help › **Report an Issue…** in the app, or open an
[issue](https://github.com/mahdiarfrm/conterm-x/issues) on GitHub. The app fills in
the versions of Conterm X and of macOS. Say what you did and what happened instead,
and attach the file that this writes:

```sh
cx doctor report.txt
```

It has the versions of Conterm X and of the system, whether the server answers, and
the end of its log, but no names, addresses or paths. See
[cx doctor](commands.md#cx-doctor). These help too:

- The lines of `cx server logs` from that time, as they are.
- For the app: turn on Settings › Advanced › Diagnostics, make it happen again,
  then choose **Show in Finder** beside the log file.

Read these two before you send them. They can hold folder names and names of
machines. If the matter concerns security, don't put it in a public issue.
