# shellcheck shell=bash
# bip-home: the admin page in your browser (`bip web`). How it works and its security: docs/web.md.
#
#   bip-admin container   the page (Python standard library), unprivileged: read-only, no capabilities,
#                         no Docker socket, no settings or secrets. Published on the LAN address only.
#   bip-home-web service  a small helper on the host (web/runner.py, root) that runs a fixed list of
#                         `bip` commands for the page, through a Unix socket only the page's user can open.
#   $BIP_HOME/web/data    the page's own files: admin password hash, one-time sign-in token (hash).

WEB_UNIT="bip-home-web"

web_dir()   { printf '%s/web' "$BIP_HOME"; }
web_image() { printf '%s/admin:current' "$CONF_PROJECT"; }
web_uid()   { printf '%s' "${CONF_WEB_UID:-10790}"; }
web_enabled() { docker inspect "$(cname admin)" >/dev/null 2>&1; }

# The page listens only on a private home-network address (never 0.0.0.0, never Tailscale's 100.x).
web_addr_ok() {
  case "$1" in
    127.0.0.1|10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*) return 0 ;;
  esac
  return 1
}

web_bind() {
  # Explicit local-only mode survives setup, helper restarts and updates.
  if [ -f "$(web_dir)/.local-only" ]; then printf '%s' 127.0.0.1; return 0; fi
  local ip="${CONF_WEB_BIND:-}"
  [ -n "$ip" ] || ip="$(lan_ip_detect)"
  printf '%s' "$ip"
}

web_hosts() { # addresses the browser may use (Host header check: stops DNS-rebinding tricks)
  local bind="$1" port="$2" host
  host="$(hostname -s 2>/dev/null | tr '[:upper:]' '[:lower:]')"; host="${host:-bip-home}"
  if [ "$bind" = 127.0.0.1 ]; then printf '%s:%s,localhost:%s' "$bind" "$port" "$port"; return 0; fi
  printf '%s:%s,%s.local:%s,%s:%s' "$bind" "$port" "$host" "$port" "$host" "$port"
  return 0
}

web_hash() { # changes when the page's code changes (rebuild the image then)
  (cd "$BIP_APP_DIR/web" && find Dockerfile app -type f -print0 | sort -z | xargs -0 cat) | sha256sum | cut -c1-16
}

# The host helper: systemd service (or, for tests with BIP_WEB_NO_SYSTEMD=1, a background process).
web_runner_up() {
  local runner="$BIP_APP_DIR/web/runner.py" wd; wd="$(web_dir)"
  [ -f "$runner" ] || die "The admin page files are missing ($runner). Re-run the installer."
  if [ "${BIP_WEB_NO_SYSTEMD:-0}" = 1 ]; then
    if [ -f "$wd/runner.pid" ] && kill -0 "$(cat "$wd/runner.pid")" 2>/dev/null; then return 0; fi
    BIP_WEB_UID="$(web_uid)" nohup python3 -I "$runner" >>"$wd/runner.log" 2>&1 &
    echo $! >"$wd/runner.pid"
  else
    command -v systemctl >/dev/null 2>&1 || die "No systemd here: the admin page needs it (or use the bip command)."
    local unit="/etc/systemd/system/$WEB_UNIT.service" tmp
    tmp="$(mktemp)"
    cat >"$tmp" <<EOF
# bip-home admin page helper: runs a fixed list of bip commands for the admin page (docs/web.md).
[Unit]
Description=bip-home admin page helper
After=docker.service
Wants=docker.service

[Service]
Environment=BIP_HOME=$BIP_HOME
Environment=BIP_WEB_UID=$(web_uid)
ExecStart=/usr/bin/python3 -I $runner
Restart=on-failure
RestartSec=3
UMask=0077

[Install]
WantedBy=multi-user.target
EOF
    if ! cmp -s "$tmp" "$unit" 2>/dev/null; then
      mv "$tmp" "$unit"; chmod 644 "$unit"
      systemctl daemon-reload
      systemctl enable -q "$WEB_UNIT" >/dev/null 2>&1 || true
      # Restarting while a job runs would stop it: only when the helper is idle (or not running).
      systemctl restart "$WEB_UNIT" || die "The admin page helper didn't start (journalctl -u $WEB_UNIT)."
    else
      rm -f "$tmp"
      systemctl enable -q --now "$WEB_UNIT" >/dev/null 2>&1 || die "The admin page helper didn't start (journalctl -u $WEB_UNIT)."
    fi
  fi
  local _i; for _i in 1 2 3 4 5 6 7 8 9 10; do [ -S "$wd/sock/runner.sock" ] && return 0; sleep 1; done
  die "The admin page helper didn't start (journalctl -u $WEB_UNIT)."
}

