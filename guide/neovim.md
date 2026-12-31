# Neovim

The `nvim` block runs Neovim in a pane, and the app draws it: text, cursor,
command line, messages, completions and tabs. It is your own Neovim, with your
configuration and plugins, on this Mac or on any machine you can reach. Like a
shell, it goes on in the server when its window closes.

A Mac without Neovim uses the one that comes with the app, version 0.13. It reads
the same configuration, `~/.config/nvim`, and is plain Neovim if you have none. It
isn't in the `PATH` of your shells. Once you install one yourself, that one is used.

Yours can be of version 0.10 and later; an older one is shown as a terminal. On Linux
it has to be installed. Where there is none, the pane says how to do that, and goes
on with your file when you press Return after it.

## Open it

⌥⌘E opens it beside the pane you are in, for its folder. When the tab has one, the
key goes to it, and pressed in Neovim it goes back to where you were. In a [files
block](files.md#the-files-block) it opens the file that is selected; there ↩ and a
double-click do too. It is also in the File menu, in ⌘K as **Neovim**, and with a
right-click on the plus in a tab of its own.

A file that a program names in a terminal, such as `src/main.go:40`, opens at
that line with a ⌘-click. A folder, or a file that is no text, is shown in the
files block.

From a terminal:

```sh
cx edit main.go:40
cx edit main.go main_test.go
cx -S ts://studio nvim '~/app' -s work
```

`cx edit` uses the Neovim of the tab, if there is one. With `--wait` it opens a new
one and comes back when that is closed, which is what programs want of an editor:

```sh
export EDITOR='cx edit --wait'
```

A folder opens in whatever your configuration shows folders with. To have ⌘T
open it in place of a terminal, see Settings › Tabs › New tabs open.

A Neovim that you start in a shell yourself stays in that terminal.

## Keys of the Mac

Every key goes to Neovim as in a terminal. These work too, in every mode:

| Key | What it does |
| --- | --- |
| ⌘C, ⌘X and ⌘V | copy, cut and paste, with the Mac's clipboard |
| ⌘A | selects everything |
| ⌘Z and ⇧⌘Z | undo and redo |
| ⌘S | writes the file |
| ⌘F | begins a search, as `/` does |
| ⌘← and ⌘→ | the start and the end of the line |
| ⌘↑ and ⌘↓ | the start and the end of the file |
| ⌘⌫ | deletes to the start of the line, while you insert |
| ⌘+, ⌘− and ⌘0 | larger, smaller and normal text |

A mapping of your own for such a key, `<D-s>` for example, goes first. That
doesn't hold for the shortcuts of the app itself, such as ⌘T, ⌘W and ⌘K.

## What the app draws

- **Scrolling** follows the trackpad by less than a line, and `<C-d>` and the like
  glide. With Reduce Motion they jump.
- **The command line** is at the bottom, with as many rows as `cmdheight` gives it.
  Completions of commands are in a list above it, which can be clicked.
- **Messages** that fit are in that row. Longer ones, and the output of commands such
  as `:ls`, are in a panel that scrolls and whose text can be selected. The next key
  you type closes it. Nothing asks you to press Enter.
- **Questions**, such as those of `:confirm`, have a button for each answer. Their
  letters work as well.
- **Tabs** are a row at the top, when `showtabline` wants one. A `tabline` of your own
  or of a plugin is drawn as it is, and can be clicked.
- **The other mouse button** opens Neovim's own menu, `PopUp`, as a menu of the Mac.

What a plugin draws itself, for example the command line of noice.nvim or the
tabs of bufferline.nvim, looks as it does in a terminal.

The font, its size and the colours that Neovim's scheme leaves open are those of
the [terminals](settings.md#terminal).

## On another machine

⌥⌘E in a pane that is on another machine opens the Neovim of that one, also after
an `ssh` that you [typed there](ssh.md#ssh-typed-in-a-pane).

What you copy there, with `"+y` for example, is on this Mac's clipboard too. The
other machine never reads this Mac's clipboard: ⌘V sends it what is there. In
the [configuration file](settings.md#the-configuration-file),
`clipboard-write = deny` keeps copies from arriving.

Files that you drop on the editor are copied to the machine and opened.

## As a terminal

While somebody else looks at the same Neovim in a terminal, from a phone or with
`cx attach`, the app shows all of it as that terminal does. Once you are alone
again, it is back as described here.

**Show Neovim as a Terminal** in ⌘K shows the terminal of one pane, and **Show
Neovim as an Editor** goes back. What is open stays open. Settings › Terminal ›
Native Neovim turns the editor off for all panes.

If Neovim has a question before it has started, for instance about a swap file,
the pane shows its terminal, where you can answer. A mistake in your
configuration is shown in the editor.

## What isn't saved

A dot after the name in the pane's title and the tab says that there are changes
you haven't saved. Close the pane or its tab, and you are asked whether to save
them. Closing the window ends nothing: Neovim goes on, and is there as you left it
when you open the session again.

When something else changes a file you have open, an agent for example, the new
text is there within a second, unless you have changed it too or have turned
`autoread` off.

## From a script

`cx nvim` with the name of a method uses the Neovim of the tab, or the only one
there is:

```sh
cx nvim open main_test.go 40
cx nvim files                           # what is open, and which isn't saved
cx nvim selected                        # the text you have selected, and where
cx nvim lines 30 50
cx nvim replace 31 31 'const limit = 20'
cx nvim replace 1 1 '# Notes' file=notes.md
cx nvim replace 5 5 -- port=8080        # after -- it is text, whatever is in it
cx nvim command 'set number'
cx nvim save all
cx nvim quit                            # refuses while something isn't saved
cx nvim quit save=on
```

`lines` and `replace` are about the file in front, or about another that is open
if you name it. `lines` includes what isn't saved yet, and `replace` changes the text without saving
it, so that `u` takes it back. How to read the state and wait for the
event `saved` is in [Blocks](blocks.md).
