#!/usr/bin/env bash
# Idempotent: downloads the prebuilt GhosttyKit.xcframework if not already
# present. Adapted from thdxg/macterm's setup pattern. The framework is a
# static-library xcframework (~286 MB unstripped) so we only fetch it once.
set -euo pipefail

cd "$(dirname "$0")/.."

# Pin constants + shared helpers (kit_version, normalize_lib_prefix).
source scripts/ghostty-pin.sh

XCFRAMEWORK_DIR="GhosttyKit.xcframework"

if [[ -d "$XCFRAMEWORK_DIR" ]]; then
    FOUND=$(kit_version "$XCFRAMEWORK_DIR")
    if [[ "$FOUND" == "$GHOSTTY_KIT_VERSION" ]]; then
        echo "GhosttyKit.xcframework present (${FOUND}) — matches pin."
    elif [[ -n "${CI:-}" ]]; then
        # CI must never build (or re-cache) an off-pin xcframework;
        # discard it and re-fetch. Local trees only warn — a developer
        # may be deliberately validating a new build.
        echo "CI: local GhosttyKit.xcframework is '${FOUND:-unknown}', pin is '${GHOSTTY_KIT_VERSION}' — refetching." >&2
        rm -rf "$XCFRAMEWORK_DIR"
    else
        echo "WARN: local GhosttyKit.xcframework is '${FOUND:-unknown}' but the pin is '${GHOSTTY_KIT_VERSION}'." >&2
        echo "WARN: either restore the pinned build or update the pin constants in scripts/ghostty-pin.sh." >&2
    fi
fi

if [[ ! -d "$XCFRAMEWORK_DIR" ]]; then
    TARBALL="GhosttyKit.xcframework.tar.gz"
    FETCHED=
    echo "Downloading GhosttyKit.xcframework (${GHOSTTY_KIT_TAG}) …"
    # The fork prunes its daily releases; the mirror outlives them.
    for URL in "https://github.com/${GHOSTTY_KIT_REPO}/releases/download/${GHOSTTY_KIT_TAG}/$TARBALL" "$GHOSTTY_KIT_MIRROR"; do
        if ! curl -fL --progress-bar -o "$TARBALL" "$URL"; then
            echo "WARN: not downloadable: $URL" >&2
            continue
        fi
        SUM=$(shasum -a 256 "$TARBALL" | cut -d' ' -f1)
        [[ "$SUM" == "$GHOSTTY_KIT_SHA256" ]] && { FETCHED=1; break; }
        rm "$TARBALL"
        echo "WARN: refused, its SHA-256 is ${SUM} and the pin expects ${GHOSTTY_KIT_SHA256}: $URL" >&2
    done
    if [[ -z "$FETCHED" ]]; then
        echo "ERROR: no source has the pinned build." >&2
        echo "ERROR: restore the tarball from a local/archived copy, or pick a retained tag" >&2
        echo "ERROR: (GHOSTTY_KIT_TAG=build-YYYY-MM-DD GHOSTTY_KIT_SHA256=… bash scripts/setup.sh) and re-test before updating the pin." >&2
        exit 1
    fi

    echo "Extracting …"
    tar xzf "$TARBALL"
    rm "$TARBALL"
    normalize_lib_prefix "$XCFRAMEWORK_DIR"

    FOUND=$(kit_version "$XCFRAMEWORK_DIR")
    if [[ "$FOUND" == "$GHOSTTY_KIT_VERSION" ]]; then
        echo "OK: $(du -sh GhosttyKit.xcframework | cut -f1) (${FOUND})"
    elif [[ -n "${CI:-}" ]]; then
        # A republished tag with different contents must fail loudly in
        # CI before the cache freezes it under the pin's key.
        echo "ERROR: downloaded build reports '${FOUND:-unknown}', pin expects '${GHOSTTY_KIT_VERSION}'." >&2
        exit 1
    else
        echo "WARN: downloaded build reports '${FOUND:-unknown}', pin expects '${GHOSTTY_KIT_VERSION}'." >&2
        echo "WARN: update GHOSTTY_KIT_TAG, GHOSTTY_KIT_SHA256 and GHOSTTY_KIT_VERSION together once the new build is validated." >&2
    fi
