# Find and install plugins

A plugin is a folder in a git repository, with [blocks](blocks.md), [screens](plugins.md)
or both. Conterm X fetches it with git, tells you what it asks for and installs
it when you allow that.

```sh
cx plugin install https://github.com/mahdiarfrm/conterm-x --path examples/checklist
cx block open checklist --beside $CX_PANE
```

**Settings ▸ Plugins** does the same without the command line.

## Plugins to try

<!-- plugins -->

Being on this list says that a plugin installs and passes the check. Nobody has
audited it. What limits a plugin is what you allow it.

## What a plugin may do

An installed plugin draws, keeps its state and answers calls. For more it has to
ask, and you see this list before it is installed:

| It asks for | And may then |
| --- | --- |
| nothing | Draw, and keep up to a megabyte of state |
| `look` | See your sessions and what is in their terminals |
| `read` | Read any file that you can |
| `web` | Show web pages and links, which can tell others what it knows |
| `run` | Run commands, and so do everything that you can |

Typing in a terminal, writing a file, reaching another machine and starting a
program each lead to running commands, so all of them take `run`. So does a block
that says what runs in its `terminal`: without `run` it doesn't open. Reading and
using a [page](browser.md) takes it too, since that can be any file, and so does
hearing what the user points at on one, with a picture of it. So does a
row that opens a file, since opening one can start it. So does every block that
isn't in Lua, since what a program does can't be limited from outside of it.
Showing a file or a picture by its path takes `read`, except for a picture in the
plugin's own folder. So does a row with the picture of a page.

What wasn't allowed fails with an error that names what is missing. It is
refused by the process that runs the plugin: `os.execute`, `io.open`, `debug` and
compiled code are taken away before the plugin's file is read, and each function
of `cx` asks outside of Lua whether it is allowed. Without `run`, `require` finds
only files beside it, and what the plugin prints reaches the terminal as text and
colours, without the codes that would set the clipboard or the title. Without
`web`, a link in its text leads nowhere.

Files that you put in `~/.config/conterm-x/blocks` or `plugins` yourself have no
limits. They count as yours.

## Update and remove

```sh
cx plugin show            # what is installed, from where and what it may do
cx plugin look checklist  # what is new, without installing it
cx plugin update          # all of them, or those you name
cx plugin remove checklist
```

What is installed is one commit. Nothing changes until you update. An update
that asks for more than you allowed asks again, and leaves the old one in place if
you say no. A block that is open goes on with the old file until its program
starts again; close it and open it anew to have the new one at once.

In a script, where nobody can answer, name what you allow: `--allow look,read`.
A tag or branch is chosen with `--ref v1.2`.

## Publish your own

```sh
cx plugin new notes       # makes notes/plugin.json and notes/blocks/notes.lua
cx block check notes/blocks/notes.lua
```

`plugin.json` says what it is:

| Key | |
| --- | --- |
| `name` | Small letters, digits, `-` and `_` |
| `about` | What it is, in a line |
| `api` | The version of the [block contract](blocks.md#versions) it is made for |
| `needs` | Any of `look`, `read`, `web` and `run`. Leave out what you can do without |

Blocks go in `blocks/`, screens in `plugins/`. Neither can have the name of one
that is there already, and the folder can't have symbolic links. Commit it, push
it, and anyone can install it by its address.

A block that you try as a file of your own has no limits. To see it as others
will, install it from its folder: `cx plugin install ./notes`.

To have it listed here, open a pull request that adds it to
[plugins.json](https://github.com/mahdiarfrm/conterm-x/blob/main/plugins.json).
