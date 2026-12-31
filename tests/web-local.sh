#!/usr/bin/env bash
# No Docker, no real services: verify persistent local-only policy and printed link.
set -Eeuo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export NO_COLOR=1 BIP_HOME="$tmp" BIP_ALLOW_USER=1
. "$here/lib/common.sh"
. "$here/lib/web.sh"
conf_load
CONF_WEB_BIND=192.168.20.7
web_up() { :; }
[ "$(web_bind)" = 192.168.20.7 ]
cmd_web --local-only --no-link
[ -f "$(web_dir)/.local-only" ]
[ "$(web_bind)" = 127.0.0.1 ]
[ "$(web_hosts 127.0.0.1 8090)" = '127.0.0.1:8090,localhost:8090' ]
conf_load
[ "$(web_bind)" = 127.0.0.1 ]
out="$(web_print_link example first)"
[[ "$out" == *'http://127.0.0.1:8090/setup?token=example'* ]]
[[ "$out" == *'ssh -N -L 127.0.0.1:8090:127.0.0.1:8090 USER@SERVER'* ]]
[[ "$out" != *'192.168.20.7'* ]]
if (cmd_web --local-only --trusted-lan --no-link) >/dev/null 2>&1; then echo 'Conflicting flags accepted'; exit 1; fi
[ "$(web_bind)" = 127.0.0.1 ]
cmd_web --trusted-lan --no-link
[ "$(web_bind)" = 192.168.20.7 ]
echo 'Local-only web policy checks passed.'
