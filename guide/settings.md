# Settings

⌘, opens Settings. Changes apply at once, unless the setting says that the app
has to be relaunched.

You can also find a setting by name in the [command
palette](window.md#the-command-palette): press ⌘K and type part of it. One that
is on or off changes right there; the others open their page.

This page lists every setting. The terminal itself has many more, which are in a
text file; see [The configuration file](#the-configuration-file) at the end.

## General

| Setting | What it does | Default |
| --- | --- | --- |
| Restore windows | opens your windows again at the next launch, with their tabs and panes, where they were | on |
| Stay in the background | With its last window closed the app [stays in the Dock](window.md#running-in-the-background) and tells you when an agent needs you. Off: it quits | on |
| Show in the menu bar | shows the X in the menu bar, with the agents that wait for you | on |
| Quick terminal | lets a key open [the quick terminal](window.md#the-quick-terminal) from any app | on |
| Quick terminal shortcut | that key. Click it and press another; Esc keeps the old one, and Reset brings back the default | ⌃ and backtick |
| Sound effects | plays a sound for things you do and for agents that need you | on |
| Volume | how loud, 10 to 100 percent | 100 % |
| Permissions | opens a panel with what the programs in your terminals may do on this Mac, and helps to allow it; see [Security and privacy](security.md#what-macos-asks-about) | |
| Launch animation | plays the opening animation. Play shows it now | on |
| Welcome guide | Open goes through the first steps again | |
| Check for updates automatically | looks once a day and offers a new version in the toolbar. It is never installed unasked | on |
| Check for updates now | looks now | |
| Back up… | saves your setup in one file | |
| Restore a backup | brings it back from such a file. The app has to be relaunched for it | |

The settings for updates are there only in copies that can update themselves.

What survives a restart is described in [Restarts and crashes](restore.md).

### What a backup holds

The file is named `ContermX-` and the date, with `.contermbackup` at the end. It
has:

- your settings, open windows and tab groups;
- `~/.config/conterm-x/config` and `~/.config/ghostty/config`;
- `init.lua` and other Lua files beside it;
- what is in the folders `themes`, `plugins` and `blocks`, without hidden files.

Restoring asks first, then replaces files of the same name and leaves others
where they are. A backup holds code that Conterm X will run, so restore only
those you trust.

## Appearance

| Setting | What it does | Default |
| --- | --- | --- |
| Light or dark | Light, Dark or Match macOS, for windows and panels. Match macOS also uses one theme for light and one for dark; choose the two under Theme | Dark |
| Window material | what is behind the panes: Glass, Blur or Solid. Glass uses more GPU and battery than Blur | Blur |
| Hide the desktop behind | covers more of what is behind the window, 0 to 100 percent. Not used with the Solid material, which hides all of it | 0 % |
| Solid background behind text | gives the terminals a solid ground, for text that is hard to read over the desktop. With the Solid material they have one anyway | off |
| Interface size | the size of tabs, menus and panels, 85 to 125 percent. The text in terminals has its own size | 100 % |
| Pane corners | how round the corners of panes are, 0 to 24 points | 12 pt |
| App icon | one of seven, in the Dock and the app switcher while Conterm X runs. Finder, and the Dock after you quit, show the standard one | Standard |

## Theme

| Setting | What it does | Default |
| --- | --- | --- |
| Use colors from the config file | leaves the colours to the configuration file, and removes the theme the app wrote there | off |
| Apply to | All windows, or the Front window only | All windows |
| Match macOS light and dark | for the front window only: gives it one theme for light and one for dark | off |
| Choose the theme for | Light or Dark, while the theme goes with macOS: which of the two the next pick is for | |
| The themes | sets the colours. The filter finds one by name | Conterm X |

How to use them, and how to add your own, is in [The
window](window.md#themes).

## Tabs

| Setting | What it does | Default |
| --- | --- | --- |
| New tabs open | what `⌘T` shows: a terminal, the files, or a plugin that needs nothing to begin with. When it can't be opened you get a terminal | Terminal |
| Layout | Tabs on top or Tabs in sidebar; see [The window](window.md#where-tabs-are-shown) | Tabs on top |
| Show tabs as numbers | shows only a number for each tab | off |
| Fit tabs to titles | makes each tab as wide as its name. Not used with numbers | on |
| Hide the sidebar automatically | hides it until the pointer is at the left edge. For Tabs in sidebar | off |
| Layout button | shows a button in the toolbar that goes to the other layout. It is also under View ▸ Layout | on |

## Terminal

| Setting | What it does | Default |
| --- | --- | --- |
| Font | the font of the terminals. Written to the configuration file as `font-family` | System default |
| Font size | 8 to 32 points. Written as `font-size` | 13 pt |
| Pane title | keeps a pill at the top of each pane, with its folder or machine while nothing goes on | on |
| Arrow keys for vim and tmux | sends arrow keys with ⇧, ⌥ or ⌃ to programs. Turn it on if they do nothing there, mostly over `ssh`. ⇧ and an arrow then no longer selects text | off |
| Wait before typing a command | how long after a tab was opened to run something its command is typed, 0 to 3 seconds. Raise it if a slow shell misses the command | 0.6 s |
| Native Neovim | the app draws the panes of the [Neovim](neovim.md) block. Off, they are terminals | on |
| Redraw only on new output | saves battery. Turn it off if fast scrolling tears. Relaunch the app to apply it fully | on |

## Agents

| Setting | What it does | Default |
| --- | --- | --- |
| Claude Code | shows what it does in its pane. Adds hooks to `~/.claude/settings.json` | off |
| Codex | the same, in `~/.codex/hooks.json`. Codex asks you to trust them | off |
| opencode | the same, with a plugin | off |
| Gemini CLI | the same, in `~/.gemini/settings.json` | off |
| Show what agents run | shows the commands, files and searches of an agent in small bubbles beside its pill | on |
| Let agents use terminals | tells Claude Code and Codex about `cx`, with a skill and a hook; see [AI agents](agents.md) | off |

These switches show what is in the agents' own files at the moment. More is in
[Agents at work](agent-status.md).

## Machines

| Setting | What it does | Default |
| --- | --- | --- |
| Tailscale | signs this Mac in to your Tailscale network, or out | |
| Connect my machines automatically | finds your machines on Tailscale, shows their sessions, and opens this Mac to them; see [Tailscale](tailscale.md#connect-them-automatically) | off |
| Open to my devices over Tailscale | lets your other machines reach the sessions here | off |
| Add to iPhone or iPad | shows a code to scan with the app there | |
| Start the server at login | your sessions can be reached before Conterm X is opened | off |
| Your machines | the ones on your network, with a button to connect to each | |

A machine in the list is ready, online but not open to your devices, or offline.
How to set this up is in [Tailscale](tailscale.md), and for phones in [iPhone
and iPad](phone.md).

## Plugins

| Setting | What it does | Default |
| --- | --- | --- |
| Install a plugin | fetches one from a git repository and shows what it asks for; nothing is installed until you allow it | |
| Installed | each plugin with what it may do and where it is from, and buttons to update and remove it | |

An update that asks for nothing new goes ahead at once. One that needs more asks
first. See [Find and install plugins](find-plugins.md).

## Notifications

| Setting | What it does | Default |
| --- | --- | --- |
| Command alerts | shows in the pill how a command ended that failed or took long, and notifies you when one ends while you are elsewhere. Needs shell integration | on |
| Highlight a pane that needs you | turns the pane's border amber while its agent waits | on |
| Badge on the Dock icon | shows how many agents wait for you, those in sessions without a window included | on |
| Summary when you return | shows what happened while you were in other apps | on |
| Away for at least | after how long there is a summary, 1 to 24 hours | 3 hours |

With the summary off, nothing is recorded for it either.


## Command palette

The page lists the commands of the palette. Move one up or down to change its
place, or hide it. A hidden command keeps its shortcut. **Show all** brings the
hidden ones back, and **Reset order** the order the app came with. Open in VS
Code is hidden to begin with.

## Shortcuts

A list of the app's keys to look things up in. They can't be changed here; see
[Keyboard shortcuts](shortcuts.md) for how to do that.

## Advanced

| Setting | What it does | Default |
| --- | --- | --- |
| Config file | opens the configuration file. Under More are Show in Finder, Link to Ghostty config and Reset to defaults | |
| Reload | reads the configuration file again | |
| Ignore the config file | uses the built-in defaults instead, to see whether the file causes a problem. The file isn't changed | off |
| Edit config | an editor for the file. Save, then Reload | |
| Diagnostic logging | writes more to the log, to help find a problem | off |
| Log file | shows `~/Library/Logs/ContermX/conterm.log` in the Finder | |

## About

The version of the app and its parts, the licence and credits.

## The configuration file

The terminal in Conterm X is Ghostty's engine, and it is set up with the same
kind of file. Font, cursor, padding, scrollback, colours and what the mouse does
are all in there:

```
~/.config/conterm-x/config
```

If there is none, the app makes one with comments in it. Each line is a name, an
equals sign and a value, and a line that starts with `#` is a comment:

```
font-family = JetBrains Mono
font-size = 14
window-padding-x = 12
scrollback-limit-bytes = 100000000
keybind = super+shift+home=scroll_to_top
```

The names are those of Ghostty, whose
[reference](https://ghostty.org/docs/config/reference) describes them all. Those
about Ghostty's own windows, tabs, splits and quick terminal have no effect
here, except the ones in the next table.

To make a change:

1. Open the file from Settings › Advanced, or in any editor.
2. Change it and save.
3. Press ⇧⌘,. All open terminals take over what can change while they run.

The file isn't read by itself when you save it. `init.lua`, which is for
[actions and keys](init.md), is another file, and that one is.

### What the app sets differently

These differ from Ghostty's defaults. Your file can change them:

| Name | In Conterm X |
| --- | --- |
| `macos-option-as-alt` | `true`: ⌥ works as Alt in the terminal |
| `copy-on-select` | `clipboard`: selecting text copies it |
| `window-padding-x` | `8` |
| `window-padding-y` | room for the pill at the top, `6` at the bottom. Yours counts too, but the room for the pill stays, and `window-padding-balance` is off, as long as there are pills |
| `background-opacity` | `0.70` with a dark tint and `0.82` with a light one. `1` with Solid background behind text, the Solid material, or Reduce Transparency in macOS |
| the colours | those of the theme Conterm X, unless the file has colours of its own |

These decide in which folder a new terminal starts, and are on:
`window-inherit-working-directory`, `tab-inherit-working-directory` and
`split-inherit-working-directory`. With one off, `working-directory` counts.

### What your file can't change

The app sets these after your file:

| Name | Why |
| --- | --- |
| `shell-integration`, `shell-integration-features` | the app needs to know about prompts, folders and commands |
| `selection-word-chars` | so that a double-click selects what you expect |
| `window-vsync` | `false` while Redraw only on new output is on |
| `keybind` for Esc, ⌃ with a letter, and a few more | programs get the plain codes they expect; see [Keyboard shortcuts](shortcuts.md#keys-in-the-configuration-file) |

The theme you pick in Settings is written at the end of the file, between two
marked lines. **What is between them is replaced each time**, and since it is
last, it goes before colours further up. To use your own colours, turn on
Settings › Theme › Use colors from the config file.

### Use your Ghostty settings

Conterm X doesn't read the file of Ghostty unless you ask it to. Settings ›
Advanced › Link to Ghostty config puts one line at the top of yours:

```
config-file = ~/.config/ghostty/config
```

What is in your file then goes before what is in the other. You can write such
lines for files of your own too, to keep a part of your settings apart. With a
`?` before the path, it doesn't matter if the file isn't there.

Linking and Reset to defaults first save your file as `config.backup.` with the
date and time, in the same folder.

## When a setting has no effect

| What you see | What to do |
| --- | --- |
| A change to the file does nothing | press ⇧⌘,. Then see whether Ignore the config file is on in Settings › Advanced |
| Colours in the file do nothing | a theme from Settings goes before them. Turn on Use colors from the config file |
| A key in the file does nothing | it is for something the app does itself. Use [init.lua](init.md) |
| The app looks wrong since a change | turn on Ignore the config file. If that helps, the cause is in the file |
| One line seems to be ignored | turn on Diagnostic logging, reload, and look for `config diagnostic` in the log file. The lines after it say what is wrong |
