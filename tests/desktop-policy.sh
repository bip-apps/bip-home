#!/usr/bin/env bash
# Pure dependency policy and actual web setup protocol; fake all service operations.
set -Eeuo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export BIP_HOME="$tmp/home" NO_COLOR=1 BIP_ALLOW_USER=1
mkdir -p "$BIP_HOME"
. "$here/desktop/dependencies.sh"
apt-cache() {
  case "$2" in docker-compose-v2) echo "  Candidate: 2.40.3+ubuntu1";; *) echo '  Candidate: 1.29.2';; esac
}
[ "$(desktop_compose_candidate)" = docker-compose-v2 ]
apt-cache() { case "$2" in docker-compose-v2) echo '  Candidate: (none)';; *) echo '  Candidate: 1:2.26.1-1';; esac; }
[ "$(desktop_compose_candidate)" = docker-compose ]
apt-cache() { echo '  Candidate: 1.29.2'; }
if desktop_compose_candidate; then echo 'Old Compose accepted'; exit 1; fi
desktop_simulation_safe $'Inst docker.io (29.1)\nConf docker.io (29.1)'
for line in 'Remv docker-ce [1.0]' 'Purg containerd [1.2]' 'Inst openssl [1.0] (2.0)'; do
  if desktop_simulation_safe "$line"; then echo 'Unsafe package plan accepted'; exit 1; fi
done
. "$here/lib/common.sh"
. "$here/lib/web.sh"
conf_load
web_prepare_dirs() { mkdir -p "$(web_dir)/data"; }
web_runner_up() { :; }
web_local_engine_safe() { :; }
web_container_up() { :; }
web_store_token() { local token; token="$(cat)"; printf '%s %s' "$1" "${#token}" >"$tmp/ttl"; }
if (cmd_web --first-run --local-only --desktop-setup) >/dev/null 2>&1; then echo 'Unprepared desktop accepted'; exit 1; fi
touch "$BIP_HOME/.phone-prepared"
out="$(cmd_web --first-run --local-only --desktop-setup)"
[[ "$out" =~ BIP_DESKTOP_URL=http://127\.0\.0\.1:8090/setup\?token=[0-9a-f]{48} ]]
[ "$(cat "$tmp/ttl")" = '600 48' ]
[ "$(web_bind)" = 127.0.0.1 ]
touch "$BIP_HOME/.setup-done"
if (cmd_web --first-run --local-only --desktop-setup) >/dev/null 2>&1; then echo 'Completed install accepted again'; exit 1; fi
echo "Desktop dependency simulation, local-only token, fresh/resume guards PASS"
