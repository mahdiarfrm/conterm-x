#!/usr/bin/env bash
# Makes a signed apt repository of the packages of scripts/build-deb.sh in
# release/apt. It is flat, so its files can be the assets of a GitHub release:
#   Packages  Release  InRelease  conterm-x.asc  conterm-x_<version>_<arch>.deb
# Every release has to carry them, since apt follows the latest one.
#   bash scripts/build-apt.sh
#   bash scripts/build-apt.sh new-key    # once: the key, and packaging/conterm-x.asc
#
# The private key is in the login keychain under "Conterm X packages", or in
# the file APT_KEY_FILE. Needs Docker, for gpg: the key is handed to a
# container without a network and exists there only in memory.
set -euo pipefail
cd "$(dirname "$0")/.."

IMAGE=conterm-x-linux:6.4.4
ITEM="Conterm X packages"
PUBLIC="${APT_PUBLIC_KEY:-packaging/conterm-x.asc}"
gpg_box() { docker run --rm -i --network none --tmpfs /root/.gnupg:mode=700 "$@"; }

if [[ "${1:-}" == new-key ]]; then
    [[ ! -e "$PUBLIC" ]] || { echo "ERROR: $PUBLIC exists; machines that use the packages trust only that key" >&2; exit 1; }
    both="$(gpg_box "$IMAGE" bash -euc '
        gpg --batch --quiet --passphrase "" --quick-gen-key "Conterm X packages" ed25519 sign never 2>/dev/null
        gpg --batch --armor --export-secret-keys | base64 -w0; echo
        gpg --batch --armor --export | base64 -w0; echo' < /dev/null)"
    secret="$(sed -n 1p <<< "$both")"
    [[ -n "$secret" ]] || { echo "ERROR: no key was made" >&2; exit 1; }
    if [[ -n "${APT_KEY_FILE:-}" ]]; then
        (umask 077; set -o noclobber; base64 -d <<< "$secret" > "$APT_KEY_FILE")
    else
        # Read from its input, so that the key is not among the arguments,
        # which every program can see.
        security -i <<< "add-generic-password -a conterm-x -s \"$ITEM\" -w $secret" > /dev/null
        security find-generic-password -a conterm-x -s "$ITEM" > /dev/null
    fi
    mkdir -p "$(dirname "$PUBLIC")"
    sed -n 2p <<< "$both" | base64 -d > "$PUBLIC"
    echo "OK: $PUBLIC. Keep a copy of the private key somewhere safe."
    exit 0
fi

VERSION="${VERSION:-$(sed -n '/CFBundleShortVersionString/{n;s/.*<string>\(.*\)<.*/\1/p;}' Resources/Info.plist)}"
[[ -f "$PUBLIC" ]] || { echo "ERROR: there is no $PUBLIC; see new-key at the top of this script" >&2; exit 1; }
OUT=release/apt
rm -rf "$OUT"; mkdir -p "$OUT"
for deb in amd64 arm64; do
    cp "dist/conterm-x_${VERSION}_$deb.deb" "$OUT/" || { echo "ERROR: run scripts/build-deb.sh" >&2; exit 1; }
done
cp "$PUBLIC" "$OUT/conterm-x.asc"

secret_key() {
    if [[ -n "${APT_KEY_FILE:-}" ]]; then cat "$APT_KEY_FILE"
    else security find-generic-password -a conterm-x -s "$ITEM" -w | base64 -d; fi
}
secret_key | gpg_box -v "$PWD/$OUT:/repo" -w /repo "$IMAGE" bash -euc '
    gpg --batch --quiet --import
    for f in *.deb; do
        dpkg-deb -f "$f"
        printf "Filename: ./%s\nSize: %s\nSHA256: %s\n\n" "$f" "$(stat -c %s "$f")" "$(sha256sum "$f" | cut -d" " -f1)"
    done > Packages
    {
        printf "Origin: Conterm X\nLabel: Conterm X\nSuite: stable\nArchitectures: amd64 arm64\n"
        printf "Date: %s\nSHA256:\n" "$(date -Ru)"
        printf " %s %s Packages\n" "$(sha256sum Packages | cut -d" " -f1)" "$(stat -c %s Packages)"
    } > Release
    gpg --batch --quiet --clearsign -o InRelease Release
    # Against the key people have, which has to be the one that signed.
    export GNUPGHOME=$(mktemp -d)
    gpg --batch --quiet --import conterm-x.asc
    gpg --batch --quiet --verify InRelease 2>/dev/null || { echo "ERROR: conterm-x.asc is not the key that signed" >&2; exit 1; }'
echo "OK: $OUT"
ls -l "$OUT" | awk 'NR > 1 { print "  " $NF, $5 }'