web_runner_down() {
  local wd; wd="$(web_dir)"
  if [ "${BIP_WEB_NO_SYSTEMD:-0}" = 1 ]; then
    [ -f "$wd/runner.pid" ] && kill "$(cat "$wd/runner.pid")" 2>/dev/null; rm -f "$wd/runner.pid"
  elif command -v systemctl >/dev/null 2>&1 && [ -f "/etc/systemd/system/$WEB_UNIT.service" ]; then
    systemctl disable -q --now "$WEB_UNIT" >/dev/null 2>&1 || true
    rm -f "/etc/systemd/system/$WEB_UNIT.service"; systemctl daemon-reload || true
  fi
  rm -f "$wd/sock/runner.sock"
}

# The page's container: built here (like the apps), re-created when its code or address changes.
web_container_up() {
  local wd bind port uid hash spec cur img
  wd="$(web_dir)"; bind="$(web_bind)"; port="${CONF_WEB_PORT:-8090}"; uid="$(web_uid)"; img="$(web_image)"
  [ -n "$bind" ] || die "Couldn't find this computer's address on the home network (set one: BIP_WEB_BIND=192.168.1.20 bip web)."
  web_addr_ok "$bind" || die "$bind is not a home-network address: the admin page only listens on your home network."
  hash="$(web_hash)"
  if [ "$(docker image inspect -f '{{index .Config.Labels "bip.web.hash"}}' "$img" 2>/dev/null)" != "$hash" ]; then
    step "Building the admin page (about a minute the first time)"
    docker build -q --label "bip.web.hash=$hash" --label "com.docker.compose.project=$CONF_PROJECT" \
      -t "$img" "$BIP_APP_DIR/web" >/dev/null || die "The admin page didn't build."
  fi
  spec="$hash $uid $(web_hosts "$bind" "$port")"
  cur="$(docker inspect -f '{{index .Config.Labels "bip.web.spec"}}' "$(cname admin)" 2>/dev/null || true)"
  if [ "$cur" = "$spec" ] && container_running "$(cname admin)"; then return 0; fi
  docker rm -f "$(cname admin)" >/dev/null 2>&1 || true
  docker run -d --name "$(cname admin)" --restart unless-stopped \
    --read-only --tmpfs /tmp:rw,size=8m --cap-drop ALL --security-opt no-new-privileges:true \
    --user "$uid:$uid" --memory 128m --pids-limit 64 \
    -p "$bind:$port:8090" \
    -v "$wd/data:/data" -v "$wd/sock:/run/bip" \
    -e BIP_WEB_HOSTS="$(web_hosts "$bind" "$port")" \
    --label "bip.web.spec=$spec" "$img" >/dev/null || die "The admin page didn't start (docker logs $(cname admin))."
}

web_prepare_dirs() {
  local wd; wd="$(web_dir)"
  mkdir -p "$wd/data" "$wd/sock"
  chmod 755 "$wd" "$wd/sock"
  chown "$(web_uid):$(web_uid)" "$wd/data" 2>/dev/null || true
  chmod 700 "$wd/data"
}

