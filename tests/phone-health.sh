#!/usr/bin/env bash
# Mock the apply function's dependencies; verify a failed service does not fall through.
set -Eeuo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
# The real function is sourced without executing bin/bip's command dispatch.
. <(sed -n '/^apply_all() {/,/^}/p' "$here/bin/bip")
step() { :; }
die() { exit 37; }
ensure_network() { :; }
fetch_sources() { :; }
render_all() { :; }
dc() { :; }
bippic_apply() { :; }
tailscale_sync() { :; }
buddy_store_sync() { :; }
backup_install_cron() { :; }
conf_save() { :; }
has_app() { [ "$1" = "$APP" ]; }
bipplay_wait() { [ "$HEALTH" = pass ]; }
bippic_wait() { [ "$HEALTH" = pass ]; }
for APP in bipplay bippic; do
  HEALTH=fail
  (apply_all) && { echo "Unhealthy $APP reported success"; exit 1; } || rc=$?
  [ "$rc" = 37 ]
  HEALTH=pass
  (apply_all)
done
echo 'BipPlay and BipPic failed health gates stop apply; healthy services continue PASS.'
