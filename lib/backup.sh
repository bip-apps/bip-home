# shellcheck shell=bash
# bip-home: nightly backups of settings and databases (not the photos themselves: see README).
#
# One file per night: <backup folder>/bip-home-YYYYmmdd-HHMMSS.tar.gz containing
#   settings/       bip.conf, secrets/, certs/, generated files (keep this file private!)
#   bipplay/        BipPlay data (profiles, history, family) without the re-downloadable caches
#   immich-db.sql.gz  Immich database (pg_dumpall, as Immich's docs advise)
#   bippic/         BipPic database (consistent SQLite copy) and files
#   pocket-id/      Pocket ID data (accounts, passkeys)

# The photos themselves: copy the photos folder to another disk, and/or back up at a friend's
# (bip buddy, lib/buddy.sh): an encrypted copy of the photos and of the newest file below.
# Write the attempt markers via a rename in their own directory. A running/interrupted
# attempt must not look like an earlier successful result.
backup_marker() { # marker basename, value
  local file="$BIP_HOME/$1" tmp
  tmp="$(mktemp "$file.XXXXXX")" || return 1
  if printf '%s\n' "$2" >"$tmp" && mv -f -- "$tmp" "$file"; then return 0; fi
  rm -f -- "$tmp"
  return 1
}

# A readable gzip/tar is evidence that a file was collected, not a restore test.
backup_check_tar() { [ -s "$1" ] && gzip -t "$1" && tar tzf "$1" >/dev/null; }

# Subshell: lock and cleanup cannot outlive this command, including when called by update.
cmd_backup() (
  local to="$CONF_BACKUP_DIR" quiet=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --to) [ $# -ge 2 ] || die "Usage: bip backup --to FOLDER"; to="$2"; shift 2 ;;
      --quiet|-q) quiet=1; shift ;;
      --list|-l) backup_list; return 0 ;;
      *) die "Usage: bip backup [--to FOLDER] [--quiet] | bip backup --list" ;;
    esac
  done
  umask 077
  local lock_fd
  exec {lock_fd}>"$BIP_HOME/.archive.lock" || { bad "Cannot open the archive lock."; return 1; }
  flock -n "$lock_fd" || { bad "An archive is already running, or the archive lock is unavailable. Try again later."; return 1; }

  local stamp work="" staged="" out dump_size fails=0 recorded=0 rc=0
  backup_marker .last-backup-status running || { bad "Cannot record archive status."; return 1; }
  # Cleanup only this attempt's private temporary files; never delete a previous archive.
  trap 'rc=$?; [ -z "$staged" ] || rm -f -- "$staged"; [ -z "$work" ] || rm -rf -- "$work";
    if [ "$rc" != 0 ] && [ "$recorded" = 0 ]; then
      [ "$fails" -gt 0 ] || fails=1
      backup_marker .last-backup-status "failed parts: $fails" || bad "Cannot record the failed archive attempt."
    fi' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  backup_marker .last-backup "$(date +%s)" || { bad "Cannot record archive attempt time."; return 1; }
  backup_fail() { bad "$1"; fails=$((fails + 1)); }

  [[ "$CONF_BACKUP_KEEP" =~ ^[1-9][0-9]{0,5}$ ]] || { backup_fail "Invalid archive retention count."; return 1; }
  mkdir -p -- "$to" && chmod 700 -- "$to" || { backup_fail "Cannot prepare a private backup folder."; return 1; }
  stamp="$(date +%Y%m%d-%H%M%S)"
  work="$(mktemp -d "$to/.bip-backup-$stamp.XXXXXX")" || { backup_fail "Cannot create archive workspace."; return 1; }
  out="$to/bip-home-$stamp.tar.gz"
  # Multiple successful attempts can occur in the same second (e.g. an update's self restart).
  [ ! -e "$out" ] || out="$to/bip-home-$stamp-${work##*.}.tar.gz"
  [ "$quiet" = 1 ] || step "Backup to $out"

  mkdir -p "$work/settings" || { backup_fail "Cannot prepare settings archive."; return 1; }
  [ -s "$CONF_FILE" ] && cp -a -- "$CONF_FILE" "$work/settings/" || backup_fail "Settings file: missing or could not be copied."
  [ -s "$BIP_HOME/secrets/secrets.env" ] && cp -a -- "$BIP_HOME/secrets" "$work/settings/" || backup_fail "Secrets folder: missing or could not be copied."
  [ -d "$RUN_DIR" ] && cp -a -- "$RUN_DIR" "$work/settings/" || backup_fail "Generated settings: missing or could not be copied."
  # LAN clients pin this identity; an archive without the configured certificate/key is incomplete.
  if has_access lan && { [ ! -s "$BIP_HOME/certs/lan.crt" ] || [ ! -s "$BIP_HOME/certs/lan.key" ]; }; then
    backup_fail "LAN certificate or key is missing."
  fi
  if [ -d "$BIP_HOME/certs" ]; then
    cp -a -- "$BIP_HOME/certs" "$work/settings/" || backup_fail "Certificates: could not be copied."
  fi

  if has_app bipplay; then
    if ! container_running "$(cname bipplay)"; then
      backup_fail "BipPlay data: configured service is not running."
    elif docker exec "$(cname bipplay)" tar czf - -C /data \
        --exclude=./prefetch --exclude=./models --exclude=./updates --exclude='./.pair-*' . >"$work/bipplay-data.tar.gz" \
        && backup_check_tar "$work/bipplay-data.tar.gz"; then
      [ "$quiet" = 1 ] || ok "BipPlay data"
    else backup_fail "BipPlay data: failed or unreadable archive."; fi
  fi

  if has_app bippic; then
    [ -s "$BIP_HOME/immich/.env" ] && cp -a -- "$BIP_HOME/immich/.env" "$work/settings/immich.env" \
      || backup_fail "Immich settings: missing or could not be copied."
    if ! container_running immich_postgres; then
      backup_fail "Immich database: configured service is not running."
    elif (set -o pipefail; docker exec immich_postgres pg_dumpall --clean --if-exists --username=postgres | gzip >"$work/immich-db.sql.gz") \
        && gzip -t "$work/immich-db.sql.gz" \
        && dump_size="$(set -o pipefail; gzip -dc "$work/immich-db.sql.gz" | wc -c)" \
        && [ "$dump_size" -gt 0 ]; then
      [ "$quiet" = 1 ] || ok "Immich database"
    else backup_fail "Immich database: failed or empty dump."; fi
    if ! container_running "$(cname bippic)"; then
      backup_fail "BipPic database: configured service is not running."
    else
      # Read-only source: opening a missing SQLite database must not create an empty one.
      if docker exec "$(cname bippic)" python -c 'import sqlite3
