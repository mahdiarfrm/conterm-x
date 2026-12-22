#!/usr/bin/env bash
# Runs the test suite. The suite is pure swift-testing; XCTest bundle
# discovery is disabled because the full-Xcode toolchain preflights the
# .xctest bundle through an x86_64 loader and fails the run with every
# test green. The Command Line Tools toolchain additionally ships
# Testing.framework outside the compiler's default search paths and
# omits the Foundation cross-import overlay's swiftmodule, so point the
# build at the framework directory and disable cross-import overlays.
set -euo pipefail
cd "$(dirname "$0")/.."

# A home of its own: the tests must neither write to the settings of the
# Conterm X you use nor depend on whether it is open.
CONTERM_STATE_HOME="$(mktemp -d /tmp/cx-tests.XXXXXX)"
export CONTERM_STATE_HOME
cleanup() {
    local domain="app.conterm-x.instance${CONTERM_STATE_HOME//\//-}"
    defaults delete "$domain" >/dev/null 2>&1 || true
    rm -rf "$CONTERM_STATE_HOME" "$HOME/Library/Preferences/$domain.plist"
}
trap cleanup EXIT

FW="$(xcode-select -p)/Library/Developer/Frameworks"
if [[ -d "$FW/Testing.framework" \
      && ! -d "$FW/_Testing_Foundation.framework/Modules/_Testing_Foundation.swiftmodule" ]]; then
    swift test --disable-xctest \
        -Xswiftc -F -Xswiftc "$FW" \
        -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays \
        -Xlinker -F -Xlinker "$FW" \
        -Xlinker -rpath -Xlinker "$FW" \
        "$@"
else
    swift test --disable-xctest "$@"
fi
