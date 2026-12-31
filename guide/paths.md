# Files and environment

Where Conterm X keeps things, and the variables that change how it behaves.
Folders are made when they are first needed, so yours may lack some of them.

## Your files

These you write or change yourself. They are the same on Mac and Linux, though
Linux hosts use only the scripts, plugins and blocks.

| File or folder | Holds |
| --- | --- |
| `~/.config/conterm-x/config` | Terminal settings: font, colours and more. See [Settings](settings.md) |
| `~/.config/conterm-x/init.lua` | Your [actions and keys](init.md) |
| `~/.config/conterm-x/plugins/` | Your [plugins](plugins.md) |
| `~/.config/conterm-x/blocks/` | Your [blocks](blocks.md) |
| `~/.config/conterm-x/themes/` | Your own themes |

## Kept by the server

On a Mac they are in `~/Library/Application Support/ContermX/`. On Linux they
are in `~/.local/state/conterm-x/`, or in `conterm-x` under `XDG_STATE_HOME` if
that is set to a full path.

| Name | Holds |
| --- | --- |
| `cx.sock` | The socket through which everything talks to the server |
| `cx.sock.lock` | Held by the running server, so that there is only one |
| `cxd.log` | The [log](server.md#logs) |
| `cx-h/` | A socket for each running shell |
| `cx-panes/` | A file for each pane: its last output, its folder, what to resume |
| `cx-sessions/` | A file for each session: names, tabs, splits. One that can't be read is kept with `.unreadable` at the end |
| `cx-sessions/ID.log` | What happened in a session: changes to its layout and commands that finished |
| `cx-ended/` | Panes that were closed, for `cx undo` |
| `cx-mirrored/` | Sessions that other machines keep up to date here |
| `cx-blocks/` | A file for each block that is no terminal: its state |
| `tailscale.json` | Whether the machine is open on [Tailscale](tailscale.md), and to whom |
| `tailnet/` | The key and state of the built-in Tailscale node |
| `pair/` | This machine's key for paired devices |
| `devices.json` | The [paired devices](phone.md#remove-a-device) |

Only you can read them. Don't edit them while the server runs: it writes them
anew. [Security and privacy](security.md#what-is-stored) says what is private in
them.

To start afresh, end the server with `cx server stop --force` and delete
`cx-panes`, `cx-sessions` and `cx-blocks`. Your settings are not among them, but
every session and its history is.

## Kept by the Mac app

| File or folder | Holds |
| --- | --- |
| `~/.config/conterm-x/sessions.json` | The windows to open again |
| `~/.config/conterm-x/tab-groups.json` | Tab groups |
| `~/.config/conterm-x/notes.json` | Notes |
| `~/.config/conterm-x/briefing-events.jsonl` | What happened while you were away, for the summary when you return |
| `~/Library/Preferences/app.conterm.ContermX.plist` | What you choose in Settings, and the machines you have used |
| `~/Library/Application Support/ContermX/frecency.json` | What you use often in the command palette |
| `~/Library/Logs/ContermX/conterm.log` | The app's log. Written only while **Diagnostic logging** is on in Settings › Advanced |
| `~/Library/WebKit/app.conterm.ContermX/` | Cookies and data of the pages in a [browser](browser.md#what-it-keeps), for each block by itself |
| `~/Library/Caches/conterm/` | Pasted pictures, and what a restored pane shows first |
| `~/Library/LaunchAgents/app.conterm-x.server.plist` | [Start at login](server.md#start-at-login), if it is on |
| `~/Downloads/` | Files that `cx open` sent from another machine |

## The programs

| Folder | On |
| --- | --- |
| `/Applications/ContermX.app/Contents/Helpers/` | Mac |
| `~/.local/share/conterm-x/Helpers/` | Linux, from `cx -S myhost install` |
| `/usr/lib/conterm-x/Helpers/`, with a link at `/usr/bin/cx` | Linux, from the package |

Beside `Helpers` is `Resources`, with shell integration, terminal descriptions,
and the plugins and blocks that come with Conterm X.

On Linux, starting at login uses `~/.config/systemd/user/conterm-x.service`, or
`/usr/lib/systemd/user/conterm-x.service` from the package.

## Put into other folders

| File or folder | By | Holds |
| --- | --- | --- |
| `~/.conterm/agent-hook.sh` | [Agent integrations](agent-status.md) | The script that agents run to say what they do |
| `~/.conterm/agents/` | The same | Which conversation is in which pane |
| `~/.claude/settings.json`, `~/.codex/hooks.json`, `~/.gemini/settings.json` | The same | Hooks, added to yours. The first time, the old file is kept with `.conterm-backup` at the end |
| `~/.config/opencode/plugin/` | The same | A plugin for opencode |
| `~/.claude/skills/cx/`, `~/.codex/skills/cx/` | `cx skill --install` | The guide to `cx` for [agents](agents.md), with a hook in the files above |
| `~/.ssh/cx-…` | `cx` and the app | Sockets of shared [SSH](ssh.md#what-ssh-is-told) connections. They go by themselves |
| `~/.cache/conterm-x/uploads/` | Dropping and pasting into a session on this machine from another | A folder for each drop, removed after 30 days without a change |

## The policy file

`/Library/Application Support/ContermX/policy.json` on a Mac,
`/etc/conterm-x/policy.json` on Linux. An administrator writes it; see [the
policy file](security.md#the-policy-file).

## Variables in a pane

Set for the shell of every pane, for you to read:

| Variable | Value |
| --- | --- |
| `CX_PANE` | The ID of the pane. If it is set, you are in Conterm X |
| `CX_SOCKET` | The socket of the server that runs the pane. `cx` uses it |
| `CONTERM_PANE_ID` | The same ID, for the agent integrations |
| `TERM` | `xterm-ghostty`, or `xterm-256color` where its description is missing |
| `TERMINFO` | Where that description is |
| `COLORTERM` | `truecolor` |
| `TERM_PROGRAM` | `ghostty` |
| `GHOSTTY_RESOURCES_DIR` | Shell integration |
| `OSC7577_TOKEN` | Lets a program [say how it is resumed](resume.md) |
| `PATH` | Yours, with the folder of `cx` at the end |

A script can use the first to know where it is:

```sh
if [ -n "$CX_PANE" ]; then
    cx split -- tail -f build.log
fi
```

Shell integration sets a few more for its own use, such as `ZDOTDIR`, and puts
yours back.

Actions, plugins and blocks also get:

| Variable | Set for | Value |
| --- | --- | --- |
| `CX_SESSION` | Actions | The session of the window |
| `CX_CWD` | Actions | The folder of the pane |
| `CX_HOST` | Actions | The machine that keeps the session, if it is another one |
| `CX_PLUGIN_PANE` | Plugins | The pane that the plugin was opened from |
| `CX_BLOCK` | Programs of blocks | The ID of the block |
| `CX_INIT` | Actions | The path of `init.lua` |

## Variables you can set

For `cx`, set them in your shell. The server takes them from whatever starts it,
so end it first if you want it to see a change. An app that you open from the
Finder or the Dock doesn't see what your shell sets.

| Variable | Read by | Does | Otherwise |
| --- | --- | --- | --- |
| `CX_SOCKET` | `cx`, server | Uses [another server](server.md#a-second-server). Everything it keeps goes beside this path | `cx.sock` in the folder above |
| `CX_INIT` | `cx`, server | Another `init.lua`. Plugins and blocks are looked for beside it | `~/.config/conterm-x/init.lua` |
| `CX_SSH` | `cx`, app | The `ssh` to run | `/usr/bin/ssh` |
| `CX_TAILSCALE` | `cx`, server, app | The `tailscale` to run, if you use the installed one | [Looked for](tailscale.md#with-the-tailscale-app-instead) |
| `CX_SERVER` | `cx` | The `cxd` to start when none runs | The one beside `cx` |
| `CX_MAX_PANES` | Server | How many panes and blocks may be open | 512 |
| `CX_IDLE_EXIT` | Server | Seconds without anything to do until it leaves | 60 |
| `CX_KEEP_UPLOADS` | Server | Seconds until an upload that nothing changed is removed | 2592000 |
| `CX_SAVE_EVERY` | Server | Seconds between two saves of history | 30 |
| `CX_PAIR_PORT` | Server | The port for paired devices. Pair them again after a change | 4280 |
| `XDG_STATE_HOME` | `cx`, server on Linux | Where the server's folder is | `~/.local/state` |

### To run a second copy of the app

These are for developing Conterm X. They keep a copy under test away from your
real settings and shells:

| Variable | Does |
| --- | --- |
| `CONTERM_STATE_HOME` | A folder for its settings, sessions, log and server, in place of your home folder. The first time, your settings are copied into it |
| `CONTERM_USER_HOME` | The home folder that its shells and agent integrations use |
| `CONTERM_BACKGROUND` | Set to anything: the app doesn't come to the front |
| `CONTERM_WINDOW_SIZE` | The size of new windows, such as `1600x900` |

Other variables with `CX_` and `CONTERM_` that appear in the code are used by
the tests or between parts of Conterm X. They may change without notice.

## When something isn't where you expect it

```sh
cx server                            # the program that runs
echo $CX_SOCKET                      # the server this shell talks to
cx config check                      # whether init.lua can be read
```

- **`cx ls` is empty, though panes are open.** `CX_SOCKET` may lead to another
  server. In a shell outside Conterm X, `unset CX_SOCKET`.
- **`socket path is too long`.** The path of `CX_SOCKET`, or your home folder,
  is too deep. The system allows about 100 characters. Set `CX_SOCKET` to a
  short path.
