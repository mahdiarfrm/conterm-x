# Other machines

`cx -S host` does on another machine that has Conterm X whatever `cx` does here,
and the app shows its sessions beside your own. There are two ways to reach one
from a computer, Tailscale and SSH; a phone can also be paired.

```sh
cx -S ts://studio new build -- make  # a session on the machine `studio`
cx -S ts://studio open build         # show it in a window here
```

In the app, choose **New Session on Host…** in `⌘K`. Every tab and split of that
window runs on the host. Closed ones are listed under **Sessions** with the
host's name.

## Tailscale

It is built in: choose **Sign in with Tailscale** in Settings →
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

```sh
cx tailscale login                   # sign in; on a machine without a browser, open the page on another
cx tailscale                         # your machines, and which are open
cx tailscale qr                      # a code that adds this machine to a phone
cx tailscale logout                  # leave the network, and forget the key
```

## SSH

`host` is anything `ssh` accepts, with your own config and keys.
Nothing listens on the network. [Linux hosts](linux.md) says how to put Conterm X on one.

## Pairing a phone

For a phone without Tailscale, run `cx pair` in a terminal on the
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

## Several machines in one session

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

## Files, ports and links

```sh
cx cp shot.png ts://studio:Desktop/  # copy files, either way
cx -S ts://studio forward 3000 --open   # its localhost:3000, in your browser
cx open http://localhost:3000        # run there: opens in the browser here
cx open report.pdf                   # shows a file; on a phone, offers it for download
```

Files dropped or screenshots pasted into a session on another machine are copied
there, and their path is typed.

*Copy Session Link* and *Copy Tab Link*, in a tab's menu and in `⌘K`,
or `cx link`, give a link that opens the session on your other devices. It holds
the machine's name and the session's ID, no secret; following one runs nothing,
and works on a device that has used that machine before.