# A one-time sign-in token: the page stores only its SHA-256 and deletes it when used. The token is
# read from stdin (never in an argument list); the argument is how long it works, in seconds.
web_store_token() { # <ttl seconds>   (token on stdin)
  local f digest; f="$(web_dir)/data/setup-token"
  digest="$(sha256sum | cut -d' ' -f1)"
  printf '%s %s\n' "$digest" "$(( $(date +%s) + $1 ))" >"$f.tmp"
  chown "$(web_uid):$(web_uid)" "$f.tmp" 2>/dev/null || true
  chmod 600 "$f.tmp"; mv "$f.tmp" "$f"
}

# A one-time sign-in link (24 hours).
web_new_token() { # -> prints the token
  local tok; tok="$(gen_hex 24)"
  printf '%s' "$tok" | web_store_token "${1:-86400}"
  printf '%s' "$tok"
}

web_up() {
  web_prepare_dirs
  web_runner_up
  web_container_up
  # Migration: installs made before the admin page existed.
  if [ -n "$CONF_APPS" ] && [ -f "$BIP_HOME/docker-compose.yml" ] && [ ! -f "$BIP_HOME/.setup-done" ] && [ ! -f "$BIP_HOME/.phone-prepared" ]; then touch "$BIP_HOME/.setup-done"; fi
  return 0
}

web_print_link() { # token [first]
  local bind port link host
  bind="$(web_bind)"; port="${CONF_WEB_PORT:-8090}"
  link="http://$bind:$port/setup?token=$1"
  host="$(hostname -s 2>/dev/null || echo bip-home)"
  if [ "$bind" = 127.0.0.1 ]; then
    step "Open Bip Home on this computer"
    say "  Open the following one-time link in your browser on the server:"
    say "  ${C_B}$link${C_0}"
    say "  For a headless server, use an existing SSH connection with local port forwarding:"
    say "    ssh -N -L 127.0.0.1:$port:127.0.0.1:$port USER@SERVER"
    say "  Then open the same link in the browser on your PC."
    say "  The admin page is not published to your home network in this mode."
    return 0
  fi
  if [ "${2:-}" = first ]; then
    step "Finish in your browser"
    say "  On a phone or computer connected to your ${C_B}home Wi-Fi${C_0}, scan this code or open the link:"
  else
    step "Your admin page"
    say "  Sign in once with this link (or scan the code), on your home Wi-Fi:"
  fi
  show_qr "$link"
  say "  ${C_B}$link${C_0}"
  say "  (works once, for 24 hours; a new one: ${C_B}bip web${C_0})"
  if command -v avahi-daemon >/dev/null 2>&1 && systemctl is-active -q avahi-daemon 2>/dev/null; then
    say "  Later, the page is at http://$host.local:$port (or http://$bind:$port)."
  else
    say "  Later, the page is at http://$bind:$port (bookmark it)."
  fi
  [ "${2:-}" = first ] && say "  Prefer the terminal? Press Ctrl+C and run: ${C_B}sudo bip setup${C_0}"
  return 0
}

web_off() {
  docker rm -f "$(cname admin)" >/dev/null 2>&1 || true
  web_runner_down
  mkdir -p "$(web_dir)"; touch "$(web_dir)/.off"   # so a Bip box doesn't turn it on again at boot
  ok "The admin page is off. Turn it on again: bip web"
}

web_remove() { # uninstall: page, image and helper (the page's data stays with bip-home's data)
  docker rm -f "$(cname admin)" >/dev/null 2>&1 || true
  docker image rm "$(web_image)" >/dev/null 2>&1 || true
  web_runner_down
}

# After `bip update` replaced the files: rebuild the page if its code changed (the helper restarts by
# itself once idle). Only when the page is on.
web_refresh() {
  web_enabled || return 0
  web_prepare_dirs
  web_container_up || warn "The admin page didn't restart: bip web"
}

