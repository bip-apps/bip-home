# shellcheck shell=bash
# bip-home: `bip doctor` explains in plain words what works and what doesn't.

D_PROBLEMS=0
d_ok()   { ok "$*"; }
d_bad()  { bad "$*"; D_PROBLEMS=$((D_PROBLEMS + 1)); }
d_fix()  { printf '      %sWhat to do:%s %s\n' "$C_B" "$C_0" "$*" >&2; }

doctor_container() { # name label
  local st h
  if ! docker inspect "$1" >/dev/null 2>&1; then d_bad "$2 is not installed (container $1 missing)."; d_fix "bip apply"; return 1; fi
  if ! container_running "$1"; then d_bad "$2 is stopped."; d_fix "bip apply   (then: bip logs ${1#"$CONF_PREFIX"})"; return 1; fi
  h="$(container_health "$1")"
  st="$(docker inspect -f '{{.RestartCount}}' "$1" 2>/dev/null || echo 0)"
  case "$h" in
    unhealthy) d_bad "$2 is running but says it's unhealthy."; d_fix "bip logs ${1#"$CONF_PREFIX"}"; return 1 ;;
    *) [ "${st:-0}" -gt 5 ] && warn "$2 restarted $st times (look at its logs)."; [ "$h" = none ] && h=""; d_ok "$2 is running${h:+ ($h)}." ;;
  esac
}

# The recorded attempt can be incomplete; an OK marker is not a restore validation.
doctor_archive() {
  local last age backup_status now
  last="$(cat "$BIP_HOME/.last-backup" 2>/dev/null || echo 0)"
  backup_status="$(cat "$BIP_HOME/.last-backup-status" 2>/dev/null || true)"
  now="$(date +%s)"
  if [ "$last" = 0 ]; then d_bad "No server archive yet."; d_fix "bip backup"
  elif ! [[ "$last" =~ ^[1-9][0-9]{0,10}$ ]] || [ "$last" -gt "$now" ]; then
    d_bad "The last archive attempt time is invalid."; d_fix "check the server clock and run bip backup"
  else
    age=$(( (now - last) / 3600 ))
    if [ "$backup_status" != ok ]; then
      d_bad "The last server archive attempt (${age}h ago) did not report OK: ${backup_status:-unknown}."
      d_fix "bip backup   (and check /var/log/bip-home-backup.log)"
    elif [ "$age" -ge 48 ]; then
      d_bad "Last server archive reported OK $((age / 24)) days ago."; d_fix "bip backup   (and check /var/log/bip-home-backup.log)"
    else
      d_ok "Last server archive reported OK ${age}h ago in $CONF_BACKUP_DIR (settings/databases, not photo originals or a restore test)."
    fi
  fi
}

