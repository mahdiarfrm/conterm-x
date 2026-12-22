#!/usr/bin/env bash
# Builds Ghostty's headless terminal for Linux, for cxd there: one static
# library per architecture, against musl so it goes into a static program.
#   bash scripts/build-vt-linux.sh [--force] [aarch64] [x86_64]
set -euo pipefail
cd "$(dirname "$0")/.."
FORCE=0; ARCHS=()
for a in "$@"; do [[ "$a" == --force ]] && FORCE=1 || ARCHS+=("$a"); done
[[ ${#ARCHS[@]} -gt 0 ]] || ARCHS=(aarch64 x86_64)
TODO=()
for a in "${ARCHS[@]}"; do
    [[ $FORCE == 0 && -f ".build-vt/out-linux-$a/lib/libghostty-vt.a" ]] || TODO+=("$a")
done
[[ ${#TODO[@]} -gt 0 ]] || { echo "libghostty-vt for Linux present."; exit 0; }

source scripts/vt-source.sh
for a in "${TODO[@]}"; do
    "$ZIG" build -j4 -Demit-lib-vt=true -Demit-xcframework=false -Doptimize=ReleaseFast \
        -Dtarget="$a-linux-musl" --prefix "$WORK/out-linux-$a"
    echo "OK: .build-vt/out-linux-$a/lib/libghostty-vt.a"
done
