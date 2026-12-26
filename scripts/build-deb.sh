#!/usr/bin/env bash
# Packs the Linux archives of scripts/build-linux.sh as Debian packages,
# dist/conterm-x_<version>_<arch>.deb. Needs Docker, for dpkg-deb.
#   bash scripts/build-deb.sh [aarch64] [x86_64]
# VERSION replaces the app's version, for a test of an upgrade.
set -euo pipefail
cd "$(dirname "$0")/.."

IMAGE=conterm-x-linux:6.4.4
VERSION="${VERSION:-$(sed -n '/CFBundleShortVersionString/{n;s/.*<string>\(.*\)<.*/\1/p;}' Resources/Info.plist)}"
ARCHS=("$@"); [[ ${#ARCHS[@]} -gt 0 ]] || ARCHS=(aarch64 x86_64)
for a in "${ARCHS[@]}"; do
    archive="dist/conterm-x-linux-$a.tar.gz"
    [[ -f "$archive" ]] || { echo "ERROR: $archive is missing; run scripts/build-linux.sh" >&2; exit 1; }
    if [[ -n "$(find Sources/cx Sources/cxd Sources/cx-hold Sources/CxCore Sources/CxSys -newer "$archive" -type f | head -1)" ]]; then
        echo "WARNING: $archive is older than the sources; run scripts/build-linux.sh for a release" >&2
    fi
done

# No maintainer scripts: running shells belong to a server that has its files
# open, and that is replaced by itself once they have ended.
docker run --rm -e VERSION="$VERSION" -v "$PWD:/src:ro" -v "$PWD/dist:/out" "$IMAGE" bash -euc '
    umask 022
    for arch in "$@"; do
        case $arch in aarch64) deb=arm64 ;; x86_64) deb=amd64 ;; *) echo "ERROR: no such architecture: $arch" >&2; exit 64 ;; esac
        root=$(mktemp -d); chmod 755 "$root"
        lib=$root/usr/lib/conterm-x; doc=$root/usr/share/doc/conterm-x
        mkdir -p "$lib" "$doc" "$root/usr/bin" "$root/usr/lib/systemd/user" "$root/DEBIAN"
        tar xzf "/src/dist/conterm-x-linux-$arch.tar.gz" -C "$lib" --no-same-owner
        rm "$lib/LICENSE" "$lib/NOTICE.md"
        chmod -R u=rwX,go=rX "$root"
        ln -s ../lib/conterm-x/Helpers/cx "$root/usr/bin/cx"
        install -m 644 /src/packaging/conterm-x.service "$root/usr/lib/systemd/user/"
        { cat /src/LICENSE; printf "\n\n"; cat /src/NOTICE.md; } > "$doc/copyright"
        cat > "$root/DEBIAN/control" <<EOF
Package: conterm-x
Version: $VERSION
Architecture: $deb
Maintainer: mahdiarfrm <mahdiarfrm@users.noreply.github.com>
Installed-Size: $(du -sk "$root/usr" | cut -f1)
Suggests: openssh-client
Section: utils
Priority: optional
Homepage: https://github.com/mahdiarfrm/conterm-x
Description: terminal sessions that outlive the connection
 The session server of Conterm X and cx, its command line. Shells started
 through them keep running when the terminal or the connection goes away, and
 can be reached again from the same machine or from the Mac app over ssh.
EOF
        dpkg-deb --root-owner-group -Zxz --build "$root" "/out/conterm-x_${VERSION}_$deb.deb"
    done' - "${ARCHS[@]}"
