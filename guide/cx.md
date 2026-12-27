# The command line

Inside a Conterm X pane `cx` is on the `PATH`. Elsewhere, link it once:
`ln -s /path/to/ContermX.app/Contents/Helpers/cx ~/.local/bin/cx`.

```sh
cx new build --cwd ~/app -- make     # a detached session running make
P=$(cx split --down)                 # split this pane; prints the new one's ID
cx run $P 'npm test'                 # run, print the output, return its status
cx send $P 'npm run dev' --enter
cx wait $P --text 'ready in' --timeout 60
cx ls                                # every pane and what it is doing
cx open build                        # show the session in the app
cx link build                        # a link that opens it on your other devices
```

`cx help` lists the rest, and every command takes `--json`. New panes never take
the keyboard from where you are typing.

## The server

```sh
cx server                            # what it holds, who may connect
cx server install                    # start it at login, before the app
cx server stop                       # refuses while shells run; --force ends them
cx clients                           # who is connected
```

An administrator can turn features off with a file only root can write,
`/etc/conterm-x/policy.json` or, on a Mac,
`/Library/Application Support/ContermX/policy.json`:

```json
{ "managed_by": "IT", "off": ["tailscale", "pairing", "files", "ports", "mcp"] }
```

`tailscale` turns off both letting other devices in and signing in here.

## Every command

This is what `cx help` prints.

<!-- cx help -->
