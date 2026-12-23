# Working on this repository

## Commits
- Subject in the imperative, at most 72 characters, naming the change: `Fix caret position after programmatic text changes`.
- Add a body only when the reason isn't obvious from the diff. Describe the code, never the conversation or request that led to it.
- No `Co-Authored-By` trailers, no "Generated with" lines, no mention of AI tools as authors. This applies to pull requests too.
- One logical change per commit.

## Comments
- Explain why the code is the way it is: constraints, invariants, platform behaviour. Don't restate what it does.
- No notes to a reader of the chat, no "as requested", no history of earlier attempts, no commented-out code.

## Documentation
- Professional and specific: what it does, how to install, use and build it. Every claim is true of the current code.
- No marketing filler, no emoji headings, no feature lists padded with adjectives, no comparisons with other products.
- Screenshots come from the real app with demo data. No user names, host names, addresses or accounts in them.

## Design
- Native controls and Liquid Glass; continuous corners, concentric with their container.
- Monochrome; colour is for status. Violet is reserved for the X in the logo.
- As a title, the name is always the text logo artwork, not typeset text.
- Every animation can be interrupted, stops when hidden and respects Reduce Motion.

## Build and test
- `swift build --build-tests --arch arm64`, then `bash scripts/test.sh --skip-build --filter ContermXTests` and `--filter CxTests`.
- Linux (needs Docker): `bash scripts/build-linux.sh && bash scripts/test-linux.sh`. Run it on its own; its tests are timing-sensitive under load.
- App: `CONFIG=release bash scripts/build.sh`. Tailscale node: `scripts/build-tailnet.sh <target>`.
- Launch test copies with `CONTERM_BACKGROUND=1` and separate `CONTERM_STATE_HOME` and `CONTERM_USER_HOME`, so they never touch real settings or sessions.
