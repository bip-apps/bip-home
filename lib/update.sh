# shellcheck shell=bash
# bip-home: safe updates. Order: backup -> Immich -> BipPic/Pocket ID -> BipPlay -> proxies.
# Each step is health-checked; if a step fails, that step goes back to what was running before.
#
# Honest limit: Immich upgrades its database on start. Going back to the old Immich image after a
# database upgrade may not work; that's why a full backup (with an Immich database dump) is made
# first. Immich stays on its major version (IMMICH_VERSION=v3): big upgrades are never automatic.

src_update_check() { # repo-dir -> prints "same" or "new <old>..<new>"
  local d="$1" old new
  old="$(git -C "$d" rev-parse --short HEAD)"
  git -C "$d" fetch -q --depth 1 origin HEAD 2>/dev/null || { echo "offline"; return; }
  new="$(git -C "$d" rev-parse --short FETCH_HEAD)"
  [ "$old" = "$new" ] && echo same || echo "new $old..$new"
}

immich_version() {
  http GET "$(immich_url)/api/server/version" ""
  printf '%s' "$HTTP_BODY" | json_get '"v%s.%s.%s" % (d["major"], d["minor"], d["patch"])' 2>/dev/null || true
}

cmd_update() {
  local dry=0 auto=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --dry-run|-n) dry=1; shift ;;
      --yes|-y) BIP_YES=1; shift ;;
      --auto) auto=1; BIP_YES=1; shift ;;   # the Sunday run (cron): same steps, result kept for the admin page
      *) die "Usage: bip update [--dry-run]" ;;
    esac
  done
  [ "$auto" = 1 ] && say "== Automatic update, $(date '+%Y-%m-%d %H:%M') =="
  # The admin page shows when the last update ran and how it went ("ok" or the parts that went back).
  update_record() { [ "$dry" = 1 ] && return 0; date +%s >"$BIP_HOME/.last-update"; printf '%s
' "$1" >"$BIP_HOME/.last-update-status"; }

  step "Checking for updates"
  local self="$SRC_DIR/bip-home" s_self="n/a" s_play="n/a" s_pic="n/a" imm_now=""
  [ -d "$self/.git" ] && s_self="$(src_update_check "$self")"
  has_app bipplay && s_play="$(src_update_check "$SRC_DIR/BipPlay")"
  has_app bippic && s_pic="$(src_update_check "$SRC_DIR/BipPic")"
  has_app bippic && imm_now="$(immich_version)"
  say "  bip-home itself: $s_self ($BIP_VERSION)"
  has_app bipplay && say "  BipPlay server:  $s_play"
  has_app bippic && say "  BipPic server:   $s_pic"
  has_app bippic && say "  Immich:          ${imm_now:-unknown} (gets the newest v3.x: checked when pulling)"
  if [ "$dry" = 1 ]; then
    say ""
    say "  Dry run: nothing changed. Plan: backup, update bip-home, Immich (pull), Pocket ID/BipPic, BipPlay,"
    say "  each checked for health and rolled back on failure."
    if has_circle && ! grep -q '^BIPPIC_BIPPLAY_INVITE_TOKEN=.' "$RUN_DIR/bippic.env" 2>/dev/null; then
      say "  New settings: circle invites (one QR code for photos and videos) between BipPic and BipPlay."
    fi
    return 0
  fi

  # A complete archive is a prerequisite even for a self update. A noninteractive
  # update must never override an incomplete attempt. Re-execution after self update
  # runs the same guard again using the new code.
  if ! cmd_backup; then
    update_record "blocked: archive"
    die "Update stopped before further server changes: archive failed. Check Backups and run bip doctor."
  fi

  # 0. bip-home itself first (its fixes may matter for the rest); then re-run with the new code.
  #    Safety net: the new scripts are checked before they are used; broken ones go back to the old ones.
  if [ "${s_self%% *}" = new ] && [ -z "${BIP_UPDATED_SELF:-}" ]; then
    step "Updating bip-home"
    local self_old; self_old="$(git -C "$self" rev-parse HEAD)"
    git -C "$self" reset -q --hard FETCH_HEAD
    if ! self_scripts_ok "$self"; then
      bad "The new bip-home scripts don't pass their check: keeping the current version."
      git -C "$self" reset -q --hard "$self_old"
      update_record "needs attention: bip-home"
      die "The bip-home update was refused; the previous source was restored. No further components updated."
    else
      install_cli_files "$self"
      BIP_UPDATED_SELF=1 exec "$CONF_BIN_DIR/bip" update ${BIP_YES:+--yes} $( [ "$auto" = 1 ] && echo --auto )
    fi
  fi

  local failed="" settings_changed=""

  # 1b. Settings this bip-home version adds (e.g. circle invites when both apps are installed):
  #     rewrite the env files now; step 4 restarts the services whose settings changed.
  #     Secrets made earlier are kept (secrets/secrets.env); only missing ones are created.
  settings_changed="$(update_settings)"
  [ -n "$settings_changed" ] && ok "New settings for:$settings_changed (they restart below)."

  # 2. Immich: pull newer v3.x images; if it doesn't come back, return to the previous version.
  if has_app bippic; then
    step "Immich"
    local before after
    before="$(immich_version)"
    if dc_immich pull -q && dc_immich up -d; then
      if wait_http "$(immich_url)/api/server/ping" 900; then
        after="$(immich_version)"; ok "Immich ${before:-?} -> ${after:-?}"
      else
        bad "Immich didn't come back: returning to ${before}."
        if [ -n "$before" ]; then
          sed -i "s/^IMMICH_VERSION=.*/IMMICH_VERSION=$before/" "$BIP_HOME/immich/.env"
          dc_immich up -d && wait_http "$(immich_url)/api/server/ping" 600 \
            && warn "Immich is pinned to $before. When fixed: set IMMICH_VERSION=v3 in $BIP_HOME/immich/.env" \
            || bad "Immich still doesn't start: restore the database from the backup (README, 'Restore')."
        fi
        failed="$failed immich"
      fi
    else
      bad "Couldn't download Immich's update."; failed="$failed immich"
    fi
  fi

  # 3. Our images (BipPic, BipPlay): keep the running image as :previous, build the new code,
  #    restart, check health, otherwise go back to :previous and the old code.
  local app dir old_rev img
  for app in bippic bipplay; do
    has_app "$app" || continue
    case "$app" in bippic) dir="$SRC_DIR/BipPic" ;; bipplay) dir="$SRC_DIR/BipPlay" ;; esac
    step "$app"
    img="$CONF_PROJECT/$app"
    old_rev="$(git -C "$dir" rev-parse HEAD)"
    docker image inspect "$img:current" >/dev/null 2>&1 && docker tag "$img:current" "$img:previous"
    git -C "$dir" fetch -q --depth 1 origin HEAD && git -C "$dir" reset -q --hard FETCH_HEAD
    if [ "$(git -C "$dir" rev-parse HEAD)" = "$old_rev" ] && [ "${BIP_FORCE_REBUILD:-0}" != 1 ]; then
      ok "already up to date"; continue
    fi
    render_all
    if dc build "$app" && dc up -d "$app" && app_healthy "$app"; then
      ok "$app updated to $(git -C "$dir" rev-parse --short HEAD)"
    else
      bad "$app failed after the update: going back."
      git -C "$dir" reset -q --hard "$old_rev" || true
      docker tag "$img:previous" "$img:current"
      dc up -d --no-build "$app"
      app_healthy "$app" && ok "$app is back on the previous version." || bad "$app still unhealthy: bip doctor"
      failed="$failed $app"
    fi
  done

  # 4. Pinned images (Pocket ID, Caddy, cloudflared) follow bip-home's pins.
  step "Other services"
  dc pull -q --ignore-buildable 2>/dev/null || dc pull -q 2>/dev/null || true
  dc up -d --no-build || failed="$failed others"
  need_pocketid && { wait_http "$(pocket_url)/healthz" 180 || failed="$failed pocket-id"; }
  for app in $settings_changed; do
    case "$failed" in *" $app"*) continue ;; esac
    app_healthy "$app" || failed="$failed $app"
  done
  tailscale_sync
  backup_install_cron   # the schedule this version wants (e.g. automatic updates for older installs)
  web_refresh
  buddy_store_sync --quiet || failed="$failed backup-stores"   # friends' stores follow bip-home's pinned image

  # Only our own leftover builds (labelled by compose), never other images on this computer.
  docker image prune -f --filter "label=com.docker.compose.project=$CONF_PROJECT" >/dev/null 2>&1 || true
  if [ -z "$failed" ]; then
    update_record ok
    ok "Everything is up to date and healthy."
  else
    update_record "needs attention:$failed"
    die "Some parts need attention:$failed. Review health and rollback messages; the archive is not proof of a successful restore. Run: bip doctor"
  fi
}