fi

# Bring in libghostty's shell-integration scripts + themes + docs. These
# live inside Ghostty.app's Contents/Resources/ghostty/ — without them
# the prompt-cursor-reset, OSC title reporting, etc. break, because
# libghostty injects ZDOTDIR / ENV pointing at this directory.
# Runs every setup (not just first-time) so a Ghostty.app update brings
# fresh integration scripts with it.
# GHOSTTY_APP points at another copy (e.g. a mounted release DMG) when the
# installed Ghostty.app is not the pinned version: these resources, the
# terminfo and the default config below all come from it.
GHOSTTY_APP="${GHOSTTY_APP:-/Applications/Ghostty.app}"
GHOSTTY_RES="$GHOSTTY_APP/Contents/Resources/ghostty"
GHOSTTY_TERMINFO="$GHOSTTY_APP/Contents/Resources/terminfo"
# These resources must match the libghostty they ship with, so they are
# only refreshed from a Ghostty.app of the pinned version. Any other
# version leaves the existing copies in place.
GHOSTTY_PIN_SEMVER="${GHOSTTY_KIT_VERSION%%-*}"
GHOSTTY_APP_SEMVER=""
if [[ -x "$GHOSTTY_APP/Contents/MacOS/ghostty" ]]; then
    GHOSTTY_APP_SEMVER="$("$GHOSTTY_APP/Contents/MacOS/ghostty" +version 2>/dev/null \
        | sed -n 's/^Ghostty \([0-9][0-9.]*\).*/\1/p' | head -1)"
fi
GHOSTTY_RES_REFRESH=1
if [[ "$GHOSTTY_APP_SEMVER" != "$GHOSTTY_PIN_SEMVER" ]]; then
    GHOSTTY_RES_REFRESH=
    echo "WARN: $GHOSTTY_APP is Ghostty ${GHOSTTY_APP_SEMVER:-unknown}, the pin is ${GHOSTTY_PIN_SEMVER}; keeping the existing shell integration, terminfo and default config." >&2
    echo "WARN: set GHOSTTY_APP to a Ghostty ${GHOSTTY_PIN_SEMVER} app (a mounted release DMG works) to refresh them." >&2
fi
if [[ -n "$GHOSTTY_RES_REFRESH" && -d "$GHOSTTY_RES" ]]; then
    rm -rf Resources/ghostty
    cp -R "$GHOSTTY_RES" Resources/ghostty
    echo "OK: copied shell-integration from $GHOSTTY_RES ($(du -sh Resources/ghostty | cut -f1))"
fi
# Without a matching Ghostty.app (CI, a fresh clone) the scripts come from the
# pinned source; only its themes are then missing.
if [[ ! -d Resources/ghostty/shell-integration ]]; then
    SI="$(mktemp -d)"
    git -C "$SI" init -q
    git -C "$SI" fetch -q --depth 1 --filter=blob:none https://github.com/ghostty-org/ghostty "$GHOSTTY_KIT_COMMIT"
    git -C "$SI" checkout -q FETCH_HEAD -- src/shell-integration
    mkdir -p Resources/ghostty
    cp -R "$SI/src/shell-integration" Resources/ghostty/shell-integration
    rm -rf "$SI"
    echo "OK: fetched shell-integration from Ghostty ${GHOSTTY_KIT_COMMIT:0:7}; no themes without a Ghostty ${GHOSTTY_PIN_SEMVER} app"
fi

