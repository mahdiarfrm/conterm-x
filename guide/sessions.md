# Sessions and shells

A window is a session with a name. Close it and reopen it later, tabs and splits
included. What runs without a window, such as a session started from a phone or
with `cx new`, is listed in the sidebar, or behind a button beside the
notifications.

## What ends a shell

Closing a pane or a tab ends its shell. Closing a window or quitting leaves its
shells running, unless you turn that off when asked. `⌘W` on a window's last
pane counts as closing the pane.

The server can go without them: each shell is kept by a small process of its own,
`cx-hold`, which also takes in what it prints until the next server is there. A
program that prints more than 4 MB in that time waits. `cx server stop --force`
ends the server and its shells.

Restarting the Mac ends every shell. Windows, tabs and splits come back with
fresh shells in the same folders, below what was on screen before. Claude Code,
Codex, Gemini CLI, opencode and Pi return to their conversations. For Claude
Code, Gemini CLI and opencode this needs their integration, in Settings > Agents;
Codex and Pi say themselves how to resume, as any program can
([OSC 7577](https://www.superlogical.com/rex/docs/build/program-resume)).

## Tabs and splits

The server keeps each session's tabs and splits, so a window takes over what was
changed while it was closed or out of reach. `cx swap`, `move` and `resize`
change them whether or not a window shows the session, and `cx layout build`
prints them.

Several terminals can show one pane: it is as high as the one last used, and as
wide as the narrowest. A lower one shows the end of its screen. One that can't
keep up skips to what is on the screen, and gets the history once the output
pauses.

## Keys

| | |
| --- | --- |
| `⌘K` | The command palette: tabs, sessions, machines, commands |
| `⌘N`, `⌘T` | New window, new tab |
| `⌘D`, `⇧⌘D` | Split right, split down |
| `⌘W`, `⇧⌘W` | Close the pane or tab, close the window |
| `⇧⌘T` | Undo close, for ten seconds |
| `⌘1` to `⌘9` | Go to a tab |
| `⇧⌘[`, `⇧⌘]` | Previous tab, next tab |
| `⇧⌘\` | Show all tabs |
| `⇧⌘↩` | Let a pane fill its tab, and put it back |
| `⌘↑`, `⌘↓` | Previous prompt, next prompt |
| `⌘F`, `⌘G`, `⇧⌘G` | Find, find next, find previous |
| `⇧⌘A` | Agents |
| `⇧⌘I` | Run in all terminals |
| `⌘=`, `⌘-`, `⌘0` | Bigger, smaller, actual size |
| `⌘,`, `⇧⌘,` | Settings, reload the configuration |

Your own are written in [Lua](lua.md).

## The files of a pane

**File › Show Files Beside** opens the folder of the pane you are in, on its own
machine. `⌘F` filters it, `⌫` goes back, and a file is opened by a double click
or dragged into a terminal. Files of another machine are copied to Downloads.
