#!/usr/bin/env bash
# Builds ContermX.app from a SwiftPM executable. We can't use xcodebuild
# (Command Line Tools only), so we hand-assemble the .app bundle.
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
# EDITION=blood: an app of its own, to be installed beside the usual one, with
# the terminal of the Blood project. See blood/README.md.
EDITION="${EDITION:-}"
NAME=ContermX BUILD=.build ID=app.conterm.ContermX TOOL_ID=app.conterm-x ICONS=ICONS_FINAL
if [[ "$EDITION" == blood ]]; then
    NAME=ContermXB-experimental BUILD=.build-blood ID+=.blood TOOL_ID+=.blood ICONS=blood/icons
    export CONTERM_ENGINE=blood
elif [[ -n "$EDITION" ]]; then
    echo "There is no edition “$EDITION”." >&2; exit 1
fi
SWIFT=(-c "$CONFIG" --arch arm64 --scratch-path "$BUILD")
# Elsewhere when the one here is open: replacing a running app breaks it.
OUT="${APP:-$NAME.app}"
# Put together under a name that is no app's: macOS guards the contents of apps
# that have run from a place against changes, and refuses some of the steps.
APP="$BUILD/ContermX.staged"

bash scripts/setup.sh
if [[ "$EDITION" == blood ]]; then bash scripts/build-blood.sh; else bash scripts/build-vt.sh; fi
bash scripts/build-tailnet.sh macos-arm64

echo "==> swift build -c $CONFIG (arm64)"
swift build "${SWIFT[@]}"

BIN_PATH=$(swift build "${SWIFT[@]}" --show-bin-path)
EXE="$BIN_PATH/ContermX"

if [[ ! -x "$EXE" ]]; then
    echo "Build did not produce $EXE" >&2
    exit 1
fi

echo "==> assembling $OUT"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$EXE" "$APP/Contents/MacOS/ContermX"
# libghostty's shell integration calls "$GHOSTTY_BIN_DIR/ghostty +ssh" (and
# other `+` actions); the binary runs those itself (ContermApp.main).
ln -s ContermX "$APP/Contents/MacOS/ghostty"
# The session server and its client. Each pane runs `cx attach`.
mkdir -p "$APP/Contents/Helpers"
cp "$BIN_PATH/cx" "$BIN_PATH/cxd" "$BIN_PATH/cx-hold" "$APP/Contents/Helpers/"
# Tailscale for those without its app; `cxd` starts it once someone signs in.
cp .build-tailnet/macos-arm64/cx-tailnet "$APP/Contents/Helpers/"

# Its XPC services are for sandboxed apps, and the headers for developers.
mkdir -p "$APP/Contents/Frameworks"
ditto "$BIN_PATH/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
(cd "$APP/Contents/Frameworks/Sparkle.framework" && rm -rf XPCServices Headers PrivateHeaders Modules Versions/B/{XPCServices,Headers,PrivateHeaders,Modules})
otool -l "$APP/Contents/MacOS/ContermX" | grep -q '@executable_path/../Frameworks' \
    || install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/ContermX" 2>/dev/null
# What `cx -S host install` puts on a Linux host, if it has been built.
for f in dist/conterm-x-linux-*.tar.gz; do
    [[ -f "$f" ]] || continue
    mkdir -p "$APP/Contents/Resources/linux"
    cp "$f" "$APP/Contents/Resources/linux/"
    echo "OK: bundled $(basename "$f")"
done
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [[ "$EDITION" == blood ]]; then
    # The usual app opens the links, and its updates aren't this one's.
    for key in CFBundleURLTypes SUFeedURL SUPublicEDKey; do
        plutil -remove "$key" "$APP/Contents/Info.plist"
    done
    for pair in "CFBundleName=ContermXB-experimental" "CFBundleDisplayName=ContermXB-experimental" "CFBundleIdentifier=$ID" \
                "LSMinimumSystemVersion=14.4" "CXStateHome=~/.conterm-x-blood" "CXEngine=$(sed -n 's/^VERSION=//p' scripts/build-blood.sh)"; do
        plutil -replace "${pair%%=*}" -string "${pair#*=}" "$APP/Contents/Info.plist"
    done