# Quiet the progress message in the bundled ssh() wrappers so the
# terminfo install runs silently. Failure warnings are kept.
sed -i '' '/Setting up xterm-ghostty terminfo on/d' \
    Resources/ghostty/shell-integration/bash/ghostty.bash \
    Resources/ghostty/shell-integration/zsh/ghostty-integration \
    Resources/ghostty/shell-integration/fish/vendor_conf.d/ghostty-shell-integration.fish \
    Resources/ghostty/shell-integration/elvish/lib/ghostty-integration.elv \
    Resources/ghostty/shell-integration/nushell/vendor/autoload/ghostty.nu 2>/dev/null || true
echo "OK: stripped 'Setting up xterm-ghostty terminfo' progress echo from wrappers"

# Also copy the compiled `xterm-ghostty` terminfo. Without it,
# ncurses on the user's machine can't resolve the TERM that
# libghostty advertises — it falls back to xterm-256color, which
# doesn't understand the Kitty keyboard protocol CSI-u sequences
# libghostty emits for modified keys. Symptoms: zsh plugins
# misfiring on key presses (`e` typing 4×), garbage like `;7;13~`
# when pressing Ctrl+Opt+Up, OSC 7 emits getting corrupted.
if [[ -n "$GHOSTTY_RES_REFRESH" && -d "$GHOSTTY_TERMINFO" ]]; then
    rm -rf Resources/terminfo
    cp -R "$GHOSTTY_TERMINFO" Resources/terminfo
    echo "OK: copied terminfo from $GHOSTTY_TERMINFO ($(du -sh Resources/terminfo | cut -f1))"
elif [[ -n "$GHOSTTY_RES_REFRESH" ]]; then
    echo "WARN: $GHOSTTY_TERMINFO not found — modified-key handling will be broken without it."
fi

# Capture Ghostty's GENUINE default config (every setting at its
# compiled-in default). `+show-config --default` ignores all user
# config and dumps libghostty's built-in defaults — the authoritative,
# machine-independent default. We bundle this so Conterm X's "Use
# default settings" is a real Ghostty default, NOT anyone's personal
# config. Build-time extraction from the Ghostty binary itself (no
# runtime network; Ghostty publishes no canonical default-config URL —
# the binary is the source of truth).
GHOSTTY_BIN="$GHOSTTY_APP/Contents/MacOS/ghostty"
# Keys a theme file may set (colors and contrast). See the filter below.
THEME_KEYS_RE='^(background|foreground|palette|cursor-color|cursor-text|selection-background|selection-foreground|minimum-contrast|bold-color|split-divider-color|unfocused-split-fill|window-titlebar-background|window-titlebar-foreground|search-foreground|search-background|search-selected-foreground|search-selected-background) ='
if [[ -n "$GHOSTTY_RES_REFRESH" && -x "$GHOSTTY_BIN" ]]; then
    _gd_tmp="$(mktemp)"
    "$GHOSTTY_BIN" +show-config --default > "$_gd_tmp"
    {
        printf '%s\n' \
            "# Ghostty's genuine default configuration — auto-generated" \
            "# by scripts/setup.sh via: ghostty +show-config --default" \
            "# libghostty's compiled-in defaults, NOT a personal config," \
            "# minus the keys a theme sets (see THEME_KEYS_RE)." \
            "# Do not edit; regenerated on every setup." \
            "#"
        # Drop the keys a theme sets. libghostty applies `theme` first
        # and then replays every loaded line over it, so explicit
        # defaults here would shadow any user `theme =`. Their values
        # are the compiled-in defaults, so omitting them changes
        # nothing else.
        grep -vE "$THEME_KEYS_RE" "$_gd_tmp"
    } > Resources/ghostty-default.conf
    rm -f "$_gd_tmp"
    echo "OK: extracted Ghostty default → Resources/ghostty-default.conf ($(wc -l < Resources/ghostty-default.conf | tr -d ' ') lines)"
elif [[ -n "$GHOSTTY_RES_REFRESH" ]]; then
    echo "WARN: $GHOSTTY_BIN not found — keeping existing Resources/ghostty-default.conf if present."
fi
