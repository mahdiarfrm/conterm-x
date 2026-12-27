# Shell recipes

Scripts to copy, change and keep. Each is for `sh` and needs nothing but `cx`.
Save one in a folder that is on your `PATH`, and make it executable with
`chmod +x`. What each command can do beyond this is under
[Commands](commands.md).

All of them begin the same way: open a pane, keep the ID it prints, and use that
ID from then on.

## Run tests beside you

```sh
#!/bin/sh
# beside COMMAND: runs it in a pane below this one and closes the pane if it
# succeeds. A pane whose command failed stays, with its output.
[ $# -gt 0 ] || { echo "usage: beside COMMAND" >&2; exit 64; }
pane=$(cx split --down) || exit
cx run "$pane" "$*"
status=$?
if [ $status -eq 0 ]; then cx kill "$pane"; fi
exit $status
```

`beside npm test` shows the tests in the new pane while they run. When they are
done, their output is printed where you typed `beside` too, and it ends with
their status, so it can stand in for the command itself:

```sh
beside npm test && git push
```

`cx run` waits for the first prompt of the new shell, so there is no need for a
pause after `cx split`.

## A layout for a project

```sh
#!/bin/sh
# dev [FOLDER]: a session with an editor, a server and its log, and a tab for
# git. Run again, it shows the session that is there.
cd "${1:-.}" || exit
name=$(basename "$PWD")

if cx layout "$name" > /dev/null 2>&1; then
  exec cx open "$name"
fi

edit=$(cx new "$name" -- "${EDITOR:-vi} .") || exit
server=$(cx split "$edit" -- 'python3 -m http.server 8000 2> server.log')
log=$(cx split "$server" --down -- 'touch server.log; tail -f server.log')
cx resize "$server" left 15
cx tab -s "$name" -- 'git status' > /dev/null

cx label "$server" "$name-server"
cx label "$log" "$name-log"
cx open "$name"
```

`cx layout` is used as the question whether there is such a session: it fails if
not. Every pane starts in the folder that the script went to. The editor gets
the narrower side: `resize … left 15` moves the divider beside the server to the
left, by 15 percent of the tab. Use `right` if you want more room for the
editor. `cx layout app` shows the result, a `fraction` of 0.35 for the first
pane.

The names given with `cx label` can be used from anywhere:

```sh
cx read app-log --lines 20
cx key app-server ctrl-c
```

`cx end app` ends the session and all that runs in it.

## Wait for a server, then open its page

```sh
#!/bin/sh
# serve: starts a web server beside this pane and shows its page once it is up.
pane=$(cx split) || exit
cx send "$pane" 'python3 -m http.server 8000' --enter
if cx wait "$pane" --text 'Serving HTTP on' --timeout 30; then
  cx open http://localhost:8000
else
  echo "the server did not start:" >&2
  cx read "$pane" --lines 20 >&2
  exit 1
fi
```

A server doesn't end, so it is typed with `cx send` rather than `cx run`. Choose
a text that only the program prints: `--text` looks at the whole screen and its
history, and the command you typed is part of that. Waiting for `http.server`
would succeed at once.

## Run something long and be told

```sh
#!/bin/sh
# later COMMAND: runs it in a session of its own and says how it ended.
[ $# -gt 0 ] || { echo "usage: later COMMAND" >&2; exit 64; }
pane=$(cx new "later: $1" -- "$*") || exit
echo "running in $pane"
(
  cx wait "$pane" --status > /dev/null 2>&1
  status=$?
  if [ $status -eq 0 ]; then
    cx report ready --tool later
    printf '\ndone: %s\a\n' "$*"
  else
    cx report attention --tool later
    printf '\nfailed with %s: %s\a\n' $status "$*"
    cx read "$pane" --lines 10
  fi
) &
```

`later 'make release'` gives the prompt back at once. The session has no window;
`cx open` with its name shows it at any time. When the command ends you get a
line and a bell in the pane you started it from, and `cx report` marks that
pane's tab as it would for an [agent](agent-status.md). `cx report end` takes
the mark away.