fi
cp Resources/PrivacyInfo.xcprivacy "$APP/Contents/Resources/PrivacyInfo.xcprivacy"
echo -n "APPL????" > "$APP/Contents/PkgInfo"

# Pack ICONS_FINAL/*.png into AppIcon.icns AS-IS (no rendering, no
# masking). iconutil just bundles the raw PNGs into the .icns
# container — every pixel of every size is byte-for-byte what you
# put in ICONS_FINAL/.
if [[ -d "$ICONS" ]] && command -v iconutil >/dev/null 2>&1; then
    ICONSET="$(mktemp -d)/AppIcon.iconset"
    mkdir -p "$ICONSET"
    # iconutil expects these exact filenames:
    #   icon_16x16.png   icon_16x16@2x.png   (16, 32)
    #   icon_32x32.png   icon_32x32@2x.png   (32, 64)
    #   icon_128x128.png icon_128x128@2x.png (128, 256)
    #   icon_256x256.png icon_256x256@2x.png (256, 512)
    #   icon_512x512.png icon_512x512@2x.png (512, 1024)
    cp "$ICONS"/16.png   "$ICONSET/icon_16x16.png"
    cp "$ICONS"/32.png   "$ICONSET/icon_16x16@2x.png"
    cp "$ICONS"/32.png   "$ICONSET/icon_32x32.png"
    cp "$ICONS"/64.png   "$ICONSET/icon_32x32@2x.png"
    cp "$ICONS"/128.png  "$ICONSET/icon_128x128.png"
    cp "$ICONS"/256.png  "$ICONSET/icon_128x128@2x.png"
    cp "$ICONS"/256.png  "$ICONSET/icon_256x256.png"
    cp "$ICONS"/512.png  "$ICONSET/icon_256x256@2x.png"
    cp "$ICONS"/512.png  "$ICONSET/icon_512x512.png"
    cp "$ICONS"/1024.png "$ICONSET/icon_512x512@2x.png"
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
    # Also drop the raw PNG next to the icns as a fallback some
    # macOS surfaces look at first (and so the Finder Get-Info
    # icon-well shows the un-masked design directly).
    cp "$ICONS"/1024.png "$APP/Contents/Resources/AppIcon.png"
    rm -rf "$(dirname "$ICONSET")"
    echo "OK: bundled icon from $ICONS (raw, no rendering)"
elif [[ -f Resources/AppIcon.icns ]]; then
    cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
    echo "OK: bundled icon from Resources/AppIcon.icns (ICONS_FINAL not found)"
fi

# Bundle Ghostty's GENUINE default config (generated by setup.sh from
# `ghostty +show-config --default`). This is the base config Conterm X
# loads — a real, machine-independent Ghostty default, not a personal
# config. Resources/themes holds Conterm X's own colours over it.
cp Resources/ghostty-default.conf "$APP/Contents/Resources/ghostty-default.conf"
cp -R Resources/themes "$APP/Contents/Resources/themes"

# Bundle libghostty's shell-integration / themes directory (mirrored
# from Ghostty.app by scripts/setup.sh). At runtime our app sets
# GHOSTTY_RESOURCES_DIR pointing at this path so libghostty can
# inject ZDOTDIR/ENV for shell-integration.
if [[ -d Resources/ghostty ]]; then
    cp -R Resources/ghostty "$APP/Contents/Resources/ghostty"
    # Conterm X's own zsh hooks ride the same integration entry point.
    # Appended into the BUILT bundle only, so setup.sh can regenerate
    # Resources/ghostty from Ghostty.app without losing them.
    ZSH_INTEGRATION="$APP/Contents/Resources/ghostty/shell-integration/zsh/ghostty-integration"
    if [[ -f "$ZSH_INTEGRATION" && -f Resources/conterm-integration.zsh ]]; then
        cat Resources/conterm-integration.zsh >> "$ZSH_INTEGRATION"
        echo "OK: appended conterm zsh hooks to shell integration"
    fi
    echo "OK: bundled Resources/ghostty ($(du -sh "$APP/Contents/Resources/ghostty" | cut -f1))"
