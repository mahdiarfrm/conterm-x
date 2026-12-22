#!/usr/bin/env bash
# Runs the tests of cx and cxd on Linux, in the container that
# scripts/build-linux.sh makes, against the archive it made. Run that first.
#   bash scripts/test-linux.sh [arguments for swift test]
set -euo pipefail
cd "$(dirname "$0")/.."
ARCH="$(uname -m | sed s/arm64/aarch64/)"
docker run --rm --init --label cx-linux -e ARCH="$ARCH" -v "$PWD:/src:ro" -v conterm-x-linux-build:/build -w /src \
    conterm-x-linux:6.4.4 bash -euc '
        # The static SDK has no Testing, so the tests are a program for this
        # container only, and drive the tools from the archive.
        build=(swift build --build-tests -j 4 --scratch-path /build/tests -Xlinker "-L/src/.build-linux/lib/$ARCH")
        "${build[@]}"
        mkdir /tmp/tools
        tar xzf "dist/conterm-x-linux-$ARCH.tar.gz" -C /tmp/tools
        export CX_TEST_BIN=/tmp/tools/Helpers
        exec swift test --skip-build --disable-xctest --scratch-path /build/tests \
            -Xlinker "-L/src/.build-linux/lib/$ARCH" "$@"' - "$@"
