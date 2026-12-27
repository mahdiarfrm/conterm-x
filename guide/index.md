# Get started

Conterm X is a terminal whose shells run in a small server, `cxd`, on the machine
they belong to. Windows show them. Close a window, quit the app or lose the
network, and the shells go on; any of your devices can show them again.

## Install

Download the disk image from the
[latest release](https://github.com/mahdiarfrm/conterm-x/releases/latest) and
drag ContermX onto Applications. It needs Apple silicon and macOS 14 or later;
Liquid Glass needs macOS 26.

The app isn't notarized by Apple, so macOS stops it the first time. Click
**Done**, then choose **Open Anyway** in System Settings → Privacy & Security.

The app looks for a new version once a day and offers it in the toolbar;
nothing is installed until you agree. Settings → General turns that off, and
**Check for Updates…** in the app menu looks at once. Each update is checked
against the signing key in the app before it is unpacked, and your shells keep
running while the app is replaced. Versions up to 0.7.1 have to be replaced by
hand.

The iPhone and iPad app is in
[conterm-x-ios](https://github.com/mahdiarfrm/conterm-x-ios#install). For Linux
machines you connect to, see [Linux hosts](linux.md).

## First steps

1. Open Conterm X and start something that takes a while.
2. Close the window and choose to leave the shells running.
3. Open **Sessions** in the sidebar or in `⌘K`: it is still there, and still going.
4. Press `⌘D` to split the window, `⌘T` for a tab, `⌘K` to find anything else.
5. In a pane, try `cx ls`. Whatever the app does, [`cx`](cx.md) can do too.

To reach the shells of another computer, or these from your phone, go on with
[Other machines](machines.md).

## Words used here

| | |
| --- | --- |
| Session | What a window shows: tabs and splits, with a name. It is there without a window too |
| Pane | One part of a split. Most hold a shell |
| Block | What a pane can hold: a terminal, a list of files, or [one you write](blocks.md) |
| Machine | A Mac or Linux computer with Conterm X. A session is kept on one, and its panes can run on [several](machines.md#several-machines-in-one-session) |
