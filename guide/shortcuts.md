# Keyboard shortcuts

These are the keys the app comes with. You can add keys of your own, and give a
key listed here another meaning, in [init.lua](init.md). Most of the list is
also in Settings › Shortcuts, or Help › Keyboard Shortcuts.

⌘ is Command, ⇧ Shift, ⌥ Option, ⌃ Control, ↩ Return and ⌫ Delete.

## Windows and tabs

| Key | What it does |
| --- | --- |
| ⌘N | new window |
| ⌘T | new tab |
| ⌘W | closes the pane; with one pane left, the tab; with one tab left, asks to end the session |
| ⇧⌘W | closes the window |
| ⇧⌘T | brings back the tab, pane or session closed last, for ten seconds |
| ⌘1 to ⌘9 | goes to tab 1 to 9 |
| ⇧⌘] and ⇧⌘[ | next and previous tab |
| ⇧⌘\ | shows all tabs, and goes back |
| ⇧⌘O | goes to another session or machine |
| ⌃⌘F | full screen |
| ⌘M | minimizes the window |

## Panes

| Key | What it does |
| --- | --- |
| ⌘D | splits to the right |
| ⇧⌘D | splits downwards |
| ⌥1 to ⌥9 | goes to pane 1 to 9 of the tab |
| ⌥⌘ and an arrow | goes to the pane on that side |
| ⌃⌘ and an arrow | moves the divider that way |
| ⇧⌘↩ | lets the pane fill the tab, and goes back |
| ⇧⌘R | [what an agent changed](agent-status.md#review-what-an-agent-changed) beside the pane; goes there and back |
| ⇧⌘L | [what there is to do](todo.md) beside the pane; goes there and back |
| ⇧⌘U | [the checks](checks.md) of the folder beside the pane; goes there and back |
| ⇧⌘B | [a page or a document](browser.md) beside the pane; goes there and back |
| ⇧⌘E | [files](files.md#the-files-block) beside the pane; goes there and back |
| ⌥⌘E | [Neovim](neovim.md) beside the pane; goes there and back |

## In a files block

| Key | What it does |
| --- | --- |
| ↑ and ↓, or the first letters of a name | selects |
| ↩ or ⌘↓ | opens it: a folder, a text in Neovim, anything else in its usual app |
| → and ← | into the folder, and out of it. ⌫ and ⌘↑ go out too |
| ⇧⌘G | types where to go |
| ⌘F | narrows the list |
| Space | shows and hides the preview |
| ⌘E | edits the file in Neovim |
| F2, ⇧⌘N and ⌘⌫ | renames, makes a folder, moves to the Trash |
| ⌘Z | takes back what was done last |

## In a browser

| Key | What it does |
| --- | --- |
| ⌘L | types an address, a port, the path of a file or words to look for; ↑ and ↓ choose from what is listed |
| ⇧⌘C | points at a part of the page to [say what should change](browser.md#point-at-what-should-change); again, or esc, ends it |
| ⇧⌘S | sends the notes to the agent |
| ⌘R | loads the page again; with ⌥ without what was kept of it |
| ⌥⌘I | the developer tools |
| ⌘[ and ⌘] | back and forward |
| ⌘F | finds on the page; ↩ and ⇧↩ go to the next and the one before |
| ⌘+, ⌘− and ⌘0 | larger, smaller, as it was |

## Text and search

| Key | What it does |
| --- | --- |
| ⌘C, ⌘V | copy and paste |
| ⌘A | selects all text of the pane |
| ⇧ and an arrow | makes the selection longer or shorter |
| ⌘F | finds in the pane |
| ⌘G and ⇧⌘G | next and previous match, while find is open |
| ⌘E | finds the selected text |
| ⌘↑ and ⌘↓ | previous and next prompt; needs shell integration |
| ⌘Home and ⌘End | top and bottom of the pane |
| ⌘Page Up and ⌘Page Down | a page up and down |
| ⌘J | scrolls to the selection |
| ⌘=, ⌘- and ⌘0 | bigger text, smaller text, and the size from your settings |
| ⇧⌘J | writes the pane's text to a file and pastes its path |
| ⌃⇧⌘J | writes the pane's text to a file and copies its path |

## At the prompt

| Key | What it does |
| --- | --- |
| ⌘← and ⌘→ | start and end of the line |
| ⌥← and ⌥→ | a word back and forward |
| ⌘⌫ | deletes to the start of the line |

These send the shell what it expects for the same thing (⌃A, ⌃E, Esc B, Esc F
and ⌃U), so a program that gives those another meaning does that instead.

## The app

| Key | What it does |
| --- | --- |
| ⌘K | command palette |
| ⇧⌘K | favorites |
| ⇧⌘I | runs a command in all terminals |
| ⇧⌘A | agents |
| ⌘, | settings |
| ⇧⌘, | reads the configuration file again |
| ⌘H and ⌥⌘H | hides the app, or the others |
| ⌘Q | closes the window; with the last one, the app [stays in the background](window.md#running-in-the-background) |
| ⌥⌘Q | quits completely |
| Esc | closes the palette, find, or an open panel; otherwise it goes to the program |
| ⌃ and backtick | the quick terminal, from any app |

## Inside a part of the window

In the command palette:

| Key | What it does |
| --- | --- |
| ↑ and ↓ | choose |
| ↩ | runs or opens the choice |
| ← and → | go along the suggestions, while one of them is chosen |
| ⌘1 to ⌘6 | sessions, panes, agents, history, machines, clipboard |
| ⌘⌫ | removes a favorite |
| Tab | on to the buttons beside the list, such as Clear History; Space or ↩ presses the marked one. Whatever you type still goes to the field |
| Esc | back a level, then closes |

In the view of all tabs, the arrows choose, ↩ or Space goes to a tab, ⌘W closes
it and Esc goes back.

In a [files block](files.md#the-files-block):

| Key | What it does |
| --- | --- |
| ↑ and ↓ | choose; with ⇧ several |
| ↩ or ⌘↓ | opens |
| ⌫ or ⌘↑ | goes to the folder above |
| Space | hides the preview, or shows it |
| ⌘F | narrows the list |
| ⌘E | opens the file in Neovim |
| F2 | renames |
| ⇧⌘N | makes a folder |
| ⌘⌫ | moves to the Trash |
| ⌘Z | takes back what was done last |
| ⌘C and ⌘V | copy files, and paste them into the folder |
| ⌘A | selects all |

In [Neovim](neovim.md#keys-of-the-mac), ⌘C, ⌘V, ⌘Z, ⌘S and others do what they do
in every Mac app.

In a session's timeline, ↑ and ↓ choose a moment and ↩ branches from it.

In a question about closing, ↩ confirms and Esc cancels. Tab goes through its
buttons, and Space presses the marked one.

## Who gets a key first

When you press a key with a terminal in front, it is offered in this order, and
the first that has a use for it takes it:

1. The palette, find, a question or a panel, if one is open.
2. Your keys in `init.lua`.
3. The app's own shortcuts, listed above.
4. The keys of a block, if the pane in front is one.
5. `keybind` lines in the [configuration
   file](settings.md#the-configuration-file), and the defaults of the terminal
   engine, Ghostty's.
6. The program in the pane.

So a key in `init.lua` goes before a shortcut of the app:

```lua
cx.bind("cmd+d", "split-down")
cx.bind("cmd+shift+d", "split-right")
```

The names are in [Actions](actions.md), and how to write your own is in
[Actions and keys](init.md). The menus go on showing the old key.

A key in `init.lua` rests while the palette or a panel is open, and while you
type in a text field of the app.

### Keys in the configuration file

A `keybind` line is for what the terminal itself does, such as sending text:

```
keybind = ctrl+shift+u=text:\x15
keybind = super+shift+home=scroll_to_top
```

There are two limits:

- **Actions about windows, tabs and splits do nothing there.** The keys Ghostty
  has for them by default do nothing either, such as ⌃Tab for the next tab or
  ⌘] for the next split. Use `init.lua`:

```lua
cx.bind("ctrl+tab", "next-tab")
cx.bind("ctrl+shift+tab", "previous-tab")
```

- **Esc, ⌃Space, ⌘⌫, ⌃[, ⌃\, ⌃] and ⌃ with a letter can't be changed there.**
  The app sets them after your file, so that programs get the plain codes they
  expect. `init.lua` can take these too, which keeps them from the program.

## What can't be changed

- Keys inside the palette, find, the view of all tabs and questions.
- ⌘↩ in a terminal does nothing, unless `init.lua` gives it a meaning.
- The quick terminal's key isn't set in `init.lua` but in Settings › General.
  It needs ⌘, ⌃ or ⌥, or has to be a function key.

## When a key does nothing

First see whether `init.lua` has a mistake in it:

```sh
cx config check
```

```
init.lua:4: there is no action “nope”
```

Then check these:

- A menu item that is dimmed has nothing to act on at the moment.
- `init.lua` may give the key another meaning, which goes before the app's.
- A `keybind` line gets a key only if the app has no use for it.
- Another app may have taken the key for the whole Mac. It then does nothing in
  any window.
