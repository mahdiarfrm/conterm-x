# The Blood engine

`cxd`, the server that keeps the shells, has a terminal of its own for each of
them: it is what a window gets when it attaches, what `cx read` prints and what is
saved for a restart. In the usual app that terminal is Ghostty's. In this edition
it is the package `vt` of the [Blood](https://github.com/anomalyco/blood) project,
version 0.0.26.

Windows are drawn by Ghostty in both. Between the server and a window go the
bytes of a terminal, so neither side has to know which engine the other has.

## Build

```
EDITION=blood CONFIG=release bash scripts/build.sh
```

This needs a Mac with Apple silicon, macOS 14.4 and Xcode. It downloads the Blood
compiler (checked against a pinned hash) and the sources of the package (a pinned
commit), and leaves `ContermXBlood.app`. For the tests of the server with this
engine:

```
bash scripts/build-blood.sh
CONTERM_ENGINE=blood swift build --build-tests --arch arm64 --scratch-path .build-blood
CONTERM_ENGINE=blood swift test --skip-build --arch arm64 --scratch-path .build-blood --filter CxTests
```

`bash scripts/release-blood.sh` makes a disk image of the app in `release-blood/`.

## Beside the usual app

The app is called Conterm X Blood and has its own bundle identifier, so both can be
installed and open at the same time. Its settings, sessions, server and log are in
`~/.conterm-x-blood`; the first time it starts with a copy of the settings of the
usual app. It isn't offered updates. Links of the form `conterm-x://` and the
shortcut of the quick terminal stay with the usual app. Signing in to Tailscale
here adds a device of its own to the network.

To remove it, end its server with `cx server stop --force` in one of its panes,
delete the app and then that folder.

## What is here

| | |
|---|---|
| `engine.patch` | Changes to the package: what the server asks of a terminal and the package didn't do yet, or did differently |
| `server.blood` | Added to the package: the replay of a screen, prompts and commands, notifications |
| `cabi/` | The functions that `cxd` calls, declared in `Sources/CBlood/include/conterm_vt.h` |
| `workspace.blood` | Puts them together for the compiler |
| `icons/` | The icon of the app, with a red circle |

`Sources/cxd/ScreenBlood.swift` takes the place of `Sources/cxd/Screen.swift`.

## Limits

- Linux servers keep Ghostty's engine, also those that this app installs with
  `cx -S HOST install`.
- What one engine has saved of a screen the other can't read.
- Titles, folders and command lines of more than 16 KiB are dropped, and
  notifications of more than 2 KiB.
- `CSI = c` and `CSI ? 6 n` get no answer from the server while no window shows the
  pane.
- Memory of closed panes stays with the server for the next ones.
- A mistake inside the library ends that terminal's copy in the server: its pane
  goes on, but a window that attaches later finds an empty screen.
