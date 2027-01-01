# Actions

An action is something the app can do, under a name you can use in a key, a
script or an action of your own. This page lists those that come with the app.
To write your own, see [Actions and keys](init.md).

## Run one

**With a key.** In `~/.config/conterm-x/init.lua`:

```lua
cx.bind("cmd+shift+n", "next-agent")
cx.bind("ctrl+a > z", "zoom")          -- ctrl+a, then z
```

The file is read again when you save it. Such a key goes before the app's own.

**In an action of your own.** `cx.app` runs one from Lua:

```lua
cx.action("Tests beside", function()
  cx.app("split-right")
end)
```

**From a shell or script:**

```sh
cx do --action all-tabs
```

An action of your own in `init.lua` with the same name goes before it.

An action works on the window in front and its active pane, not on the pane the
command runs in. **It does nothing if no window is open**, not even
`new-window`. To act on one particular pane, use the commands of `cx`, such as
`cx split` and `cx zoom`; see [Commands](commands.md).

## Windows, tabs and sessions

| Name | What it does | Key |
| --- | --- | --- |
| `new-window` | opens a window with a new session | ⌘N |
| `new-tab` | opens a tab | ⌘T |
| `close` | closes the pane; with one pane left, the tab; with one tab left, asks to end the session | ⌘W |
| `close-window` | closes the window | ⇧⌘W |
| `undo-close` | brings back the tab, pane or session closed last, for ten seconds | ⇧⌘T |
| `next-tab` | goes to the next tab | ⇧⌘] |
| `previous-tab` | goes to the previous tab | ⇧⌘[ |
| `all-tabs` | shows all tabs, or goes back | ⇧⌘\ |
| `rename-tab` | asks for a name for the tab | |
| `rename-session` | asks for a name for the session | |
| `sessions` | shows every session by its machine, to go to one | ⇧⌘O |

## Panes

| Name | What it does | Key |
| --- | --- | --- |
| `split-right` | opens a pane to the right | ⌘D |
| `split-down` | opens a pane below | ⇧⌘D |
| `files` | shows [files](files.md#the-files-block) beside the pane, or goes there and back | ⇧⌘E |
| `editor` | the same for [Neovim](neovim.md) | ⌥⌘E |
| `review` | shows [what an agent changed](agent-status.md#review-what-an-agent-changed) beside the pane, or goes there and back | ⇧⌘R |
| `todo` | shows [what there is to do](todo.md) beside the pane, or goes there and back | ⇧⌘L |
| `checks` | shows [whether it works](checks.md) beside the pane, or goes there and back | ⇧⌘U |
| `browser` | shows [a page or a document](browser.md) beside the pane, or goes there and back | ⇧⌘B |
| `pane-left` | goes to the pane on the left | ⌥⌘← |
| `pane-right` | goes to the pane on the right | ⌥⌘→ |
| `pane-up` | goes to the pane above | ⌥⌘↑ |
| `pane-down` | goes to the pane below | ⌥⌘↓ |
| `resize-left` | moves the divider to the left | ⌃⌘← |
| `resize-right` | moves the divider to the right | ⌃⌘→ |
| `resize-up` | moves the divider up | ⌃⌘↑ |
| `resize-down` | moves the divider down | ⌃⌘↓ |
| `zoom` | lets the pane fill the tab, or goes back | ⇧⌘↩ |

## In the terminal

| Name | What it does | Key |
| --- | --- | --- |
| `find` | opens find | ⌘F |
| `clear` | clears the screen and what has scrolled | |
| `previous-prompt` | scrolls to the prompt before; needs shell integration | ⌘↑ |
| `next-prompt` | scrolls to the prompt after; needs shell integration | ⌘↓ |
| `bigger-text` | makes the text bigger | ⌘= |
| `smaller-text` | makes the text smaller | ⌘- |
| `actual-size` | goes back to the size in your settings | ⌘0 |

## Lists and panels

| Name | What it does | Key |
| --- | --- | --- |
| `palette` | opens or closes the command palette | ⌘K |
| `history` | shows your shell history | |
| `clipboard` | shows what you copied from terminals | |
| `hosts` | lists machines to connect to | |
| `agents` | opens or closes the [agents panel](agent-status.md#the-agents-panel) | ⇧⌘A |
| `next-agent` | goes to the next agent that needs you | |
| `notifications` | shows the notifications | |

## The app

| Name | What it does | Key |
| --- | --- | --- |
| `quick-terminal` | opens or hides the [quick terminal](window.md#the-quick-terminal) | ⌃ and backtick, from any app |
| `settings` | opens Settings | ⌘, |
| `reload` | reads the [configuration file](settings.md#the-configuration-file) again | ⇧⌘, |

## An example

Keys that work like those of a program with a prefix: press ⌃A, let go, then
press the second key.

```lua
cx.bind("ctrl+a > c", "new-tab")
cx.bind("ctrl+a > n", "next-tab")
cx.bind("ctrl+a > p", "previous-tab")
cx.bind("ctrl+a > z", "zoom")
cx.bind("ctrl+a > w", "all-tabs")
```

And a tab for working on a project, opened by one key:

```lua
cx.action("Project", function()
  cx.app("new-tab")
  cx.sleep(0.5)
  cx.app("files")
end)
cx.bind("cmd+shift+o", "Project")
```

`cx.app` doesn't wait until the app is done, hence the pause.

## An action with a name that is taken

If an action in your `init.lua` has the name of one of these, a key bound to
that name runs yours. `cx.app` always means the app's own. That way you can add
to one:

```lua
cx.action("new-tab", function()
  cx.app("new-tab")
  cx.app("rename-tab")
end)
```

The menus and the app's own keys go on doing what they did.

## When it doesn't work

| Message | What it means |
| --- | --- |
| `init.lua:4: there is no action “nope”` | from `cx config check`: a key names something that is neither here nor in the file |
| `cx: there is no action “nope” in init.lua` | from `cx do --action`: the name is neither on this page nor in your file |
| `cx.app: “nope” is not one of …` | the name is wrong. All names follow |
| `cx.app: the app is not running` | the app has to be open on this machine. It isn't started for an action |

An action that can't do anything at the moment is silent, such as `zoom` in a
tab with one pane, or `next-agent` when none waits.
