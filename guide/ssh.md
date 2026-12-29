# SSH

Any host you can log in to with `ssh` can run your shells. Conterm X uses your
own `ssh`, so your configuration, keys, agent and jump hosts apply. Nothing new
listens on the host.

```sh
cx -S myhost install                 # once, on a Linux host
cx -S myhost new build               # a session there
```

`myhost` is anything you could write after `ssh`: a name from `~/.ssh/config`,
or `user@address`. For another port, give the host a name in your configuration:

```
Host myhost
    HostName build.example.org
    User sam
    Port 2222
```

## ssh typed in a pane

You can also type `ssh myhost` in any pane. That shell ends with the connection,
and Conterm X need not be on the host. The pane's pill shows the host's name, and
a command that runs there for two seconds or longer, as "Building on myhost".

⇧⌘E there opens the [files](files.md#the-files-block) of the host, and ⌥⌘E its
[Neovim](neovim.md), in the folder the shell is in if its title or its reports say
so. The blocks have a connection of their own, made as below. If Conterm X isn't
on the host, a Linux host is offered an installation: into your home folder there,
without root. If the host takes a password only, **Give It My Key** runs
`ssh-copy-id` in a pane, where you can type it once.

How to get to the host is read from the `ssh` that runs in the pane: its user,
port, key file and jump host. So an alias or a script that starts it works too. A
file named with `-F` is not used. From a host you can go on to another one, but the
app can't follow you there: it says "db is reached from myhost, not from this Mac".

The shell there reports nothing, so the server reads the command from the
screen: what stood in the line before your first key is the prompt, and what is
there more at Return is the command. It does so only where the line looks like
the prompt of a shell: with `$`, `#` or `%` at its end, an arrow, or a folder
and `>`. What a password prompt hides isn't on the screen, so it isn't read. The command is over
when the prompt is back; how it ended isn't known, and the pill says "Ended". The
command stays with the server of the pane and is sent to nobody but the apps that
show it.

## How a connection is made

1. `cx`, or the app, starts `/usr/bin/ssh` with the host you named.
2. On the host it runs `cx proxy`, which connects to the [server](server.md)
   there and starts it if there is none.
3. Both sides talk through that `ssh` connection. When it ends, the shells
   don't.

No terminal is made on the host for it, and nothing stays installed in your
login files. What those files print before `cx` answers is skipped.

The names of a user, a host and a jump host have letters, digits and a few signs
such as `.`, `-`, `_` and `@`. One with a `$`, a quote or a semicolon is refused
as "not a host", because `ssh` gives some of them to a shell.

### Where cx is looked for

`cx` need not be on the `PATH` of the host. The first of these that exists is
used:

1. `~/.local/share/conterm-x/Helpers/cx`, where `cx -S myhost install` puts it.
2. `/Applications/ContermX.app/Contents/Helpers/cx`, the app on a Mac.
3. `~/Applications/ContermX.app/Contents/Helpers/cx`.
4. `cx` on the `PATH`, which is where the [Linux package](linux.md#the-package)
   puts it.

So a copy in your home folder on the host goes before the package.

### What ssh is told

| Option | Why |
| --- | --- |
| `ConnectTimeout=10` | A host that doesn't answer is given up after 10 seconds |
| `ServerAliveInterval=5`, `ServerAliveCountMax=3` | A dead connection is noticed after about 15 seconds |
| `ControlMaster=auto`, `ControlPersist=60` | Later commands use the connection that is already there. It stays a minute after the last one |
| `ControlPath=~/.ssh/cx-%C` | The socket of that connection |
| `BatchMode=yes` | Only for connections made without you; see below |

Everything else comes from your configuration. To use another `ssh`, set
`CX_SSH` to its path.

## Passwords and keys

Use a key if you can. `ssh` asks for a password or a passphrase only where there
is a terminal to ask in:

| | May ask |
| --- | --- |
| `cx -S myhost …` in a terminal | Yes |
| The first connection of `cx attach`, also with `--retry` after you press return | Yes |
| Connecting again after the network dropped | No |
| The app, when it looks for sessions in the background | No |

Those that may not ask fail instead. With a password alone, a session doesn't
come back by itself after the network dropped. To set up a key:

```sh
ssh-keygen -t ed25519                # unless you have one
ssh-copy-id myhost
ssh -o BatchMode=yes myhost true && echo ready
```

If the key has a passphrase, load it into your agent with `ssh-add`. On a Mac,
`ssh-add --apple-use-keychain` keeps the passphrase in your keychain.

The first time you connect to a host, `ssh` asks whether its key is right. Do
that once in a terminal; the app can't answer it for you.

## Put Conterm X on a host

On Linux, run `cx -S myhost install`. It needs no root there. The page [Linux
hosts](linux.md) describes this and the package for Debian and Ubuntu. On a Mac,
install the app; `cx` can't do it for you:

```
cx: myhost is a Mac; install the Conterm X app there
```

## When the network drops

See [When the network drops](machines.md#when-the-network-drops). Over `ssh`,
connecting again works only without a question, so with a key.

## When it doesn't work

What `ssh` itself reports is passed on, so most messages are the ones you know.
Try the same without Conterm X first:

```sh
ssh -o BatchMode=yes myhost true
```

| Message | What to do |
| --- | --- |
| `Permission denied (publickey…)` | The host doesn't take your key, or it needs a passphrase. See above |
| `Host key verification failed.` | Connect once with `ssh myhost` and read what it says about the key |
| `Conterm X is not installed on myhost; to install it: cx -S myhost install` | Run that. If it is installed, compare with [where cx is looked for](#where-cx-is-looked-for) |
| `cannot reach Conterm X on myhost` | The connection ended without a reason. Try `ssh myhost`, and see whether a login file there ends the shell |
| `myhost does not answer as Conterm X` | Something else answered. Look for a forced command for your key in `authorized_keys` on the host |
| `not a host: …` | The name starts with `-` or has a space in it |
| `cannot run SSH: …` | `CX_SSH` points to something that can't be run |

**Every command asks for the password.** The shared connection isn't kept. See
whether `~/.ssh` is writable, and whether files named `cx-…` appear in it.

**It hangs after the host changed its address or the laptop slept.** The shared
connection is dead but not noticed yet. Wait 15 seconds, or delete the `cx-…`
socket in `~/.ssh`.

**Shells end when you log out of the host.** That is the host's setting; see [at
login and after logout](linux.md#at-login-and-after-logout).
