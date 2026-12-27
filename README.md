<img src="docs/assets/banner.png" alt="Conterm X, a modern way to connect">

A terminal for macOS whose shells outlive its windows. Shells run in a small
background server, on this Mac or on any Mac or Linux machine you can reach, and
windows show them. Conterm X is derived from
[Conterm](https://github.com/mahdiarfrm/conterm) and draws with
[libghostty](https://ghostty.org), the core of Ghostty.

[Install](#install) the disk image, or [build it](#build) from source. The iPhone
and iPad app is in [conterm-x-ios](https://github.com/mahdiarfrm/conterm-x-ios).

<img src="docs/assets/screens/x-window.png" alt="A window with tabs along the top and a terminal split in two">

## Features

- **Persistent shells.** No shell belongs to a window. Quit or crash the app and
  they keep running; open it again and each pane is back with its scrollback. They
  also outlive the server, `cxd`, when it crashes or is replaced by an update.
- **Sessions.** A window is a session with a name. Close it and reopen it later,
  tabs and splits included. What runs without a window, such as a session started
  from a phone or with `cx new`, is listed in the sidebar, or behind a button
  beside the notifications.
- **Other machines.** Run a window's shells on another Mac or Linux machine over
  Tailscale, which is built in, or over SSH. Copy files both ways and open the
  other machine's ports in your browser.
- **Agents.** Tabs show when Claude Code, Codex, Gemini CLI or opencode is
  working or needs you, also for sessions without a window.
- **A command line.** `cx` opens panes, runs commands in them and returns their
  output and status. `cx mcp` offers the same to apps that speak MCP.
- **The window.** Tabs on top or in a sidebar, splits, tab groups, an overview of
  all tabs, find, themes, and a command palette on `⌘K`. Actions have quiet
  sounds, which Settings → General turns down or off.

| | |
|---|---|
| <img src="docs/assets/screens/x-palette.png" alt="The command palette"> | <img src="docs/assets/screens/x-agents.png" alt="An agent at work beside a shell"> |
| <img src="docs/assets/screens/x-overview.png" alt="The overview of all tabs"> | <img src="docs/assets/screens/x-machines.png" alt="Machines in Settings"> |

### What ends a shell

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

## Install

Download the disk image from the
[latest release](https://github.com/mahdiarfrm/conterm-x/releases/latest) and
drag ContermX onto Applications. It needs Apple silicon and macOS 14 or later;
Liquid Glass needs macOS 26.

The app isn't notarized by Apple, so macOS stops it the first time. Click
**Done**, then choose **Open Anyway** in System Settings → Privacy & Security.

The app looks for a new version once a day and offers it in the toolbar;
nothing is installed until you agree. Settings → General turns that off, and
**Check for Updates…** in the app menu looks at once. Each update is checked
against the signing key in the app before it is unpacked, and your shells keep
running while the app is replaced. Versions up to 0.7.1 have to be replaced by
hand.

## `cx`

Inside a Conterm X pane `cx` is on the `PATH`. Elsewhere, link it once:
`ln -s /path/to/ContermX.app/Contents/Helpers/cx ~/.local/bin/cx`.

```sh
cx new build --cwd ~/app -- make     # a detached session running make
P=$(cx split --down)                 # split this pane; prints the new one's ID
cx run $P 'npm test'                 # run, print the output, return its status
cx send $P 'npm run dev' --enter
cx wait $P --text 'ready in' --timeout 60
cx ls                                # every pane and what it is doing
cx open build                        # show the session in the app
cx link build                        # a link that opens it on your other devices
```

`cx help` lists the rest, and every command takes `--json`. New panes never take
the keyboard from where you are typing.

The server keeps each session's tabs and splits. `cx swap`, `move` and `resize`
change them whether or not a window shows the session, and `cx layout build`
prints them. A window takes over what was changed while it was closed or out of
reach.

### Other machines

`cx -S host` does any of this on another machine that has Conterm X. There are
two ways to reach one.

**Tailscale.** It is built in: choose **Sign in with Tailscale** in Settings →
Machines, or run `cx tailscale login`, and sign in on the page that opens. The
Tailscale app isn't needed, nothing is installed on the system and no VPN is
set up. This machine joins your network as a device of its own, named after it
with `-cx` at the end; Conterm X leaves the `-cx` out. If you have the Tailscale
app and don't sign in here, Conterm X uses the app.

To open a machine to your other devices, run `cx tailscale on` there, or turn on
**Open to my devices over Tailscale**. They then reach it as `ts://name`, with
no ssh and no keys to set up. `cxd` listens on the machine's Tailscale addresses
and nowhere else, and asks Tailscale who each caller is: only devices signed in
as you get in, unless you name others with `--allow`. It is off until you turn
it on.

**Pairing.** For a phone without Tailscale, run `cx pair` in a terminal on the
machine and scan the code in the app. Both show a six-digit number; say yes at
the machine if they match. The code works once, for five minutes. From then on
the phone connects by itself, over TLS 1.3, with each side checking the other's
key. A paired device can do all you can do in a terminal there.

```sh
cx pair                              # for a phone on the same network
cx pair --host home.example.org      # or for an address it can reach from outside
cx devices                           # the paired ones, and when they were last seen
cx devices remove "My Phone"         # cuts it off at once
```

`cxd` listens on port 4280 of every network while a device is paired or a code
is out, and not otherwise. Pairing doesn't get through a home router by itself;
Tailscale does. macOS may ask whether `cx-tailnet` may accept connections.

**SSH.** `host` is anything `ssh` accepts, with your own config and keys.
Nothing listens on the network.

```sh
cx tailscale login                   # sign in; on a machine without a browser, open the page on another
cx tailscale                         # your machines, and which are open
cx tailscale qr                      # a code that adds this machine to a phone
cx tailscale logout                  # leave the network, and forget the key
cx -S ts://studio new build -- make  # a session on the machine `studio`
cx -S ts://studio open build         # show it in a window here
cx cp shot.png ts://studio:Desktop/  # copy files, either way
cx -S ts://studio forward 3000 --open   # its localhost:3000, in your browser
cx open http://localhost:3000        # run there: opens in the browser here
cx open report.pdf                   # shows a file; on a phone, offers it for download
```

**Links.** *Copy Session Link* and *Copy Tab Link*, in a tab's menu and in `⌘K`,
or `cx link`, give a link that opens the session on your other devices. It holds
the machine's name and the session's ID, no secret; following one runs nothing,
and works on a device that has used that machine before.

Files dropped or screenshots pasted into a session on another machine are copied
there, and their path is typed.

In the app, choose **New Session on Host…** in `⌘K`. Every tab and split of that
window runs on the host. Closed ones are listed under **Sessions** with the
host's name.

To let agents use it, turn on **Let agents use terminals** in Settings →
Agents, or run `cx skill --install`. Claude Code and Codex sessions that start
in Conterm X then know the commands: ask for "a split with the tests running" or
"what does the other pane say". It adds a skill named `cx` and a `SessionStart`
hook to their settings; the hook does nothing in other terminals. Codex runs it
once you trust it under `/hooks`.

#### Several machines in one session

```sh
P=$(cx split --on ts://studio)       # beside this pane, a shell on `studio`
cx run $P 'uname -n'                 # by its ID it is used like any other
cx block open files --beside $P      # the files over there: beside it, also there
cx tab -s work --on ts://studio
```

In the app, **Split Right on** a machine is in the command palette for each one
used before, and ⌘D beside such a pane stays on its machine.

The session is kept on one machine, which knows the places of its panes; each
shell runs on its own and goes on when the others are out of reach. Closing a
pane or ending the session ends its shells everywhere, and says which it could
not reach. A shell that ends over there while no window shows the session keeps
its place, and is started anew when the session is opened.

### The server

```sh
cx server                            # what it holds, who may connect
cx server install                    # start it at login, before the app
cx server stop                       # refuses while shells run; --force ends them
cx clients                           # who is connected
```

Several terminals can show one pane: it is as high as the one last used, and as
wide as the narrowest. A lower one shows the end of its screen. One that can't
keep up skips to what is on the screen, and gets the history once the output
pauses. An
administrator can turn features off with a file only root can write,
`/etc/conterm-x/policy.json` or, on a Mac,
`/Library/Application Support/ContermX/policy.json`:

```json
{ "managed_by": "IT", "off": ["tailscale", "pairing", "files", "ports", "mcp"] }
```

`tailscale` turns off both letting other devices in and signing in here.

### Apps that speak MCP

An agent in a terminal runs `cx` itself. An app that can't, such as Claude
Desktop, gets the same through `cx mcp`, a server for the Model Context
Protocol on standard input and output:

```json
{ "mcpServers": { "conterm-x": { "command": "/Applications/ContermX.app/Contents/Helpers/cx", "args": ["mcp"] } } }
```

It can open panes, run commands, read what they print, type and press keys,
wait, and close panes, here and on machines with Conterm X. That is as much as
you can do in a terminal, so add it only to apps you trust with one;
`"args": ["mcp", "--read-only"]` leaves out everything but looking.

### Scripts and your own keys

`cx do script.lua` runs Lua with the same commands as functions, and
`cx do -e '…'` a line of it:

```lua
local pane = cx.split({ down = true })
local status, output = cx.run(pane, "npm test", { timeout = 120 })
if status ~= 0 then cx.focus(pane) end

for e in cx.events { event = "command", timeout = 60 } do print(e.pane, e.exitCode) end
print(cx.host("studio").exec("uptime"))
```

`~/.config/conterm-x/init.lua` adds actions to `⌘K` → Commands, and keys:

```lua
cx.action("Run tests", { icon = "checkmark.seal" }, function(ctx)
  cx.run(cx.split(ctx.pane, { cwd = ctx.cwd }), "make test")
end)

cx.bind("cmd+shift+y", "Run tests")
cx.bind("ctrl+a > n", "new-tab")            -- one key, then another
cx.bind("cmd+shift+m", cx.mode("move", {    -- keys of its own until esc
  h = "previous-tab", l = "next-tab", s = "split-right",
}))
```

A key outside a mode has to start with `cmd`, `ctrl` or a function key, so none
can get in the way of typing. The app reads the file again when it changes, and
`cx config check` says what is wrong in it. `cx.app(name)` does what the menus
do; a wrong name lists the right ones.

### Plugins (experimental)

A Lua file in `~/.config/conterm-x/plugins` can draw its own screen in a pane,
with lists, text and colours, and gets keys, clicks and scrolling. Two are
included:

```sh
cx plugin run files                  # a file browser with a preview
cx plugin run git                    # stage, unstage and read diffs
cx plugin list
```

They run in ordinary panes, so they work on Linux hosts and come back after a
restart. A plugin can do whatever you can in a shell, and none starts by itself.
[PLUGINS.md](PLUGINS.md) describes how to write one; its functions may change
between versions.

### Blocks (experimental)

Everything the server runs is a block with a contract: the methods it has, the
state it is in and the events it tells of. A terminal is one type. A Lua file in
`~/.config/conterm-x/blocks` makes another, which scripts and AI agents can use
in the same way. One that says what there is to see is shown in a tab or a split:
the Mac and iPhone apps draw it with native controls, and `cx attach` as text.

`files` comes with Conterm X: **File › Show Files Beside** opens the folder of the
pane you are in. ⌘F filters it, ⌫ goes back, and a file is opened by a double
click or dragged into a terminal. Files of another machine are copied to
Downloads.

```sh
cx block inspect terminal            # what can be done with one
cx block call work run command='npm test'
cx block open files --beside work    # or --down, or -s SESSION for a new tab
cx block new tasks                   # a file to begin a type of your own with
cx block types
cx events --blocks                   # what happens to them, numbered
```

[PLUGINS.md](PLUGINS.md#blocks) describes how to write one.

## Linux hosts

Shells on a Linux machine can outlive the connection too. The server and `cx`
run there; the app stays on your Mac.

```sh
cx -S myhost install                 # put them on the host, or update them
P=$(cx -S myhost new build)          # a session on the host
cx -S myhost run $P 'uname -a'
cx -S myhost attach $P               # reconnects by itself when the network drops
```

`myhost` is anything `ssh` accepts, with your own config and keys. Nothing
listens on the network and nothing needs root. The files go to
`~/.local/share/conterm-x`, state to `~/.local/state/conterm-x`. They run on
any distribution, on x86_64 and aarch64.

Updating is safe while shells run: they stay on the old server, which is
replaced once they have all ended. Some hosts end all your programs when you
log out; `loginctl enable-linger` stops that.

On Ubuntu, and anything else with `apt`, there is a package instead:

```sh
sudo mkdir -p /etc/apt/keyrings
curl -fsSL https://github.com/mahdiarfrm/conterm-x/releases/latest/download/conterm-x.asc |
    sudo tee /etc/apt/keyrings/conterm-x.asc > /dev/null
echo "deb [signed-by=/etc/apt/keyrings/conterm-x.asc] https://github.com/mahdiarfrm/conterm-x/releases/latest/download ./" |
    sudo tee /etc/apt/sources.list.d/conterm-x.list
sudo apt update && sudo apt install conterm-x
```

`apt upgrade` then updates it, with running shells kept in the same way. The
server starts when `cx` first needs it; `cx server install` starts it at login.
Removing the package ends no shells and leaves `~/.local/state/conterm-x`. A
copy in `~/.local/share/conterm-x` is used before the package over `ssh`, so
`cx -S myhost install` leaves a host with the package alone unless you name an
archive.

`install` uses the archive that came with the app. Without one, build it (this
needs Docker), then build the app again or name the file:

```sh
bash scripts/build-linux.sh          # makes dist/conterm-x-linux-<arch>.tar.gz
cx -S myhost install dist/conterm-x-linux-x86_64.tar.gz
```

## Build

Needs macOS 14 or later on Apple silicon, and Xcode or its Command Line Tools.
The first build also downloads `zig` and Go into the project folder, and compiles
Ghostty's terminal library and the Tailscale node.

```sh
bash scripts/build.sh     # makes ContermX.app
bash scripts/dev.sh       # runs a separate copy with its own state
bash scripts/test.sh      # runs the tests
bash scripts/build-linux.sh && bash scripts/test-linux.sh   # the server on Linux; needs Docker
bash scripts/build-tailnet.sh test   # how paired devices are let in
bash scripts/test-tailnet.sh   # the Tailscale node on a private network; needs Docker
```

A release is made from those builds:

```sh
bash scripts/release.sh dmg   # the disk image, and docs/appcast.xml for installed apps
bash scripts/build-deb.sh     # the Linux archives as .deb packages; needs Docker
bash scripts/build-apt.sh     # release/apt, whose files go with every release
```

The update feed is written only when `SUPublicEDKey` in `Resources/Info.plist`
holds a public key, and an app without one never looks for updates. The
private keys stay in the login keychain.

## Next to Conterm

Both apps can be installed and open together. Conterm X has its own bundle ID
(`app.conterm.ContermX`), config (`~/.config/conterm-x/config`, Ghostty syntax),
preferences and logs. They share one folder, `~/.conterm`, where the agent
hooks report; its files are named by pane, so the two don't mix. Turning an
agent integration on or off in one app applies to both.

## Layout

| Path | Holds |
|---|---|
| `Sources/ContermX` | The app |
| `Sources/cxd` | The session server |
| `Sources/cx` | The command-line client |
| `Sources/CxCore`, `Sources/CxSys` | What the server and client share |
| `Sources/GhosttyVT` | Headers for Ghostty's terminal library |
| `Tailnet` | The built-in Tailscale node and the paired devices' connections, in Go |
| `Tests` | Tests of the app, and of the server and client |

## License

MIT, see [LICENSE](LICENSE). Third-party notices are in [NOTICE.md](NOTICE.md).
