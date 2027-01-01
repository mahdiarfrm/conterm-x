#!/usr/bin/env bash
# Builds Conterm X's own Tailscale node with a Go of its own, so nothing has
# to be installed. Usage: build-tailnet.sh <target>…, or test
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"; OUT="$ROOT/.build-tailnet"; V=1.27.5
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) HOST=darwin-arm64; SUM=fc3e42ad253316ca380b8c79650e5949a2070035240bcba14020400eef19d2b0 ;;
    *) echo "build this on an Apple silicon Mac; it makes the Linux ones too" >&2; exit 1 ;;
esac
mkdir -p "$OUT/dl"
if [[ ! -x "$OUT/go-$V/go/bin/go" ]]; then
    T="$OUT/dl/go$V.$HOST.tar.gz"
    [[ -f "$T" ]] || curl -fsSL -o "$T" "https://go.dev/dl/go$V.$HOST.tar.gz"
    echo "$SUM  $T" | shasum -a 256 -c - >/dev/null || { echo "the Go download is not the expected one: $T" >&2; exit 1; }
    mkdir -p "$OUT/go-$V"; tar -xzf "$T" -C "$OUT/go-$V"
fi
export GOROOT="$OUT/go-$V/go" GOPATH="$OUT/gopath" GOCACHE="$OUT/cache" GOTOOLCHAIN=local GOFLAGS=-mod=readonly GOENV=off GOTELEMETRY=off
GO="$GOROOT/bin/go"
# What a node inside a terminal has no use for.
TAGS="$(grep -v '^#' Tailnet/tags.txt 2>/dev/null | tr '\n' ',' || true)"
cd Tailnet
for t in "$@"; do
    D="$OUT/$t"; mkdir -p "$D"
    lib() { # GOOS sdk clang-target tags
        local sdk; sdk="$(xcrun --sdk "$2" --show-sdk-path)"
        CGO_ENABLED=1 GOOS=$1 GOARCH=arm64 CC="$(xcrun --sdk "$2" -f clang)" \
            CGO_CFLAGS="-isysroot $sdk -target $3 ${5:-}" CGO_LDFLAGS="-isysroot $sdk -target $3 ${5:-}" \
            "$GO" build -trimpath -tags "$TAGS$4" -ldflags "-s -w" -buildmode=c-archive -o "$D/libcxtailnet.a" ./ios
        mv "$D/libcxtailnet.h" "$D/cxtailnet.h"
    }
    case "$t" in
        macos-arm64) CGO_ENABLED=1 MACOSX_DEPLOYMENT_TARGET=14.0 GOOS=darwin GOARCH=arm64 "$GO" build -trimpath -tags "$TAGS" -ldflags "-s -w" -o "$D/cx-tailnet" ./cmd/cx-tailnet ;;
        linux-arm64|linux-amd64) CGO_ENABLED=0 GOOS=linux GOARCH="${t#linux-}" "$GO" build -trimpath -tags "$TAGS" -ldflags "-s -w" -o "$D/cx-tailnet" ./cmd/cx-tailnet ;;
        ios-arm64) lib ios iphoneos arm64-apple-ios26.0 ios ;;
        ios-sim-arm64) lib ios iphonesimulator arm64-apple-ios26.0-simulator ios ;;
        catalyst-arm64) S="$(xcrun --sdk macosx --show-sdk-path)"; lib darwin macosx arm64-apple-ios26.0-macabi "" "-iframework $S/System/iOSSupport/System/Library/Frameworks" ;;
        test) "$GO" test -race ./pair ./core; continue ;;
        *) echo "no such target: $t" >&2; exit 2 ;;
    esac
    echo "$t: $(du -h "$D"/*cx*tailnet* | awk '{print $1}' | head -1)"
done
