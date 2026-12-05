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
cmd_backup() {
  local to="$CONF_BACKUP_DIR" quiet=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --to) to="$2"; shift 2 ;;
      --quiet|-q) quiet=1; shift ;;
      --list|-l) backup_list; return 0 ;;
      *) die "Usage: bip backup [--to FOLDER] [--quiet] | bip backup --list" ;;
    esac
  done
  mkdir -p "$to" || die "Can't write to $to"
  chmod 700 "$to" 2>/dev/null || true
  local stamp work out fails=0
  stamp="$(date +%Y%m%d-%H%M%S)"
  work="$(mktemp -d "$to/.bip-backup-$stamp.XXXXXX")"
  out="$to/bip-home-$stamp.tar.gz"
  [ "$quiet" = 1 ] || step "Backup to $out"

  mkdir -p "$work/settings"
  cp -a "$CONF_FILE" "$work/settings/" 2>/dev/null || true
  [ -d "$BIP_HOME/secrets" ] && cp -a "$BIP_HOME/secrets" "$work/settings/"
  [ -d "$BIP_HOME/certs" ] && cp -a "$BIP_HOME/certs" "$work/settings/"
  [ -d "$RUN_DIR" ] && cp -a "$RUN_DIR" "$work/settings/"
  [ -f "$BIP_HOME/immich/.env" ] && cp -a "$BIP_HOME/immich/.env" "$work/settings/immich.env"

  if has_app bipplay && container_running "$(cname bipplay)"; then
    if docker exec "$(cname bipplay)" tar czf - -C /data \
        --exclude=./prefetch --exclude=./models --exclude=./updates --exclude='./.pair-*' . >"$work/bipplay-data.tar.gz"; then
      [ "$quiet" = 1 ] || ok "BipPlay data"
    else bad "BipPlay data: failed"; fails=$((fails + 1)); fi
  fi

  if has_app bippic; then
    if container_running immich_postgres; then
      if docker exec immich_postgres pg_dumpall --clean --if-exists --username=postgres | gzip >"$work/immich-db.sql.gz" \
         && [ "$(gzip -dc "$work/immich-db.sql.gz" | head -c 100 | wc -c)" -gt 0 ]; then
        [ "$quiet" = 1 ] || ok "Immich database"
      else bad "Immich database: failed"; fails=$((fails + 1)); fi
    fi
    if container_running "$(cname bippic)"; then
      if docker exec "$(cname bippic)" python -c 'import sqlite3
s=sqlite3.connect("/data/bippic.db"); d=sqlite3.connect("/tmp/bippic-backup.db"); s.backup(d); d.close(); s.close()' \
         && docker exec "$(cname bippic)" cat /tmp/bippic-backup.db >"$work/bippic.db" \
         && docker exec "$(cname bippic)" rm -f /tmp/bippic-backup.db; then
        [ "$quiet" = 1 ] || ok "BipPic database"
      else bad "BipPic database: failed"; fails=$((fails + 1)); fi
    fi
    [ -d "$CONF_DATA_DIR/bippic" ] && tar czf "$work/bippic-files.tar.gz" -C "$CONF_DATA_DIR/bippic" \
      --exclude=./bippic.db --exclude='./bippic.db-*' --exclude=./maptiles --exclude=./app . 2>/dev/null || true
    [ -d "$CONF_DATA_DIR/pocket-id" ] && tar czf "$work/pocket-id.tar.gz" -C "$CONF_DATA_DIR/pocket-id" . 2>/dev/null || true
  fi

  tar czf "$out.tmp" -C "$work" . && mv "$out.tmp" "$out"
  rm -rf "$work"
  chmod 600 "$out"

  # Keep the newest N backups.
  local n=0 f
  while IFS= read -r f; do
    n=$((n + 1)); [ "$n" -gt "$CONF_BACKUP_KEEP" ] && rm -f "$f"
  done < <(find "$to" -maxdepth 1 -name "bip-home-*.tar.gz" -printf '%T@ %p\n' | sort -rn | cut -d" " -f2-)
  date +%s >"$BIP_HOME/.last-backup"
  [ "$fails" = 0 ] && echo ok >"$BIP_HOME/.last-backup-status" || echo "failed parts: $fails" >"$BIP_HOME/.last-backup-status"
  [ "$quiet" = 1 ] || ok "Saved $(du -h "$out" | cut -f1) ($out). Keep a copy on another disk too."
  [ "$fails" = 0 ]
}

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
