#!/usr/bin/env bash
# Fault injection against the real backup command. All data and fake Docker output are temporary.
set -Eeuo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
source "$root/lib/backup.sh"
ok() { printf '[ok] %s\n' "$*"; }
warn() { printf '[!] %s\n' "$*" >&2; }
bad() { printf '[x] %s\n' "$*" >&2; }
step() { :; }
say() { :; }
die() { bad "$*"; exit 1; }
has_app() { [[ " $CONF_APPS " == *" $1 "* ]]; }
has_access() { [ "$1" = lan ]; }
need_pocketid() { has_app bippic && [ "$NEED_POCKET" = 1 ]; }
cname() { printf 'bip-%s' "$1"; }
container_running() { [ "$FAIL" != "stopped:$1" ]; }

docker() {
  [ "$1" = exec ] || return 99
  local service="$2" action="$3"; shift 3
  case "$service:$action" in
    bip-bipplay:tar)
      case "$FAIL" in
        play-tar) printf 'partial'; return 1 ;;
        play-corrupt) printf 'not a tar'; return 0 ;;
      esac
      command tar czf - -C "$BIP_HOME/live/play" .
      ;;
    immich_postgres:pg_dumpall)
      [ "$FAIL" != empty-sql ] || return 0
      printf 'CREATE TABLE fixture (id int);\n'
      [ "$FAIL" != dump-failed ] ;;
    bip-bippic:python)
      [[ "$*" == *"mode=ro"* && "$*" == *"PRAGMA quick_check"* ]] || return 99
      [ "$FAIL" != sqlite-failed ] ;;
    bip-bippic:cat)
      [ "$FAIL" != sqlite-empty ] && cat "$BIP_HOME/live/pic.db" || [ "$FAIL" = sqlite-empty ] ;;
    bip-bippic:rm) return 0 ;;
    *) echo "Unexpected Docker command: $service:$action" >&2; return 99 ;;
  esac
}
cp() {
  if [ "$FAIL" = settings-copy ] && [[ "$*" == *"bip.conf"* ]]; then return 1; fi
  command cp "$@"
}
tar() {
  if [ "$1" = czf ]; then
    case "$2:$FAIL" in
      *bippic-files.tar.gz:pic-tar|*pocket-id.tar.gz:pocket-tar|*.bip-archive-*:final-tar) return 1 ;;
      *.bip-archive-*:final-corrupt) printf 'not an archive' >"$2"; return 0 ;;
    esac
  fi
  command tar "$@"
}
mv() {
  if [ "$FAIL" = publish ] && [[ "$*" == *".bip-archive-"* ]]; then return 1; fi
  command mv "$@"
}

fixture() {
  local name="$1"
  BIP_HOME="$tmp/$name"
  CONF_FILE="$BIP_HOME/bip.conf"
  RUN_DIR="$BIP_HOME/run"
  CONF_DATA_DIR="$BIP_HOME/data"
  CONF_BACKUP_DIR="$BIP_HOME/archives"
  CONF_BACKUP_KEEP=1
  CONF_APPS="bippic bipplay"
  NEED_POCKET=1
  FAIL=""
  mkdir -p "$BIP_HOME"/{secrets,certs,immich,run,live/play,archives,data/bippic,data/pocket-id}
  printf 'fixture\n' >"$CONF_FILE"
  printf 'fixture\n' >"$BIP_HOME/secrets/secrets.env"
  printf 'fixture\n' >"$BIP_HOME/certs/lan.crt"
  printf 'fixture\n' >"$BIP_HOME/certs/lan.key"
  printf 'fixture\n' >"$BIP_HOME/immich/.env"
  printf 'fixture\n' >"$RUN_DIR/generated.env"
  printf 'fixture\n' >"$BIP_HOME/live/play/library"
  printf 'sqlite fixture\n' >"$BIP_HOME/live/pic.db"
  printf 'fixture\n' >"$CONF_DATA_DIR/bippic/asset"
  printf 'fixture\n' >"$CONF_DATA_DIR/pocket-id/db"
  command tar czf "$CONF_BACKUP_DIR/bip-home-old.tar.gz" -C "$BIP_HOME/live/play" .
  touch -d '2 days ago' "$CONF_BACKUP_DIR/bip-home-old.tar.gz"
  printf 'ok\n' >"$BIP_HOME/.last-backup-status"
  date +%s >"$BIP_HOME/.last-backup"
}
no_temps() {
  [ -z "$(find "$CONF_BACKUP_DIR" -maxdepth 1 -name '.bip-*' -print)" ]
}
failed_case() {
  if cmd_backup --quiet >"$BIP_HOME/test.log" 2>&1; then
    cat "$BIP_HOME/test.log"; echo "FAIL: accepted $1"; exit 1
  fi
  grep -Eq '^failed parts: [1-9][0-9]*$' "$BIP_HOME/.last-backup-status"
  [ "$(find "$CONF_BACKUP_DIR" -maxdepth 1 -name 'bip-home-*.tar.gz' | wc -l)" -eq 1 ]
  gzip -t "$CONF_BACKUP_DIR/bip-home-old.tar.gz"
  [ "$(sha256sum "$CONF_BACKUP_DIR/bip-home-old.tar.gz" | cut -d' ' -f1)" = "$old_hash" ]
  no_temps
  echo "ok   $1: failure recorded; earlier archive retained"
}
for failure in stopped:bip-bipplay stopped:immich_postgres stopped:bip-bippic play-tar play-corrupt dump-failed empty-sql sqlite-failed sqlite-empty settings-copy pic-tar pocket-tar final-tar final-corrupt publish missing-settings missing-secrets missing-secret-file missing-lan-key missing-generated missing-immich missing-pic-files missing-pocket invalid-retention; do
  fixture "${failure//:/-}"
  old_hash="$(sha256sum "$CONF_BACKUP_DIR/bip-home-old.tar.gz" | cut -d' ' -f1)"
  FAIL="$failure"
  case "$failure" in
    missing-settings) rm "$CONF_FILE" ;;
    missing-secrets) rm -r "$BIP_HOME/secrets" ;;
    missing-secret-file) rm "$BIP_HOME/secrets/secrets.env" ;;
    missing-lan-key) rm "$BIP_HOME/certs/lan.key" ;;
    missing-generated) rm -r "$RUN_DIR" ;;
    missing-immich) rm "$BIP_HOME/immich/.env" ;;
    missing-pic-files) rm -r "$CONF_DATA_DIR/bippic" ;;
    missing-pocket) rm -r "$CONF_DATA_DIR/pocket-id" ;;
    invalid-retention) CONF_BACKUP_KEEP=0 ;;
  esac
  failed_case "$failure"
