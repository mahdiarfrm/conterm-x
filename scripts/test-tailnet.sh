#!/usr/bin/env bash
# The built-in Tailscale from end to end: real cx, cxd and cx-tailnet, against
# a tailnet of this script's own (headscale, in Docker). Three machines, two of
# one person and one of another's. Nobody's account is touched.
#   bash scripts/test-tailnet.sh [folder with cx and cxd] [cx-tailnet]
set -euo pipefail
cd "$(dirname "$0")/.."
BIN="$(cd "${1:-.build/debug}" && pwd)"
export CX_TAILNET_HELPER="${2:-$PWD/.build-tailnet/macos-arm64/cx-tailnet}"
[[ -x "$BIN/cx" && -x "$BIN/cxd" && -x "$CX_TAILNET_HELPER" ]] || { echo "build cx, cxd and cx-tailnet first" >&2; exit 1; }
PORT="${CX_TEST_PORT:-18291}" STUN="${CX_TEST_STUN:-13491}" HS="cxt-tailnet-$$"
# Left for the system to clear away; a socket's path has to be short.
T="$(mktemp -d /tmp/cxt-e2e.XXXXXX)"
export CX_TAILNET_CONTROL="http://127.0.0.1:$PORT" CX_TAILSCALE=/nowhere TS_DEBUG_USE_DERP_HTTP=1 SHELL="$(command -v zsh || echo /bin/bash)"
unset CX_PANE CX_SERVER CX_TAILNET_SELF CX_TAILNET_PORT

FAILED=0
ok() { echo "ok    $1"; }
bad() { echo "FAIL  $1"; FAILED=1; }
check() { local what="$1"; shift; if "$@" >"$T/out" 2>&1; then ok "$what"; else bad "$what: $(tail -2 "$T/out" | cut -c1-200)"; fi; }
# Something is said, whether or not it is said in anger.
says() { local what="$1" text="$2"; shift 2; "$@" >"$T/out" 2>&1 || true; if grep -qF -- "$text" "$T/out"; then ok "$what"; else bad "$what: $(tail -2 "$T/out" | cut -c1-200)"; fi; }
until_says() { local what="$1" text="$2" i; shift 2; for i in $(seq 40); do "$@" >"$T/out" 2>&1 || true; grep -qF -- "$text" "$T/out" && { ok "$what"; return; }; sleep 0.5; done; bad "$what: $(tail -2 "$T/out" | cut -c1-200)"; }
cx() { local m="$1"; shift; (cd "$T/$m" && HOME="$T/$m" CX_SOCKET="$T/$m/x/cx.sock" CX_TAILNET_NAME="$m" "$BIN/cx" "$@"); }
hs() { docker exec "$HS" headscale "$@"; }
finish() {
    for m in alpha beta gamma; do cx "$m" server stop --force >/dev/null 2>&1 || true; done
    docker stop -t 1 "$HS" >/dev/null 2>&1 || true
}
trap finish EXIT

mkdir -p "$T/conf" "$T/alpha" "$T/beta" "$T/gamma"
cat > "$T/conf/config.yaml" <<YAML
server_url: http://127.0.0.1:$PORT
listen_addr: 0.0.0.0:8080
metrics_listen_addr: 127.0.0.1:9090
noise: {private_key_path: /var/lib/headscale/noise.key}
prefixes: {v4: 100.64.0.0/10, v6: fd7a:115c:a1e0::/48, allocation: sequential}
derp:
  server: {enabled: true, region_id: 999, region_code: t, region_name: t, stun_listen_addr: "0.0.0.0:$STUN", private_key_path: /var/lib/headscale/derp.key, automatically_add_embedded_derp_region: true}
  urls: []
  auto_update_enabled: false
