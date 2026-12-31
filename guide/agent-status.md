# Agents at work

An agent is a program such as Claude Code that works in a terminal by itself for
a while, and then needs you. Conterm X shows for each one whether it is working,
waiting for you or done, also when its pane is in another tab, another window or
no window at all.

This page is about seeing what agents do. To let them open panes and run
commands themselves, see [AI agents](agents.md).

## Turn it on

An agent has to say what it does, so Conterm X adds a small hook or plugin to
its settings. Each has a switch under Settings › Agents, and all are off until
you turn them on. The welcome at the first start has the switches too, for the
agents it finds on your Mac:

| Agent | What is written |
| --- | --- |
| Claude Code | hooks in `~/.claude/settings.json` |
| Codex | hooks in `~/.codex/hooks.json` |
| Gemini CLI | hooks in `~/.gemini/settings.json` |
| opencode | the plugin `~/.config/opencode/plugin/conterm-agent.js` |

1. Open Settings › Agents and turn on the agents you use.
2. For Codex, type `/hooks` in Codex and trust the entries of Conterm X. Until
   then Codex ignores them.
3. Start the agent again if it is running. The pill at the top of its pane
   then says "Claude is ready".

Your own hooks and plugins are kept. Before the first change to a settings file,
a copy is put beside it, with `.conterm-backup` at the end of its name. If the
file can't be read as JSON, it is left alone and the switch stays off.

A hook tells when a turn begins and ends and when something is asked, but not
that you have answered or pressed Esc. Claude Code reports that to the terminal
itself. Its own reports then decide the state, and the hooks only name the
conversation. Where it doesn't report, the server reads its title and the
question on its screen, so it knows at once there too.

The three agents with hooks share one script, `~/.conterm/agent-hook.sh`. The
app brings the script, the hooks and the plugin up to its own version at each
launch, so changes you make to them don't last.

An agent reads its settings in every terminal, so the hooks and the plugin are
there in the others too. They do nothing in a terminal that isn't a pane of
Conterm X.

