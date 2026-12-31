# Security and privacy

Conterm X runs your shells, so whoever controls it can do what you can. This
page says who that can be, what is stored, and what goes over the network.

- Everything runs as you. Nothing runs as root.
- Until you open a machine yourself, only programs of your own on that machine
  can reach its server.
- There is no account with us, and no usage data is collected.

## Who can reach a server

| Way | Who | How they are known | On by default |
| --- | --- | --- | --- |
| On the machine | Programs that run as you | By the system: the server asks for the user of each connection | Yes |
| SSH | Whoever can log in as you | By the host's `sshd` | As the host is set up |
| Tailscale | Your own devices, and those you name with `--allow` | By Tailscale, asked for each connection | No |
| Pairing | Devices you said yes to | By their key | No |
| [Sharing](share.md) | People you name, for one session | By Tailscale, as above | No |

All but the last can do the same: list, open, read and end shells, type in them, and
copy files. Access that only looks is there with
[`cx mcp --read-only`](mcp.md) and with [`cx share`](share.md). Two things are left to the machine itself and to
`ssh`: pairing a device, and listing or removing paired ones. Over Tailscale or
from a paired device they are refused.

### On the machine

The server listens on a socket, a file named `cx.sock` that only you can open.
It also checks that the other side is the same user. Other users of the machine
can't connect. Root can, as it can do everything there.

### Tailscale

