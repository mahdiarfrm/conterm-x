# The window

A window shows one session. A session has tabs, and a tab has one or more
panes. A pane is a terminal, or a block such as [files](files.md) or
[Neovim](neovim.md).
The shells run in a server and not in the window, so closing a window doesn't
have to end them; see [Sessions](sessions.md).

This page goes through the parts of the window and how to use each. All keys
are listed in [Keyboard shortcuts](shortcuts.md).

## Tabs

| To | Do |
| --- | --- |
| Open a tab | ⌘T, or the + button |
| Go to a tab | click it, or press ⌘1 to ⌘9 for the first nine |
| Go to the next or previous one | ⇧⌘] and ⇧⌘[ |
| Close one | point at it and click the x, or press ⌘W with one pane left in it |
| Move one | drag it onto another tab, whose place it takes |
| Give one its own window | drag it out of the bar, or Window › Move Tab to New Window; see [below](#a-tab-in-its-own-window) |
| Name one | File › Rename Tab…, or Rename… in the tab's context menu |
| Get a link to one | File › Copy Tab Link; see [Files, ports and links](files.md#session-links) |

A new tab starts in the folder of the pane you were in. To start elsewhere, set
`tab-inherit-working-directory = false` in the
[configuration file](settings.md#the-configuration-file); there is such a key
for splits and for windows too.

A tab without a name of its own shows what the agent in it is working on, or
else its folder. While an `ssh` has its terminal it shows the machine that leads
to, and its folder again once the `ssh` is over. Where there is room, what was last done in it is beside the name:
`swift build`, `npm run dev`, `nvim notes.md`. What was over within a second
doesn't take the place of what came before, and `cd`, `ls` and the like never do.
The tooltip has the folder and the machine as well.

In a split tab, an agent that needs you names it first, then one that works, then
the pane you are in. Only the first words of a command are shown, never its
options or what they are set to. Renaming a tab to nothing changes nothing.

Hold ⌘ to see the number that goes to each tab.

When there are more tabs than fit, the row scrolls.

### Where tabs are shown

View › Layout chooses one of two layouts, and so does Settings › Tabs:

| Layout | What it shows |
| --- | --- |
| Tabs on Top | a row of tabs above the panes. This is the default |
| Tabs in Sidebar | a column on the left with the window's tabs and your other sessions, by machine |

At the top of the sidebar are agents that wait for you in another tab, session or
machine, up to three, with their question and its answers; see [Answer from
anywhere](agent-status.md#answer-from-anywhere). Below are your machines. Under
each are its sessions, and under **This Window** its tabs. A click on a session
opens it in this window.

Drag the edge of the sidebar to make it 260 to 360 points wide. With View ›
Layout › Hide Sidebar Automatically the column of tabs goes away, and comes back
when you move the pointer to the left edge of the window.

### Tab groups

A group keeps tabs that belong together under one name and colour. Groups are
shared by all windows, and are there again after a restart.

1. Open the context menu of a tab and choose Group › New Group from This Tab.
   The group is named "Group 1", or the next free number.
2. Drag other tabs onto the name of the group, or onto a tab in it. In the
   context menu, Group › Move to does the same.
3. Click the group's name to give it another name or one of eight colours. In
   the sidebar, a click folds the group, and Edit Group… is in its context menu.

To take a tab out, choose Group › Remove from Group, or drag it onto a tab that
is in no group. Ungroup Tabs, in the context menu of the group's name, removes
the group and leaves its tabs open.

### A tab in its own window

Drag a tab out of the bar or the sidebar and let go: it opens in a window there.
Move to New Window in its context menu and Window › Move Tab to New Window do the
same. What runs in it runs on, and it is still a tab of the same session. A
session with one tab is a window already, so its tab can't be moved out.

The tab keeps its place in the bar, with a sign that shows two windows. Choose it
there, and in place of its panes are two buttons: **Go to Window** and **Bring
Back**. ↩ goes to the window.

In the tab's own window:

| To | Do |
| --- | --- |
| Put the tab back | click Bring Back, close the window, or drag the tab onto the bar it came from |
| Split it, close a pane, zoom, find | as in any window |
| Open a tab, or go to another | ⌘T, and ⌘1 to ⌘9, go to the window it came from |
| End the tab | Close Tab in its context menu |

⌘W closes a pane as long as there are several, and puts the tab back with the
last one, as ⌘Q does at once: the window shrinks into its tab. Closing this
window never ends a shell.

Go to another session or machine in the window it came from, and the tab's window
stays where it is. The session runs on out of sight until you go back to it, or
until its last tab window is closed.

Close the window it came from, and the tab's window goes with it. Open the
session again, also after quitting, and both are where they were. Which tabs are
out is remembered by this Mac only: another Mac or an iPhone on the same session
shows them all in one window.

## Panes

| To | Do |
| --- | --- |
| Split to the right | ⌘D |
| Split downwards | ⇧⌘D |
| Go to the pane beside | ⌥⌘ and an arrow key |
| Go to pane 1 to 9 of the tab | ⌥1 to ⌥9 |
| Move the divider | ⌃⌘ and an arrow key, or drag it |
| Let a pane fill the tab, and go back | ⇧⌘↩ |
| Close a pane | ⌘W |

A new pane starts in the folder of the pane it was split from. Each press of
⌃⌘ and an arrow moves the divider by 5 percent of the space it divides. Zooming
does nothing in a tab with one pane.

While a pane fills the tab, a button beside its pill puts it back. It has a small
picture of where the tab's panes are, with this one lit. One behind it that has an
agent waiting for you is orange there.

At the top of each pane is a pill. It has the name of the folder or machine, and
while something goes on in the pane it says [what](#what-a-pane-tells-you).
Point at it and it opens, with the number that goes with ⌥ and with buttons to
split, to show the [files](files.md), to find, to copy the folder's path, to fill
the tab and to close the pane. In a narrow pane it has fewer of them. A click on
it keeps it open. **Drag the pill onto another pane to let the two trade
places.** With Settings › Terminal › Pane title off, a pill is there only while
it has something to say.

If you have used other machines with Conterm X, the palette also has Split Right
on each of them: the new pane runs there, beside the ones that run here.

From a script, `cx split`, `cx resize`, `cx zoom`, `cx swap` and `cx move` do
the same; see [Commands](commands.md).

### What a pane tells you

The pill at its top says one thing at a time. Of several, it is the first of
these:

| It says | While |
| --- | --- |
| "No answer from" a machine, "Reconnecting…", "Not connected" | the machine its shell is on can't be reached |
| "Connecting to" a machine, "Installing on" it | its files or its Neovim are opened after an [`ssh`](ssh.md#ssh-typed-in-a-pane) |
| "Claude needs you" | an [agent](agent-status.md) waits for you |
| "Copying…" with the file | a file you dropped goes to the other end of an `ssh` |
| "Failed" with the exit status | five seconds, after a command that failed |
| "Claude is thinking…" and the like | an agent is there |
| "Building", "Testing", "Downloading" and so on, with a clock | a command has run for two seconds |
| "Done" with the time it took | five seconds, after a command that ran for two or longer |

A small figure beside the words moves in its own way for each kind of work: a
build, tests, an installation, a copy or download, git, a search, a server, a
command on another machine. A program it has no word for is called by its name.
If the program reports how far it is, there is a percentage in place of the
clock. The whole command is in the tooltip. What you work in yourself, such as
an editor or a pager, isn't named. A dim red light goes along the pill when a
command that ran for two seconds or longer fails, and while a machine can't be
reached.

After `ssh` typed in a pane, the pill reads the command from the screen, as the
shell there reports nothing; see [SSH](ssh.md#ssh-typed-in-a-pane).

If a command ran for ten seconds or longer and you were in another pane or
another app when it ended, you also get a notification, "“make” finished" or
"“make” failed". It names the program, the tab and the machine; click it in the
list to go there. This and "Done" and "Failed" need shell integration, which
Conterm X sets up by itself for the shells it knows. Settings › Notifications ›
Command alerts turns them off.

## Undo close

⇧⌘T brings back the tab or pane you closed last, with its shell still running.
Closing the last tab ends the session, and ⇧⌘T brings that back too.
You have ten seconds; until then the shell runs on, and after that it ends. If
you closed several, press it again for the one before. File › Undo Close is
dimmed when there is nothing to bring back.

It is not for windows closed with ⇧⌘W or the red button. Their sessions run on,
and are in the list of sessions.

## Closing a window

⇧⌘W or the red button closes the window, and its session runs on. Find it again
in the [list of sessions](sessions.md#find-and-open-one).

⌘W on the last pane of the last tab ends the session, so Conterm X asks first and says
what stops. The window stays: it goes back to the session you left last, also one on
another machine, or to a new one if none is left. With another window open, this one
closes instead. ⇧⌘T brings the session back for ten seconds, in the same window.

The same happens when the last shell ends by itself, such as after `exit`, but
without a question. If there is no session to go back to, the window closes then.

### Running in the background

⌘Q closes the window you are in, and its session runs on. With the last window
Conterm X stays: its icon remains in the Dock with the number of agents that wait
for you, and notifications go on. The first time, it says so. Quit in the Dock
icon's menu closes all windows at once.

Click the icon in the Dock and the windows that closed last, one or all at once,
are back where they were, with the same tabs and splits. Those you closed before
are in the [list of sessions](sessions.md#find-and-open-one). ⌘⇥, a click on a notification, Show Windows in the menu of
the Dock icon or of the X in the menu bar, `cx open` and links to a session bring
them back too. Both menus also list the agents that wait for you.

Without windows the app frees the memory of its terminals and draws nothing. The
shells are not in the app but in [the server](server.md), and run on either way.

To end the app, choose Quit Completely in the Conterm X menu or press ⌥⌘Q. When it
is in the background already, choose Quit in the Dock icon's menu or Quit
Completely in the menu bar item. Your sessions run on, and are there when you open
Conterm X again, but until then nothing tells you of your agents. A quit that
another program asks for, such as an installer, also ends the app.

The app also stays when the last window closes because its shell ended or you
closed its last tab. A click on its Dock icon opens a new window, or within ten
seconds the tab you closed.

To have ⌘Q quit with the last window, turn off Stay in the background in
Settings › General.

### Ending your sessions

To end everything, choose Quit and End All Sessions in the Conterm X menu. It asks
first, and then ends every session of this Mac, also those that no window shows.
Sessions on other machines run on.

Logging out, restarting and shutting down do end your shells. Conterm X asks before
that if something is running. [Restarts and crashes](restore.md) says what comes
back.

## All tabs at a glance

⇧⌘\, or the button beside the traffic lights, shows every tab within reach. The
machine you are on comes first, then each other machine you have used. Each tab is
shown with its panes as they are arranged. Those of other sessions are kept up to
date. An orange dot marks an agent that waits for you.

The tabs of a session are together under its [number and
name](sessions.md#tell-them-apart), and the line beside them goes as far as they do.
The session of this window comes first and is marked **Here**. The others follow by
their number, so each is where it was the last time. If one is in a window
already, it says so, and a click on a tab of it brings that window to the front.

Point at a session's name for the buttons to rename and to end it.

| Key | What it does |
| --- | --- |
| Arrows | move between tabs |
| ↩ or Space | goes to the chosen one |
| ⌘W | closes the chosen one, if it is this window's |
| ⌘R | renames the session it is in |
| ⌘⌫ | ends that session, after asking |
| Esc | goes back |

A tab of another session takes the window there. At the top right you can choose
one machine to see alone. **Go to Session** beside it opens the switcher.

## The machine you are on

Once there is another session or machine to go to, the name of the machine you
are on stands at the left of the tabs. Click it, or press ⇧⌘O in any layout, to
see every session under its machine, with a small picture of its screens and what goes on in it: which agent
waits or works and on what, which program runs, or since when it is idle. Before its
name is the [number](sessions.md#tell-them-apart) of the session, which is also under the
name of the machine in the bar. Those
that wait for you have an orange dot. The one in this window is marked **Here** and
is always at the top of its machine; below it come those that wait for you.

Beside the list is a larger picture of the chosen session and of its other tabs,
if the window has room for it. Click a tab there to go straight to it. The buttons
above it rename the session, open it in a new window and end it.

| Key | What it does |
| --- | --- |
| Letters | show only sessions and machines with that in their name |
| A number | chooses the session with that number |
| ↑ and ↓ | choose another |
| ↩ | goes to the chosen one, in this window |
| ⌘↩ | opens it in a new window |
| ⌘R | renames it |
| ⌘⌫ | ends it, after asking if something runs in it |
| Tab | marks one of the buttons and tabs beside the list; ↩ or Space presses it |
| Esc | clears what you typed, then closes |

Machines on
your Tailscale network that you haven't used yet are at the end, with
**Connect**: it goes to the session that is open in a window there, or else to
the one with the most panes. A new one is started only if the machine has none.
The sidebar lists sessions by itself, under the tabs.

A tab says what it is about: an agent's conversation or the folder. It names a
machine only if that isn't the window's, for example after `ssh` in a pane, and then
has the machine's symbol before the name. A tab with an agent shows the agent there.

The symbol beside the name shows what the machine is, as its server reports it: a
laptop, Mac mini, Mac Studio, desktop, server or cloud machine. To choose another,
use **Icon** in the context menu of its name. A machine reached with `ssh` has the
same symbol if Conterm X knows it by that name. Otherwise its name decides, as with
`old-laptop`, and one that says nothing is shown as a globe.

### Whether Tailscale is connected

If this Mac uses [Tailscale](tailscale.md), its mark is in the bar beside the bell:

| The mark | Means |
| --- | --- |
| As it is | Connected |
| Dots that come one by one | Connecting |
| Struck through | Not connected: off, signed out, waiting for an admin's approval, or without a network |

Click it to see how things stand, with a button that turns Tailscale on or signs
in again. Below are your other machines. Click one that is ready to go to its
sessions; for one that is offline it says when it was last seen.

## The command palette

⌘K opens one field that finds commands, sessions, hosts, files and settings.
Type a few letters, choose with ↑ and ↓, and press ↩.

Without a mode, what you type is looked for in:

- the commands of the app, and your own from [init.lua](init.md), which come
  first
- the hosts in `~/.ssh/config`
- files in the folder of the pane: up to 8, from the 200 that changed last.
  Choosing one types its path, or opens it if the pane is an editor. Hidden
  files are left out
- your shell history: up to 8 lines. **Choosing one runs it in this pane**, or
  in a new tab if the pane isn't a terminal
- settings, up to 8. A setting that is on or off changes there and then; others
  open their page

Sessions are found too, by their name or their machine.

Before you type, the commands you use most are in a row under the field. ← and →
go along them, ↓ goes into the list below, and ↑ from its first row goes back.
The list starts with agents that need you, then other sessions that run, then
every command.

### Its lists

With the palette open, ⌘1 to ⌘6 choose a list. Each is also a command:

| Key | List | What it holds, and what ↩ does |
| --- | --- | --- |
| ⌘1 | Sessions | opens the [switcher](sessions.md), with every session by its machine |
| ⌘2 | Panes | each pane of each window. Goes to it |
| ⌘3 | Agents | agents that need you, then those that work, then the rest. Goes to it |
| ⌘4 | Shell History | the last 500 lines of `~/.zsh_history` and `~/.bash_history`. Runs the line in this pane |
| ⌘5 | Machines | those with Conterm X, on Tailscale or used before: goes to their sessions. Then recent hosts and those in `~/.ssh/config`: runs `ssh` in a new tab, or with ⌥↩ goes to the sessions there |
| ⌘6 | Clipboard | what you copied in Conterm X. Pastes it |

Three more lists open with a command or a key of their own: Tab Groups,
Favorites (⇧⌘K) and Run in All Terminals (⇧⌘I). Esc goes back a level, then
closes the palette.

The history and the list of hosts are read once each time the app runs. A line
or a host added since is there after the next launch.

Settings › Command palette puts the commands in another order and hides those
you don't need. A hidden command keeps its shortcut.

### Favorites

⇧⌘K shows commands you saved. Type a command and press ↩ to save it; choose one
and press ↩ to run it in the pane. ⌘⌫ removes one. There is room for 20.

### Clipboard history

Tools › Clipboard History has the last 40 things you copied from a pane. ↩ puts
one back on the clipboard and pastes it, without pressing Return for you. It is
kept in memory only, so it is empty after you quit. Clear History empties it at
once. What you copy in other apps isn't in it.

## Run in all terminals

⇧⌘I runs one command in every pane of every window that is at its prompt.

1. Press ⇧⌘I and type the command.
2. Look at the line that says where it goes, such as "5 terminals in 3 tabs, 2
   windows."
3. Press ↩. The panes are looked at once more at that moment.

A pane is taken if its shell is waiting at the prompt, or if it holds a
connection by `ssh`, `mosh` or `et`. **The far end of a connection is assumed to
be at a prompt**, since this Mac can't see it. Panes with an agent, an editor or
any other program are left alone and listed under Skipped, with what is running
in them. "No terminal is at a prompt." means that none was left.

## Find

⌘F searches the pane, with all it has scrolled. The field shows which match you
are at, as "3 of 12".

| Key | What it does |
| --- | --- |
| ↩, ↓ or ⌘G | next match |
| ↑ or ⇧⌘G | previous match |
| ⌘E, in the pane | searches for the selected text |
| Tab | in a pane with an agent, marks a side of the switch below; Space chooses it |
| Esc | closes the field |

In a pane with an agent whose conversation Conterm X can read, a switch in the
field searches the conversation instead of the screen. In a files block, ⌘F
narrows the list to the names that match. Going to another pane closes the
field.

⌘↑ and ⌘↓ go from prompt to prompt instead, which is a quick way back to the
start of a long output. They need shell integration.

## The quick terminal

⌃ and the backtick key together open a terminal from any app. It slides down
under the menu bar of the screen the pointer is on. Press the same keys again,
press ⌘W, or click elsewhere to put it away. Its shell runs on, and you find it
as you left it, also after a relaunch. If its shell ends, the next press starts
a new one.

It is one terminal, so it has no tabs, splits, find or palette, and their keys
do nothing in it.

Settings › General changes the key or turns it off. If macOS or another app has
the key you choose, Settings says "Another app or macOS has this key. Pick a
different one."

## The menu bar item

The X in the menu bar shows the number of agents that are waiting for you. Its
menu lists the agents, those that need you first, then the windows. Choose one
to go to it. Settings › General › Show in the menu bar turns it off.

The Dock icon's menu has New Window, New Tab, and up to eight agents that wait
for you.

## Themes

Settings › Theme sets the colours. Pick a theme and every terminal changes at
once. The filter finds one by name.

- **Match macOS**, under Settings › Appearance › Light or dark, uses one theme for
  light and one for dark, and changes with the Mac. Choose the two under Theme.
- **Apply to: Front window** gives only that window a theme. Use the shared
  theme takes it back.
- **Use colors from the config file** leaves the colours to your
  [configuration file](settings.md#the-configuration-file).

To add a theme of your own, put a file in `~/.config/conterm-x/themes`. The
file's name is the theme's name, and one with the name of a theme that came with
the app takes its place:

```
background = #101418
foreground = #d8dee4
cursor-color = #d8dee4
selection-background = #2a3440
palette = 0=#1b2026
palette = 1=#e06c75
palette = 2=#98c379
```

`background` and `foreground` are needed, as `#RRGGBB`. Only keys for colours
are read. The folder is read each time you open Settings › Theme.

## Accessibility

VoiceOver reads a terminal as a text area: what is on the screen, by line, word
or character, what is selected and where the cursor is. It is told when the
terminal it is on prints something. Scrolled back, it reads what then shows.

These settings of macOS are followed:

| Setting | What it changes |
| --- | --- |
| Increase contrast | lines around buttons, panels and panes, stronger text, and panels you can't see through |
| Reduce transparency | solid backgrounds in place of glass |
| Reduce motion | no movement as things open and close |

The buttons of a question, of the palette's lists and of the find field, the tabs
in the list of sessions and the moments of a timeline can be reached [with the
keyboard](shortcuts.md#inside-a-part-of-the-window), whether or not Keyboard
navigation is on in System Settings. Tab Groups in the palette need it on. The size of tabs, menus and panels is under
Settings › Appearance › Interface size.

## When something isn't as it should be

| What you see | What to check |
| --- | --- |
| ⌘↑ goes to the program instead of the last prompt | the shell doesn't report its prompts. A shell inside `ssh` often doesn't |
| No "Done" and no notification after a long command | the same, or Command alerts is off in Settings › Notifications |
| The pill doesn't name a command after `ssh` | the prompt there ends in a sign that isn't known as one of a shell; see [SSH](ssh.md#ssh-typed-in-a-pane) |
| ⇧⌘T does nothing | ten seconds have passed, or you closed a window, whose session runs on |
| Zoom Pane is dimmed | the tab has one pane |
| The quick terminal's key does nothing | the quick terminal is off, or its key is taken: see Settings › General |
| A theme of yours isn't listed | it lacks `background` or `foreground`, or they aren't `#RRGGBB` |
| A new command isn't in the palette's history | the history was read before it. Relaunch the app, or use the shell's own search |
