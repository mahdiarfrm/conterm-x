# For programs in a terminal

A program can tell the terminal two things by printing an escape code: what it is
doing, and how to bring it back after a restart. Both are open protocols, so what
a program does for Conterm X works in any terminal that knows them.

| Protocol | Code | For |
| --- | --- | --- |
| Program status | OSC 7501 | A mark on the tab: working, needs you, done |
| [Program resume](https://www.superlogical.com/rex/docs/build/program-resume) | OSC 7577 | The command that brings the program back |

They work locally, on other machines and over plain `ssh`, but a command to come
back is only taken from a program on the machine that runs the pane.

## Say what it is doing

Print `ESC ] 7501 ; key=value:key=value ESC \`:

```sh
status() { printf '\033]7501;%s\033\\' "$1"; }

status "state=working:app=deploy"
sleep 5
status "state=done:app=deploy"
```

| Key | Value |
| --- | --- |
| `state` | `idle`, `working`, `done`, `blocked`, `error`, or `clear` to take it back |
| `app` | The program's name, up to 32 bytes |
| `id` | Tells several things in one terminal apart, such as `build/web`. Up to 256 bytes in all, 32 for each part |
| `title` | A few words, as Base64 of up to 256 characters |
| `msg` | A sentence, as Base64 of up to 2732 characters |
| `kind` | With `blocked`: `permission`, `question` or `auth` |
| `progress` | With `working` or `blocked`: 0 to 100 |

A tab shows one state for its terminal: the first there is of `blocked`, `error`,
`working`, `done`, `idle`. `blocked` and `error` show as needing you, `done` and
`idle` as ready. When the prompt is back, `working`, `blocked` and `idle` are
dropped; `done` and `error` stay to be looked at.

A report is at most 4096 bytes, and a terminal keeps 64 of them. A value may have
letters, digits and `_ . , + / = -`. A pair that breaks the rules is skipped; a
report without a valid `state` is ignored.

To ask whether the terminal knows it, print `ESC ] 7501 ; ? ESC \`. Conterm X
answers with the states and kinds it takes:

```
ESC ] 7501;?:states=idle,working,done,blocked,error:kinds=permission,question,auth ESC \
```

For a script it is shorter to run `cx report`:

```sh
cx report working --tool deploy
make deploy && cx report ready --tool deploy || cx report attention --tool deploy
```

## Coming back after a restart

A report says which command brings the program back, and is signed with a secret
that each terminal gives its programs in `OSC7577_TOKEN`. Text that is only
printed, such as a file shown with `cat`, can't leave a command behind.

This makes any command come back:

```sh
#!/bin/sh
# keep: runs a command that is started again after a restart
b64() { printf %s "$1" | base64 | tr -d '\n'; }
argv=
for a in "$0" "$@"; do argv="$argv${argv:+,}$(b64 "$a")"; done
if [ -n "$OSC7577_TOKEN" ]; then
  body="pid=$$:time=$(date +%s):argv=$argv:cwd=$(b64 "$PWD")"
  mac=$(printf %s "$body:$OSC7577_TOKEN" | shasum -a 256 | cut -d' ' -f1)
  printf '\033]7577;%s:mac=%s\033\\' "$body" "$mac"
fi
unset OSC7577_TOKEN
exec "$@"
```

Save it as `keep`, make it executable, and run it by its full path:

```sh
~/bin/keep npm run dev
```

| Key | Value |
| --- | --- |
| `pid` | The process that comes back. When it has ended and the prompt is back, the report is dropped |
| `time` | Now, in seconds since 1970. More than 60 seconds off, the report is ignored |
| `argv` | The command and its arguments, each as Base64, with commas between |
| `cwd` | The folder, as Base64 of a full path |
| `clear` | `1` instead of `argv`: there is nothing to come back to |
| `need` | Keys the terminal has to know; otherwise it ignores the report |
| `mac` | Always last: SHA-256, in hex, of all before `:mac=`, a `:` and the token |

- The first word of `argv` is a full path, or a name to be found on the `PATH`.
- Nothing in it may hold a control character, a line break included.
- One report counts for a terminal: the last. Send it again when it changes, as
  when a conversation gets an ID.
- Keep the token to yourself. Take it out of the environment before starting
  other programs, as the script does, or they could sign a report too.
- What is typed after a restart is `cd` to the folder and the command, each word
  quoted, into a new shell.

## When nothing happens

- No mark on the tab: check that the code is printed to the terminal and not into
  a file or pipe. `cx ls --json` shows what arrived under `agent`.
- It works in a pane and not inside `tmux` or `screen`: they keep escape codes
  they don't know to themselves.
- A program isn't brought back: check that `OSC7577_TOKEN` is set where it runs.
  `sudo` and `ssh` don't pass it on.
