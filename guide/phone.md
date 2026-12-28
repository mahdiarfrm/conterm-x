# iPhone and iPad

The app for iPhone and iPad shows the sessions of your computers. Your shells
run there, not on the phone: you see the same terminals as on the Mac, can type
in them, and can put the phone away at any time.

It needs iOS or iPadOS 26. On the computer you need Conterm X, on a Mac or a
[Linux host](linux.md).

## Install it

The app isn't in the App Store. Each release has an unsigned file,
`ContermX-unsigned.ipa`, which you sign with your own Apple account using a
sideloading tool. Get it from the
[releases](https://github.com/mahdiarfrm/conterm-x-ios/releases).

- With a free Apple account, the signature lasts 7 days. Then sign it again.
- Keep the app extension when the tool asks. The Live Activity is in it.

You can also build it yourself with Xcode; the repository says how.

## Add a computer

| Way | Use it when | On the computer |
| --- | --- | --- |
| Tailscale | You want to reach it from anywhere | `cx tailscale login`, `cx tailscale on` |
| SSH | You can log in to it by `ssh` | Conterm X installed, nothing more |
| Pairing | You use neither | `cx pair`, and yes to a question |

On first start the app offers all three. Later, go to Settings › Machines and
tap **+**.

### With Tailscale

1. Open the computer to your devices: `cx tailscale on` there, or **Open to my
   devices over Tailscale** in its Settings › Machines.
2. In the phone's app, choose **Sign in with Tailscale**. The phone joins your
   network as a device of its own. You don't need the Tailscale app.
3. Pick the computer under **On Your Tailnet**, or scan its code:
   `cx tailscale qr`, or **Show Code** in the Mac's Settings › Machines.

**Add My Machines** in Settings › Machines does the third step by itself, for
each computer that is signed in to Tailscale as you and open to your devices.
It is off until you turn it on. A machine that you remove stays away until you
add it by hand.

If you have the Tailscale app on the phone and it is on, that works too: add the
computer by its name without signing in.

[Tailscale](tailscale.md) says who else can connect.

### With SSH

Under **+**, choose **SSH** and enter host, port and user. Then either a
password or a key:

- **Make a New Key** makes an Ed25519 key on the phone. **Copy Public Key**
  gives you the line for `~/.ssh/authorized_keys` on the computer.
- **Import a Key** takes one you have, with its passphrase if it has one.

The first time, the app asks **Is this the right machine?** and shows the
fingerprint of the host's key. Compare it on the computer before you tap
**Trust**:

```sh
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
```

On a Mac, turn on Remote Login in System Settings › General › Sharing. If the
host is on your tailnet, the connection goes through it.

The app doesn't read an SSH configuration, and has no jump hosts and no agent.

### Pair without either

Pairing connects a phone with a computer directly. Both have to be on the same
network, or the computer at an address that the phone can reach.

1. Run `cx pair` in a terminal on the computer. It prints a code.
2. Scan it in the app under **Add a Machine**, or with the phone's camera.
3. The phone shows a number of six digits, and the computer asks whether it is
   the same as its own.
4. If it is, type `y` on the computer.

```
“Sam's iPhone” at 192.0.2.17 wants in, and can then do all you can here.
Does it show 123 456? [y/N] y
Paired. See your devices with cx devices, and remove one with cx devices remove NAME.
```

The number is made from the keys of both sides and this one connection. If it
differs, someone is in between: say no.

The code works once, for five minutes. From then on the phone connects by
itself. Nothing is typed again, and no password is stored.

If the phone should reach the computer from outside, name an address that leads
to it. Your router has to pass port 4280 on; `cx` doesn't arrange that.

```sh
cx pair --host home.example.org
```

You can give `--host` several times. Without it, the code has up to two of the
computer's addresses and, for a Mac, its `.local` name. If they change, pair
again. macOS may ask whether `cx-tailnet` may accept connections; allow it.

## Remove a device

A paired phone is removed on the computer:

```sh
cx devices
```

```
Sam's iPhone  seen 2026-05-04 09:12  7c1e90ab…
```

```sh
cx devices remove "Sam's iPhone"
```

It is cut off at once, also in the middle of a session. With the last one, the
computer stops listening for devices. If two have the same name, use the ID.

For the other two ways:

- Tailscale: remove the phone in Tailscale's [list of
  machines](https://login.tailscale.com/admin/machines).
- SSH: delete its line from `~/.ssh/authorized_keys`, or change the password.

Do this when you lose a phone.

## What you can do

- See the sessions of all your computers, and which agents wait for you.
- Open a session, type in it, and move between its tabs and panes.
- Start sessions, tabs and splits, rename them, and close them.
- See and change tab groups.
- Look through a computer's folders and download files. Send photos and files
  into a session: they are copied to `~/.cache/conterm-x/uploads` there, and
  their path is typed.
- Leave a transfer running while you do something else in the app. Three run at
  a time, and one that broke off can go on.
- Use [blocks](blocks.md), such as the list of files, with their images, web pages
  and fields. A page of a server on the block's computer opens here as well.
- Use panes that run on another computer than the rest of their session. If the
  phone doesn't know that computer yet, the pane offers to add it.
- Open links to sessions that you copied on another device.
- Search all of it in the command palette.

A program on the computer can offer you something with `cx open`:

```sh
cx open report.pdf                   # to download it
cx open http://localhost:3000        # a page
```

If the phone is locked or the app isn't open, the offer waits for it. From a pane
that you use on the Mac, add `--on phone`. Folders can't be sent.

The pane you look at gets as narrow as the phone, on the Mac too, until you
leave it. See [One pane in several
places](server.md#one-pane-in-several-places).

## What it can't do

- Run shells on the phone itself.
- Work without a connection. It shows what the computer has.
- Change the settings, scripts or plugins of the computer, other than in a
  terminal.
- Install Conterm X on a computer.

## Notifications and the Live Activity

When an agent is done or needs you, the app tells you with **Done** or **Waiting
for you**. While one works, the Live Activity on the Lock Screen and in the
Dynamic Island shows up to three of them and for how long. Which programs count
as agents is in [Agents at work](agent-status.md).

iOS asks for permission the first time an agent works. Both can be turned off in
the app under Settings › Agents.

There is no server of ours that could send notifications, so the phone has to
look for itself:

| | What it knows |
| --- | --- |
| The app is open | Everything, at once |
| The first half minute after you leave it | Everything, at once |
| Later | What it finds when iOS lets it look: never more often than every 5 minutes, and often much later |

The Live Activity says when it last looked. If you need to know at once, keep
the app open.

## What is kept on the phone

| What | Where |
| --- | --- |
| Passwords, private keys, the pairing key | The Keychain, for this device only and only while it is unlocked |
| The list of machines, known host keys | The app's own storage |
| The Tailscale key | The app's own storage, left out of backups |
| Downloads and the list of transfers | The app's own storage, until you delete them |

## When it doesn't work

| Message | What to do |
| --- | --- |
| *Not open to your devices* | Run `cx tailscale on` on the computer |
| *No machine has that name. Is Tailscale on, here and there?* | Compare the name with `cx tailscale` on the computer |
| *No machine named … is on your tailnet.* | The computer isn't signed in, or to another network |
| *No answer. Is Tailscale on, here and there?* | Look at `cx server` on the computer. If nothing runs, `cx server install` |
| *Your sign-in to Tailscale has ended. Sign in again in Settings.* | Do that |
| *There is no password or key for it. Edit the machine to add one.* | Do that. They don't come along to a new phone |
| *This code has been used or is too old. Make a new one with: cx pair* | Do that |
| *This device isn't paired with the computer any more.* | It was removed there. Pair again |
| *The computer can't be reached. …* | Is it on, and on the same network? Did its address change? Then pair again |
| *Another computer answered at this address. Nothing was sent to it.* | The address now belongs to another. Pair again |
| *This device's key is missing or locked. …* | Unlock the phone. If it stays so, pair again |
| *Conterm X isn't running there.* | Start it, or have it [start at login](server.md#start-at-login) |
| *The session is on …. Add that machine first.* | A link leads to a computer the phone doesn't know |

On the computer, `cx pair` can say:

| Message | What to do |
| --- | --- |
| `cx pair asks a question; run it in a terminal` | It can't be used in a script |
| `nobody used the code in time` | Run it again |
| `not paired` | You didn't say yes |
| `port 4280 is taken` | Another program uses the port |
| `the addresses are too long for a code; give one with --host` | Do that |
| `pairing: turned off on this machine by …` | An administrator did. See [the policy file](security.md#the-policy-file) |

**The phone finds nothing on a public network.** Such networks often keep
devices apart. Use Tailscale there.

**A notification came late or not at all.** See above: iOS decides when the app
may look. Background App Refresh has to be on for the app in iOS Settings.