# What the page shows (machine-readable; read by the helper's "facts" action).
web_facts() {
  # shellcheck disable=SC2034  # read by emit()
  local BIP_EMIT=1 done=0 m a url fp
  [ -f "$BIP_HOME/.setup-done" ] && done=1
  emit "done" "$done"
  emit version "$BIP_VERSION"
  emit apps "$CONF_APPS"
  emit access "$CONF_ACCESS"
  emit email "$CONF_EMAIL"
  emit tz "$CONF_TZ"
  emit tz_default "$(timedatectl show -p Timezone --value 2>/dev/null || cat /etc/timezone 2>/dev/null || echo UTC)"
  emit mem_gb "$(mem_gb)"
  emit disk_gb "$(free_gb "$BIP_HOME")"
  emit backup_dir "$CONF_BACKUP_DIR"
  emit last_backup "$(cat "$BIP_HOME/.last-backup" 2>/dev/null || echo 0)"
  emit last_backup_status "$(cat "$BIP_HOME/.last-backup-status" 2>/dev/null || true)"
  emit auto_update "${CONF_AUTO_UPDATE:-weekly}"
  emit last_update "$(cat "$BIP_HOME/.last-update" 2>/dev/null || echo 0)"
  emit last_update_status "$(cat "$BIP_HOME/.last-update-status" 2>/dev/null || true)"
  [ "$done" = 1 ] || return 0
  emit passkey_mode "$(passkey_mode)"
  # 1 = "Photos and videos" invites (one QR code) can be made: both apps, BipPic's family on.
  if circle_ready; then emit circle 1; else emit circle 0; fi
  for m in lan tailscale domain; do
    has_access "$m" || continue
    for a in bipplay bippic; do
      has_app "$a" || continue
      if [ "$a" = bipplay ]; then url="$(url_play "$m")"; else url="$(url_photos "$m")"; fi
      [ -n "$url" ] && emit address "$a $m $url"
    done
  done
  if has_app bippic; then
    m="$(passkey_mode)"
    if [ -n "$m" ]; then emit bippic_url "$(url_photos "$m")"; emit bippic_qr "$(url_photos "$m")"
    elif has_access lan; then
      fp="$(lan_cert_fp)"; url="$(url_photos lan)"
      emit bippic_url "$url"; emit bippic_qr "$(bippic_connect_link "$url" "$fp")"
    fi
  fi
  return 0
}