s=sqlite3.connect("file:/data/bippic.db?mode=ro", uri=True)
d=sqlite3.connect("/tmp/bippic-backup.db")
s.backup(d)
assert d.execute("PRAGMA quick_check").fetchall() == [("ok",)]
d.close(); s.close()' \
          && docker exec "$(cname bippic)" cat /tmp/bippic-backup.db >"$work/bippic.db" \
          && [ -s "$work/bippic.db" ]; then
        [ "$quiet" = 1 ] || ok "BipPic database"
      else backup_fail "BipPic database: failed or unreadable copy."; fi
      docker exec "$(cname bippic)" rm -f /tmp/bippic-backup.db || warn "Could not clean up the temporary database copy."
    fi
    if [ -d "$CONF_DATA_DIR/bippic" ] && tar czf "$work/bippic-files.tar.gz" -C "$CONF_DATA_DIR/bippic" \
        --exclude=./bippic.db --exclude='./bippic.db-*' --exclude=./maptiles --exclude=./app . \
        && backup_check_tar "$work/bippic-files.tar.gz"; then
      [ "$quiet" = 1 ] || ok "BipPic files"
    else backup_fail "BipPic files: missing or failed archive."; fi
    # Preserve Pocket ID data if present even if that access mode is currently disabled.
    if need_pocketid || [ -d "$CONF_DATA_DIR/pocket-id" ]; then
      if [ -d "$CONF_DATA_DIR/pocket-id" ] && tar czf "$work/pocket-id.tar.gz" -C "$CONF_DATA_DIR/pocket-id" . \
          && backup_check_tar "$work/pocket-id.tar.gz"; then
        [ "$quiet" = 1 ] || ok "Pocket ID files"
      else backup_fail "Pocket ID files: missing or failed archive."; fi
    fi
  fi

  # Never publish a partial archive or prune earlier recovery points after a failed collection.
  if [ "$fails" != 0 ]; then
    bad "Archive incomplete ($fails failed parts). Earlier archives kept."
    return 1
  fi
  staged="$(mktemp "$to/.bip-archive-$stamp.XXXXXX")" || { backup_fail "Cannot create archive file."; return 1; }
  if ! tar czf "$staged" -C "$work" . || ! backup_check_tar "$staged" || ! chmod 600 "$staged"; then
    backup_fail "Final archive could not be written, read or made private."
    return 1
  fi
  # Same filesystem rename; refuse to overwrite a previously published archive.
  if ! mv -n -- "$staged" "$out" || [ -e "$staged" ] || [ ! -s "$out" ]; then
    backup_fail "Could not publish the new archive. Earlier archives kept."
    return 1
  fi
  staged=""
  backup_marker .last-backup-status ok || { backup_fail "Archive published, but its result could not be recorded."; return 1; }
  recorded=1

  # Only after a complete archive is published. If listing fails, retain all archives.
  local n=0 item f
  if (set -o pipefail; find "$to" -maxdepth 1 -type f -name "bip-home-*.tar.gz" -printf '%T@ %p\0' | sort -z -rn >"$work/retention"); then
    while IFS= read -r -d '' item; do
      f="${item#* }"; n=$((n + 1))
      # The new archive is never pruned in case of an unexpected file timestamp.
      if [ "$n" -gt "$CONF_BACKUP_KEEP" ] && [ "$f" != "$out" ]; then
        rm -f -- "$f" || warn "Could not remove an old archive; the new archive is saved."
      fi
    done <"$work/retention"
  else warn "Could not list retention candidates. Earlier archives kept."; fi
  [ "$quiet" = 1 ] || ok "Archive saved ($out). Not a restore test; keep a separate photo copy."
  return 0
)

