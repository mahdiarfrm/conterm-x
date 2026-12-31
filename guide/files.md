# Files, ports and links

A terminal is often on one machine while the files, the browser and you are on
another. This page is about bringing them together: a list of files beside a
terminal, files dropped into it, copies between machines, a port of another
machine in your browser, and links to a session.

The examples use a machine named `studio`, reached over Tailscale as
`ts://studio`. A name from your own ssh configuration works the same way; see
[Working across machines](machines.md).

## The files block

A block is a pane that isn't a terminal. The files block shows the files of a
folder, with their sizes, and follows what happens in it. You can look into
files, rename, copy, move and delete them, and edit them in Neovim, on this Mac
and on other machines.

⇧⌘E opens one beside the pane you are in, for its folder. If that pane is on
another machine, so is the block, and it shows the files there; also after an `ssh`
that you [typed in the pane](ssh.md#ssh-typed-in-a-pane). When the tab has
one already, the key goes to it, and pressed in the block it goes back to where
you were. In a [Neovim](neovim.md) pane it shows the file you are editing.

The folder button in a pane's title does the same, as do File › Show Files and
**Files** in ⌘K. A right-click on the plus opens files in a tab of their own.
From a terminal, `cx files` does it; see [From the command
line](#from-the-command-line).

The path is at the top. Click a folder in it to go there. Click the last one, or
press ⇧⌘G, to type a path; that of a file selects the file.

| To | Do |
| --- | --- |
| Open a folder | double-click it, or press ↩ or → |
| Go to the folder above | the arrow at the top, or ⌫ or ←. The folder you leave is selected |
| Go to any folder | click it in the path, or ⇧⌘G and type |
| Find a name in the list | ⌘F, then type |
| Open a file | double-click it, or press ↩. Text opens in [Neovim](neovim.md) if you have installed one. Without it, and for anything else, the preview takes the whole block; Esc goes back to the list |
| Open a file in another app | right-click it: the menu names the app |
| Look into a file | select it. Space hides the preview, and shows it again |
| Edit it in Neovim | ⌘E too, whatever ↩ does |
| Rename it | F2, type the name, ↩. Esc leaves it as it is |
| Make a folder | ⇧⌘N, type the name, ↩ |
| Move it to the Trash | ⌘⌫ |
| Take back what you did last | ⌘Z, or the arrow that appears at the top. Again for what was before |
| Select several | ⇧ or ⌘ and a click, ⇧ and an arrow, or ⌘A |
| Copy or move files | [drag them](#drag-files), or ⌘C here and ⌘V in another folder |
| Use its path in a terminal | drag it there |
| Show it in the Finder, or copy its path | right-click it |
| Go to your home folder | the house |
| Open a terminal in this folder | Terminal Here |
| See files whose name starts with a dot | Hidden Files |

No file is ever replaced. When a name is taken, a copy is named `report 2.pdf`,
and a new name that is there already is refused. ⌘Z takes back all that was done
since the block was opened, step by step, until Conterm X's server is restarted.
A copy that has begun goes on when you close the block.

The list is looked at again every two seconds. It shows up to 2000 entries, and
says "the first 2000 of" how many when there are more, or fewer where the path is
very long. An empty folder says
"Empty folder", or "Only hidden files" if that is all there is.

### The preview

Select a file, and what is in it is shown beside the list, or below it in a narrow
pane. In a small one there is no room for it. Drag the line between the two to
give one more of the room.

| File | Is shown as |
| --- | --- |
| text and code | the first 400 lines, or 64 KB |
| Markdown | with its headings, lists and links |
| pictures | the picture |
| anything else | what Quick Look has for it, such as the pages of a PDF or a film. |

The buttons over it are for the file: Open in Neovim, Rename and Move to Trash.
The button with the marked side, at the right end of the bar, turns the preview
off for all blocks.

### Edit in Neovim

↩ on a text, or ⌘E, opens the file in a [Neovim block](neovim.md) beside the list, on the machine
the file is on. The next file opens in the same one, as does a file you choose
when there is another Neovim block in the tab. A Mac without
Neovim uses [the one that comes with the app](neovim.md). On Linux it has to be
installed; if it isn't, the block says so.

### Drag files

| From | To | What happens |
| --- | --- | --- |
| the Finder or another app | a files block | they are copied into the folder it shows |
| a files block | another one of the same machine | they are moved. With ⌥ they are copied |
| a files block | one of another machine | they are copied there |
| a files block | the Finder or another app | they are copied, from another machine too |
| a files block | a terminal or Neovim | the path is typed, or the file opened. If the pane is on another machine, the file is copied there first |

Drop files on a folder in the list to put them into that one. Hold them over it
for a second and it opens. ⌘C and ⌘V do the same without the mouse, and always
copy.

A copy between two machines goes the same way as [`cx cp`](#copy-files-with-cx-cp)
and is among the [transfers](#transfers), where you can pause or stop it. It is
kept apart until it is whole, so a copy that was stopped leaves nothing in the
folder.

### Files of another machine

In a block that is on another machine, a text opens in the Neovim of that
machine, if it has one, and anything else in the block. **Download**, in the menu
of a right-click, copies it to the Downloads folder of this Mac and shows it in
the Finder. What a file is, only the other machine has said, so opening it is
left to you. A file that is there already isn't replaced: the new one is named
`report 2.pdf`.

Its preview shows text, and pictures, PDFs, sound and films of up to 64 MB. To
look at anything else, download it first. It has no Show in Finder.

### From the command line

`cx files` goes to the files block of the tab, or opens one beside the pane. With
a folder it shows that; with a file, the file's folder with the file selected.

```sh
cx files                  # this folder
cx files src
cx files build/report.pdf
```

With the name of a method it uses that block:

```sh
cx files selected                       # the paths of what you have selected
cx files select build/*.pdf             # selects these
cx files go ..
cx files list
cx files make drafts
cx files rename main.go app.go
cx files take logo.png to=drafts        # a copy; move=on moves it
cx files trash drafts
cx files undo
cx files edit app.go                    # in Neovim, beside the list
cx files hidden on
cx files close
```

What you select with the mouse is what `selected` prints, and the other way
round, so you can point at files and use them in a shell:

```sh
cx files selected | tr '\n' '\0' | xargs -0 wc -l
```

`go` is seen from the folder in the list, so `cx files go ..` is one further up. All
other paths are seen from the folder of your shell, as with any command. Write
`--` before names that begin with a dash. If the block in your tab is on another
machine, name full paths of that one. `list` prints
one file a line, as JSON, with sizes in bytes and the time of the last change in
seconds since 1970:

```json
{"kind":"file","modified":1767002460,"name":"main.go","path":"/Users/me/app/main.go","size":3}
```

In the shell of a pane that runs on another machine than its window, `cx` can't open
a block beside it, as that machine doesn't have the window. Use ⇧⌘E there, or
`cx files --on ts://studio` in a pane of this Mac.

A script or an agent that calls it gets the ID of the block, and the keyboard
stays where it is. More about calling blocks by their type is under
[Commands](commands.md#cx-type).

To change the block, put a `files.lua` of your own in
`~/.config/conterm-x/blocks`. It takes the place of the one in the app.

## Drop and paste

Drop a file from the Finder on a terminal, and its path is typed at the cursor,
with quotes if it needs them. Several files give several paths. An agent such
as Claude Code reads the path as if you had attached the file.

A picture without a file, dragged from a web page or copied from a screenshot
tool, is saved as a PNG file first, and the path of that is typed. This works
with ⌘V too, when what you copied is a picture and has no text with it. These
pictures are kept in `~/Library/Caches/conterm/dnd`.

⌘V takes text and pictures. To type the path of a file, drop it.

### On another machine

A program on another machine can't read a path of this Mac. So the file is
copied there first, and the path of the copy is typed:

| The pane is | How it is copied | Where it goes |
| --- | --- | --- |
| on a machine with Conterm X | over the connection there is | `~/.cache/conterm-x/uploads/`, in a folder for each drop |
| an `ssh` session you started yourself | with `scp` | the folder the remote shell is in if it says so, by a report or in its title, else your home folder there |

Folders are copied with all that is in them. While it runs the pane says
"Copying", then "Copied" or "Copy failed". Click "Copying" to cancel.
With `scp`, part of it may then be left in the folder there. One that takes longer
than a second is also among the [transfers](#transfers). The server on the other machine
removes an upload after 30 days in which nothing in it changed. Move what you
want to keep.

With `scp` nobody can be asked for a password: you need a key that works without
one, or that `ssh-add` has loaded.

The files go where the pane's own `ssh` leads. The server tells that by the
program that runs in the pane and not by the title, which any program can write.
If the shell went on from there to another machine, nothing is sent and the pane
says why. If no `ssh` runs in the pane itself, as inside tmux, the drop is that
on a pane without one.

### Pasting several lines

If text would run as commands the moment it is pasted, a question comes first:
"This paste can run commands as it lands." It shows the first six lines. This is
`clipboard-paste-protection` in the
[configuration file](settings.md#the-configuration-file).

## Copy files with cx cp

`cx cp` copies files and folders. Either side can be on another machine, written
as the machine, a colon and the path:

```sh
cx cp shot.png ts://studio:Desktop/     # from here to studio
cx cp ts://studio:app/build.log .       # from studio to this folder
cx cp -r app ts://studio:               # a folder, into the home folder there
cx cp ts://studio:notes.md myhost:      # from one to the other, through this Mac
```

It prints where each file went, as a full path:

```
/Users/you/app/build.log
```

- A path on a machine starts at the home folder there, unless it starts with
  `/`.
- If the target ends in `/`, or there are several files, it is a folder, and is
  made if it isn't there.
- With `cx -S ts://studio cp`, `:path` is a path on that machine.
- A file here with a colon in its name needs `./` in front.

What is copied is written under another name beside its place, `.part-` and the
ID of the copy, and moved in when it is whole. A lost connection leaves the old
file as it was. **A file of the same name is replaced without a question.** A
folder is different: its files are added to the one that is there.

When the connection is lost, or a machine goes to sleep, `cx cp` says so and
exits with status 1. What has arrived is kept, and the copy waits among the
[transfers](#transfers) to be resumed.

| Option | What it does |
| --- | --- |
| `-r` | copies folders |
| `--wait` | waits to be resumed when the connection is lost, instead of failing |
| `--json` | prints the paths as JSON |

In a terminal, a copy that takes longer than about a second shows how far it is.

## Transfers

A copy between two machines shows itself in Conterm X on the one it goes to,
whoever began it: you with a drop, `cx cp`, `cx open` with a file on another
machine, or an agent. If it takes longer than about a second, it is shown on the
other one too. What is copied to a temporary or hidden folder isn't news to
anybody and is left out while it is quick. A machine shows it if its
own Conterm X is new enough. You see its name, the other machine, how much of it
has arrived, how fast, and about how long is left.

| Button | What it does |
| --- | --- |
| Pause, Resume | holds the copy, and goes on from what has arrived |
| Stop | gives it up. What has arrived of it is removed |
| Try Again | begins one anew that failed or was stopped, on the machine it was begun on |
| Show in Finder, Open | for what has come to this Mac. Programs and scripts have no Open |

The minus only hides it. While something is on its way, and for a minute after,
the bar has a button with a ring that shows how far all of it is. It opens the
list. An upload with `scp` is there as well, but `scp` doesn't say how far it is.

If the connection is lost, the transfer is paused and says why. Resume it once
the other machine is back, from either of the two. It also outlives a restart of
the server on the machine it was begun on. After a week it is given up.

- A file goes on where it was. If it has changed since, it begins anew.
- Of a folder, files of 32 MB and more go on where they were. Of the smaller
  ones, those that had arrived are kept, except for the last few.

The same from the command line, for agents too:

```sh
cx transfers                   # what is on its way, and what is over
cx transfers pause 3c9ef924    # or resume, stop, remove
cx transfers resume            # without an ID if only one can be meant
```

## Use a port of another machine

A development server on another machine often listens on `localhost` there,
where your browser can't reach it. This gives it a port here:

```sh
cx -S ts://studio forward 3000 --open
```

```
http://localhost:3000 is localhost:3000 on studio
```

`--open` opens the page. The port stays until you press ⌃C. If the connection
is lost, the next request makes a new one.

If port 3000 is in use on this Mac, another free one is taken, and the line says
which. With `--to` you choose it, and a port that is in use is then an error:

```
cx: port 8080 here: Address already in use
```

| Command | What it does |
| --- | --- |
| `cx -S ts://studio forward 3000` | port 3000 of studio, here |
| `cx -S ts://studio forward 3000 --to 8080` | the same, as port 8080 here |
| `cx -S ts://studio forward db:5432` | port 5432 of `db`, a machine that studio can reach |
| `cx -S ts://studio forward 3000 --share` | the other way: programs on studio can use port 3000 of this Mac |
| `cx -S ts://studio forward 9000 --share --to 3000` | port 9000 there is port 3000 here |

Without `--share` the port is open to programs on this Mac only.

## Open a page or file where you are

A program on another machine can't open a browser in front of you. `cx open`
can:

```sh
cx open http://localhost:3000
cx open report.pdf
```

Run in a pane, it reaches the device where you are looking:

| You are at | A page | A file |
| --- | --- | --- |
| the Mac the pane runs on | opens in the browser | is shown in the Finder |
| a Mac that shows a session of another machine | opens in the browser here. For a `localhost` page, the port is forwarded first | is copied to Downloads and shown in the Finder |
| an iPhone or iPad | is offered there | is offered there for download |

A phone counts if you typed on it last, or if no app on a Mac shows the machine.
`cx open --on phone report.pdf` and `--on mac` name the device instead. A locked
phone isn't connected: what is meant for it waits, and is offered once Conterm X
is open there. It doesn't go to the Mac instead.

`cx open` then says so:

```
offered on the user's phone, to download there
```

Some limits apply, since the request may come from another machine:

- Only pages with `http` and `https` are opened, and at most one a second.
- A file is shown and never run.
- To a phone, only a file can be sent. Pack a folder first.

A port that was forwarded for a page stays until you quit the app.

⌘-click a web address in a terminal and it opens in the browser too. It is
opened as it stands, so `localhost` then means this Mac, whichever machine
printed the address. Use `cx open` for those.

## Session links

A link brings you, or one of your other devices, to a session:

```
conterm-x://session/5F348B12-D424-49A0-93B0-031219D12390?on=studio&pane=1EA313AF-4DF6-4A16-8B47-B9D5A622C535
```

| To copy a link to | Do |
| --- | --- |
| the session | File › Copy Session Link |
| the tab | File › Copy Tab Link, or the tab's context menu |
| the pane you are in | `cx link` |
| any pane or session | `cx link build`, with its ID or name |

Open it by clicking it, or with `cx open` and the link. If its session is open
in a window, that window comes to the front; if not, one opens. If its pane has
ended, the session is shown.

A link holds the name of a machine and two IDs. **It has no password or key in
it and runs nothing.** Whoever opens it must be able to reach that machine
already. It works on a device that has used a session on that machine before.

## When it doesn't work

| What you see | What it means |
| --- | --- |
| `cx: app is a folder; use -r` | `cx cp` copies folders only with `-r` |
| `cx: nofile: no such file` | the path is wrong. On another machine it starts at the home folder |
| `cx: name the machine: cx -S HOST forward PORT` | `forward` needs `-S` before it |
| `cx: the connection was lost; what has arrived is kept. To go on: cx transfers resume …`, or `… no longer answers; …` | the other machine is out of reach or asleep. Resume it once it is back |
| `cx: the connection was lost; nothing was changed` | the copy stopped half way. Run it again |
| `cx: no such session: notes.txt` | `cx open` found no file of that name, and took it for a session. Write `./notes.txt` |
| `cx: ./notes.txt: no such file` | the file isn't in this folder |
| `cx: no app is showing this machine` | nothing is there to open it. Show the machine's session in Conterm X first |
| "refused the key. Uploads can't type a password" | load your key with `ssh-add`, then drop the file again |
| "isn't a name this Mac can reach" | connect by the name the machine has in `~/.ssh/config` |
| "host key isn't trusted for this login yet" | connect once with `ssh` in a terminal and accept the key |
| "Can't open this session … It has ended." | the link's session is gone |
| "Can't open this session … Open a session there once, then the link works." | this Mac hasn't used that machine yet. Connect to it, then follow the link |
| `files: turned off on this machine by …`, or `ports:` | whoever manages the machine has forbidden it; see [Security](security.md) |
