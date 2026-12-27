#!/usr/bin/env bash
# Builds cx, cxd and cx-tailnet for Linux and packs each architecture as
# dist/conterm-x-linux-<arch>.tar.gz, laid out as in the app: Helpers/ and
# Resources/. The programs are fully static, so one build runs on every
# distribution. Needs Docker.
#   bash scripts/build-linux.sh [aarch64] [x86_64]
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"; WORK="$ROOT/.build-linux"

SWIFT=6.4.4
SDK="swift-$SWIFT-RELEASE_static-linux-0.1.0.artifactbundle.tar.gz"
SDK_URL="https://download.swift.org/swift-$SWIFT-release/static-sdk/swift-$SWIFT-RELEASE/$SDK"
SDK_SHA=3360d7f1266fa76c74dd5ab91faab000486d536b3fcebea7166e36580c398e2c
IMAGE="conterm-x-linux:$SWIFT"

ARCHS=("$@"); [[ ${#ARCHS[@]} -gt 0 ]] || ARCHS=(aarch64 x86_64)
for a in "${ARCHS[@]}"; do
    [[ "$a" == aarch64 || "$a" == x86_64 ]] || { echo "ERROR: no such architecture: $a (aarch64, x86_64)" >&2; exit 64; }
done
for d in terminfo ghostty/shell-integration; do
    [[ -d "Resources/$d" ]] || { echo "ERROR: Resources/$d is missing; run scripts/setup.sh" >&2; exit 1; }
done
bash scripts/build-vt-linux.sh "${ARCHS[@]}"

# Swift with its SDK for static Linux programs, kept as an image. The shells
# and editor are for scripts/test-linux.sh.
if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
    mkdir -p "$WORK/dl"
    if [[ ! -f "$WORK/dl/$SDK" ]]; then
        curl -fsSL --retry 3 -o "$WORK/dl/$SDK.part" "$SDK_URL"
        echo "$SDK_SHA  $WORK/dl/$SDK.part" | shasum -a 256 -c - >/dev/null
        mv "$WORK/dl/$SDK.part" "$WORK/dl/$SDK"
    fi
    docker build -q --label cx-linux -t "$IMAGE" -f - "$WORK/dl" >/dev/null <<EOF
FROM swift:$SWIFT-noble
RUN apt-get update -qq && apt-get install -qqy zsh vim procps >/dev/null && rm -rf /var/lib/apt/lists/*
COPY $SDK /tmp/
RUN swift sdk install /tmp/$SDK --checksum $SDK_SHA && rm /tmp/$SDK
EOF
fi

mkdir -p dist
for a in "${ARCHS[@]}"; do
    # On its own, or the linker might take the shared library beside it.
    mkdir -p "$WORK/lib/$a"
    cp ".build-vt/out-linux-$a/lib/libghostty-vt.a" "$WORK/lib/$a/"
    go="linux-$(sed 's/aarch64/arm64/; s/x86_64/amd64/' <<<"$a")"
    bash scripts/build-tailnet.sh "$go"
    mkdir -p "$WORK/tailnet/$a"
    cp ".build-tailnet/$go/cx-tailnet" "$WORK/tailnet/$a/"
    echo "==> swift build -c release ($a-linux)"
    # The build tree is a volume: a folder of the Mac's is slow in there.
    docker run --rm --label cx-linux -e ARCH="$a" -v "$ROOT:/src:ro" -v "$ROOT/dist:/dist" \
        -v conterm-x-linux-build:/build -w /src "$IMAGE" bash -euc '
            build=(swift build -c release -j 4 --swift-sdk "$ARCH-swift-linux-musl" --scratch-path "/build/$ARCH"
                   -Xlinker "-L/src/.build-linux/lib/$ARCH" -Xlinker -s)
            "${build[@]}"
            bin="$("${build[@]}" --show-bin-path)"
            out=$(mktemp -d); res=$out/Resources
            mkdir -p $out/Helpers $res/ghostty
            cp $bin/cx $bin/cxd $bin/cx-hold .build-linux/tailnet/$ARCH/cx-tailnet $out/Helpers/
            cp -R Resources/ghostty/shell-integration $res/ghostty/
            cp -R Resources/plugins $res/
            cp -R Resources/blocks $res/
            # As scripts/build.sh does for the app.
            cat Resources/conterm-integration.zsh >> $res/ghostty/shell-integration/zsh/ghostty-integration
            # Entries are filed by the first letter on Linux, by its code on a Mac.
            cp -R Resources/terminfo $res/
            mkdir -p $res/terminfo/x $res/terminfo/g
            cp $res/terminfo/78/* $res/terminfo/x/
            cp $res/terminfo/67/* $res/terminfo/g/
            cp LICENSE NOTICE.md $out/
            chmod -R u=rwX,go=rX $out
            tar -C $out --sort=name --owner=0 --group=0 --numeric-owner -cf - Helpers Resources LICENSE NOTICE.md \
                | gzip -9 > /dist/conterm-x-linux-$ARCH.tar.gz.part
            mv /dist/conterm-x-linux-$ARCH.tar.gz.part /dist/conterm-x-linux-$ARCH.tar.gz
            ls -l $out/Helpers | awk "NR > 1 { print \"OK: \" \$9 \" \" int(\$5 / 1048576) \" MB\" }"'
    echo "OK: dist/conterm-x-linux-$a.tar.gz ($(du -h "dist/conterm-x-linux-$a.tar.gz" | cut -f1 | tr -d ' '))"
done
