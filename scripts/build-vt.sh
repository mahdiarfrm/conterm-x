#!/usr/bin/env bash
# Builds GhosttyVTLib.xcframework: Ghostty's headless terminal (libghostty-vt),
# from the same commit as GhosttyKit. The prebuilt GhosttyKit does not export
# this API. Used by cxd only. Idempotent; pass --force to rebuild.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$PWD/GhosttyVTLib.xcframework"
if [[ -d "$OUT" && "${1:-}" != "--force" ]]; then echo "GhosttyVTLib.xcframework present."; exit 0; fi
source scripts/vt-source.sh
"$ZIG" build -Demit-lib-vt=true -Demit-xcframework=false -Doptimize=ReleaseFast --prefix "$WORK/out"

# Headers live in the package: two frameworks with a module map each collide.
HDR="$ROOT/Sources/GhosttyVT/include/ghostty"; rm -rf "$HDR" "$OUT"; mkdir -p "$HDR"
cp -R include/ghostty/vt include/ghostty/vt.h "$HDR/"
LIB="$(echo "$WORK/out/lib/libghostty-vt.a")"
/usr/bin/xcodebuild -create-xcframework -library "$LIB" -output "$OUT" >/dev/null
echo "OK: $OUT"
