# Tailscale

[Tailscale](https://tailscale.com) connects your devices in a private network, a
*tailnet*, whether they are at home or away. Conterm X has it built in. You sign
in once on each machine, open the ones you want to reach, and use them by name.

```sh
cx tailscale login                   # on both machines
cx tailscale on                      # on the one to be reached
cx -S ts://studio ls                 # from the other
```

## The built-in node

Conterm X joins your tailnet as a device of its own. It needs no Tailscale app,
no administrator rights and no VPN setting, and it doesn't touch the traffic of
other programs. Only Conterm X uses it.

The device is named after the machine with `-cx` at the end, so the Mac `studio`
is `studio-cx` in Tailscale's list. Conterm X leaves the ending out: you write
`ts://studio`. If the name is taken, Tailscale adds a number, as after signing in
again.

A machine can be in Tailscale's list more than once: with this device, with the
Tailscale app, by an earlier sign-in or by Rex. Conterm X shows it once, and
never the machine you are on.

The program is `cx-tailnet`, which the [server](server.md) starts and watches.
If it stops, the server starts it again.

macOS asks once whether Conterm X may find devices on local networks. Allow it:
machines on the same network then reach each other directly. Without it everything
goes through one of Tailscale's relays on the internet, which works and is slower.
It is in System Settings > Privacy & Security > Local Network.

## Sign in

In the app: Settings › Machines, **Sign in with Tailscale**. Finish on the page
that opens in your browser. **Open Page Again** brings it back.

In a terminal:

```sh
cx tailscale login
```

```
To sign in, open

  https://login.tailscale.com/a/…

Signed in as you@example.com. This machine is studio.
```

You have 15 minutes. `ctrl-c` cancels. If your network requires that new devices
are approved, the last line says that an admin has to do it; after that it works
by itself.

### On a machine without a browser

Open the address on any other device. When you are connected by `ssh`, `cx`
doesn't try to open a browser on the far side. On a Linux host it never does. To
keep it from doing so on a Mac, add `--no-open`.

## Open a machine

Signing in lets a machine reach others. Being reached is separate, and off until
you turn it on, on that machine:

```sh
cx tailscale on
```

```
Open to your own machines, as ts://studio.
From another of your machines: cx -S ts://studio ls
It is there while the server runs; to have it from login on: cx server install
```

In the app it is **Open to my devices over Tailscale** in Settings › Machines.
**Start the server at login**, below it, is `cx server install`.

`cx tailscale off` closes it again. While it is on, the server stays, also with
no shell to keep.

## See your machines

```sh
cx tailscale
```

```
tailscale     built in, signed in as you@example.com
this machine  open to your own machines, as ts://mini

ts://studio   macOS  ready
ts://myhost   linux  online; there, run: cx tailscale on
```

| State | Means |
| --- | --- |
| `ready` | You can use it now |
| `online; there, run: cx tailscale on` | It is on the network, but not open |
| `offline, last seen 3 h ago` | Tailscale can't reach it: it is off, asleep or without a network, or Tailscale is off there |

Only Mac and Linux machines are listed. The same list is in Settings › Machines
under **Your machines**, with a **New Session** button for each that is ready.
With `--json` each machine has `host`, `os`, `via` and `state`; there, `closed`
is the one that isn't open.

## Connect them automatically

**Connect my machines automatically** in Settings › Machines saves you choosing
each machine. It is off at first; the app offers it once, after you sign in.

While it is on, the app looks every minute, and as the Mac wakes, for machines
that are signed in to Tailscale as you and open. Their sessions are in the
overview and stay up to date. A machine that goes to sleep stays in the list, and
is connected again when it is back.

- Turning it on also opens this Mac, as `cx tailscale on` does. If you have let
  other people in with `--allow`, or shared a session, it leaves that to you. To connect to others
  without being reachable, turn **Open to my devices over Tailscale** off again.
- Each machine is turned on by itself: on a Mac with this switch, on a Linux host
  with `cx tailscale on`.
- Machines of other people on your network are never connected automatically, nor
  are those with a tag, or two that go by the same name.
- **Hide** beside a machine leaves it out. **Connect** has it back.
- Turning it off takes away the machines that you haven't used. This Mac stays
  open until you turn that off too.

With this, whoever gets into one of your machines, or into your Tailscale account,
has a terminal on all of them. Protect the account with two-factor sign-in, and
remove devices that you lose.

## Who may connect

For each caller, the server asks Tailscale who it is. Devices signed in as you
get in. Nobody else does, unless you name them:

```sh
cx tailscale on --allow sam@example.com --allow tag:build
```

| Value | Lets in |
| --- | --- |
| *none* | Your own devices |
| `sam@example.com` | The devices of this user as well |
| `tag:build` | Devices with this tag |
| `*` | Everyone and everything on your tailnet |

- Someone you let in can do all that you can do in a terminal there, as you.
  There is no way to let a person only look.
- Each `cx tailscale on` sets the list anew. Without `--allow` it is empty
  again. The switch in the app leaves the list as it is.
- A device with a tag belongs to no user. It gets in by its tag or `*` only. If
  this machine itself has a tag, your own devices need to be named too.
- The rules in Tailscale's own admin console come first. What they block never
  gets here.

Someone who isn't let in reads `studio doesn't let sam@example.com in`, and the
log of `studio` has a line for it.

## Add a phone

```sh
cx tailscale qr
```

This prints a code that holds the machine's name. Scan it in Conterm X on the
phone, or with its camera. The phone has to be on the same tailnet. In the app
it is **Show Code** beside **Add to iPhone or iPad**. The code is no secret and
lets nobody in. See [iPhone and iPad](phone.md).

## With a VPN

On a Mac, the built-in node goes around a VPN or a proxy that carries everything
else, over the network below it. A VPN that fails then doesn't cut you off from
your machines. If the node can't get out that way, it goes through the VPN, and
goes back once the network below answers again. Through a VPN your machines
often reach each other by a relay only, which is slower. On Linux it uses the
network that has the default route, which some VPNs leave as it is and so don't
carry the node.

What goes around it is encrypted, but your internet provider can see that you use
Tailscale, and Tailscale and your other machines see your own internet address.
If that isn't wanted, or not allowed, keep the node inside:

```sh
cx tailscale inside-vpn on
```

In the app it is **Keep Tailscale inside my VPN** in Settings › Machines. You can
turn it on before you sign in.

- The node then goes wherever the system sends the traffic of other programs. If
  the VPN stops working, your machines are out of reach until it works again.
- It is no kill switch. When the VPN is turned off, the system sends everything
  over the network below it, and the node with it. To prevent that, use the
  setting of the VPN itself.
- While you are signed in here, the Tailscale app isn't used in its place, as it
  may go around the VPN. Without a sign-in here the setting changes nothing: the
  app has its own way out.
- Changing it connects the node anew, which takes a few seconds. Do it from
  another machine with care: if the VPN there doesn't work, you can't get back in.

## With the Tailscale app instead

If you don't sign in here and the Tailscale app is installed and running,
Conterm X uses that. The first line of `cx tailscale` then says
`the installed Tailscale`. Nothing else changes for you. If you sign in here as
well, the built-in node is used.

`cx` looks for the program `tailscale` in the app in `/Applications`, then in
`/usr/local/bin`, `/opt/homebrew/bin`, `/usr/bin`, `/usr/sbin` and
`/run/current-system/sw/bin`. For another place, set `CX_TAILSCALE`.

In the app, **Sign In Here Instead** changes to the built-in node.

## Sign out

```sh
cx tailscale logout
```

This takes the machine off your tailnet and deletes its key. Shells go on. If
Tailscale can't be told, the key is deleted all the same, and the message has
the address of the page where you can remove the machine from the list.

## Ports and files

| | |
| --- | --- |
| Port | 4279, TCP. With the built-in node it exists only inside the tailnet. With the Tailscale app the server listens on this machine's Tailscale addresses and on no other |
| Settings, allow list | `tailscale.json`, beside the server's socket |
| Key and state of the node | The folder `tailnet`, in the same place, readable only by you |
| Tailscale's own log collection | Turned off in the built-in node |

[Files and environment](paths.md) has the folders for Mac and Linux. Behind a
proxy, the node uses the usual `HTTPS_PROXY` variables of the server's
environment. It ignores `TS_AUTHKEY`; signing in always takes the page.

## When it doesn't work

The [mark in the window's bar](window.md#whether-tailscale-is-connected) shows
whether this Mac is connected. After a restart, the Tailscale app may not have
started: click the mark, then **Turn On**. To have it start by itself, turn on
the app's own setting for that.

Look at both sides with `cx tailscale`, then at `cx server logs` on the machine
that should answer.

| Message | What to do |
| --- | --- |
| `not signed in to Tailscale; do it in Settings > Machines, or with: cx tailscale login` | Sign in on this machine |
| `no machine named studio on your tailnet` | Compare with the list of `cx tailscale`. Both have to be signed in to the same tailnet |
| `Tailscale is off`, `Tailscale is signed out` | Turn it on or sign in here, by the mark in the window's bar |
| `studio is offline` | Wake it. Check that it has a network and that its server runs: with the built-in node, the machine is online only while the server is |
| `Conterm X on studio isn't open to Tailscale; there, run: cx tailscale on` | Do that. If it is on, the server there isn't running: `cx server install` starts it at login |
| `studio does not answer: …` | Rules in Tailscale's admin console may block port 4279 |
| `studio doesn't let … in` | You are signed in as someone else there. See [who may connect](#who-may-connect) |
| `this is the same machine` | Leave out `-S` |
| `your Tailscale sign-in has ended; …` | The key has expired. Sign in again |
| `an admin of your Tailscale network has yet to approve this machine` | Ask for it. Nothing has to be repeated here |
| `Tailscale is still connecting` | Wait a few seconds |
| `Tailscale is off`, `Tailscale is signed out` | This is about the Tailscale app. Turn it on, or sign in here |
| `port 4279 is taken` | Another program has the port, or a second server of yours |
| `nobody signed in in time; try again` | The 15 minutes are over |
| `this copy of Conterm X came without its own Tailscale` | It was built without `cx-tailnet`. Use the Tailscale app, or a release |
| `tailscale: turned off on this machine by …` | An administrator did. See [the policy file](security.md#the-policy-file) |

**It works, but slowly.** Two Macs on the same network may be connected through a
relay. On both, look at System Settings > Privacy & Security > Local Network:
Conterm X has to be turned on there.

**It worked until you logged out.** The server ended with your login. On a Mac,
turn on **Start the server at login**. On Linux, see [at login and after
logout](linux.md#at-login-and-after-logout).
