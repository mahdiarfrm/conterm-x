# Linux hosts

On Linux, Conterm X is the [server](server.md) and `cx`, without a window. Your
shells run on the host, and you see them from your Mac, a phone, or any terminal
with `cx attach`.

```sh
cx -S myhost install                 # put it on the host, or update it
P=$(cx -S myhost new build)          # a session there
cx -S myhost run $P 'uname -a'
cx -S myhost attach $P               # connects again by itself
```

`myhost` is anything your `ssh` accepts; see [SSH](ssh.md).

## What the host needs

- An x86_64 or aarch64 processor. The programs bring all their libraries, so the
  distribution doesn't matter.
- For `cx -S myhost install`: `sh`, `tar` and `gzip`.
- For the package: `apt`, so Debian, Ubuntu and what is made from them.

Root is needed for the package only.

## Two ways to install

| | `cx -S myhost install` | The package |
| --- | --- | --- |
| Run it | On your own machine | On the host |
| Root | No | Yes |
| For | You | Every user of the host |
| Files | `~/.local/share/conterm-x` | `/usr/lib/conterm-x` |
| `cx` in any shell there | Only in Conterm X's own panes | Yes, `/usr/bin/cx` |
| Updates | When you run it again | With `apt upgrade` |

### From your own machine

```sh
cx -S myhost install
```

```
installed on myhost (x86_64 Linux)
```

It copies an archive that came with your copy of Conterm X, unpacks it beside
the old version and tries it out: a server of its own, one shell. Only if that
works does it take the old one's place. Otherwise it says
`the new version does not run there; nothing was changed`.

To use `cx` in other shells on the host too, link it:

```sh
mkdir -p ~/.local/bin
ln -s ~/.local/share/conterm-x/Helpers/cx ~/.local/bin/cx
```

### The package

On the host:

```sh
sudo mkdir -p /etc/apt/keyrings
curl -fsSL https://github.com/mahdiarfrm/conterm-x/releases/latest/download/conterm-x.asc |
    sudo tee /etc/apt/keyrings/conterm-x.asc > /dev/null
echo "deb [signed-by=/etc/apt/keyrings/conterm-x.asc] https://github.com/mahdiarfrm/conterm-x/releases/latest/download ./" |
    sudo tee /etc/apt/sources.list.d/conterm-x.list
sudo apt update && sudo apt install conterm-x
```

`apt` checks the signature of the list and the hash of the package. The package
runs no scripts when it is installed or removed, and starts nothing. The server
starts when `cx` first needs it.

If a host has the package, `cx -S myhost install` leaves it alone and tells you
how to update it. If you name an archive, it installs a copy in your home
folder, and that copy then goes first over `ssh`.

## At login and after logout

Many hosts keep what you started when you log out. Some end it, because systemd
is set to. There, your shells end with your last login. This stops it, for your
user:

```sh
loginctl enable-linger
```

It also starts your user services at boot. So with both of these, sessions can
be reached as soon as the host is up:

```sh
cx server install
loginctl enable-linger
```

`cx server install` sets up the user service `conterm-x`. With the package it is
the package's own; otherwise the file is
`~/.config/systemd/user/conterm-x.service`. Look at it with:

```sh
systemctl --user status conterm-x
journalctl --user -u conterm-x -n 50
```

`cx server uninstall` turns it off, and ends nothing.

You need this only if the host has to be reachable by [Tailscale](tailscale.md)
or by a [paired phone](phone.md). Over `ssh`, `cx` starts the server when it
isn't there.

## Without ssh

A host can be reached over Tailscale alone:

```sh
cx tailscale login                   # prints an address to open on any device
cx tailscale on
cx server install
```

From then on it is `ts://myhost`. See [Tailscale](tailscale.md).

## Updating

Run `cx -S myhost install` again, or `sudo apt upgrade`. Shells keep running:
the server on the host replaces itself when nobody is typing. See
[Updates](server.md#updates).

If shells run at the time, `install` adds:

```
installed on myhost (x86_64 Linux); 3 shells keep running
on the server already there, which is replaced once they have all ended
```

A server that can replace itself doesn't wait for that. `cx -S myhost server`
shows which program runs.

## What is where

| Folder | Holds |
| --- | --- |
| `~/.local/share/conterm-x` | The programs, from `cx -S myhost install` |
| `/usr/lib/conterm-x`, `/usr/bin/cx` | The programs, from the package |
| `~/.local/state/conterm-x` | The socket, the log, sessions and history. Under `XDG_STATE_HOME` if that is set |
| `~/.config/conterm-x` | Your scripts, plugins and blocks |
| `~/.cache/conterm-x/uploads` | Files you dropped into a session, for 30 days |

[Files and environment](paths.md) names each file.

## Remove it

On the host, end the server first; its shells end with it:

```sh
cx server uninstall
cx server stop --force
```

Then remove the programs, in the way you installed them:

```sh
rm -r ~/.local/share/conterm-x       # from cx -S myhost install
sudo apt remove conterm-x            # the package
```

`~/.local/state/conterm-x` is left, with the history of your panes. Delete it if
you don't need it. To remove the package source, delete
`/etc/apt/sources.list.d/conterm-x.list` and `/etc/apt/keyrings/conterm-x.asc`.

If the machine was signed in to Tailscale, run `cx tailscale logout` before all
this, so that it leaves your network.

## Your own build

You need a checkout of the repository, and Docker.

```sh
bash scripts/setup.sh                # once
bash scripts/build-linux.sh          # both processors, or name one: x86_64
cx -S myhost install dist/conterm-x-linux-x86_64.tar.gz
```

The archive has the four programs, shell integration, terminal descriptions, and
the plugins and blocks that come with Conterm X. `scripts/build-deb.sh` makes
`dist/conterm-x_VERSION_ARCH.deb` from it. An app you build after
`build-linux.sh` contains the archives, so `install` needs no file name.

## When it doesn't work

| Message | What to do |
| --- | --- |
| `myhost runs …, which Conterm X does not support` | Only Linux and macOS are |
| `myhost is …; Conterm X runs on x86_64 and aarch64` | There is no version for this processor |
| `myhost is a Mac; install the Conterm X app there` | Do that |
| `myhost has the conterm-x package, which apt updates: …` | Run the command it gives, on the host |
| `this copy of Conterm X has no build for … Linux; name an archive: …` | [Build one](#your-own-build), and give its path |
| `the new version does not run there; nothing was changed` | The lines above it say why. A home folder where programs may not run is one reason |
| `this needs ssh, which can't use the Tailscale built in here; …` | Give the name your `ssh` knows instead of `ts://…` |
| `cannot tell what kind of machine … is` | A login file on the host prints something or ends the shell. Try `ssh myhost uname -sm` |
| `systemd did not take it` | There is no user session of systemd, as in many containers. Start the server with `cx server start` from what starts the container |

**Shells are gone after a while.** You logged out, and the host ended them. See
[at login and after logout](#at-login-and-after-logout).

**Programs complain about the terminal.** Panes have their own terminal
description. If you go on by `ssh` or `sudo` from there, the other side may not
know it. Put `TERM=xterm-256color` in front of that command.
