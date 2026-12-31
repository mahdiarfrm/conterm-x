#!/usr/bin/env bash
# Fetches the Neovim that the app has for Macs without one, as its project has
# released it, and prints the folder it is in. To take another version, change it
# together with its checksum, and look whether Resources/nvim-licenses still fits:
# what is in it is listed in cmake.deps/deps.txt of that version.
set -euo pipefail
cd "$(dirname "$0")/.."
V=0.13.0 SUM=e7370c530d093f0e3091fb49a0251f541bfa2dcadc09f39acc78521e0f011c47
OUT="$PWD/.build-nvim" DIR="$PWD/.build-nvim/$V"
if [[ ! -d "$DIR" ]]; then
    mkdir -p "$OUT"
    T="$OUT/nvim-$V.tar.gz"
    [[ -f "$T" ]] || { curl -fsSL -o "$T.part" "https://github.com/neovim/neovim/releases/download/v$V/nvim-macos-arm64.tar.gz" && mv "$T.part" "$T"; }
    echo "$SUM  $T" | shasum -a 256 -c - > /dev/null || { echo "the Neovim download is not the expected one: $T" >&2; exit 1; }
    rm -rf "$DIR.part"; mkdir "$DIR.part"
    tar -xzf "$T" -C "$DIR.part" --strip-components 1
    # A page for `man` and an icon for Linux desktops, which nothing here looks for.
    rm -rf "$DIR.part/share/"{man,icons,applications}
    mv "$DIR.part" "$DIR"
fi
echo "$DIR"