The server listens on port 4279 inside your tailnet only. A device that isn't
let in gets a refusal with the name it was seen under, and the log has a line. A
device of yours that somebody else holds gets in, so remove lost ones from your
tailnet. The app can [connect your machines
automatically](tailscale.md#connect-them-automatically), which is off until you
turn it on, and then opens each to your own devices only. See [who may connect](tailscale.md#who-may-connect).

### Pairing

- Each side has an Ed25519 key of its own. They talk over TLS 1.3, and each
  checks the other's key at every connection. No certificate authority is
  involved.
- The code you scan holds the computer's addresses, the identity of its key and
  a random secret. It is good for one device, for five minutes.
- The code alone isn't enough. The number on both screens is made from both keys
  and the connection, so someone in between would show another one. Only your
  yes at the computer lets the device in.
- Port 4280 is open on every network of the machine while a device is paired or
  a code is out. Whoever doesn't have a paired key gets no further than that
  check.
- `cx devices remove` ends open connections of that device at once.

[iPhone and iPad](phone.md#pair-without-either) shows the steps.

## The policy file

An administrator can turn parts of Conterm X off for all users of a machine:

| System | File |
| --- | --- |
| macOS | `/Library/Application Support/ContermX/policy.json` |
| Linux | `/etc/conterm-x/policy.json` |

```json
{
  "managed_by": "the IT department",
  "off": ["pairing", "ports"]
}
```

| Key | Value |
| --- | --- |
| `managed_by` | A name that appears in the refusals. Without it they say *its administrator* |
| `off` | A list of what is turned off, from the table below |

| In `off` | Is refused | Still works |
| --- | --- | --- |
| `tailscale` | Signing in, and opening this machine on Tailscale | Reaching others through an installed Tailscale app |
| `pairing` | New codes. Devices already paired don't get in, and nothing listens for them | |
| `files` | Copying files from and to this machine through its server, also by drop and from a phone | `scp` and all else that isn't Conterm X |
| `ports` | `cx forward` to this machine, and lending it a port | Port forwarding of `ssh` itself |
| `mcp` | `cx mcp` | `cx` in a terminal |
| `plugins` | Installing [plugins](find-plugins.md), and using those installed | Files the user puts in the folder |
| `sharing` | Sharing a session. Guests don't get in | |

A refusal reads:

```
cx: pairing: turned off on this machine by the IT department
```

Things to know:

- The file and the folder it is in must belong to root, and nobody else may be
  able to write to them, their group included.
- A file for which that isn't so, that can't be read or that isn't valid JSON
  turns off all seven. The refusal then says what is wrong with it.
- A word in `off` that isn't in the table has no effect. Check the spelling by
  trying one of the commands.
- It is read when a program starts. After a change, the running server goes on
  as before until it is started again.
- It limits Conterm X, not the user. Someone with a shell can use other
  programs.

## What is stored

On the computer, in `~/Library/Application Support/ContermX` on a Mac and
`~/.local/state/conterm-x` on Linux:

| What | Permissions |
| --- | --- |
| The last 2 MB of each pane's output, its folder, and how to resume its program | File 0600 in a folder 0700 |
| Sessions: names, tabs, splits | File 0600 in a folder 0700 |
| What happened in each session: changes to its layout, and commands that finished, with up to 1000 characters of the line | File 0600 in a folder 0700 |
| Panes closed in the last day, with the same as above, for `cx undo` | File 0600 in a folder 0700 |
| Sessions that other machines [keep a copy of here](machines.md#keep-a-copy-on-another-machine) | File 0600 in a folder 0700 |
| The state of blocks | File 0600 |
| The server's log: when panes and connections came and went, no output | 0600 |
| Tailscale: the setting, the allow list, the node's key | 0600, in a folder 0700 |
| Pairing: this machine's key, the list of devices | 0600 |

**History is not encrypted.** It holds what was on your screen, also a password
or token that a program printed. When a pane is closed its history stays for a
day, so that you can undo that; of more than 100 closed panes the oldest go
first. Ending the session deletes all of it at once, with the list of commands. A
command typed after a space is never put in that list.
Use disk encryption against someone who takes the computer.

Agents have files of their own, in folders of their own. Conterm X reads the
place of a conversation from them, and keeps that.

[Files and environment](paths.md) has the full list, and [iPhone and
iPad](phone.md#what-is-kept-on-the-phone) what is on the phone.

## What goes over the network

These are the connections that Conterm X makes without being told each time:

| From | To | Why and when | Turn it off |
| --- | --- | --- | --- |
| The Mac app | `mahdiarfrm.github.io` | To look for a new version, once a day. No profile of your Mac is sent | Settings › General, **Check for updates automatically** |
| The Mac app | Machines you have used | To list their sessions, by `ssh` or Tailscale | Close their windows; **Forget This Host** when one can't be reached |
| `cx-tailnet` | Tailscale's servers, and your own devices | To be part of your tailnet, while you are signed in | `cx tailscale logout` |
| The iPhone app | The machines you added | To show sessions, and to look for agents in the background | Remove the machine; Background App Refresh in iOS Settings |
| The iPhone app | Tailscale's servers | While you are signed in there | Sign out in the app |

And these when you ask for them:

| From | To | When |
| --- | --- | --- |
| The Mac app | `github.com` | You agree to download a new version |
| `cx`, `ssh` | The machine you name | You use `-S`, `--on` or `ts://` |

The server doesn't connect to anything by itself but through `cx-tailnet`. On
Linux, nothing looks for updates; `apt` does if you use the package. What you
run in a shell, plugins and agents included, makes its own connections.

Tailscale's servers learn what they do of every device: its name, addresses and
when it is there. What passes between your devices is encrypted from one to the
other. The node's own logs are not sent to Tailscale.

## What macOS asks about

macOS holds the server, `cxd`, responsible for the programs in your terminals, and
not the app. To let them into protected folders or take pictures of the screen,
`cxd` is what has to be allowed. Conterm X needs neither for itself.

The welcome has a page for this. Settings › General › Permissions shows the same
later: how things stand, with a button that opens the right list in System Settings. Drag the icon from there into the list, and turn on `cxd`.
Whatever you allow it, every program in every session has, agents and people you
share a session with for typing included.

## Updates and packages

- **Mac app.** The list of versions and each download are signed with an Ed25519
  key whose public half is in the app. What isn't signed with it isn't
  installed: *It isn't signed with Conterm X's key, so nothing was installed.*
  An update is offered, never installed unasked.
- **First download.** The app isn't notarized by Apple, so macOS warns when you
  open it the first time.
- **Linux package.** The list of packages is signed, and `apt` checks it with
  the key you put in `/etc/apt/keyrings`. The list has the SHA-256 of each
  package.
- **`cx -S myhost install`.** The archive comes out of your copy of the app and
  goes over your `ssh`. The host downloads nothing.
- **iPhone app.** You sign it yourself.

## What plugins, scripts and agents may do

Everything you can, except for plugins that you install with `cx plugin install`:

| | Comes from | Runs |
| --- | --- | --- |
| `init.lua` | You | When the app starts and when you change it. Its keys and actions run when used |
| [Installed plugins](find-plugins.md) | A git repository you name | When you open one. They may do only what you allowed |
| Your own [plugins](plugins.md) and [blocks](blocks.md) | `~/.config/conterm-x`, and a few that come with the app | When you open one |
| [Lua scripts](lua.md) | You | When you start them |
| [Agents over MCP](mcp.md) | The app you connect | While it is connected. They can type in any shell, so also run any command |

A page in a [browser](browser.md#what-it-keeps) has cookies of its own, and an agent
can do there whatever you could once you have signed in. A document from the disk can't
read other files, and a page of the web can't open one.

Read a plugin before you put it in the folder or allow it `run`, as you would a
shell script. If
an agent should only look, connect it with `cx mcp --read-only`.

A program in a pane has `CX_PANE` and `CX_SOCKET` and can therefore use `cx`: it
can read your other panes and type in them. That is what makes scripts and
agents work. It holds for every program that runs as you.

What a machine can ask of the Mac that shows its session is little. `cx open`
there can open `http` and `https` pages, and show or download a file, at most
once a second. It can't start programs on the Mac. A [browser](browser.md#on-another-machine)
of that machine is drawn on the Mac, and that machine reads and uses the page. It therefore
loads everything by way of that machine, through a proxy that only the app has the key of,
and what WebKit would look for on the Mac itself is blocked. The same holds for what any
block of that machine draws with HTML.

Fetching a session with `cx -S HOST clone` takes more from that machine: the
layout, the folders, the history and the state of its blocks, which the types of
block that you have here go on from. A command it names to take a program up
again is left out, and so is an agent that is named only in the layout. Fetch from machines that you trust.