done
fixture success
cmd_backup --quiet
[ "$(cat "$BIP_HOME/.last-backup-status")" = ok ]
[ ! -e "$CONF_BACKUP_DIR/bip-home-old.tar.gz" ]
archive="$(find "$CONF_BACKUP_DIR" -maxdepth 1 -name 'bip-home-*.tar.gz')"
[ "$(stat -c '%a' "$archive")" = 600 ]
gzip -t "$archive"
for file in settings/bip.conf settings/secrets/secrets.env settings/run/generated.env settings/immich.env bipplay-data.tar.gz immich-db.sql.gz bippic.db bippic-files.tar.gz pocket-id.tar.gz; do
  tar tzf "$archive" | grep -Fx "./$file" >/dev/null
done
no_temps
echo "ok   complete archive published privately and retention ran"
fixture play-only
CONF_APPS=bipplay
rm -r "$CONF_DATA_DIR/bippic" "$CONF_DATA_DIR/pocket-id" "$BIP_HOME/immich"
cmd_backup --quiet
[ "$(cat "$BIP_HOME/.last-backup-status")" = ok ]
echo "ok   BipPlay-only setup does not require BipPic data"
fixture lan-only
NEED_POCKET=0
rm -r "$CONF_DATA_DIR/pocket-id"
cmd_backup --quiet
[ "$(cat "$BIP_HOME/.last-backup-status")" = ok ]
echo "ok   LAN-only setup does not require unconfigured Pocket ID"
fixture lock
exec {held}>"$BIP_HOME/.archive.lock"
flock -n "$held"
! cmd_backup --quiet >"$BIP_HOME/test.log" 2>&1
[ "$(cat "$BIP_HOME/.last-backup-status")" = ok ]
flock -u "$held"
echo "ok   concurrent attempt refused without rewriting other attempt's markers"
fixture collision
CONF_BACKUP_KEEP=2
FAIL=collision
date() { if [ "${1:-}" = "+%Y%m%d-%H%M%S" ] && [ "$FAIL" = collision ]; then printf '20261220-120000\n'; else command date "$@"; fi; }
mv "$CONF_BACKUP_DIR/bip-home-old.tar.gz" "$CONF_BACKUP_DIR/bip-home-20261220-120000.tar.gz"
prior="$CONF_BACKUP_DIR/bip-home-20261220-120000.tar.gz"
before="$(sha256sum "$prior")"
cmd_backup --quiet
[ "$(sha256sum "$prior")" = "$before" ]
[ "$(find "$CONF_BACKUP_DIR" -name 'bip-home-*.tar.gz' | wc -l)" -eq 2 ]
echo "ok   same-second archive collision never overwrites a prior archive"
