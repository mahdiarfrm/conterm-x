# Server requests

Everything `cx` and the app do is a request to the server, a JSON object that is
sent over a socket. This page is for programs that want to make those requests
themselves. For scripts, the [commands](commands.md) and [Lua](lua.md) are
shorter, and they stay the same when this changes.

**This may change between versions.** The protocol has a number, which is 1.
Within it, fields and requests are added, and those that only the apps use can
change with them. Ignore fields you don't know. If you need to know what a
version does, try it with `cx api`.

## Try a request

```sh
cx api '{"v":1,"op":"list"}'
```

`cx api` sends the object as it is and prints the answer, indented and with its
keys sorted. `v` is the protocol's number and `op` what you ask for. With
`-S HOST` it goes to another machine.

```sh
P=$(cx new build)
cx api '{"v":1,"op":"run","id":"'$P'","text":"echo hi; false"}'
```

```json
{
  "exitCode" : 1,
  "ok" : true,
  "text" : "hi",
  "v" : 1
}
```

What was refused has `ok` false and the reason in `error`:

```json
{
  "error" : "no such pane: 3F2A9C10",
  "ok" : false,
  "v" : 1
}
```

The exit status is 1 then. It is 64 when the text isn't a request: no JSON, no
`v`, or an `op` that doesn't exist.

IDs have to be complete here. That names and the first characters of an ID work
is the doing of `cx`.

## The connection

The server listens on a Unix socket, a file that programs on the same machine
connect to:

| | |
| --- | --- |
| On a Mac | `~/Library/Application Support/ContermX/cx.sock` |
| On Linux | `~/.local/state/conterm-x/cx.sock`, or `conterm-x/cx.sock` in `$XDG_STATE_HOME` |
| In a pane | the path in `$CX_SOCKET` |

It lets in only programs of the same user. There is no password. If nobody
listens, start the server with `cx server start`.

### Frames

Both directions carry frames: one byte for the kind, four bytes for the length
of what follows, lowest byte first, then that many bytes. A frame may be up to
64 MiB. After one that is larger or of an unknown kind, the server closes the
connection.

| Kind | From | Holds |
| --- | --- | --- |
| `J` | both | a request or a reply, as JSON |
| `E` | server | an event, as JSON, after `watch` |
| `O` | server | output of a terminal |
| `I` | you | input for it |
| `R` | you | its new size: columns, rows, width and height in pixels, each two bytes, lowest first |
| `X` | server | how the shell ended, four bytes, lowest first |

Send a request, read its reply, then send the next on the same connection. A
reply doesn't say which request it belongs to. For something that takes long,
such as `wait`, open a connection of its own.

`cx api` prints dates as text. On the socket a date is a number: the seconds
since 1 January 2001, UTC. The one exception is `changed` of a pane, which
counts from 1970 in both. A session's `layout` is JSON in Base64 on the socket.

### An example

This program in Python needs nothing but its standard library. It prints the ID
and last command of each pane:

```
#!/usr/bin/env python3
import json, os, socket, struct

path = os.environ.get("CX_SOCKET") or os.path.expanduser(
    "~/Library/Application Support/ContermX/cx.sock")
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.connect(path)

def send(request):
    body = json.dumps(request).encode()
    s.sendall(b"J" + struct.pack("<I", len(body)) + body)

def exactly(n):
    data = b""
    while len(data) < n:
        part = s.recv(n - len(data))
        if not part:
            raise SystemExit("the server closed the connection")
        data += part
    return data

def receive():
    kind, length = struct.unpack("<cI", exactly(5))
    return kind.decode(), exactly(length)

send({"v": 1, "op": "list"})
kind, body = receive()
for pane in json.loads(body)["panes"]:
    print(pane["id"], pane.get("command", ""))
```

## The reply

Every reply has `v` and `ok`, and `error` if `ok` is false. Whatever else it
holds is named in the tables below. Two errors can come for any request:
`unreadable request`, if it isn't JSON of the right form, and
`protocol 2 is not supported (server speaks 1)`.

## Panes