fi

# Bundle the compiled `xterm-ghostty` terminfo so spawned shells can
# resolve the TERM we advertise. Without this, ncurses falls back to
# xterm-256color, which doesn't understand Kitty keyboard protocol
# sequences libghostty emits — symptoms: zsh plugins misfire on key
# presses, modified keys leak escape sequences, etc.
if [[ -d Resources/terminfo ]]; then
    cp -R Resources/terminfo "$APP/Contents/Resources/terminfo"
    echo "OK: bundled Resources/terminfo ($(du -sh "$APP/Contents/Resources/terminfo" | cut -f1))"
fi

cp -R Resources/plugins "$APP/Contents/Resources/plugins"
cp -R Resources/blocks "$APP/Contents/Resources/blocks"

# Bundle app resources FLAT into Contents/Resources/ so they load via
# Bundle.main with a plain path lookup. We deliberately do NOT rely on
# SwiftPM's ContermX_ContermX.bundle + Bundle.module at runtime: that
# accessor fatalError()s if it can't resolve the nested bundle, which
# crashed the app on AirDropped / quarantined / translocated copies
# (the nested bundle isn't reliably resolvable there). A flat copy +
# nil-safe Bundle.main lookup degrades gracefully instead of crashing.
for res in Sources/ContermX/Resources/*; do
    [[ -e "$res" ]] || continue
    cp -R "$res" "$APP/Contents/Resources/"
done
# MIT and the OFL both require their notice to travel with the binary.
cp NOTICE.md "$APP/Contents/Resources/NOTICE.md"
if [[ "$EDITION" == blood ]]; then cp blood/THIRD-PARTY-NOTICES.md "$APP/Contents/Resources/"; fi
cp LICENSE "$APP/Contents/Resources/LICENSE.txt"
echo "OK: bundled third-party notices"
if [[ -f "$APP/Contents/Resources/cursor-mark.png" ]]; then
    echo "OK: bundled flat app resources (cursor-mark.png, …)"
fi

# The system picks an app's control styling by the SDK its binary is stamped
# with (LC_BUILD_VERSION): a stamp below 26 gets the pre-Liquid-Glass window
# buttons and controls. SwiftPM's build backend stamps the deployment target
# (14.0) there instead of the SDK it linked against, so stamp the real one.
# The debug map names object files by their full path, which holds the name of
# the account that built them. Function names stay, for crash reports.
strip -S "$APP/Contents/MacOS/"* "$APP/Contents/Helpers/"{cx,cxd,cx-hold,cx-tailnet} 2> >(grep -v 'invalidate the code signature' >&2 || true)
if grep -rlaF "$HOME/" "$APP"; then echo "error: these files hold a path of this machine"; exit 1; fi

# Before codesign, because rewriting a load command invalidates a signature.
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
STAMPED="$(otool -l "$APP/Contents/MacOS/ContermX" | awk '/LC_BUILD_VERSION/{f=1} f&&/ sdk /{print $2; exit}')"
if [[ -n "$SDK_VERSION" && "$STAMPED" != "$SDK_VERSION" ]]; then
    echo "==> stamp SDK $SDK_VERSION (was $STAMPED)"
    MINOS="$(otool -l "$APP/Contents/MacOS/ContermX" | awk '/LC_BUILD_VERSION/{f=1} f&&/ minos /{print $2; exit}')"
    vtool -set-build-version macos "$MINOS" "$SDK_VERSION" -replace \
          -output "$APP/Contents/MacOS/ContermX" "$APP/Contents/MacOS/ContermX" 2>/dev/null
fi

echo "==> codesign"
# Strip extended attrs (resource forks etc.) so codesign doesn't
# choke. Otherwise we get "resource fork, Finder information, or
# similar detritus not allowed" on subsequent re-signs.
xattr -cr "$APP"
# PROFILE=1: grant the task port so Instruments / xctrace can attach
# and sample (hardened runtime denies it otherwise). Never ship a
# profile build — debugger access to the process is a security hole.
ENTITLEMENTS=Resources/ContermX.entitlements
if [[ "${PROFILE:-0}" == "1" ]]; then
    ENTITLEMENTS=$(mktemp -t conterm-profile-entitlements)
    plutil -convert xml1 -o "$ENTITLEMENTS" Resources/ContermX.entitlements
    plutil -insert 'com\.apple\.security\.get-task-allow' -bool true "$ENTITLEMENTS"
    echo "PROFILE build: get-task-allow granted (Instruments can attach)"
fi
# TCC keys folder-access grants to the app's designated requirement.
# A certificate-anchored signature ("Conterm Signing", created once by
# scripts/make-signing-cert.sh) keeps one requirement across builds,
# so macOS asks for each folder once and remembers. The ad-hoc
# fallback pins an identifier-only requirement, but TCC won't trust a
# requirement any unsigned build could self-claim — expect re-prompts
# after every rebuild until the cert exists.
IDENTITY="Conterm Signing"
# Nested tools are signed first; the app's seal covers their signatures.
TOOL_IDENTITY=-
security find-identity -v -p codesigning 2>/dev/null | grep -q "$IDENTITY" && TOOL_IDENTITY="$IDENTITY"
for tool in cx cxd cx-hold cx-tailnet; do
    # The server answers for its shells, so what the user allows them is granted
    # to it. Without an identity it would be another program after each update;
    # see the app's own requirement below.
    REQUIREMENT=()
    [[ "$TOOL_IDENTITY" == - ]] && REQUIREMENT=(-r="designated => identifier \"$TOOL_ID.$tool\"")
    codesign --force --sign "$TOOL_IDENTITY" --identifier "$TOOL_ID.$tool" ${REQUIREMENT[@]+"${REQUIREMENT[@]}"} \
        --options runtime --timestamp=none "$APP/Contents/Helpers/$tool"
done
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
for part in "$SPARKLE/Versions/B/Autoupdate" "$SPARKLE/Versions/B/Updater.app" "$SPARKLE"; do
    codesign --force --sign "$TOOL_IDENTITY" --options runtime --timestamp=none "$part"
done
if security find-identity -v -p codesigning 2>/dev/null | grep -q "$IDENTITY"; then
    if codesign --force --sign "$IDENTITY" \
        --identifier "$ID" \
        --entitlements "$ENTITLEMENTS" \
        --options runtime \
        --timestamp=none \
        "$APP"; then
        echo "OK: signed with '$IDENTITY' (stable TCC identity)"
    else
        echo "WARN: '$IDENTITY' signing failed — falling back to ad-hoc." >&2
        codesign --force --sign - --identifier "$ID" \
            --entitlements "$ENTITLEMENTS" --options runtime "$APP"
    fi
else
    DR="designated => identifier \"$ID\""
    if codesign --force --sign - \
        --identifier "$ID" \
        --requirements "=$DR" \
        --entitlements "$ENTITLEMENTS" \
        --options runtime \
        "$APP"; then
        echo "OK: ad-hoc signed (run scripts/make-signing-cert.sh once to stop TCC re-prompts)"
    else
        echo "WARN: entitlements/hardened-runtime signing failed — falling back to a" >&2
        echo "      bare ad-hoc sign (NO entitlements, NO hardened runtime)." >&2
        codesign --force --sign - "$APP"
    fi
fi

rm -rf "$OUT"
mv "$APP" "$OUT"

echo "OK: ./$OUT"
echo "Run with: open ./$OUT   (or ./$OUT/Contents/MacOS/ContermX for console logs)"
