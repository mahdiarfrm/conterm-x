# Share a session

Somebody else in your tailnet can watch a session, or type in it too. They see
that session and nothing else on the machine.

```sh
cx share work --with ann@example.com            # Ann may watch
cx share work --with ann@example.com --type     # and type
cx share work --with ann@example.com --for 2h   # until two hours from now
```

`--with` takes their login in [Tailscale](tailscale.md), which is what says who is
calling. The machine has to be open to the tailnet: `cx tailscale on`. Their
network rules have to let them reach it, as for any machine in it.

They see it with `cx`:

```sh
cx -S ts://NAME ls
cx -S ts://NAME attach PANE
```

## In the app

**File ▸ Share Session** opens the same for the session of the window: whom to
share it with, whether they may type and for how long. Below is who may see it
now, with an eye beside those who are connected, and a button to stop. A session
that is kept on another machine is shared from there.

## See and end it

```sh
cx share                                 # what is shared, and who is here now
cx share --stop work                     # with nobody any more
cx share --stop --with ann@example.com   # nothing with Ann
cx share --stop --all
```

Ending it takes effect at once, also for who is looking. So does sharing it again
without `--type`. A pane that you move to another session is no longer seen.

## What a guest can do

| | Watch | Type |
| --- | --- | --- |
| See the session, its panes and their history | Yes | Yes |
| See a block as it is shown | Yes | Yes |
| Type, run commands, call a block's methods | No | Yes |
| Open, close, name or move panes | No | No |
| See other sessions, copy files, use ports | No | No |

A block that shows a file or a page of a server on your machine shows a guest its
title and text, and not that file or page.

**Who may type in a shell can do everything that you can on that machine.** From
the shell they reach your files and your other sessions. Share to type only with
people whom you would give your account.

A guest never changes the size of a pane. In a smaller window they see the end of
the screen, cut at the edge.

Panes of a session that [run on another machine](machines.md#several-machines-in-one-session)
are not shared with it. Sharing is set at the machine itself, not from another one.
An administrator can turn it off in the [policy file](security.md#the-policy-file).
