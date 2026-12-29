# The Blood edition

ContermXB-experimental is Conterm X with the terminal of the
[Blood](https://github.com/anomalyco/blood) project, version 0.0.26, in every place
where the usual app has Ghostty's:

- **In the windows.** Each pane is Blood's terminal (`ui.terminal`), drawn by its
  Metal renderer. Keys, clicks, selection, links and search go through it as well.
  The app contains no libghostty.
- **In the server.** `cxd` keeps a terminal for each shell with Blood's package `vt`.
  It is what a window gets when it attaches, what `cx read` prints and what is saved
  for a restart.

Everything around the terminal is the same code in both editions. The settings are
the same files, so fonts, themes, key bindings and window options carry over.

## Build

```
EDITION=blood CONFIG=release bash scripts/build.sh
```

This needs a Mac with Apple silicon, macOS 14.4 and Xcode. It downloads the Blood
compiler (checked against a pinned hash) and the sources of its packages (a pinned
commit), and leaves `ContermXB-experimental.app`. For the tests:

```
bash scripts/build-blood.sh
CONTERM_ENGINE=blood swift build --build-tests --arch arm64 --scratch-path .build-blood
CONTERM_ENGINE=blood bash scripts/test.sh --skip-build --arch arm64 --scratch-path .build-blood --filter ContermXTests
CONTERM_ENGINE=blood bash scripts/test.sh --skip-build --arch arm64 --scratch-path .build-blood --filter CxTests
```

`bash scripts/release-blood.sh` makes a disk image of the app in `release-blood/`.

## Beside the usual app

The app has its own name and bundle identifier, so both can be installed and open at
the same time. Its settings, sessions, server and log are in `~/.conterm-x-blood`;
the first time it starts with a copy of the settings of the usual app. It isn't
offered updates. Links of the form `conterm-x://` and the shortcut of the quick
terminal stay with the usual app. Signing in to Tailscale here adds a device of its
own to the network.

To remove it, end its server with `cx server stop --force` in one of its panes,
delete the app and then that folder.

## What is here

| | |
|---|---|
| `engine.patch` | Changes to Blood's packages: what the app and the server ask of a terminal and the packages did differently or not at all |
| `vt/` | Added to its package `vt`: the replay of a screen, prompts and commands, notifications, where a selection is |
| `mac/` | Added to its package `ui`: drawing into a layer that belongs to a view of the app |
| `pane/` | The library of the app, declared in `Sources/CBloodPane/include/conterm_pane.h` |
| `cabi/` | The library of the server, declared in `Sources/CBlood/include/conterm_vt.h` |
| `workspace.blood` | Puts them together for the compiler |
| `THIRD-PARTY-NOTICES.md` | What Blood includes of others, as its project states it |
| `icons/` | The icon of the app, with a red circle |

In the app, `Sources/ContermX/Blood` takes the place of `Sources/ContermX/Ghostty`,
and `Sources/ContermX/Terminal` is what both share. In the server,
`Sources/cxd/ScreenBlood.swift` takes the place of `Sources/cxd/Screen.swift`.
`CONTERM_ENGINE=blood` in the environment of `swift build` chooses them.

## Limits

- Of Ghostty's settings, those listed in `Sources/ContermX/Blood/TerminalConfig.swift`
  have an effect. Shaders, background images, key sequences such as `ctrl+a>b` and
  the inspector don't.
- Links to files aren't opened with a click; links to addresses are.
- Linux servers keep Ghostty's engine, also those that this app installs with
  `cx -S HOST install`.
- What one engine has saved of a screen the other can't read.
- Titles, folders and command lines of more than 16 KiB are dropped, and
  notifications of more than 2 KiB.
- Memory of closed panes stays with the app and the server for the next ones.
- A mistake inside the library ends that terminal. In the server its pane goes on,
  but a window that attaches later finds an empty screen.