# bip backup --list : the saved backups, newest first.
backup_list() {
  local t s n
  say "Backups in $CONF_BACKUP_DIR:"
  [ -d "$CONF_BACKUP_DIR" ] || { say "  (none yet)"; return 0; }
  while read -r t s n; do
    [ -n "$n" ] || continue
    say "  $n  $(( (s + 1048575) / 1048576 )) MB  $(date -d "@${t%.*}" '+%Y-%m-%d %H:%M' 2>/dev/null)"
    emit backup "${t%.*} $s $n"
  done < <(find "$CONF_BACKUP_DIR" -maxdepth 1 -name 'bip-home-*.tar.gz' -printf '%T@ %s %f\n' 2>/dev/null | sort -rn)
  return 0
}

backup_install_cron() {
  [ "${CONF_NO_CRON:-0}" = 1 ] && { warn "Test mode: nightly backup not scheduled."; return 0; }
  [ -d /etc/cron.d ] || { warn "No cron on this system: run 'bip backup' yourself, or schedule it."; return 0; }
  cat >/etc/cron.d/bip-home <<EOF
# bip-home nightly backup (settings + databases). Change the time here; folder: bip config backup-dir
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
BIP_HOME=$BIP_HOME
30 3 * * * root $CONF_BIN_DIR/bip backup --quiet >>/var/log/bip-home-backup.log 2>&1; $CONF_BIN_DIR/bip buddy nightly >>/var/log/bip-home-buddy.log 2>&1
# Back up at a friend's (docs/buddy.md): friends' stores kept running, unused invites and clean-up windows closed.
17 * * * * root $CONF_BIN_DIR/bip buddy store-sync --quiet >>/var/log/bip-home-buddy.log 2>&1
EOF
  # Automatic safe updates (on unless "bip config auto-updates off"): Sundays at 4:00, after the backup.
  # Same steps as "bip update": a backup first, each app checked, and the previous version back if it fails.
  if [ "${CONF_AUTO_UPDATE:-weekly}" = weekly ]; then
    cat >>/etc/cron.d/bip-home <<EOF
# Automatic safe updates (bip config auto-updates off|on). Log: /var/log/bip-home-update.log
0 4 * * 0 root $CONF_BIN_DIR/bip update --yes --auto >>/var/log/bip-home-update.log 2>&1
EOF
  fi
  chmod 644 /etc/cron.d/bip-home
}