# bip-home's own scripts parse (bash -n) and the runner page's Python compiles: a broken download never runs.
self_scripts_ok() {
  local d="$1" f
  for f in "$d/bin/bip" "$d"/lib/*.sh "$d/install.sh"; do
    [ -f "$f" ] || continue
    bash -n "$f" 2>/dev/null || { warn "  $(basename "$f") has an error"; return 1; }
  done
  if command -v python3 >/dev/null 2>&1; then
    for f in "$d"/web/runner.py "$d"/web/app/server.py; do
      [ -f "$f" ] || continue
      python3 -c 'import ast,sys; ast.parse(open(sys.argv[1]).read())' "$f" 2>/dev/null         || { warn "  $(basename "$f") has an error"; return 1; }
    done
  fi
  return 0
}

# Re-renders the env files and prints the apps whose env file changed (" bippic bipplay").
# Never prints the files themselves (they hold secrets): only compares checksums.
update_settings() {
  local app f before="" after="" out=""
  for app in bippic bipplay; do
    f="$RUN_DIR/$app.env"; [ -f "$f" ] && before="$before $app:$(sha256sum <"$f" | cut -c1-64)"
  done
  render_all >/dev/null
  for app in bippic bipplay; do
    has_app "$app" || continue
    f="$RUN_DIR/$app.env"; [ -f "$f" ] && after="$app:$(sha256sum <"$f" | cut -c1-64)"
    case " $before " in *" $after "*) ;; *) out="$out $app" ;; esac
  done
  printf '%s' "$out"
}

app_healthy() {
  local since; since="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  case "$1" in
    bipplay) bipplay_wait "${BIP_HEALTH_TIMEOUT:-600}" || return 1 ;;
    bippic) bippic_wait || return 1 ;;
  esac
  app_works "$1" "$since"
}

# More than "/health answers": one real page answers too, and the app logged no crash while starting.
# (A library update once made every real request fail while the app still started.)
app_works() {
  local app="$1" since="$2" i
  # BipPlay: its profiles page (every BipPlay server has it). BipPic: /health above, and the log below
  # (its pages need a signed-in family member).
  if [ "$app" = bipplay ]; then
    for i in 1 2 3; do
      http GET "http://127.0.0.1:${CONF_PORT_BIPPLAY}/profiles" "" "$(bipplay_auth_header)"
      case "$HTTP_CODE" in 2*) break ;; esac
      [ "$i" = 3 ] && { bad "$app starts, but its pages answer HTTP ${HTTP_CODE:-none}."; return 1; }
      sleep 5
    done
  fi
  sleep "${BIP_CRASH_WATCH_S:-20}"
  if docker logs --since "$since" "$(cname "$app")" 2>&1 | grep -q "Traceback (most recent call last)"; then
    bad "$app logged an error while starting (bip logs $app)."
    return 1
  fi
  ok "$app answers normally."
}
