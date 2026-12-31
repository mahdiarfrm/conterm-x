<img src="docs/assets/banner.png" alt="Conterm X, a modern way to connect">

A session server for terminals and agents, with apps for the Mac, iPhone and
iPad. Shells run in a small background server, on this Mac or on any Mac or Linux
machine you can reach, and outlive the windows that show them. A pane is a
terminal, a list of files, or a block you write in Lua. Conterm X is derived from
[Conterm](https://github.com/mahdiarfrm/conterm) and draws its terminals with
[libghostty](https://ghostty.org), the core of Ghostty.

[Install](#install) the disk image, or [build it](#build) from source. The iPhone
and iPad app is in [conterm-x-ios](https://github.com/mahdiarfrm/conterm-x-ios).

<img src="docs/assets/screens/x-window.png" alt="A window with tabs along the top and two panes: one runs tests, in the other an agent is at work, as the pill at the top of each says">

## Features

- **Persistent shells.** No shell belongs to a window. Quit or crash the app and
  they keep running; open it again and each pane is back with its scrollback. They
  also outlive the server, `cxd`, when it crashes or is replaced by an update.
- **Sessions.** A window is a session with a name. Close it and reopen it later,
  tabs and splits included. What runs without a window, such as a session started
  from a phone or with `cx new`, is in the overview of all tabs.
- **Other machines.** Run a window's shells on another Mac or Linux machine over
  Tailscale, which is built in, or over SSH. Copy files both ways and open the
  other machine's ports in your browser. One window can have panes from several
  machines. After an `ssh` that you typed in a pane, `⇧⌘E` and `⌥⌘E` open the
  files and the Neovim of that machine.
- **Transfers.** Files on their way to and from other machines are in a list with
  their progress, in the app and with `cx transfers`. Pause, resume or stop them.
  After a lost connection a copy goes on from what has arrived.
- **History.** The server keeps what happened in each session: changes to its
  tabs and splits, commands that finished and how. Take changes back, or branch
  another session from any moment. This also works for a session on another machine.
- **Copies and sharing.** Copy a session to another machine, or keep a copy up to
  date there to go on with when this one is lost. Let somebody on your Tailscale
  network watch a session or type in it.
- **Agents.** Tabs show when Claude Code, Codex, Gemini CLI or opencode is
  working or needs you, also for sessions without a window. After a sound, the
  tab or session it came from glows until you look at it. `⇧⌘R` shows what an
  agent changed in its git repository, line by line; comment on lines and send
  the comments to the agent as one message. `⇧⌘L` keeps a list of what there is to
  do in a folder, which an agent goes through one by one, with its questions for you.
  `⇧⌘U` runs your tests when an agent is done, and shows what fails and where.
- **A command line.** `cx` opens panes, runs commands in them and returns their
  output and status. `cx mcp` offers the same to apps that speak MCP.
- **Blocks.** A pane needn't be a terminal. A block is one Lua file that says what
  there is to see, as lists, text, images, web pages, meters and fields, and what
  can be done; it may also run a program on a screen of its own. The Mac and
  iPhone apps draw it, and `cx` can call it. One for files comes with the app: it
  previews them, renames them, moves them to the Trash and takes what is dropped
  on it, also from another machine. Settings installs plugins with more of them
  from git, after showing what each asks for. A block's name is a command too:
  `cx files selected` prints what you have selected in it.
- **Pages and documents.** `⇧⌘B` shows the page of a local server, or an HTML,
  Markdown or PDF file, beside the pane and loads it again when it changes. An agent
  reads the same page, fills it in, clicks through it, takes a picture and sees its
  errors, with `cx browser` or over MCP, while you watch. `⇧⌘C` points at a part of
  the page: what you write there goes to the agent with the part, its file and line,
  and a picture. The page can be laid out for a phone, a tablet and a laptop, also
  side by side, light or dark.
- **Neovim.** The app draws a Neovim with your own configuration, on this Mac or
  another machine: smooth scrolling, the Mac's shortcuts, and the command line,
  messages and completions as part of the window. One comes with the app, for Macs
  where none is installed.
- **The window.** Tabs on top or in a sidebar, splits, tab groups, an overview of
  all tabs, find, themes, and a command palette on `⌘K`. A pill at the top of each
  pane says what goes on in it, such as a build, a copy or a lost connection, also
  after `ssh`. Actions have quiet sounds, which Settings → General turns down or
  off.

| | |
|---|---|
| <img src="docs/assets/screens/x-palette.png" alt="The command palette"> | <img src="docs/assets/screens/needs-you.png" alt="A sidebar with the question of an agent and its answers, above the agents at work"> |
| <img src="docs/assets/screens/x-overview.png" alt="All tabs and sessions, by machine"> | <img src="docs/assets/screens/x-transfers.png" alt="A file on its way to another machine, with its progress"> |

The [guide](https://mahdiarfrm.github.io/conterm-x/guide/) describes all of it; its
pages are in [`guide`](guide).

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

On a Linux host only the server and `cx` are needed. Add the
[apt repository](guide/linux.md#the-package) there, or send them from the Mac with
`cx -S HOST install`.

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

`cx help` lists the rest, and the commands that answer something take `--json`.
New panes never take the keyboard from where you are typing.

## Guide

| | |
|---|---|
| [Get started](guide/index.md), [How it works](guide/concepts.md) | Install, first steps, and what the parts are |
| [The window](guide/window.md), [Sessions](guide/sessions.md), [Restarts and crashes](guide/restore.md) | The app, and what survives what |
| [Other machines](guide/machines.md) | Tailscale, SSH, iPhone and iPad, Linux hosts, several machines in one session |
| [The command line](guide/cx.md), [Shell recipes](guide/recipes.md), [Lua scripts](guide/lua.md) | Doing it from a script |
| [AI agents](guide/agents.md), [MCP](guide/mcp.md) | Letting agents use terminals |
| [Actions and keys](guide/init.md) | Commands and shortcuts of your own |
| [Plugins](PLUGINS.md), [Blocks](PLUGINS.md#blocks) | Writing your own; experimental |
| [Commands](guide/commands.md), [Settings](guide/settings.md), [Files and environment](guide/paths.md) | To look things up |
| [Security and privacy](guide/security.md), [Troubleshooting](guide/troubleshooting.md) | Who gets in, what is stored, and what to check |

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
python3 scripts/build-guide.py # the pages of the guide, in docs/guide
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
| `guide` | The guide, whose pages `scripts/build-guide.py` makes |
| `Tests` | Tests of the app, and of the server and client |

## License

MIT, see [LICENSE](LICENSE). Third-party notices are in [NOTICE.md](NOTICE.md).