| `op` | Reads | Reply |
| --- | --- | --- |
| `list` | | `panes`, with the fields of [`cx ls --json`](commands.md#cx-ls); `saved`, IDs of panes that aren't running but would come back as they were |
| `new` | `label`, `cwd`, `set`, `env`, `text`, `elsewhere` | `pane`, `session` |
| `tab` | `sessionID`, and as `new` | `pane`, `session` |
| `split` | `id`, `axis`, and as `new` | `pane`, `session` |
| `read` | `id`, `lines`, `on` | `text` |
| `send` | `id`, `text` | |
| `run` | `id`, `text` | `text`, `exitCode` |
| `wait` | `id`, `until`, `text` | `exitCode`, or `text` for an agent |
| `report` | `id`, `agent` | |
| `label` | `id`, `label` | |
| `kill` | `id` | |

- `text` of `new`, `tab` and `split` is the command to type once the shell is
  ready. `set` is an object with variables to add to its environment. The rest
  of the environment is that of a pane which is there already; `env` is used
  only if there is none to go by.
- `elsewhere` of `new` makes a pane without a session, for one that is kept on
  another machine.
- `axis` is `horizontal` for the right and `vertical` for below.
- `read` with `lines` and `on` keeps the escape sequences for colour. A server
  before 0.23.0 leaves them out.
- `read` without `lines` gives the screen and history, with it only the screen,
  and at most so many lines.
- `send` types the text as it is. Return is `\r`, and ctrl-c is `\u0003`.
- `until` is `idle`, `agent`, `exit` or `text`. There is no time limit; close
  the connection to give up.
- `agent` is `{"tool": "claude", "phase": "working"}`. Without it, the pane has
  no agent any more.
- `label` without a `label` takes the name away.

## Sessions

| `op` | Reads | Reply |
| --- | --- | --- |
| `sessions` | | `sessions`, with the fields of [`cx sessions --json`](commands.md#cx-sessions) |
| `session` | `id` | `sessions` with this one, and its `layout` |
| `rename` | `id`, `label` | |
| `end` | `id`, `panes`, `onlyIfDead` | |
| `place` | `placement`, `sessionID`, `text` | `pane`, `session` |
| `act` | `id`, `text` | `text` |
| `regroup` | `id`, `regroup` | |
| `timeline` | `id`, `lines` | `timeline`, as [`cx timeline --json`](commands.md#cx-timeline) prints it |
| `undo` | `id`, `on` | `changes`, what was done to the layout. With `on` false, does again what was undone |
| `branch` | `id`, `number` | `session`, the ID of the new one |
| `put` | `session`, `window`, `elsewhere` | `revision`, `changes` |

- `end` also ends the shells in `panes`. With `onlyIfDead` it does nothing while
  a shell of the session is running.
- `place` puts a pane that is running, here or on another machine, into a
  session: the one in `sessionID`, or that of the pane `beside`. `placement` is
  an object with `pane`, `beside`, `axis`, `cwd`, `type` and `host`.
- `act` with an `id` changes the layout. `text` is `zoom`, `unzoom`,
  `resize left 10`, `swap ID`, or `move`, `move ID` or `move ID down`. Without
  an `id`, `text` is the name of one of the app's [actions](actions.md). In the
  reply, `text` is `done` when the server did it, `app` when it was passed to an
  app, and missing when no app is there.
- `regroup` puts tabs in a group: `{"panes": [ID], "group": ID, "name": NAME}`.
- `branch` begins with the layout that had the number `number`, or with the one
  there is.
- `put` is how a window stores its session. It isn't for other programs. With
  `window`, an ID the window made up, only what tells the layout from the one
  with the number `revision` is taken, and `changes` is what makes the layout
  that was sent into the server's. Without it, the layout is replaced.

## The app

| `op` | Reads | Reply |
| --- | --- | --- |
| `show` | `id`, `host` | `session`, `text` |
| `focus` | `id`, `sessionID`, `host` | `session`, `text` |
| `browse` | `id`, `text` | `text` |

They pass an event on to the app. `text` in the reply is `app` if one is there
and `phone` if a file or page was offered to a phone. If it is missing, nobody
got it. `text` of `browse` is an address or the full path of a file.

## Events

`watch` turns the connection into a stream of events. After the reply, each
comes in a frame of the kind `E`, with the JSON described under
[Events](events.md).

| Reads | |
| --- | --- |
| `blocks` | the events of blocks, instead of those of panes |
| `others` | those of panes, and also of blocks that are no terminals |
| `on` | events named `output` too: a pane has printed something. They have its last `line`, its `title` and `changed`, and come at most every two seconds for each pane |
| `work` | events named `work` too: a command has gone on for two seconds, or one that did is over. They have `work` with its `command`, for how many seconds it `ran`, and once it `isOver` its `exitCode`, if that is known. `isFar` means that it was typed in an `ssh` and read from the screen |
| `tools` | events named `tool` too: an agent has called a tool or a call is over. Their `text` is what the agent's hook said: `start:ID:NAME:COMMAND`, with the start of the command in Base64, or `end:ID:ok` and `end:ID:fail` |
| `sites` | events named `site` too: somebody who types into the pane is in another folder now or on another machine. Their `site` is as in [`cx ls --json`](commands.md#cx-ls) |
| `after`, `journal` | first what came after this number of this journal |

The reply has `journal` and `number`, and `missed` if you gave `after`. The
connection is closed if more than a megabyte of events is waiting to be read.
`cx api` can't show events; it ends after the reply.

## Attach

`attach` makes the connection a terminal. The reply has `created`, true if a
shell was started. Then the server sends `O` frames, first with the screen and
history as they are, and an `X` frame when the shell ends. You send `I` and `R`
frames. Close the connection to detach.

| Reads | |
| --- | --- |
| `id` | the pane |
| `size` | `{"cols": 100, "rows": 30, "xpix": 0, "ypix": 0}` |
| `existingOnly` | only if it is running. Otherwise a shell is started under that ID |
| `cwd`, `env` | for such a new shell |
| `device` | an ID that a phone gives itself |

A terminal that is out of sight can stay attached and rest. Send `rest` with `on`
as true over the same connection: after the reply it gets no more `O` frames, and
a shell is no longer made as small as that terminal for it. With `on` as false
and the `size` it has by then it is back. If anything changed meanwhile, it gets
the whole screen again.

## Blocks

There is one `op`, `block`, with a request of its own in the field `block`. Its
`verb` says what to do:

| `verb` | Reads | Reply |
| --- | --- | --- |
| `types` | | `types` |
| `list` | | `blocks` |
| `inspect` | `type` or `id` | `contract` |
| `open` | `type`, `args`, `folder`, `beside`, `axis`, `session` | `block`, `session`, `contract` |
| `call` | `id`, `method`, `args` | `result` |
| `close` | `id` | |

`type` is a name or the full path of a file. `args` is an object with the values
that the type or the method takes. A block whose contract has the stream
`terminal` runs a program: `attach`, `send`, `read`, `run`, `wait`, `label` and
`report` work with its ID, `list` has it among the panes, and in the list of
blocks it has `terminal` set to true. That is not only so for the type `terminal`,
so ask for the stream and not for the type. This reads the last line of one:

```sh
cx api '{"v":1,"op":"block","block":{"verb":"call","id":"'$P'","method":"read","args":{"lines":1}}}'
```

```json
{
  "ok" : true,
  "result" : {
    "text" : "~/app %"
  },
  "v" : 1
}
```

A wrong name is answered with the right ones:

```
a terminal has no method “nope”; it has read, wait, send, say, keys, run, resize, rename, report
```

`cx block inspect terminal` prints what each takes and gives. How a type is
written is under [Blocks](blocks.md).

## The server itself

| `op` | Reads | Reply |
| --- | --- | --- |
| `ping` | | `serverPID` |
| `server` | | `server`, with the fields of `cx server status --json` |
| `stop` | `on` | the server stops. With `on` even while shells run, which it ends |
| `clients` | | `clients`, as [`cx clients --json`](commands.md#cx-clients) |
| `share` | `on`, `share`, or `sessionID` and `text` | `shares`. With `on` true, lets the person in `share` see a session: `session`, `who`, `typing` and `until`. With `on` false, ends those of the session `sessionID` and the login `text`; one left out stands for all. Without `on`, lists them |
| `pack` | `id`, `known` | `parcel`: what is kept of the session `id`, for `unpack` on another machine. What is in it can differ in each version. With `known`, from an earlier reply to `mirror`, only what is new since, and nothing if that is nothing |
| `mirror` | `id`, `text`, `host`, `label`, `parcel` | depends on `text`. Without it: `mirrors`, the copies sent from here and kept here. `start` and `stop`: sends the session `id` to `host`, or no longer. For a copy kept here, with its `id`: `known` and `keep` (with a `parcel`) reply `known`, `open` replies `session`, `remove` deletes it |
| `transfers` | `id`, `text`, `transfer`, `teller` | depends on `text`. Without it: `transfers`, the files on their way to or from this machine and the last that are over. `pause`, `resume`, `stop` and `remove`: does that to the one with the `id`; `remove` without one takes all that are over off the list. `follow`: `transfers`, and then an event for each change, with the `transfer` as it is now or the ID of one that was `removed`. `tell` and `job` are for `cx cp`, which tells the server how its copy goes |
| `way` | `id` | `text`, where the `ssh` that runs in the pane leads, as `cx -S` takes it: `sam@build`, or `ssh://sam@build:2222?key=/home/sam/key&jump=gate`. Missing if none runs there |
| `unpack` | `parcel`, `elsewhere` | `session`, the ID of the copy. With `elsewhere`, for one fetched from another machine, no command it names is kept |

## Machines and devices

These are behind `cx tailscale`, `cx pair` and `cx devices`;
[Tailscale](tailscale.md) and [iPhone and iPad](phone.md) say what they mean.
`pair`, `devices` and `share` are answered only on the machine itself, not over the
network.

| `op` | Reads | Reply |
| --- | --- | --- |
| `machines` | `existingOnly` | `machines`: your other computers on the tailnet. Each is tried, which takes a moment; with `existingOnly` it says at once what is known, and only of your own |
| `tailnet` | `on`, `allow` | `server`. Lets others in over Tailscale, or no longer |
| `node` | `insideVPN` | `node`: the Tailscale built in. `insideVPN` sets whether it has to stay inside a VPN |
| `login` | `on` | `node`. Begins to sign in; `on` false gives up |
| `logout` | | `node` |
| `access` | | `access`: whether macOS gives this server's shells `files` (Full Disk Access) and `screen`, and the `program` to allow. Nothing on Linux |
| `pair` | `text`, `allow` | `pairing`. `text` is `start`, `yes`, `no` or `stop` |
| `devices` | `text`, `id` | `devices`. With `text` `remove`, takes away the one in `id` |

## Streams

After these, the connection carries bytes for something else, in `I` frames from
you and `O` frames from the server. An empty frame ends one direction. Copying
files and forwarding ports are made of them.

| `op` | Reads | |
| --- | --- | --- |
| `pipe` | `text`, `set` | runs a command line with `sh`. What you send is its input, what comes is its output. At the end there is a reply with `exitCode`, and in `text` the end of what it wrote to standard error |
| `dial` | `text`, `port` | connects to a port, on the machine in `text` as the server sees it |
| `lend` | `port` | listens on a port of the server's machine. The reply has its number in `text`; for each connection comes an event named `connection`, with its ID in `text` |
| `answer` | `id` | takes such a connection, on a connection of its own. After 15 seconds it is gone |

## When it doesn't work

| You see | What to do |
| --- | --- |
| `cx: usage: cx api '{"v":1,"op":"list"}'` | The JSON isn't a request. Is `v` there, and is the `op` spelled as here? Are the quotes still there after your shell had them? |
| `unreadable request` | The same, on the socket |
| `no such pane: …` | Give the whole ID, as `cx new` prints it |
| The connection is refused, or there is no such file | No server is running: `cx server start` |
| It closes after your request | The length in the frame is wrong, or its bytes are in the wrong order |
| No reply comes | `run` and `wait` answer only when it is over |
| `… turned off on this machine by …` | [The policy file](security.md#the-policy-file) |
