#!/usr/bin/env bash
# No real system commands or Docker services: test policy and code without touching host.
set -Eeuo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export BIP_HOME="$tmp/home" NO_COLOR=1 BIP_ALLOW_USER=1
mkdir -p "$BIP_HOME"
. "$here/lib/common.sh"
. "$here/lib/web.sh"
. "$here/lib/phone-prepare.sh"
conf_load
touch "$tmp/already"
if (phone_prepare_guard "$tmp/already") >/dev/null 2>&1; then echo 'existing file accepted'; exit 1; fi
ln -s "$tmp/missing" "$tmp/link"
if (phone_prepare_guard "$tmp/link") >/dev/null 2>&1; then echo 'existing dangling link accepted'; exit 1; fi
# Test actual web_up migration logic but replace all service operations with no-ops.
web_prepare_dirs() { mkdir -p "$(web_dir)/data"; }
web_runner_up() { :; }
web_local_engine_safe() { :; }
web_container_up() { :; }
web_store_token() { local ttl="$1" token; token="$(cat)"; printf '%s %s' "$ttl" "${#token}" >"$tmp/token-facts"; }
show_qr() { :; }
export BIP_PHONE_IDENTITY=biphome-ssh:v1:192.168.1.10:22:SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
if (cmd_web --first-run --local-only --phone-setup) >/dev/null 2>&1; then echo 'unprepared setup accepted'; exit 1; fi
touch "$BIP_HOME/.phone-prepared"
out="$(cmd_web --first-run --local-only --phone-setup)"
[[ "$out" =~ biphome-web:v1:192\.168\.1\.10:22:SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA:[0-9a-f]{48} ]]
[ "$(cat "$tmp/token-facts")" = '600 48' ]
[ "$(web_bind)" = 127.0.0.1 ]
# A failed initial installation might already have config + compose; it must not be marked complete.
CONF_APPS=bipplay
touch "$BIP_HOME/docker-compose.yml" "$CONF_FILE"
web_up
[ ! -e "$BIP_HOME/.setup-done" ]
out="$(cmd_web --first-run --local-only --phone-setup)"
[[ "$out" == *biphome-web:v1:* ]]
touch "$BIP_HOME/.setup-done"
if (cmd_web --first-run --local-only --phone-setup) >/dev/null 2>&1; then echo 'completed setup accepted'; exit 1; fi
echo 'Fresh setup collision guard, private QR, TTL, local-only bind, incomplete recovery and completed rejection PASS.'
