# Lua scripts

`cx do` runs a script in Lua, a small programming language that is built into
`cx`; there is nothing to install. The `cx` functions do what the
[commands](commands.md) do, but give you values instead of text, so there is no
JSON to take apart. Use it when a shell script gets long, or on a machine where
you don't know which tools there are.

```lua
-- check.lua: runs the tests in a pane below this one.
local pane = cx.split(nil, { down = true })
local status, output = cx.run(pane, "make test", { timeout = 600 })
if status == 0 then cx.kill(pane) end
return status
```

```sh
cx do check.lua
```

Every function is listed under [Lua functions](lua-reference.md). The language
is Lua 5.4 with its standard libraries. The same functions work in the actions
of your [init.lua](init.md), and [plugins](plugins.md) have more of them to draw
with.

## Run one

```
cx do FILE.lua [ARGUMENT]...
cx do -e CODE [ARGUMENT]...
```

```sh
cx do check.lua
cx do -e 'for _, p in ipairs(cx.panes()) do print(p.id, p.cwd) end'
```

It runs in the terminal you type it in: `print` writes there, `io.read` reads
the keyboard, and ctrl-c stops it.

### Arguments

They are in the table `arg` from 1 on, and in `...`:

```lua
local name = arg[1] or "nobody"
print("hello " .. name, #arg)
```

```
$ cx do hello.lua Sam --loud
hello Sam	2
```

Everything after the file is the script's, options too. So `-S` and options of
`cx` itself go before `do`.

### Status

The number that the script returns is the status that `cx do` ends with. Without
one it is 0. `os.exit(3)` ends a script anywhere.

## Panes in a script

A pane is a string, its ID. What opens one returns it, with the session it is
in:

```lua
local pane, session = cx.new("build", { cwd = "/tmp", command = "make" })
```

Give the ID on to the other functions. Its first four characters or more will
do, but the name from `cx label` isn't understood here. Where a pane is left out
or `nil`, the one that the script runs in is meant. Sessions can be given by
name too.

Options are always a table at the end:

```lua
cx.read(pane, { lines = 20 })
```

## Errors

A function that can't do its work stops the script, says where, and ends it with
status 1:

```
cx: check.lua:3: cx.run: the pane is busy: sleep 100
```

If you want to go on, wrap the call in `pcall`. It returns `false` and the error
instead:

```lua
local ok, problem = pcall(cx.read, "3F2A")
if not ok then print(problem) end      -- cx.read: no such pane: 3F2A
```

A command that fails in a pane is no error. `cx.run` and `cx.exec` return its
status.

## Wait

`cx.wait` waits for the prompt, for a text, for an agent or for the end of the
shell. It returns `true`, or `false` when the time was up; it doesn't raise an
error for that:

```lua
local server = cx.split()
cx.send(server, "python3 -m http.server 8000", { enter = true })
if cx.wait(server, { text = "Serving HTTP on", timeout = 30 }) then
  cx.open("http://localhost:8000")
end
```

`cx.run` with a `timeout` does raise one, `cx.run: timed out`, because then
there is no result to return. The command goes on in its pane.

With `agent = true`, `cx.wait` returns what the agent does now: `"ready"`,
`"attention"`, or `"ended"` if there is none any more.

`cx.sleep(0.5)` waits for a time.

## Events

`cx.events` gives what happens as it happens, for a `for` loop:

```lua
for e in cx.events { event = "command" } do
  if e.exitCode and e.exitCode ~= 0 then print(e.pane, e.command) end
end
```

The table picks what you get: `event`, `pane`, `session`, `block` or `name`.
With `timeout`, the loop ends when nothing that fits has come for so many
seconds. It also ends when the server leaves. What the events are and which
fields they have is under [Events](events.md).

Only what happens after the call is seen. Start to listen before you do
something whose event you wait for, or use `cx.wait`, which also knows what is
over.

## Other machines

`cx.host(NAME)` gives all the functions again, for another machine. `NAME` is
what `cx -S` takes:

```lua
local studio = cx.host("ts://studio")
local pane = studio.new("build", { cwd = "~/app" })
print(studio.run(pane, "make"))
```

