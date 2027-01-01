# Sessions

A window is a session with a name. Close it and open it again later, tabs and
splits included.

## Start one

`⌘N` opens a window with a new session. From a shell, `cx new` starts one that no
window shows:

```sh
cx new build --cwd ~/app -- make      # a name, a folder, a command to run in it
```

It prints the ID of the new pane. The command is typed into a shell, so the shell
is still there when the command ends, with its output above the prompt.

## Find and open one

⇧⌘\ shows them all, by the machine that keeps them; see [All tabs at a
glance](window.md#all-tabs-at-a-glance). With the tabs at the side, they are
listed under the tabs too. Click one, and the window goes over to it. What the
window showed before runs on. To have both, right-click and choose **Open in New
Window**. **Sessions** in `⌘K` leads to the switcher as well. That also has those
in which nothing runs any more. Those start again when you open them.

A session opens at the tab and pane that were last worked in, from whichever
machine that was. A tab in it with [news](agent-status.md#where-a-sound-came-from)
glows, and a click on the message itself goes to its pane.

What was last seen of a session fills the window at once, out of focus, and its
terminals take over when all of them show their screens. For one on another
machine that takes a moment. Esc calls it off.

The last three sessions a window went over from stay at hand for half an hour, also
those on other machines. Going back to one takes no longer than changing tabs.
Meanwhile its terminals have no say in how large the shells are for other devices.

Each has a [number and a name](#tell-them-apart) to tell it by.

A window you opened and leave without a key typed in it doesn't leave a session
behind. One where anything was used, named or split does, and so does one whose
shell took more than five seconds to be ready.

Quitting the app ends none of them. The windows that were open come back when you
open it again after Quit Completely, unless you turn that off in Settings ▸ General.

```sh
cx sessions                           # all of them
cx open build                         # show one in the app
```

## Tell them apart

A session gets a number when it is made: the lowest that is free on its machine. It
keeps it until it is ended, and has the same one on every Mac and phone that shows
it. The number is before its name in the switcher, in [All
Tabs](window.md#all-tabs-at-a-glance), in the sidebar and under the name of the
machine at the left of the tabs.

Without a name of its own, a session goes by what is in it: an agent's
conversation, what was last done in it, or the folder. To give it one, choose it
in the switcher and press ⌘R, or point at its name in All Tabs and click the
pencil. Type the name and press ↩. An empty one takes it away again. **Rename
Session** in `⌘K` does it for the session of the window.

Both can stand for the session in every command. Panes can have names as well:

```sh
cx open 2                             # by its number
cx rename 2 "nightly build"
cx label $CX_PANE tests               # from now on `cx run tests '…'` works
cx label tests                        # without a name, takes it away
```

## Change how it is arranged

The server keeps each session's tabs and splits, so these work whether or not a
window shows it:

```sh
cx tab -s build -- htop               # a new tab
cx split $P --down                    # a pane below another
cx swap $P $Q                         # two panes trade places
cx move $P $Q                         # beside another pane, from any tab
cx move $P                            # into a tab of its own
cx resize $P right 10                 # moves the divider by a tenth
cx layout build                       # prints it all as JSON
```

A window that was closed or out of reach takes over what was changed meanwhile.

## Go back

Every change to the layout has a number and is kept, with who made it:

```sh
cx timeline build                     # what happened, and when
cx undo build                         # take back the last change, or cx redo
cx branch build --at 1h               # another session, as this one was then
```

A pane that was closed comes back with its history. See
[`cx undo`](commands.md#cx-undo) for what does and doesn't.

In the app, **File ▸ Session Timeline** lists the same, newest first, with buttons
to undo and redo. Point at a line, or go to it with ↑ and ↓, and choose **Branch**
or press ↩ to open a session that
begins as this one was then.

## Show it in two places

Several terminals can show one pane: two windows, a phone, `cx attach` in another
terminal. All see the same and all can type. It is as high as the one used last
and as wide as the narrowest; a lower one shows the end of the screen.
Type, click or turn the wheel in one to make it the one in use.

Two windows can show one session too, also on two Macs: open it from the
palette on the other. Each tells the server only what was changed in it, so both
end up the same and neither undoes the other.

## End it

| You | Its shells |
| --- | --- |
| Close a pane or tab | End, after ten seconds in which `⇧⌘T` brings them back |
| Press `⌘W` in a session's last tab, or choose End Session | End, also after ten seconds. Conterm X asks first, and the window goes back to the session you left last |
| Close a window, or quit | Keep running |
| Run `cx kill PANE` | That one ends |
| Run `cx end SESSION` | All in it end, on every machine they run on |
| Type `exit` | That one ends |

A session is gone once its last shell has ended. What a restart does is under
[Restarts and crashes](restore.md).