Other agents and programs can report too: with
[`cx report`](#report-from-a-script-of-your-own), or with the escape code in
[For programs in a terminal](resume.md).

## What the states mean

| State | In the pane | When |
| --- | --- | --- |
| Ready | "Claude is ready" | it has started, or has finished its turn |
| Working | "Claude is thinking…" with a moving mark | from your message until the turn ends, and while agents it left in the background go on. If the agent reports progress, a percentage is shown |
| Needs you | "Claude needs you", filled with colour | it asks for permission or has a question, from the moment the question is there until it is gone |
| Interrupted | "Claude interrupted" | its turn was broken off, by Esc or by refusing what it asked. After two seconds it is shown as ready |

An agent that has finished and waits for your next message is ready. It doesn't
need you, however long ago that was.

When the agent ends, the pill has the name of the folder again. That is so too
when it is killed, once the shell is back at its prompt.

`cx` knows the first three, as `ready`, `working` and `attention`:

```sh
cx ls
```

```
8821C56A-C064-4FA5-8F96-E450F1F1B957  attached  100x30  pid 22332  [claude working]  /Users/you/app
```

## Where you see it

- **The pane** has it in its [pill](window.md#what-a-pane-tells-you). While the agent waits for you, the pane's border is
  amber. It breathes if you are typing in another pane, and is steady in the one
  you are in.
- **The tab** shows a mark while an agent works and when one needs you. If a tab
  has several agents, the one that needs you counts first, then one that works.
  A tab with news [glows](#where-a-sound-came-from) until you look at it.
- **The bell** counts the agents that need you, in every session and on every
  machine you are connected to. A click opens [Needs You](#answer-from-anywhere).
- **The sidebar** shows up to three of them with their question.
- **⌘K** lists them first.
- **The menu bar item** counts those that wait for you.
- **The Dock icon's menu** lists up to eight that wait.
- **An iPhone or iPad** with the app shows them as well; see
  [iPhone and iPad](phone.md).

Window › Next Agent That Needs You goes to the next one, and on to the
one after when you choose it again. It has no key; to give it one, put this in
[init.lua](init.md):

```lua
cx.bind("cmd+shift+n", "next-agent")
```

## Notifications and sounds

| When | You get |
| --- | --- |
| An agent begins to wait for you | "Claude needs you" |
| It has finished its turn | "Claude finished" |
| Its turn was broken off in a pane you don't see | "Claude stopped" |
| The same in a session without a window | the same |

Under it stand what the agent was asked for, if it is known, and the
machine, with the tab and its name or folder. Click a notification in the list to go to its pane.

A machine is listened to while a window is on it, and from then on until you quit
the app or choose Forget This Machine. Machines found by
[automatic connection](tailscale.md#connect-them-automatically) are listened to from the start.

### Where a sound came from

While Conterm X is in front, a notification says who it is at the top of the
window, with a light in its colour behind it. It stays four to nine seconds, the
longer the more there is to read, and three seconds more if an agent needs you.
Then it flies to its place:

| The pane is | It flies to |
| --- | --- |
| in another tab of this window | the tab |
| in another session, on this machine or another | the session's name at the left of the bar. With the tabs at the side, the session in the list |
| in the tab in front of you | nowhere: the edge of the pane lights up |

The place keeps a glow until you look at the pane: a dim, blurred light that
wanders slowly behind it. In the bar it is white, or black in the light look, and
brighter while an agent needs you. In the sidebar and the switcher it has a
colour: amber if an agent needs you, red if a command failed. The light stands
still while you type in another window. What is finished also counts as seen once you have opened the bell. The
[switcher](sessions.md#find-and-open-one) opens with that session
chosen, so Return goes to it. Click the note at the top to go there at once; it
waits while the pointer is on it. If others are waiting to be shown, each makes way
after three seconds, or five for a question. The note goes early if you look at its
pane or the question is answered elsewhere.

An agent that was waiting already when you opened its session has the glow
without a sound. The glow ends when the question is answered elsewhere, for
example on the phone. With Reduce Motion nothing flies, and the glow appears in
its place and doesn't move.

The Dock icon and the X in the menu bar show how many agents wait for you, in
windows and in sessions without one, on every machine that can be reached.

View › Needs You shows the last 60 inside the app. A macOS notification
comes only while another app is in front, and at most one in eight seconds for
each kind of agent. macOS asks once whether Conterm X may show them; change that
later in System Settings › Notifications.

Settings that belong to this:

| Setting | Where |
| --- | --- |
| Highlight a pane that needs you | Settings › Notifications |
| Badge on the Dock icon | Settings › Notifications |
| Summary when you return, Away for at least | Settings › Notifications |
| Sound effects, Volume | Settings › General |

### While you were away

If you were in another app for three hours or more, a card sums up what happened
in that time: agents that finished or waited, commands that failed, and
repositories with changes an agent made. Tools › While You Were Away shows it at
any time. Change the hours in Settings › Notifications.

## Answer from anywhere

The bell opens **Needs You**, for every session and every machine you are
connected to. What came since you last opened it is on top, the newest first:
whatever made the last sound is the first in the list. Under it are the agents
that still wait, what happened earlier, and the agents at work.

An agent that waits is a card with its question and a button for each answer. The
sidebar shows the same cards. Click the name to go to the agent. When a new card
moves the others, the list takes no clicks for a moment, so you don't answer the
wrong one.

A click on an answer moves the cursor in the agent's own list and presses Return
there. **It is confirmed only if the question is still the one on the card and
the cursor is on your answer.** Otherwise nothing is chosen, and the card shows
what the agent asks now.

A question that isn't a list of answers has one button, Waiting for your input,
which goes to the agent. + starts Claude Code, opencode, Codex or Gemini CLI in a
folder you choose, or Claude Code in one of the last eight projects you used it
in.

## The agents panel

⇧⌘A opens a list of all agents in all windows. Those that need you are on top.
Each has a card:

| On the card | What it is |
| --- | --- |
| The place | its machine, git branch or folder |
| The task | the last thing you asked it |
| Cost, tokens, per hour | an estimate from the conversation and fixed prices for each kind of model. Your bill can differ |
| Changes | files and commits since the agent began there. Click it to see them |
| Sub-agents | those it has started that were busy in the last minute |
| Shell | the last five commands it ran, for five minutes |
| Reply… | type an answer and press ↩. It is typed into the agent and sent |
| Its Question | when it needs you: opens Needs You, with its answers |
| ■ | while it works: interrupts it |
| ↗ | goes to its pane |

The task, the cost, the tokens, sub-agents and shell commands come from the
conversation Claude Code keeps on this Mac, so they are shown for Claude Code
only, and not for one on another machine.

Below the agents are Claude Code sessions that run in the background, without a
pane. One button stops such a session, the other opens it in a new tab.

## What an agent did

While Claude Code or Codex works, small bubbles beside the pill show the tools
it uses: a shell command, a file, a search, or a program such as `git`,
`docker`, `kubectl`, `terraform` or `ssh`. A number means several at once, and a
red dot that the last one failed. Click a bubble for the command and its output.

Tools › Agent Calls lists all of them for the pane you are in, up to 120. What
runs now is on top, each with its clock; the finished ones follow, newest first,
with how long each took. The buttons above them show one kind only, or those
that failed. ↑ and ↓ go through the finished calls and Return opens one: the
whole command and its output, which you can copy. The output of an agent on
another machine stays in the agent's record there. The list is there as long as
the agent runs. Settings › Agents › Show what agents run turns the bubbles off.

## Review what an agent changed

⇧⌘R opens Review beside the pane: the files that were changed in its git
repository, and the changes of the one that is selected. It has everything since
the agent in the repository began, also what is committed by now; without an
agent, what isn't committed yet. It looks again by itself while the agent works.
Pressed again, ⇧⌘R goes back to the pane. It is also in Tools › Review Changes, in
the pill of an agent's pane, and behind the count of changes in the agent center.

A click on a line, or the bubble that appears before it, opens a field for a
comment below it. The comments wait until you choose **Send Comments**, and then go
to the agent as one message, each with its file, its line and the line's text. If
the agent has asked something they stay where they are, as they would be taken for
the answer. Afterwards a comment says **Sent**, and **Changed since** once its line is
another.

Below the files are the last 30 commits, also when nothing has changed. Select one
to see what was said of it and which files it changed. Return or a double-click
shows its changes, and the arrow at the top or ⌫ goes back. While a commit is
shown it can be commented on like anything else.

After an `ssh` that you typed, the changes are those on that machine, but the agent
there can't be sent anything. The button is **Copy Comments** then: paste them into
the agent's prompt.

| | |
| --- | --- |
| Go into the changes, and back to the list | → or Return, and ← or Esc |
| Go from line to line | ↑ and ↓ |
| Go to the next change or the one before, and on to the next file | `n` and `p`, or ⌥↓ and ⌥↑ |
| Comment on the line | Return; Return again keeps the comment, ⇧Return begins a new line |
| Send the comments | ⇧⌘S |
| Mark the file as seen, and go to the next | ⌘Return |
| Open it in Neovim, at the first change | ⌘E, or a double-click. If you have installed no Neovim, a double-click shows it in the [file manager](files.md) |

A file that was seen has a tick until it changes again. **Mark Reviewed** ticks all
of them, and from then on shows what is new since your review. What the agent
changed in the last moment, and you haven't seen, stays without a tick. The button
with the branch shows or leaves out what is committed. Review
only reads the repository, and changes nothing in it.

In a pane on another machine it is opened there, if that machine has Conterm X
0.30 or later. To compare with something else, say what:

```sh
cx review since=main                       # all that is new on this branch
cx review commit HEAD~2                    # what one commit changed
cx review back                             # what is there now, again
cx review comment src/main.go 40 'Close the file too'
cx review comments                         # what is to be sent, as text
cx review send
```

## Report from a script of your own

`cx report` puts a state on a pane, as an agent's hook does:

```sh
cx report working|attention|ready|end [pane] [--tool NAME]
```

Without a pane it is the one the command runs in. The name is `claude`, `codex`,
`gemini`, `opencode` or `pi`; with any other, or none, the pill says "Agent".

A release script that waits for you at the end:

```sh
#!/bin/sh
cx report working
make release || { cx report end; exit 1; }
cx report attention
printf 'Publish it? [y/N] '
read -r answer
cx report end
[ "$answer" = y ] && make publish
```

While it builds, its tab shows that it works. When it asks, you get "Agent needs
you", wherever you are.

The state belongs to the command that is running. When that ends and the shell
is back at its prompt, the state goes too. So `cx report working` typed at a
prompt is gone at once; use it inside a script, or from another pane with the
ID of this one.

Another script can wait for it. This prints `ready`, `attention` or `ended`:

```sh
cx wait build --agent --timeout 600
```

Here `build` is a name given to the pane with `cx label`. If the time runs out,
`cx` says `timed out` and exits with 124.

## On another machine

The switches in Settings are for agents that run on this Mac.

- **Another Mac with Conterm X:** turn them on in Settings there. The states
  then arrive with its sessions. After an `ssh` that you typed, the shell there is
  no pane of Conterm X, and the hooks say nothing.
- **A Linux machine:** nothing there installs the hooks. Programs can report
  with `cx report` or the [escape code](resume.md).

## Remove an integration

Turn off its switch in Settings › Agents. This takes out the entries of Conterm
X and leaves everything else in the file. The shared script goes when the last
of the three agents is off. For opencode the plugin is deleted.

To check by hand, the entries in the JSON files are the ones with `# conterm` at
the end of their command. **Let agents use terminals** is a separate switch with
entries of its own, marked `# cx skill`.

The copy with `.conterm-backup` stays. It is the file from before the first
time, so changes you made since aren't in it.

## When nothing is shown

| What you see | What to do |
| --- | --- |
| No pill for Codex, though the switch is on | type `/hooks` in Codex and trust the entries |
| No pill for an agent that was already running | quit it and start it again |
| The switch goes back to off | the settings file isn't valid JSON. Correct it, then turn the switch on again |
| It worked and has stopped | see whether another tool has rewritten the file. The switch shows what is in it; turn it on again |
| "needs you" stays after you answered | for Claude Code it goes at once. Another agent has to report something new first, which it does with its next step |
| "needs you" comes though Claude Code only waits for a message | the machine it runs on has an older Conterm X, whose hook took that for a question. Update it there |
| The state is right but no macOS notification comes | they come only while another app is in front. Then look in System Settings › Notifications |
| No cost and no task on a card | it isn't Claude Code, it is on another machine, or you haven't asked it anything yet |

To see what the server knows, whatever the window shows:

```sh
cx ls
```

If the agent's pane says `[claude ready]` or another state there, the hook
works. If it says `[running claude]`, the hook hasn't reported.
