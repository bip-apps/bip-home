#!/usr/bin/env bash
# Isolate the read-only archive check: no services, Docker, root, or writes to the server.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/lib/doctor.sh"
BIP_HOME="$(mktemp -d)"
trap 'rm -rf "$BIP_HOME"' EXIT
CONF_BACKUP_DIR="$BIP_HOME/archives"
C_B= C_0=
ok() { printf '[ok] %s\n' "$*"; }
bad() { printf '[x] %s\n' "$*"; }
now="$(date +%s)"
check() {
  local time="$1" result="$2" expected="$3"
  printf '%s\n' "$time" > "$BIP_HOME/.last-backup"
  printf '%s\n' "$result" > "$BIP_HOME/.last-backup-status"
  D_PROBLEMS=0
  doctor_archive >/dev/null 2>&1
  [ "$D_PROBLEMS" -eq "$expected" ] || {
    echo "unexpected result: $time / $result; expected $expected, got $D_PROBLEMS"; exit 1;
  }
}
check 0 "" 1
check corrupt ok 1
check "$((now+300))" ok 1
check "$((now-3600))" "failed parts: 2" 1
check "$((now-3600))" "" 1
check "$((now-49*3600))" ok 1
check "$((now-3600))" ok 0
echo "7 doctor archive scenarios passed"