cmd_doctor() {
  D_PROBLEMS=0
  step "Computer"
  local g m
  g="$(free_gb "$BIP_HOME")"; m="$(mem_gb)"
  if [ "${g:-0}" -lt 5 ]; then d_bad "Almost no free disk space: ${g} GB left."; d_fix "delete old files, or lower BIPPLAY_PREFETCH_GB"
  elif [ "${g:-0}" -lt 20 ]; then warn "Free disk space is getting low: ${g} GB."
  else d_ok "Free disk space: ${g} GB."; fi
  if has_app bippic && [ "${CONF_PHOTOS_DIR#"$BIP_HOME"/}" = "$CONF_PHOTOS_DIR" ]; then
    g="$(free_gb "$CONF_PHOTOS_DIR")"; say "  Photos folder $CONF_PHOTOS_DIR: ${g:-?} GB free."
  fi
  d_ok "Memory: ${m} GB."
  if docker info >/dev/null 2>&1; then d_ok "Docker is running."; else d_bad "Docker isn't running."; d_fix "sudo systemctl start docker"; fi

  step "Services"
  if has_app bipplay; then
    doctor_container "$(cname bipplay)" "BipPlay" && {
      if bipplay_healthy; then d_ok "BipPlay answers and accepts its key."
      else d_bad "BipPlay doesn't answer on 127.0.0.1:${CONF_PORT_BIPPLAY} (HTTP $HTTP_CODE)."; d_fix "bip logs bipplay"; fi
      http GET "http://127.0.0.1:${CONF_PORT_BIPPLAY}/health" ""
      [ "$HTTP_CODE" = 401 ] && d_ok "BipPlay refuses requests without the key (as it should)." \
        || d_bad "BipPlay answered $HTTP_CODE without a key (expected 401)."
    }
  fi
  if has_app bippic; then
    doctor_container immich_server "Immich" && {
      http GET "$(immich_url)/api/server/ping" ""; [ "${HTTP_CODE:0:1}" = 2 ] && d_ok "Immich answers." || { d_bad "Immich doesn't answer."; d_fix "cd $BIP_HOME/immich && docker compose logs --tail=50"; }
    }
    doctor_container immich_postgres "Immich database"
    doctor_container immich_machine_learning "Immich face/object recognition"
    doctor_container "$(cname bippic)" "BipPic server" && {
      http GET "http://127.0.0.1:${CONF_PORT_BIPPIC}/health" ""; [ "${HTTP_CODE:0:1}" = 2 ] && d_ok "BipPic answers." || d_bad "BipPic doesn't answer (HTTP $HTTP_CODE)."
    }
    if need_pocketid; then
      doctor_container "$(cname pocket-id)" "Pocket ID (passkeys)" && {
        http GET "$(pocket_url)/api/oidc/clients/$OIDC_CLIENT_ID" "" "$(pocket_key_header)"
        [ "${HTTP_CODE:0:1}" = 2 ] && d_ok "Pocket ID knows Immich (sign-in client ready)." \
          || { d_bad "Pocket ID has no sign-in client for Immich (HTTP $HTTP_CODE)."; d_fix "bip apply"; }
        # Immich must reach the sign-in address itself (it fetches its settings from there).
        if container_running "$(cname bippic)"; then
          if docker exec "$(cname bippic)" python -c "import urllib.request,sys;urllib.request.urlopen(sys.argv[1]+'/.well-known/openid-configuration',timeout=10)" "$(url_auth "$(passkey_mode)")" 2>/dev/null; then
            d_ok "The sign-in address $(url_auth "$(passkey_mode)") works from inside the server."
          else
            d_bad "The sign-in address $(url_auth "$(passkey_mode)") can't be reached from inside Docker: 'Sign in with passkey' will fail."
            d_fix "check the access (Tailscale running / Cloudflare tunnel healthy), then bip doctor again"
          fi
        fi
      }
    else
      warn "Passkeys and family invites are off (Home Wi-Fi only). Turn them on: bip access add tailscale"
    fi
  fi
  need_caddy && doctor_container "$(cname caddy)" "Web front (Caddy)"
  has_access domain && doctor_container "$(cname cloudflared)" "Cloudflare Tunnel"
  if has_circle; then
    # Circle invites: both env files carry the same token (compared here, never shown).
    local t1 t2
    t1="$(sed -n 's/^BIPPIC_BIPPLAY_INVITE_TOKEN=//p' "$RUN_DIR/bippic.env" 2>/dev/null)"
    t2="$(sed -n 's/^BIPPLAY_INVITE_PAGE_TOKEN=//p' "$RUN_DIR/bipplay.env" 2>/dev/null)"
    if [ -z "$t1" ] || [ "$t1" != "$t2" ]; then
      d_bad "BipPic and BipPlay aren't linked for circle invites (one QR code for photos and videos)."; d_fix "bip apply"
    elif circle_ready; then d_ok "Circle invites: BipPic and BipPlay are linked (bip invite circle)."
    else d_ok "BipPic and BipPlay are linked; circle invites need BipPic's family features (Tailscale or a domain)."; fi
  fi

  step "Access"
  if has_access tailscale; then
    if ! ts_allowed; then warn "Tailscale checks skipped (test mode)."
    elif ! command -v tailscale >/dev/null 2>&1; then d_bad "Tailscale is not installed."; d_fix "bip access add tailscale"
    elif [ "$(ts_state)" != Running ]; then d_bad "Tailscale is not connected ($(ts_state))."; d_fix "sudo tailscale up"
    else
      d_ok "Tailscale is connected as $(ts_name)."
      [ "$(ts_name)" = "$CONF_TS_NAME" ] || { d_bad "Tailscale's name changed (now $(ts_name), was $CONF_TS_NAME)."; d_fix "bip access add tailscale   (then re-pair the apps)"; }
      local p ports
      ports=" $(tailscale serve status --json 2>/dev/null | python3 -c 'import json,sys
try: print(" ".join((json.load(sys.stdin).get("TCP") or {}).keys()))
except Exception: print("")') "
      for p in $(has_app bipplay && echo "$CONF_TS_PORT_PLAY") $(has_app bippic && echo "$CONF_TS_PORT_PHOTOS $CONF_TS_PORT_AUTH"); do
        if [ "${ports#* "$p" }" != "$ports" ]; then
          d_ok "Tailscale publishes port $p."
        else d_bad "Tailscale doesn't publish port $p."; d_fix "bip apply"; fi
      done
      http GET "$(https_url "$CONF_TS_NAME" "$( has_app bipplay && echo "$CONF_TS_PORT_PLAY" || echo "$CONF_TS_PORT_PHOTOS")")" ""
      [ "$HTTP_CODE" != 000 ] && d_ok "HTTPS certificate on the Tailscale address is valid." \
        || { d_bad "The Tailscale address doesn't answer over HTTPS (certificate or MagicDNS)."; d_fix "Tailscale admin > DNS: turn on MagicDNS and HTTPS Certificates"; }
    fi
  fi
  if has_access lan; then
    local crt="$BIP_HOME/certs/lan.crt" now_ip
    now_ip="$(lan_ip_detect)"
    if [ ! -f "$crt" ]; then d_bad "The Home Wi-Fi certificate is missing."; d_fix "bip access add lan"
    else
      openssl x509 -in "$crt" -noout -checkend $((60 * 86400)) >/dev/null && d_ok "Home Wi-Fi certificate valid (fingerprint $(lan_cert_fp | cut -c1-16)...)." \
        || { d_bad "The Home Wi-Fi certificate expires within 60 days."; d_fix "rm $crt; bip access add lan   (then re-pair)"; }
      [ -z "$CONF_LAN_BIND" ] && [ -n "$now_ip" ] && [ "$now_ip" != "$CONF_LAN_IP" ] && {
        d_bad "This computer's home address changed ($CONF_LAN_IP -> $now_ip)."
        d_fix "give it a fixed address in your router, or: BIP_LAN_IP=$now_ip bip access add lan"; }
    fi
  fi
  if has_access domain; then
    [ -n "$(secret_get CF_TUNNEL_TOKEN)" ] && d_ok "Cloudflare tunnel token is set." || { d_bad "No Cloudflare tunnel token."; d_fix "bip access add domain <name>"; }
    if container_running "$(cname cloudflared)"; then
      docker logs --since 30m "$(cname cloudflared)" 2>&1 | grep -q "Registered tunnel connection" \
        && d_ok "Cloudflare Tunnel is connected." || warn "No recent 'Registered tunnel connection' in the tunnel logs (bip logs cloudflared)."
    fi
  fi

  if web_enabled; then
    step "Admin page"
    if container_running "$(cname admin)"; then d_ok "The admin page is on (bip web for its address)."
    else d_bad "The admin page is stopped (maybe this computer's home address changed)."; d_fix "bip web"; fi
    if [ "${BIP_WEB_NO_SYSTEMD:-0}" != 1 ] && command -v systemctl >/dev/null 2>&1; then
      systemctl is-active -q "$WEB_UNIT" && d_ok "Its helper is running." \
        || { d_bad "The admin page's helper isn't running."; d_fix "bip web"; }
    fi
  fi

  step "Backups"
  doctor_archive
  if [ "${CONF_NO_CRON:-0}" != 1 ]; then
    [ -f /etc/cron.d/bip-home ] && d_ok "Nightly backup is scheduled (3:30)." || { d_bad "Nightly backup isn't scheduled."; d_fix "bip apply"; }
  fi
  case "$CONF_BACKUP_DIR" in "$BIP_HOME"*) warn "Backups are on the same disk as the server. Better: bip config backup-dir /mnt/other-disk/bip" ;; esac
  buddy_doctor

  say ""
  if [ "$D_PROBLEMS" = 0 ]; then say "${C_G}All good.${C_0}"; else say "${C_Y}$D_PROBLEMS problem(s) found. See 'What to do' above.${C_0}"; fi
  [ "$D_PROBLEMS" = 0 ]
}