The ID belongs to that machine, so use it with `studio`. The connection is made
at the first use, and that is where an error comes up. `cx.host("local")` is
this machine.

To have a script work as a whole on another machine, start it with `-S`. The
script runs here, and its `cx` functions work there:

```sh
cx -S myhost do check.lua
```

A pane that runs on another machine but is shown in a session here is opened
with `on`: `cx.split(nil, { on = "ts://studio" })`.

## Blocks

A [block](blocks.md) is anything the server keeps, not only terminals.
`cx.block` has the functions that `cx block` has:

```lua
local files = cx.block.open("files", {}, { beside = os.getenv("CX_PANE") })
local screen = cx.block.call(pane, "read", { lines = 5 })
print(screen.text)
```

`cx.block.call` always returns a table, with the names that the method gives.

## Example: several commands at once

It runs each command in a pane of its own, waits for all of them, and shows the
end of those that failed.

```lua
-- parallel.lua COMMAND...: runs each command in a pane of its own, all at once,
-- and says how each ended.
if #arg == 0 then
  io.stderr:write("usage: cx do parallel.lua COMMAND...\n")
  os.exit(64)
end

-- The first pane makes the session; the rest are split off below.
local jobs, last, session = {}, nil, nil
for i, command in ipairs(arg) do
  local pane
  if i == 1 then
    pane, session = cx.new("parallel", { command = command })
  else
    pane = cx.split(last, { down = true, command = command })
  end
  jobs[i] = { pane = pane, command = command }
  last = pane
end

-- Each wait returns at once for a pane that has finished already.
local failed = 0
for _, job in ipairs(jobs) do
  if not cx.wait(job.pane, { timeout = 600 }) then
    job.status = "still running"
  end
end

for _, pane in ipairs(cx.panes()) do
  for _, job in ipairs(jobs) do
    if job.pane == pane.id then job.status = job.status or pane.exitCode end
  end
end

for _, job in ipairs(jobs) do
  print(job.status, job.command)
  if job.status ~= 0 then
    failed = failed + 1
    print(cx.read(job.pane, { lines = 5 }))
  end
end

if failed == 0 then cx.finish(session) end
return failed
```

```
$ cx do parallel.lua 'make lint' 'make test'
0	make lint
1	make test
~/app % make test
test_login: expected 200, got 500
make: *** [test] Error 1
~/app %
$ echo $?
1
```

If all is well the session is ended. Otherwise it stays, and `cx open parallel`
shows it. The status is the number of commands that failed.

## Example: ask several machines

```lua
-- disk.lua MACHINE...: how full the home disk of each machine is. Ends with 1 if
-- one of them is over the limit.
local limit = 90
local worst = 0

for _, name in ipairs(arg) do
  local status, output = cx.host(name).exec("df -P . | tail -1")
  local used = status == 0 and tonumber(output:match("(%d+)%%"))
  if used then
    print(name, used .. "%")
    worst = math.max(worst, used)
  else
    print(name, output)
  end
end

return worst > limit and 1 or 0
```

```
$ cx do disk.lua studio mini myhost
studio	41%
mini	95%
myhost	ssh: Could not resolve hostname myhost
$ echo $?
1
```

`cx.exec` runs a command without a pane and gives its status and output. Here it
is the better choice, since nobody needs to see it. A machine that isn't there
gives a status other than 0 and the reason as the output.

## When it doesn't work

| You see | What to do |
| --- | --- |
| `cx: cannot read check.lua` | The path is wrong. The status is 2 |
| `options are given as a table, like { timeout = 5 }` | Write `cx.read(p, { lines = 5 })`, not `cx.read(p, 5)` |
| `attempt to call a nil value` | There is no such function. Look at [the list](lua-reference.md); not every command has one |
| `cx.action belongs in init.lua` | Actions and keys go in [that file](init.md) |
| `cx.app: the app is not running` | `cx.app` and `cx.focus` need the app |
| `cx.read: no such pane: web` | Scripts know panes by ID. Look a name up in `cx.panes()`, where it is `label` |
| The status or output is `nil` after `cx.run` | The shell [can't report](cx.md#shells-that-can-t-report). Use `cx.read` |
