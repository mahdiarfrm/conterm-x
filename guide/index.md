# Get started

Conterm X is a terminal whose shells run in a small server, `cxd`, on the machine
they belong to. Windows show them. Close a window, quit the app or lose the
network, and the shells go on; any of your devices can show them again.

## Install

Download the disk image from the
[latest release](https://github.com/mahdiarfrm/conterm-x/releases/latest) and
drag ContermX onto Applications. It needs Apple silicon and macOS 14 or later;
Liquid Glass needs macOS 26.

The app isn't notarized by Apple, so macOS stops it the first time. Click
**Done**, then choose **Open Anyway** in System Settings › Privacy & Security.

The iPhone and iPad app is in
[conterm-x-ios](https://github.com/mahdiarfrm/conterm-x-ios#install). For the
Linux machines you connect to, see [Linux hosts](linux.md).

## See a shell outlive its window

1. Open Conterm X and start something that takes a while:

```sh
for i in $(seq 600); do echo "still going: $i"; sleep 1; done
```

Then:

1. Close the window with `⇧⌘W`.
2. Open a new window with `⌘N`.
3. Press `⌘K` and look under **Sessions**. The one you closed is there.
4. Choose it. The count has gone on without you, and nothing is missing above it.

## Split, and work from the command line

Press `⌘D` for a pane beside the one you are in, `⇧⌘D` for one below. The same
can be asked for in the shell, with the command `cx`, which every pane has:

```sh
P=$(cx split --down)          # a pane below; prints its ID
cx run $P 'ls -la'            # runs there, prints here, exits with its status
cx kill $P                    # ends it
```

Whatever `cx` does, a script, a key of your own or an AI agent can do as well.

## Reach it from elsewhere

- From another Mac or a Linux machine: [Tailscale](tailscale.md) or
  [SSH](ssh.md).
- From an iPhone or iPad: [scan a code](phone.md).

## Where to go next

| You want to | Read |
| --- | --- |
| Know what the parts are | [How it works](concepts.md) |
| Find your way in the app | [The window](window.md), [Keyboard shortcuts](shortcuts.md) |
| Know what survives what | [Restarts and crashes](restore.md) |
| Let an AI agent use your terminals | [AI agents](agents.md) |
| Write scripts, keys and actions | [Shell recipes](recipes.md), [Actions and keys](init.md) |
| Add something of your own to a window | [Blocks](blocks.md), [Plugins](plugins.md) |
| Look something up | [Commands](commands.md), [Settings](settings.md) |
| Know why the window looks as it does | [Its parts and their reasons](design.md) |
| Find out why something doesn't work | [Troubleshooting](troubleshooting.md) |