disable_check_updates: true
database: {type: sqlite, sqlite: {path: /var/lib/headscale/db.sqlite}}
dns: {magic_dns: true, base_domain: test.lan, override_local_dns: false, nameservers: {global: []}}
unix_socket: /var/run/headscale/headscale.sock
policy: {mode: file, path: ""}
YAML
docker run -d --rm --name "$HS" -p "127.0.0.1:$PORT:8080" -p "127.0.0.1:$STUN:$STUN/udp" \
    -v "$T/conf:/etc/headscale:ro" headscale/headscale:stable serve >/dev/null
for _ in $(seq 40); do hs users create me >/dev/null 2>&1 && break; sleep 0.5; done
hs users create other >/dev/null

login() { # machine, user
    cx "$1" tailscale login --no-open >"$T/$1/login" 2>&1 &
    local p=$! page=""
    for _ in $(seq 60); do page="$(grep -o 'http://127[^ ]*' "$T/$1/login" || true)"; [[ -n "$page" ]] && break; sleep 0.5; done
    [[ -n "$page" ]] || { bad "$1 gets a page: $(tail -1 "$T/$1/login")"; return; }
    hs auth register --auth-id "${page##*/}" --user "$2" >/dev/null 2>&1 || bad "headscale takes $1"
    if wait $p && grep -q "Signed in as .*This machine is $1\." "$T/$1/login"; then ok "$1 signs in by its page"; else bad "$1 signs in: $(tail -1 "$T/$1/login")"; fi
}

says "signed out, it says what to do" "cx tailscale login" cx alpha tailscale
login alpha me; login beta me; login gamma other
says "the built-in one is in use" "built in, signed in" cx alpha tailscale
until_says "beta is listed, and closed" "ts://beta  $([[ "$(uname)" == Darwin ]] && echo macOS || echo linux)  online; there, run" cx alpha tailscale
says "closed, it takes nobody" "isn't open to Tailscale" cx alpha -S ts://beta ls
check "beta opens" cx beta tailscale on
until_says "and is ready" "ready" cx alpha tailscale
P="$(cx alpha -S ts://beta new)"
says "a command runs there" "0	42" cx alpha do -e "print(cx.host('ts://beta').exec('echo \$((40+2)) | tee $T/beta/ran'))"
if [[ "$(cat "$T/beta/ran" 2>/dev/null)" == 42 ]]; then ok "on beta and not here"; else bad "ran somewhere else"; fi
head -c 8000000 /dev/urandom > "$T/alpha/f"
check "a file goes there" cx alpha cp f "ts://beta:$T/beta/there/"
check "and comes back" cx alpha cp "ts://beta:$T/beta/there/f" back
if cmp -s "$T/alpha/f" "$T/beta/there/f" && cmp -s "$T/alpha/f" "$T/alpha/back"; then ok "8 MB, the same both ways"; else bad "the files differ"; fi
says "another person is refused" "beta doesn't let" cx gamma -S ts://beta ls
check "until let in" cx beta tailscale on --allow '*'
check "then comes in" cx gamma -S ts://beta ls
check "and is out again" cx beta tailscale on
says "refused again" "beta doesn't let" cx gamma -S ts://beta ls

K="$(pgrep -f -- "--socket $T/beta/x/tailnet/s" || true)"
kill -9 "$K"
until_says "killed, beta's node comes back" "$P" cx alpha -S ts://beta ls
says "signed in still" "built in, signed in" cx beta tailscale

check "alpha signs out" cx alpha tailscale logout
says "and reaches nothing" "not signed in to Tailscale" cx alpha -S ts://beta ls
if [[ ! -e "$T/alpha/x/tailnet" ]] && ! pgrep -f -- "--socket $T/alpha/x/tailnet/s" >/dev/null; then ok "nothing of it is left"; else bad "something is left"; fi
if grep -hE 'http://127[^ ]*/(register|auth|login)|nodekey|privkey' "$T"/*/x/cxd.log >/dev/null; then bad "a page or key is in the log"; else ok "no page or key in the log"; fi
exit $FAILED
