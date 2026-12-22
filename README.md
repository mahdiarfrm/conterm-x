<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/text-logo.png">
  <img src="docs/assets/text-logo-ink.png" alt="Conterm X" width="420">
</picture>

# Conterm X

A macOS terminal whose shells outlive its windows. Conterm X is derived from
[Conterm](https://github.com/mahdiarfrm/conterm): the same
[libghostty](https://ghostty.org) core and Liquid Drop design, with most of the
extras removed and a session server added.

> Early work. It builds and runs; there is no release yet.

## What is different

- **Shells live in a server.** Each pane's shell belongs to `cxd`, a small
  background process. Quit or crash the app and the shells keep running; open
  it again and every pane comes back as it was, scrollback included.
- **Windows are sessions.** Close one and its shells keep running; reopen it,
  tabs and splits included, from **Sessions** in `⌘K`. Sessions can be named.
- **`cx` on the command line.** Run commands in a pane and get their output,
  open splits, tabs and sessions, wait for things to finish. See below.
- **Sessions on other machines.** A window's shells can run on any Mac with
  Conterm X that you reach over SSH. They keep running there when you close the
  window or lose the network.
- **Agents, with or without a window.** What Claude Code, Codex and opencode
  are doing is known to the server, so a detached one can still tell you it
  needs you.
- **Less in the app.** No Orbit, routines, widgets, host, Kubernetes,
  container, Ansible or Terraform views, notes, calculator, sounds, phone
  pairing or Classic style.

Kept from Conterm: splits, tabs on top or in a sidebar, tab groups, themes,
find, the `⌘K` palette, SSH hosts, and status for Claude Code, Codex and
opencode.

Closing a pane or a tab ends its shell. Closing a window or quitting leaves
shells running, unless you turn that off when asked. `⌘W` on a window's last
pane counts as closing the pane.
Shells do not survive a restart of the Mac yet.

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
```

`cx help` lists the rest, and every command takes `--json`. New panes never take
the keyboard from where you are typing.

### Other machines

`cx -S host` does any of this on another machine that has Conterm X, over your
own `ssh`, with its config and keys. Nothing listens on the network.

```sh
cx -S studio new build -- make       # a session on the machine `studio`
cx -S studio open build              # show it in a window here
```

In the app, choose **New Session on Host…** in `⌘K`. Every tab and split of that
window runs on the host. Closed ones are listed under **Sessions** with the
host's name.

To let agents use it, turn on **Let agents use terminals** in Settings →
Integrations, or run `cx skill --install`.

## Build

Needs macOS 14 or later on Apple silicon, and Xcode or its Command Line Tools.
The first build also downloads `zig` and compiles Ghostty's terminal library.

```sh
bash scripts/build.sh     # makes ContermX.app
bash scripts/dev.sh       # runs a separate copy with its own state
bash scripts/test.sh      # runs the tests
```

## Next to Conterm

Both apps can be installed and open together. Conterm X has its own bundle ID
(`app.conterm.ContermX`), config (`~/.config/conterm-x/config`, Ghostty syntax),
preferences and logs. They share one folder, `~/.conterm`, where the agent
hooks report; its files are named by pane, so the two do not mix. Turning an
agent integration on or off in one app applies to both.

## Layout

| Path | Holds |
|---|---|
| `Sources/Conterm` | The app |
| `Sources/cxd` | The session server |
| `Sources/cx` | The command-line client |
| `Sources/CxCore`, `Sources/CxSys` | What the server and client share |
| `Sources/GhosttyVT` | Headers for Ghostty's terminal library |

## License

MIT, see [LICENSE](LICENSE). Third-party notices are in [NOTICE.md](NOTICE.md).
