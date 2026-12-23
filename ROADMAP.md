# Rex's claims, and ours

Each claim on <https://www.superlogical.com/rex> (read 2026-12-23), and what
Conterm X needs before it can say the same. `[x]` is built and tested, `[ ]` is
not.

## Work that keeps going

- [x] Sessions run on a server and outlive the window, the app and the network
- [x] Any Mac picks a session up where it is; another terminal can attach
- [x] Programs restore after a restart
  - [x] Claude Code comes back in its conversation
  - [x] Any program can say how (Program Resume Protocol, OSC 7577)
- [x] Undo closing a tab or a pane

## Every machine feels like localhost

- [x] Sessions on other machines over SSH, reconnecting by themselves
- [x] Tailscale: a server opens itself to your own devices, asks Tailscale who
      each caller is, and is reached as `ts://name`, with no ssh
- [x] Tailscale without its app: sign in from Settings or with `cx tailscale
      login`; the server runs a node of its own, with no VPN and no root
- [x] Machines on your Tailscale network are listed as hosts, in `⌘K`, in
      Settings and by `cx tailscale`
- [x] Copy files to and from a machine: `cx cp`
- [x] Forward ports either way: `cx forward`
- [x] `cx open` on another machine opens the page or file here
- [x] Drop a file on a remote shell: it is uploaded, its path typed
- [x] Paste a screenshot to an agent on another machine
- [x] One clipboard: copy in a remote program, paste here, and back

## A terminal agents and scripts can drive

- [x] Start commands in new panes, tabs and sessions, on any host
- [x] Wait for a prompt, text, an agent or the end
- [x] `cx wait --exit` gives the program's exit status
- [x] Read a pane; type into it; press keys
- [x] Panes have names to call them by
- [x] Zoom, move, swap and resize panes from the command line
- [x] Stream what happens: `cx events`
- [x] Programs report their own status (Program Status Protocol, OSC 7501)
- [x] A guide that teaches agents to use it
- [x] Lua scripts: `cx do`

## Make it yours

- [x] Your own actions in the palette, in Lua
- [x] Keys bound to them, key sequences and modes
- [x] Themes, fonts, tab layout, interface size

## The app

- [x] Tabs, splits, groups, tab overview, palette, find
- [x] Agents sorted by working, waiting on you and done
- [x] Zoom a pane to fill its tab
- [x] Quick terminal: one key, from anywhere

## The server

- [x] `cx server`: status, start, stop, logs; start at login (launchd, systemd)
- [x] Who is connected: `cx clients`
- [x] Several terminals on one pane, at the size of the smallest
- [x] A limit on panes, and a policy file for administrators
- [x] The wire protocol from the command line: `cx api`
- [ ] A server several accounts share. Over SSH and Tailscale each person has
      their own.

## Other systems

- [ ] iPhone and iPad app: started, in a repository of its own
- [ ] Windows app
- [ ] Servers on Windows and FreeBSD
