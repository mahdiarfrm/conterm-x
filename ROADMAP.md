# Rex's claims, and ours

Each claim on <https://www.superlogical.com/rex> (read 2026-12-23), and what
Conterm X needs before it can say the same. `[x]` is built and tested, `[ ]` is
not.

## Work that keeps going

- [x] Sessions run on a server and outlive the window, the app and the network
- [x] Any Mac picks a session up where it is; another terminal can attach
- [ ] Programs restore after a restart
  - [x] Claude Code comes back in its conversation
  - [ ] Any program can say how (Program Resume Protocol, OSC 7577)
- [ ] Undo closing a tab or a pane

## Every machine feels like localhost

- [x] Sessions on other machines over SSH, reconnecting by themselves
- [ ] Machines on your Tailscale network are listed as hosts
- [ ] Copy files to and from a machine: `cx cp`
- [ ] Forward ports either way: `cx forward`
- [ ] `cx open` on another machine opens the page or file here
- [ ] Drop a file on a remote shell: it is uploaded, its path typed
- [ ] Paste a screenshot to an agent on another machine
- [ ] One clipboard: copy in a remote program, paste here, and back

## A terminal agents and scripts can drive

- [x] Start commands in new panes, tabs and sessions, on any host
- [x] Wait for a prompt, text, an agent or the end
- [ ] `cx wait --exit` gives the program's exit status
- [x] Read a pane; type into it; press keys
- [ ] Panes have names to call them by
- [ ] Zoom, move, swap and resize panes from the command line
- [x] Stream what happens: `cx events`
- [ ] Programs report their own status (Program Status Protocol, OSC 7501)
- [x] A guide that teaches agents to use it
- [ ] Lua scripts: `cx do`

## Make it yours

- [ ] Your own actions in the palette, in Lua
- [ ] Keys bound to them, key sequences and modes
- [x] Themes, fonts, tab layout, interface size

## The app

- [x] Tabs, splits, groups, tab overview, palette, find
- [x] Agents sorted by working, waiting on you and done
- [ ] Zoom a pane to fill its tab
- [ ] Quick terminal: one key, from anywhere

## Not on this Mac's reach

Each is a product of its own, not a feature of this one.

- [ ] iPhone and iPad app
- [ ] Windows app
- [ ] Servers on Windows and FreeBSD
- [ ] A listener of our own on the network. SSH does this job, Tailscale
      machines included, and nothing has to be open.
