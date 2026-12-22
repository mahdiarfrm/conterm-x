#!/usr/bin/env bash
# Builds GhosttyVTLib.xcframework: Ghostty's headless terminal (libghostty-vt),
# from the same commit as GhosttyKit. The prebuilt GhosttyKit does not export
# this API. Used by cxd only. Idempotent; pass --force to rebuild.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/ghostty-pin.sh
ROOT="$PWD"; WORK="$ROOT/.build-vt"; OUT="$ROOT/GhosttyVTLib.xcframework"
if [[ -d "$OUT" && "${1:-}" != "--force" ]]; then echo "GhosttyVTLib.xcframework present."; exit 0; fi
mkdir -p "$WORK/shim" "$WORK/dl"

ZIG="$WORK/zig/zig"
if [[ ! -x "$ZIG" || "$("$ZIG" version)" != "$GHOSTTY_KIT_ZIG" ]]; then
    curl -fsSL https://ziglang.org/download/index.json -o "$WORK/index.json"
    read -r URL SHA < <(python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1]))[sys.argv[2]]["aarch64-macos"]; print(d["tarball"], d["shasum"])' "$WORK/index.json" "$GHOSTTY_KIT_ZIG")
    curl -fsSL --retry 3 -o "$WORK/zig.tar.xz" "$URL"
    echo "$SHA  $WORK/zig.tar.xz" | shasum -a 256 -c - >/dev/null
    mkdir -p "$WORK/zig" && tar xf "$WORK/zig.tar.xz" -C "$WORK/zig" --strip-components 1
    rm "$WORK/zig.tar.xz"
fi

SRC="$WORK/ghostty"
if [[ "$(git -C "$SRC" rev-parse HEAD 2>/dev/null)" != "$GHOSTTY_KIT_COMMIT" ]]; then
    mkdir -p "$SRC" && git -C "$SRC" init -q
    git -C "$SRC" fetch -q --depth 1 https://github.com/ghostty-org/ghostty "$GHOSTTY_KIT_COMMIT"
    git -C "$SRC" checkout -q FETCH_HEAD
fi

# Zig 0.17 cannot read the macOS 26 SDK's stubs; see build-ghostty.sh.
SYSROOT="${GHOSTTY_SYSROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX15.sdk}"
if [[ -d "$SYSROOT" ]]; then
    printf '#!/bin/sh\ncase "$*" in *--show-sdk-path*) echo %s; exit 0;; esac\nexec /usr/bin/xcrun "$@"\n' "$SYSROOT" > "$WORK/shim/xcrun"
    chmod +x "$WORK/shim/xcrun"; export PATH="$WORK/shim:$PATH"
fi

cd "$SRC"
# One dependency lives on codeberg.org, which is often unreachable. Its author's
# GitHub repository has the same commit. The files go straight into Ghostty's
# package folder, and only when Zig computes the hash the manifest declares.
ARO_COMMIT=d0c8c4d9c55daa7ef6e40cf0f630a5b5e900989b
ARO_HASH=aro-0.0.0-JSD1QtuBNwCASyBtNF3pqTl_W3oAJQGEVyFAtrBSE_Pa
if [[ ! -d "zig-pkg/$ARO_HASH" ]]; then
    ARO="$WORK/dl/aro"; rm -rf "$ARO"; mkdir -p "$ARO" zig-pkg
    curl -fsSL -m 60 "https://github.com/Vexu/arocc/archive/$ARO_COMMIT.tar.gz" | tar xz -C "$ARO" --strip-components 1
    GOT="$("$ZIG" fetch --cache-dir "$WORK/dl/zc" "$ARO" | tail -1)"
    [[ "$GOT" == "$ARO_HASH" ]] || { echo "ERROR: arocc hash is $GOT, expected $ARO_HASH" >&2; exit 1; }
    mv "$ARO" "zig-pkg/$ARO_HASH"
fi
"$ZIG" build -Demit-lib-vt=true -Demit-xcframework=false -Doptimize=ReleaseFast --prefix "$WORK/out"

# Headers live in the package: two frameworks with a module map each collide.
HDR="$ROOT/Sources/GhosttyVT/include/ghostty"; rm -rf "$HDR" "$OUT"; mkdir -p "$HDR"
cp -R include/ghostty/vt include/ghostty/vt.h "$HDR/"
LIB="$(echo "$WORK/out/lib/libghostty-vt.a")"
/usr/bin/xcodebuild -create-xcframework -library "$LIB" -output "$OUT" >/dev/null
echo "OK: $OUT"