The command goes on if you close the pane, but the part that tells you doesn't.
To look later instead, use the pane's ID: `cx wait PANE --status; echo $?`.

## The same command on several machines

```sh
#!/bin/sh
# everywhere COMMAND: runs it on each machine and prints what each one says.
machines="studio mini"
out=$(mktemp -d) || exit
trap 'rm -rf "$out"' EXIT

for m in $machines; do
  (
    pane=$(cx -S "$m" new everywhere) || exit
    cx -S "$m" run "$pane" --timeout 60 -- "$*"
    echo "[status $?]"
    cx -S "$m" kill "$pane"
  ) > "$out/$m" 2>&1 &
done
wait

for m in $machines; do
  echo "== $m"
  cat "$out/$m"
done
```

Put your own machines in the first line: names your `ssh` knows, or
`ts://studio` for one on your tailnet. They are asked at the same time, and the
answers are printed in order:

```
$ everywhere 'date +%Y'
== studio
2026
[status 0]
== mini
2026
[status 0]
```

A machine that can't be reached says so in its own part and doesn't hold up the
others. The command runs in a login shell there, with the `PATH` you have when
you sit at it.

## A Makefile target you can watch

```
watch-test:
	@if [ -n "$$CX_PANE" ]; then \
	  p=$$(cx split --down) && cx run $$p "$(MAKE) test"; \
	else $(MAKE) test; fi
```

In Conterm X, `make watch-test` runs the tests in a pane below. Elsewhere, such
as in a build service, `CX_PANE` isn't set and they run where they are. The
status is that of the tests either way.

## A git hook

As `.git/hooks/pre-push`, executable:

```sh
#!/bin/sh
# Runs the tests in a pane below, where they can be watched, before a push.
[ -n "$CX_PANE" ] || exec make test

pane=$(cx split --down --cwd "$PWD") || exec make test
if cx run "$pane" 'make test'; then
  cx kill "$pane"
else
  echo "the tests failed; their pane is still open" >&2
  exit 1
fi
```

git runs hooks with the environment of your shell, so `CX_PANE` is the pane you
typed `git push` in. A push from a program without a pane runs the tests
directly.

## Follow what fails

[`cx events`](events.md) prints a line of JSON for everything that happens. For
a script that only has to recognise a line, `case` is enough:

```sh
#!/bin/sh
# failures: prints every command that fails, in any pane, as it happens.
cx events | while IFS= read -r line; do
  case $line in
    *'"exitCode":0'*) ;;
    *'"event":"command"'*'"exitCode":'* | *'"exitCode":'*'"event":"command"'*)
      echo "$line" ;;
  esac
done
```

The keys of a line come in any order, hence the two patterns. To take values out
of it, let Lua read it. No other program is needed for that:

```lua
-- failures.lua: prints every command that fails, in any pane, as it happens.
local names = {}
for _, s in ipairs(cx.sessions()) do names[s.id] = s.label or s.title end

for e in cx.events { event = "command" } do
  if e.exitCode and e.exitCode ~= 0 then
    print(os.date("%H:%M"), names[e.session] or "-", e.exitCode, e.command)
  end
end
```

```
$ cx do failures.lua
05:47   shop    1       grep nothing /etc/hosts
```

## When a script doesn't work

- **`cx run` says the pane is busy.** Something still runs in it. `cx ls` shows
  what. Wait with `cx wait`, or open a pane of its own.
- **`cx wait --text` returns at once.** The text was on the screen already,
  often as part of the command you typed.
- **`cx wait` never returns.** Without `--timeout` it waits for as long as it
  takes. Give it one, and look at status 124.
- **A `$NAME` is empty in the pane.** It was expanded by your script, or not
  passed on. Use single quotes for the first and `-e NAME=VALUE` with `cx new`,
  `cx tab` or `cx split` for the second.
- **It works in a pane but not from cron or launchd.** There is no `CX_PANE`, so
  name every pane, and `cx` may not be on the `PATH`.
