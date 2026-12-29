#!/usr/bin/env bash
# Builds BloodVTLib.xcframework: the terminal of the Blood project (its package
# `vt`), with blood/engine.patch and the C interface in blood/. Used by cxd in
# place of GhosttyVTLib when CONTERM_ENGINE=blood. Idempotent; pass --force to
# rebuild. The library runs on macOS 14.4 and later, the lowest Blood can target.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$PWD/BloodVTLib.xcframework"
if [[ -d "$OUT" && "${1:-}" != "--force" ]]; then echo "BloodVTLib.xcframework present."; exit 0; fi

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

# A tree of only the packages the library needs. Their own tests want more.
TREE="$WORK/tree"; rm -rf "$TREE"; mkdir -p "$TREE/pkg/ui"
cp -R "$SRC/pkg/vt" "$TREE/pkg/vt"; cp -R "$SRC/pkg/ui/tokens" "$TREE/pkg/ui/tokens"
patch -d "$TREE" -p1 -s < blood/engine.patch
find "$TREE/pkg" -name '*_tests.blood' -delete
cp blood/server.blood "$TREE/pkg/vt/"; cp -R blood/cabi blood/workspace.blood "$TREE/"

# With a home of its own, so that nothing is written to the user's, and without
# the compiler's statistics and its own updates.
blood() {
    (cd "$TREE" && env HOME="$WORK/home" TMPDIR="$WORK/home/tmp" DO_NOT_TRACK=1 BLOOD_TOOLCHAIN_AUTO=0 \
        MACOSX_DEPLOYMENT_TARGET=14.4 "$TOOL/blood" "$@")
}
blood test conterm.vt
blood build conterm.vt --release --emit staticlib --rt-prefix cvt_rt -o "$WORK/libconterm-vt.a"

rm -rf "$OUT"
/usr/bin/xcodebuild -create-xcframework -library "$WORK/libconterm-vt.a" -output "$OUT" >/dev/null
echo "OK: $OUT"
