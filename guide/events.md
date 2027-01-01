# Events

The server tells of what happens to its panes and sessions as it happens: a
command began, an agent needs you, a pane was opened. With `cx events` a script
can follow that instead of asking again and again.

```sh
cx events
```

```json
{"event":"command","command":"make test","number":197,"session":"B81D07E4-2C3F-4A90-8E16-5F9A3D60C7B2","pane":"3F2A9C10-6B1E-4D27-9A55-0C7E81D4B2F6"}
{"event":"command","command":"make test","number":200,"exitCode":1,"session":"B81D07E4-2C3F-4A90-8E16-5F9A3D60C7B2","pane":"3F2A9C10-6B1E-4D27-9A55-0C7E81D4B2F6"}
```

Each line is a JSON object. The order of the keys isn't fixed, and new events
and fields may be added, so ignore what you don't know. It goes on until you
stop it or the server leaves; then it ends with 0. With no server running it
says `no server is running` and ends with 1. To follow events doesn't keep the
server running.

With `-S HOST` you get those of another machine. Panes that run there but are
shown in a session here send their events there.

To wait for one thing in one pane, [`cx wait`](commands.md#cx-wait) is shorter
and misses nothing.

## The two kinds

- `cx events` tells of terminals and of what changes in sessions. Its events
  have names such as `command` and `exited`.
- `cx events --blocks` tells of [blocks](blocks.md) of every type, terminals
  too, all in one form: `block`, with the name of what happened in `name`. Use
  it to follow the state of a block.

## Events of panes and sessions

IDs are shortened in the examples below; in real lines they are complete. These
fields are common to most:

| Field | |
| --- | --- |
| `event` | which event it is |
| `number` | its place in the order of events; see [Numbers](#numbers) |
| `pane` | the pane it is about |
| `session` | the session of that pane. Missing if it is in none yet, or no longer |

### opened

A shell was started. It has no place in a session yet; `placed` follows if it
gets one.

```json
{"event":"opened","pane":"3F2A9C10","number":188}
```

### placed

`cx new`, `tab`, `split` or a phone put a pane into a session. `placement` says
what was asked for: `pane`, and where they apply `beside`, `axis`, `cwd`, `type`
for a block that is no terminal, and `host` for a pane that runs on another
machine. `change` is what that did to the layout, with the layout's new
`revision`.

```json
{"event":"placed","number":205,"pane":"7C1D52E8","session":"B81D07E4","placement":{"pane":"7C1D52E8","beside":"3F2A9C10","axis":"vertical","cwd":"/Users/you/app"},"change":{"kind":"place","pane":"7C1D52E8","other":"3F2A9C10","axis":"vertical","cwd":"/Users/you/app","title":"app","revision":2}}
```

A split made in the app's window isn't told of this way. The new shell gives
`opened`.

### command

A command began, or ended if there is an `exitCode`. It comes from shells that
[can report](cx.md#shells-that-can-t-report). `command` is missing if the shell
didn't say which it was. `did` is what was last done in the pane, as in
[`cx ls`](commands.md#cx-ls). `ran` is the command as
[`cx commands`](commands.md#cx-commands) lists it, with the same `number` when it
begins and when it ends; that number is for `cx output --at`. It is missing for
what isn't listed there.

```json
{"event":"command","command":"false","number":200,"exitCode":1,"session":"B81D07E4","pane":"3F2A9C10","ran":{"number":12,"command":"false","folder":"/Users/you/app","began":1798380120.5,"seconds":0.01,"running":false,"status":1}}
```

### agent

An agent in the pane does something else now. `agent` has its `tool` and its
`phase`: `working`, `attention` or `ready`. If it is `ready` because its turn was
broken off, `stopped` is `true`. When there is no agent any more, the field
`agent` is missing.

```json
{"event":"agent","number":209,"pane":"7C1D52E8","session":"B81D07E4","agent":{"tool":"claude","phase":"attention"}}
{"event":"agent","number":212,"pane":"7C1D52E8","session":"B81D07E4"}
```

### exited

The shell has ended. `exitCode` is its status.

```json
{"event":"exited","exitCode":1,"number":220,"session":"B81D07E4","pane":"7C1D52E8"}
```

### renamed

A session has another name, now in `label`. Without `label`, its name was taken
away.

```json
{"event":"renamed","number":217,"session":"B81D07E4","label":"work"}
```

### act

Something was done to a pane or in the app by `cx` or a phone: `resize`, `swap`,
`move`, `zoom`, or one of the app's [actions](actions.md). `command` says what.
If it changed the layout on the server, `change` has how.

```json
{"event":"act","number":215,"pane":"7C1D52E8","session":"B81D07E4","command":"resize up 10.0","change":{"kind":"resize","pane":"7C1D52E8","direction":"up","step":0.1,"revision":3}}
{"event":"act","number":216,"pane":"3F2A9C10","session":"B81D07E4","command":"swap 7C1D52E8","change":{"kind":"swap","pane":"3F2A9C10","other":"7C1D52E8","revision":4}}
{"event":"act","number":219,"pane":"7C1D52E8","session":"B81D07E4","command":"move","change":{"kind":"move","pane":"7C1D52E8","axis":"horizontal","revision":5}}
```

### arranged

The server changed the layout itself, because a pane that had ended was taken
out of it.

```json
{"event":"arranged","number":222,"pane":"7C1D52E8","session":"B81D07E4","change":{"kind":"remove","pane":"7C1D52E8","revision":6}}
```

### regrouped

The groups of a session's tabs were changed from elsewhere than its window, such
as a phone. `regroup` has the `panes`, and the `group` and `name` they are in.

### show, focus and browse

These ask the app for something and have no `number`, as they mean nothing
later. `show` is for a session to be opened, `focus` for a pane to come to the
front, and `browse` for a page or file, which is in `text`.

```json
{"event":"focus","pane":"3F2A9C10","session":"B81D07E4"}
```

## Events of blocks

```sh
cx events --blocks
```

The first line isn't an event. It has the name of the journal and the number of
its last event, for [picking up later](#pick-up-where-you-left-off):

```json
{"journal":"D937489B-7979-4D3C-94A3-FC202F6A3A81","number":187}
```

After that, each line has `"event":"block"`, `block` with the ID, `name` with
what happened, `data` with what belongs to it, `number`, and `session` if the
block is in one.

| `name` | When | `data` |
| --- | --- | --- |
| `opened` | the block is there | `type` |
| `changed` | its state is another | `state`, with only the values that are new. One that is gone is `null` |
| `closed` | it has ended | `status`, if it has one |
| `command` | in a terminal: a command began or ended | `command`, and `status` when it ended |
| `agent` | in a terminal: an agent does something else | `tool` and `phase`; nothing when it is gone |

A type of block can have more events of its own. `cx block inspect TYPE` lists
them.

This is a command that fails in a terminal, with IDs shortened:

```json
{"event":"block","name":"command","block":"3F2A9C10","session":"B81D07E4","number":198,"data":{"command":"false"}}
{"event":"block","name":"changed","block":"3F2A9C10","session":"B81D07E4","number":199,"data":{"state":{"command":"false","running":true,"status":null}}}
{"event":"block","name":"command","block":"3F2A9C10","session":"B81D07E4","number":201,"data":{"command":"false","status":1}}
{"event":"block","name":"changed","block":"3F2A9C10","session":"B81D07E4","number":202,"data":{"state":{"running":false,"status":1}}}
```

And this a terminal that gets a name, and ends:

```json
{"event":"block","name":"changed","block":"7C1D52E8","session":"B81D07E4","number":218,"data":{"state":{"name":"logs"}}}
{"event":"block","name":"closed","block":"7C1D52E8","session":"B81D07E4","number":221,"data":{"status":1}}
```

## Numbers

Every event gets the next number, and later events have higher ones. Both kinds
share one count, so in either of them you see gaps. A gap doesn't mean that you
missed something.

The server keeps the last events in its memory, half a megabyte of them. This is
the journal. It has a name. A server that takes over after an update goes on with
it; after a crash or a restart of the machine a new one begins, with another name.

### Pick up where you left off

Give the journal's name and the last number you saw to `--after`, and you get
first what has happened since:

```sh
cx events --after D937489B-7979-4D3C-94A3-FC202F6A3A81:200
```

```json
{"journal":"D937489B-7979-4D3C-94A3-FC202F6A3A81","missed":false,"number":224}
```

With `--after` there is a first line without `--blocks` too. `missed` says
whether that was all:

- `false`: every event after your number follows, then the new ones.
- `true`: some are no longer known, because they are too old, or it is another
  journal. No old events follow. Look at how things are with `cx ls` or
  `cx block list`, and go on from the `number` in this line.

A program that wants to know the state at any time does it in this order: start
`cx events --blocks`, read the first line, then ask for the state with
`cx block list --json`, and apply the events that come. What is in both does no
harm, since an event says what a value is now, not by how much it changed.

If a program doesn't read its events, the server drops it once more than a
megabyte is waiting. Start again with `--after`.

## In Lua

[Lua](lua.md) reads the JSON for you. `cx.events` takes what you want to see:

```lua
-- Says when an agent anywhere needs an answer.
for e in cx.events { event = "agent" } do
  if e.agent and e.agent.phase == "attention" then
    print(e.agent.tool .. " waits in " .. e.pane)
  end
end
```

```lua
-- Follows the state of one block, for as long as something comes each minute.
for e in cx.events { blocks = true, block = arg[1], name = "changed", timeout = 60 } do
  for name, value in pairs(e.data.state) do print(name, value) end
end
```

The line with the journal isn't given to the loop, and `--after` has no
counterpart there.

[Shell recipes](recipes.md#follow-what-fails) has a script that follows events
without Lua.

## When it doesn't work

| You see | What to do |
| --- | --- |
| `cx: no server is running` | Nothing is open. Open a pane first |
| `cx: --after needs JOURNAL:NUMBER, as the first line gives them` | Both parts, with a colon |
| No `command` events | The shell in that pane [can't report](cx.md#shells-that-can-t-report) |
| No `agent` events | The agent's [integration](agent-status.md#turn-it-on) isn't on |
| Nothing for a pane on another machine | Its events are on that machine: `cx -S HOST events` |
| Your script gets the lines late | The program between buffers them. For `grep` use `--line-buffered`, for `sed` `-l` on a Mac and `-u` on Linux |
