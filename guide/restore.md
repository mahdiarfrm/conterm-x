# Restarts and crashes

What you get back depends on what went away.

| What happens | Shells and programs | Windows, tabs, splits | History |
| --- | --- | --- | --- |
| The app quits or crashes | Keep running | Come back | Complete |
| The server crashes or is updated | Keep running | Stay | Complete |
| The network drops | Keep running over there | Stay, and connect again | Complete |
| The machine restarts | End | Come back with new shells | The last 2 MB of each pane |
| `cx server stop --force` | End | | |

## When the machine restarts

A restart ends every program. For each pane the server has written down its
folder, its history and what was in it. As soon as the server runs again it does
this for every pane that was running, one session after the other, whether or not
a window shows them:

1. It starts a new shell in the same folder.
2. It puts the old history above the prompt. A full-screen program's screen isn't
   history, so an editor leaves nothing behind.
3. If a program can be resumed, it types the command that does it. You see the
   command at the prompt, like one of your own.

The server starts with the app. To have the shells back before anyone opens it,
let the server [start at login](server.md#start-at-login).

The server writes every 30 seconds, and once more when the machine says that it
is shutting down. After a power cut the last half minute can be missing.

## Programs that come back

| Program | Command that is typed | Needs |
| --- | --- | --- |
| Claude Code | `claude --resume ID`, in the conversation's folder | Its integration |
| Gemini CLI | `gemini --resume ID` | Its integration |
| opencode | `opencode --session ID` | Its integration |
| Codex | `codex resume ID`, in the conversation's folder | Its integration |
| [Plugins](plugins.md) | The same plugin | Nothing |
| Any program that [reports how](resume.md#coming-back-after-a-restart) | What it reports, before any of the above | Nothing |

An integration is turned on under Settings › Agents; see
[Agents at work](agent-status.md). [Blocks](blocks.md) don't end up in a shell at
all: they start again with the state they had.

A program that isn't in the table is not started again. Its pane is a shell in
the right folder with the old output above, and the command is in your shell's
own history.

## When one doesn't come back

- **It had ended.** Only what was running at the time is resumed. Back at the
  prompt, a program is forgotten.
- **There was nothing to return to.** Gemini CLI has no conversation to resume
  until you have written something.
- **The integration is off**, or was turned on after the program had started.
  Start the program again once.
- **It ran on another machine by `ssh`.** The pane belongs to this machine, and a
  conversation there means nothing here. Run it in a
  [session on that machine](machines.md) instead.
- **The conversation's file is gone.** The command is made from it.
- **The conversation is kept elsewhere.** A name that comes from a terminal is
  only believed in the folders where the agents keep their conversations:
  `~/.claude/projects`, `~/.codex/sessions`, `~/.codex/archived_sessions` and
  `~/.gemini/tmp`. A file in another folder is never read, whatever a program
  prints.

See what the server knows of a pane while the program runs:

```sh
cx ls --json
```

The field `agent` names the tool, and its `transcript` the conversation. Without
a `transcript` none of the four agents can be resumed, unless it reports how itself.

## Windows

The app opens the windows again that were there when it quit. With **Restore
windows** off in Settings › General it starts with a new one, and the sessions
wait under [Sessions](sessions.md#find-and-open-one), as those of windows you
closed do.

After a restart of the machine this includes the sessions that were last open in a
window of another Mac: they open here as well, and over there the window connects
again. The other Mac needs Conterm X 0.25 or later.

If a pane was on another machine that can't be reached, the window comes back
with it and connects when it can.

## Where it is kept

In a folder beside the server's socket, readable only by you. It holds what was
on your screens, passwords printed there included. [Files and environment](paths.md)
says where, and [Security and privacy](security.md) what else is stored.

What a pane had is kept for a day after it was closed, so that
[`cx undo`](commands.md#cx-undo) can bring it back, for the last 100 of them. It
is deleted at once when its session ends, and so is the session's timeline, which
has the commands that were run.