# The new local wizard relies on Docker's loopback publication boundary.
web_local_engine_safe() {
  local engine
  [ -z "${DOCKER_HOST:-}" ] && [ -z "${DOCKER_CONTEXT:-}" ] && [ -z "${DOCKER_CONFIG:-}" ] || die "Clear Docker connection overrides."
  [ "$(docker context show)" = default ] && [ "$(docker context inspect default --format '{{.Endpoints.docker.Host}}')" = unix:///var/run/docker.sock ] || die "Choose the local Docker daemon."
  engine="$(docker version --format '{{.Server.Version}}')" || die "Cannot verify Docker Engine."
  [[ "$engine" =~ ^([0-9]+)\. ]] && ((10#${BASH_REMATCH[1]} >= 28)) || die "Docker Engine 28+ is required for the local-only wizard."
}

cmd_web() {
  local reset=0 first=0 link=1 local_only=0 trusted_lan=0 phone_setup=0 desktop_setup=0
  while [ $# -gt 0 ]; do
    case "$1" in
      facts) web_facts; return 0 ;;
      off|stop) web_off; return 0 ;;
      --reset-password) reset=1 ;;
      --local-only) local_only=1 ;;
      --trusted-lan) trusted_lan=1 ;;
      --first-run) first=1 ;;
      --phone-setup) phone_setup=1 ;;
      --desktop-setup) desktop_setup=1 ;;
      --no-link) link=0 ;;     # start the page without making a sign-in link (unattended installs)
      -h|--help|help)
        say "Usage: bip web                     the admin page's address and a new one-time sign-in link"
        say "       bip web --reset-password    forgot the page's password: sign in with the link, choose a new one"
        say "       bip web --local-only        bind to this computer only (or existing SSH tunnel)"
        say "       bip web --trusted-lan       explicitly allow the legacy HTTP home-network admin page"
        say "       bip web off                 turn the admin page off (bip web turns it on again)"
        return 0 ;;
      *) die "Usage: bip web [--reset-password | off]" ;;
    esac
    shift
  done
  [ "$(id -u)" = 0 ] || [ "${BIP_ALLOW_USER:-0}" = 1 ] || die "Run it with sudo: sudo bip web"
  [ "$local_only" = 0 ] || [ "$trusted_lan" = 0 ] || die "Choose --local-only or --trusted-lan, not both."
  if [ "$desktop_setup" = 1 ]; then
    [ "$local_only" = 1 ] && [ "$first" = 1 ] && [ "$link" = 1 ] && [ "$reset" = 0 ] && [ "$phone_setup" = 0 ] || die "Desktop preparation requires fresh local-only setup."
    [ -f "$BIP_HOME/.phone-prepared" ] && [ ! -e "$BIP_HOME/.setup-done" ] || die "No incomplete graphical setup."
    [ "${CONF_WEB_PORT:-8090}" = 8090 ] || die "Desktop wizard needs the standard local-only port."
  fi
  if [ "$phone_setup" = 1 ]; then
    [ "$local_only" = 1 ] && [ "$first" = 1 ] && [ "$link" = 1 ] && [ "$reset" = 0 ] || die "Phone preparation requires fresh local-only setup."
    [ -f "$BIP_HOME/.phone-prepared" ] && [ ! -e "$BIP_HOME/.setup-done" ] || die "No incomplete phone-authorized setup."
    [[ "${BIP_PHONE_IDENTITY:-}" =~ ^biphome-ssh:v1:[0-9.]{7,15}:[0-9]{1,5}:SHA256:[A-Za-z0-9+/]{43}$ ]] || die "Invalid local phone identity."
    [ "${CONF_WEB_PORT:-8090}" = 8090 ] || die "Phone wizard needs the standard local-only port."
  fi
  if [ "$desktop_setup" = 1 ] || [ "$phone_setup" = 1 ]; then web_local_engine_safe; fi
  if [ "$local_only" = 1 ]; then
    mkdir -p "$(web_dir)"
    touch "$(web_dir)/.local-only"
    chmod 600 "$(web_dir)/.local-only"
  elif [ "$trusted_lan" = 1 ]; then
    warn "This legacy home-network admin page uses HTTP. Use local-only or an encrypted SSH tunnel for sensitive administration."
    rm -f "$(web_dir)/.local-only"
  fi
  rm -f "$(web_dir)/.off"
  web_up
  if [ "$reset" = 1 ]; then
    rm -f "$(web_dir)/data/admin.json"
    docker restart "$(cname admin)" >/dev/null 2>&1 || true   # signs everyone out
    ok "The admin password was removed: open the link below and choose a new one."
  fi
  if [ "$link" = 0 ]; then
    ok "The admin page is on: http://$(web_bind):${CONF_WEB_PORT:-8090} (local-only if bound to 127.0.0.1)."
    say "  First sign-in: on the server, ${C_B}sudo bip web${C_0} prints a one-time link."
    return 0
  fi
  if [ "$desktop_setup" = 1 ]; then
    local desktop_token
    desktop_token="$(web_new_token 600)"
    printf 'BIP_DESKTOP_URL=http://127.0.0.1:8090/setup?token=%s\n' "$desktop_token"
    return 0
  fi
  if [ "$phone_setup" = 1 ]; then
    local phone_token phone_code
    phone_token="$(web_new_token 600)"
    phone_code="biphome-web:v1:${BIP_PHONE_IDENTITY#biphome-ssh:v1:}:$phone_token"
    say "Scan this private, one-time code in BipPlay or BipPic > Set up a new Bip Home."
    say "The wizard is bound to 127.0.0.1; the phone connects through verified SSH."
    say "This setup code is secret, expires in 10 minutes, and works once."
    show_qr "$phone_code"
    say "$phone_code"
    return 0
  fi
  if [ "$first" = 1 ]; then web_print_link "$(web_new_token)" first; else web_print_link "$(web_new_token)"; fi
}
