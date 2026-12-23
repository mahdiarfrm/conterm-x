#!/usr/bin/env bash
# Packages ContermX.app into a release zip (and optionally .dmg) with
# a minimal install README. Run after scripts/build.sh has produced
# a working ./ContermX.app.
#
# Usage:
#   bash scripts/release.sh           # makes a .zip
#   bash scripts/release.sh dmg       # also makes a .dmg, and offers it to
#                                     # installed apps in docs/appcast.xml
#
# The update is signed with the key `conterm-x` of the login keychain, or the
# one in the file UPDATE_KEY_FILE. NOTES names a file with what is new.
# Without a public key in Info.plist there is nothing to sign for.
set -euo pipefail

cd "$(dirname "$0")/.."

if [[ ! -d ContermX.app ]]; then
    echo "ContermX.app not found — run scripts/build.sh first." >&2
    exit 1
fi

WANT_DMG="${1:-zip}"
OUT_DIR="release"

# Source of truth for the version is the built bundle. Default to it, and
# if VERSION is set explicitly, refuse to ship an artifact whose name
# disagrees with what's actually inside the bundle.
PLIST_VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" \
    ContermX.app/Contents/Info.plist 2>/dev/null || true)
VERSION="${VERSION:-${PLIST_VERSION:-$(date +%Y.%m.%d)}}"
if [[ -n "$PLIST_VERSION" && "$VERSION" != "$PLIST_VERSION" ]]; then
    echo "VERSION=$VERSION doesn't match the built bundle (CFBundleShortVersionString=$PLIST_VERSION)." >&2
    echo "Rebuild at the intended version, or unset VERSION to use the bundle's." >&2
    exit 1
fi

STAGE="$OUT_DIR/ContermX-$VERSION"
ZIP="$OUT_DIR/ContermX-$VERSION.zip"
DMG="$OUT_DIR/ContermX-$VERSION.dmg"

rm -rf "$OUT_DIR"
mkdir -p "$STAGE"

# Copy the app preserving extended attrs / symlinks / signature.
ditto ContermX.app "$STAGE/ContermX.app"

# Write a simple install README inside the stage dir (shown in the
# DMG window, and copied alongside the app).
cat > "$STAGE/README.txt" <<'EOF'
Conterm X — Install
===================

1) Drag ContermX.app onto the Applications folder (shown in this
   window).

2) The first launch: Conterm X is open source and not notarized by
   Apple, so macOS stops it once. Open it, click Done, then choose
   Open Anyway in System Settings → Privacy & Security. Or run this in
   Terminal before opening it:

     xattr -dr com.apple.quarantine /Applications/ContermX.app


Requirements
------------
  macOS 14 (Sonoma) or later, Apple Silicon.
  Liquid Glass needs macOS 26 (Tahoe).


First time in a protected folder
--------------------------------
The first time you cd into ~/Documents, ~/Downloads, or ~/Desktop,
macOS may ask for permission. Click Allow — your shell needs it to
run git, ls, etc. there. The prompt appears once per folder.


Keys
----
  ⌘T  new tab            ⌘D   split horizontally
  ⌘W  close pane / tab   ⌘⇧D  split vertically
  ⌘K  command palette    ⌘F   search scrollback
  ⌘1…⌘9  jump to tab     ⌥1…⌥9  focus pane
  ⌘,  settings           Esc  dismiss palette / search


Customization
-------------
Conterm X reads config from ~/.config/conterm-x/config. Every Ghostty
config option works (font-size, cursor-style, background-opacity,
…). Reference: https://ghostty.org/docs/config/reference


Source & issues
---------------
  https://github.com/mahdiarfrm/conterm-x
  Telegram: @BlindFoolDead
EOF

# Make the zip with ditto so resource forks / signature survive.
ditto -c -k --sequesterRsrc --keepParent "$STAGE" "$ZIP"
echo "OK: $ZIP ($(du -h "$ZIP" | cut -f1))"

