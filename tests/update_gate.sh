#!/usr/bin/env bash
# Update guard: simulate a pending self update; no Git writes, services or real backup.
set -Eeuo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
source "$root/lib/update.sh"
BIP_HOME="$tmp"; SRC_DIR="$tmp/src"; BIP_VERSION=test; CONF_BIN_DIR="$tmp/bin"
mkdir -p "$SRC_DIR/bip-home/.git"
say() { :; }; step() { :; }; ok() { :; }; bad() { :; }; warn() { :; }
die() { echo "$*" >&2; exit 1; }
has_app() { return 1; }; has_circle() { return 1; }
src_update_check() { echo 'new 123..456'; }
cmd_backup() { touch "$tmp/attempted"; return 1; }
git() { touch "$tmp/changed"; return 99; }
docker() { touch "$tmp/changed"; return 99; }
# Dry-run remains read-only with no archive, even when a new source revision exists.
(cmd_update --dry-run)
[ ! -e "$tmp/attempted" ] && [ ! -e "$tmp/changed" ]
echo "ok   dry-run starts neither archive nor update"
for flags in --yes --auto; do
  if (cmd_update "$flags") >"$tmp/log" 2>&1; then echo "FAIL update continued"; exit 1; fi
  [ -f "$tmp/attempted" ] && [ ! -f "$tmp/changed" ]
  [ "$(cat "$tmp/.last-update-status")" = "blocked: archive" ]
  grep -q 'archive failed' "$tmp/log"
  echo "ok   $flags refuses even self update after failed archive"
done
