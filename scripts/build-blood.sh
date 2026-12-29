#!/usr/bin/env bash
# Builds the two libraries that take Ghostty's place when CONTERM_ENGINE=blood,
# from the sources of the Blood project with blood/engine.patch:
#   BloodVTLib.xcframework    its terminal alone, for cxd (blood/cabi)
#   BloodPaneLib.xcframework  the terminal with its renderer, for the app (blood/pane)
# Idempotent; pass --force to rebuild. Both run on macOS 14.4 and later, the
# lowest that Blood can target.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -d BloodVTLib.xcframework && -d BloodPaneLib.xcframework && "${1:-}" != "--force" ]]; then
    echo "BloodVTLib.xcframework and BloodPaneLib.xcframework present."; exit 0
fi

VERSION=0.0.26
COMMIT=5e39bf1df33b6f948a10ad29dc8060682bf0233d
SHA=d057a989731a975d68da322a5cee546b72dff5a0553ae9a7df0bf3cdbe2bf028
URL=https://github.com/anomalyco/blood
ROOT="$PWD"; WORK="$ROOT/.build-blood-vt"; TOOL="$WORK/tool-$VERSION"; SRC="$WORK/blood"
mkdir -p "$WORK/home/tmp"

if [[ ! -x "$TOOL/blood" ]]; then
    curl -fsSL --retry 3 -o "$WORK/blood.tar.gz" "$URL/releases/download/v$VERSION/blood-$VERSION-macos-arm64.tar.gz"
    echo "$SHA  $WORK/blood.tar.gz" | shasum -a 256 -c - >/dev/null
    rm -rf "$TOOL"; mkdir -p "$TOOL"
    tar xf "$WORK/blood.tar.gz" -C "$TOOL"
    rm "$WORK/blood.tar.gz"
fi
if [[ "$(git -C "$SRC" rev-parse HEAD 2>/dev/null)" != "$COMMIT" ]]; then
    mkdir -p "$SRC" && git -C "$SRC" init -q
    git -C "$SRC" fetch -q --depth 1 "$URL" "$COMMIT"
    git -C "$SRC" checkout -q FETCH_HEAD
fi

# A tree of only the packages the libraries need. Their own tests want more, and
# the parts for other systems aren't used.
TREE="$WORK/tree"; rm -rf "$TREE"; mkdir -p "$TREE/pkg"
for p in abi ansi color gpu image motion terminal ui vt; do cp -R "$SRC/pkg/$p" "$TREE/pkg/"; done
for d in android app desktop examples ios kit linux web win terminal/{shell_hooks,transport,workspaces}.blood; do
    rm -r "$TREE/pkg/ui/$d"
done
find "$TREE/pkg" -name '*_tests.blood' -delete
patch -d "$TREE" -p1 -s < blood/engine.patch
cp blood/vt/*.blood "$TREE/pkg/vt/"; cp blood/mac/* "$TREE/pkg/ui/mac/"
cp -R blood/cabi blood/pane blood/workspace.blood "$TREE/"

# With a home of its own, so that nothing is written to the user's, and without
# the compiler's statistics and its own updates.
blood() {
    (cd "$TREE" && env HOME="$WORK/home" TMPDIR="$WORK/home/tmp" DO_NOT_TRACK=1 BLOOD_TOOLCHAIN_AUTO=0 \
        MACOSX_DEPLOYMENT_TARGET=14.4 "$TOOL/blood" "$@")
}
# Name of the package, prefix of its runtime, name of the framework.
library() {
    blood build "$1" --release --emit staticlib --rt-prefix "$2" -o "$WORK/lib$3.a"
    rm -rf "$3.xcframework"
    /usr/bin/xcodebuild -create-xcframework -library "$WORK/lib$3.a" -output "$ROOT/$3.xcframework" >/dev/null
    echo "OK: $ROOT/$3.xcframework"
}
blood test conterm.vt
library conterm.vt cvt_rt BloodVTLib
library conterm.pane cbp_rt BloodPaneLib