# Optional .dmg — only built when first arg is "dmg". Produces a
# DMG whose window has the wordmark at the top, and ContermX.app,
# Applications and README.txt arranged for a one-drag install.
if [[ "$WANT_DMG" == "dmg" ]] && command -v hdiutil >/dev/null 2>&1; then
    echo "==> creating $DMG"
    VOLNAME="Conterm X"

    # The window's background goes into a hidden folder of the volume.
    mkdir -p "$STAGE/.background"
    DRAW="$(mktemp -d)/dmg-background"
    swiftc -parse-as-library scripts/dmg-background.swift -o "$DRAW"
    "$DRAW" "$STAGE/.background/background.tiff"

    # Detach any stale Conterm X volume from a previous run.
    hdiutil detach "/Volumes/$VOLNAME" -quiet 2>/dev/null || true

    # Build a read-write DMG sized to the staged contents + headroom.
    STAGE_MB=$(du -sm "$STAGE" | cut -f1)
    RW_DMG="$(mktemp -d)/conterm-rw.dmg"
    hdiutil create -srcfolder "$STAGE" \
                   -volname "$VOLNAME" \
                   -fs HFS+ \
                   -format UDRW \
                   -size "$((STAGE_MB + 60))m" \
                   "$RW_DMG" >/dev/null

    hdiutil attach "$RW_DMG" -nobrowse -noautoopen -quiet
    MOUNT_DIR="/Volumes/$VOLNAME"

    # Applications symlink for drag-to-install.
    ln -sf /Applications "$MOUNT_DIR/Applications"
    # Keep the background folder out of the user's view.
    chflags hidden "$MOUNT_DIR/.background"

    # Arrange the Finder window: icon view, no toolbar, custom
    # background, and explicit icon positions (see dmg-background.swift
    # for the matching 680x600 layout). The delays give Finder time to
    # commit the view settings to .DS_Store before we detach.
    osascript <<OSA
tell application "Finder"
    tell disk "$VOLNAME"
        open
        delay 1
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {220, 120, 900, 748}
        set opts to the icon view options of container window
        set arrangement of opts to not arranged
        set icon size of opts to 112
        set text size of opts to 12
        set background picture of opts to file ".background:background.tiff"
        set position of item "ContermX.app" of container window to {195, 290}
        set position of item "Applications" of container window to {485, 290}
        set position of item "README.txt" of container window to {340, 455}
        update without registering applications
        delay 3
        close
    end tell
end tell
OSA

    sync
    sleep 2
    sync
    hdiutil detach "$MOUNT_DIR" -quiet

    # Convert to a compressed, read-only DMG for distribution.
    hdiutil convert "$RW_DMG" -format UDZO -o "$DMG" -quiet
    rm -rf "$RW_DMG"
    echo "OK: $DMG ($(du -h "$DMG" | cut -f1))"
fi

PUBLIC_KEY=$(/usr/libexec/PlistBuddy -c "Print :SUPublicEDKey" ContermX.app/Contents/Info.plist 2>/dev/null || true)
if [[ -f "$DMG" && -n "$PUBLIC_KEY" ]]; then
    echo "==> docs/appcast.xml"
    TOOLS=$(dirname "$(ls .build/artifacts/*/Sparkle/bin/generate_appcast | head -1)")
    KEY=(--account conterm-x); [[ -n "${UPDATE_KEY_FILE:-}" ]] && KEY=(--ed-key-file "$UPDATE_KEY_FILE")
    FEED="$(mktemp -d)"
    # The tool describes every update in a folder, so it gets this one alone.
    ln "$DMG" "$FEED/" 2>/dev/null || cp "$DMG" "$FEED/"
    [[ -n "${NOTES:-}" ]] && cp "$NOTES" "$FEED/$(basename "$DMG" .dmg).md"
    "$TOOLS/generate_appcast" "${KEY[@]}" --maximum-deltas 0 --embed-release-notes \
        --download-url-prefix "${DOWNLOADS:-https://github.com/mahdiarfrm/conterm-x/releases/download/v$VERSION}/" \
        --link "https://github.com/mahdiarfrm/conterm-x/releases/tag/v$VERSION" \
        -o "$FEED/appcast.xml" "$FEED"
    grep -q 'sparkle:edSignature=' "$FEED/appcast.xml" || { echo "ERROR: the update was not signed; is the key the one in Info.plist?" >&2; exit 1; }
    mkdir -p docs && mv "$FEED/appcast.xml" "${APPCAST:-docs/appcast.xml}"
    rm -rf "$FEED"
    echo "OK: ${APPCAST:-docs/appcast.xml}. Publish the release with its DMG first, then push this file."
fi

echo
echo "Stage directory: $STAGE/"
echo "Share with friends."
