#!/usr/bin/env bash
# Packages ContermXB-experimental.app, from EDITION=blood scripts/build.sh, as a
# disk image in release-blood/. It belongs in a prerelease on GitHub: installed apps aren't
# offered it, so docs/appcast.xml and the apt repository stay as they are.
set -euo pipefail
cd "$(dirname "$0")/.."

APP=ContermXB-experimental.app
[[ -d "$APP" ]] || { echo "$APP not found: run EDITION=blood scripts/build.sh first." >&2; exit 1; }
VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
OUT=release-blood; DMG="$OUT/ContermXB-experimental-$VERSION.dmg"; STAGE="$OUT/stage"
rm -rf "$OUT"; mkdir -p "$STAGE"
ditto "$APP" "$STAGE/$APP"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/README.txt" <<'EOF'
ContermXB-experimental
======================

An experimental edition of Conterm X with the terminal of the Blood project instead
of Ghostty's: in the windows, and in the server that keeps your shells.

1) Drag ContermXB-experimental onto Applications. It is an app of its own and can be open
   beside Conterm X. Its sessions and settings are in ~/.conterm-x-blood.

2) It is not notarized by Apple, so macOS stops it once. Open it, click Done, then
   choose Open Anyway in System Settings > Privacy & Security.

Needs Apple silicon and macOS 14.4 or later. It isn't offered updates.

To remove it, run "cx server stop --force" in one of its panes, delete the app and
then the folder ~/.conterm-x-blood.

https://github.com/mahdiarfrm/conterm-x
EOF
hdiutil create -srcfolder "$STAGE" -volname "ContermXB-experimental" -fs HFS+ -format UDZO -quiet "$DMG"
rm -rf "$STAGE"
echo "OK: $DMG ($(du -h "$DMG" | cut -f1))"
