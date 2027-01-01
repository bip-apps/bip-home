# shellcheck shell=bash
# bip-home: the "Bip box" (docs/box.md). A Raspberry Pi or a mini-PC prepared with box/user-data
# (cloud-init) that you finish in a browser, without a screen, a keyboard or a terminal.
#
#   bip box enable   once, at the end of the first start (`install.sh --box`): the box's own settings
#                    (automatic security updates, SSH with keys only, the name bip.local) and the
#                    bip-box service, which runs `bip box boot` at every start.
#   bip box boot     at every start: the admin page on the box's current home address; until the admin
#                    password is chosen, arms the setup code from bip-box.txt (or makes one and writes it
#                    there), and shows it on a screen plugged into the box.
#   bip box status   what the box is doing (never prints the code).
#
# The setup code is the admin page's one-time sign-in token (the same as `bip web`'s link): the page
# keeps only its SHA-256, it works once, for 72 hours (renewed at each start until it's used), only
# while no admin password exists, and wrong codes are rate-limited. Trade-offs: docs/box.md.

BOX_ROOT="${BIP_BOX_ROOT:-}"                        # tests: a folder standing in for /
BOX_MARK="$BOX_ROOT/etc/bip-box/box"                # written by box/user-data: this computer is a Bip box
BOX_UNIT="bip-box"
BOX_CODE_TTL="${BIP_BOX_CODE_TTL:-259200}"          # 72 hours
BOX_CODE_MIN=10                                     # letters and digits, after removing spaces and dashes
BOX_USER="${BIP_BOX_USER:-bip}"                     # the box's only account (no password; SSH keys only)
BOX_EXAMPLE_CODE="CHANGEME"                         # never accepted (examples in docs and bip-box.txt)

# Where bip-box.txt may be: the boot drive you can open on your own computer (Raspberry Pi), or /etc.
box_paths() {
  if [ -n "${BIP_BOX_FILES:-}" ]; then printf '%s\n' "$BIP_BOX_FILES" | tr ' ' '\n'; return 0; fi
  printf '%s\n' "$BOX_ROOT/boot/firmware/bip-box.txt" "$BOX_ROOT/boot/bip-box.txt" "$BOX_ROOT/etc/bip-box.txt"
}
box_file() { # the existing bip-box.txt, if any
  local f; while IFS= read -r f; do [ -n "$f" ] && [ -f "$f" ] && { printf '%s' "$f"; return 0; }; done < <(box_paths)
  return 0
}
box_new_file() { # where to create bip-box.txt: the first place whose folder exists (boot drive first)
  local f; while IFS= read -r f; do [ -n "$f" ] && [ -d "$(dirname "$f")" ] && [ -w "$(dirname "$f")" ] && { printf '%s' "$f"; return 0; }; done < <(box_paths)
  printf '%s' "$BOX_ROOT/etc/bip-box.txt"
}

# key=value lines; '#' starts a comment line. Windows line endings, a BOM and spaces don't matter.
box_get() { # <key> <file>
  [ -f "$2" ] || return 0
  sed -e '1s/^\xEF\xBB\xBF//' -e 's/\r$//' "$2" | awk -v k="$1" '
    { line = $0; sub(/^[ \t]+/, "", line) }
    line ~ /^#/ || index(line, "=") == 0 { next }
    { key = substr(line, 1, index(line, "=") - 1); sub(/[ \t]+$/, "", key) }
    key == k { v = substr(line, index(line, "=") + 1); gsub(/^[ \t]+|[ \t]+$/, "", v); print v; exit }'
}

# Replace (or add) <key>=<value>, with an optional "# bip: ..." note just above it (older notes go).
box_set() { # <key> <value> <file> [note]
  local k="$1" v="$2" f="$3" note="${4:-}" tmp
  tmp="$(mktemp)"
  if [ -f "$f" ]; then
    sed -e '1s/^\xEF\xBB\xBF//' -e 's/\r$//' "$f" | awk -v k="$k" -v v="$v" -v note="$note" '
      /^# bip: / { next }
      { line = $0; sub(/^[ \t]+/, "", line); key = "" }
      line !~ /^#/ && index(line, "=") > 0 { key = substr(line, 1, index(line, "=") - 1); sub(/[ \t]+$/, "", key) }
      key == k && !done { if (note != "") print "# bip: " note; print k "=" v; done = 1; next }
      { print }
      END { if (!done) { if (note != "") print "# bip: " note; print k "=" v } }' >"$tmp"
  else
    {
      say "# Bip box settings (bip-home, docs/box.md). Lines starting with # are notes."
      [ -n "$note" ] && say "# bip: $note"
      say "$k=$v"
    } >"$tmp"
  fi
  # cat, not mv: keeps the file where it is (the boot drive is FAT: no owners or modes to keep anyway).
  cat "$tmp" >"$f"; rm -f "$tmp"
  case "$f" in "$BOX_ROOT"/etc/*) chmod 600 "$f" 2>/dev/null || true ;; esac
}

# The code as the page compares it: letters and digits only, upper case (web/app/server.py normalize_code).
box_norm() { LC_ALL=C tr -cd 'A-Za-z0-9' | LC_ALL=C tr 'a-z' 'A-Z'; }

box_code_ok() { # <normalized code>: long enough, not the example, not "AAAAAAAAAA"
  local c="$1" distinct
  [ "${#c}" -ge "$BOX_CODE_MIN" ] && [ "${#c}" -le 64 ] || return 1
  [ "$c" != "$BOX_EXAMPLE_CODE" ] || return 1
  distinct="$(printf '%s' "$c" | fold -w1 | sort -u | wc -l | tr -d ' ')"
  [ "$distinct" -ge 4 ]
}

# 12 characters from 32 easy-to-read ones (no 0/O, 1/I): 60 bits, shown as XXXX-XXXX-XXXX.
box_gen_code() {
  local a=23456789ABCDEFGHJKLMNPQRSTUVWXYZ c="" b
  for b in $(od -An -tu1 -N12 /dev/urandom); do c="$c${a:$((b % 32)):1}"; done
  printf '%s-%s-%s' "${c:0:4}" "${c:4:4}" "${c:8:4}"
}

box_has_password() { [ -s "$(web_dir)/data/admin.json" ]; }

# Until the admin password exists: the code from bip-box.txt (or a new one written there) becomes the
# page's one-time sign-in token. Sets BOX_CODE (as written in the file) for the screen.
BOX_CODE=""
box_arm_code() {
  local f code norm note=""
  f="$(box_file)"
  code="$(box_get setup_code "$f")"
  norm="$(printf '%s' "$code" | box_norm)"
  if [ -n "$code" ] && ! box_code_ok "$norm"; then
    note="Your code was too short or too simple (10+ letters and numbers): the box made this one instead."
    code=""
  fi
  if [ -z "$code" ]; then
    code="$(box_gen_code)"; norm="$(printf '%s' "$code" | box_norm)"
    [ -n "$f" ] || f="$(box_new_file)"
    [ -n "$note" ] || note="The box made this setup code for you. Type it on http://bip.local:8090"
    box_set setup_code "$code" "$f" "$note"
  fi
  printf '%s' "$norm" | web_store_token "$BOX_CODE_TTL"
  BOX_CODE="$code"
}

# Once the admin password exists, the code is useless: blank it in bip-box.txt.
box_scrub() {
  local f; f="$(box_file)"
  [ -n "$f" ] && [ -n "$(box_get setup_code "$f")" ] || return 0
  box_set setup_code "" "$f" "The setup code was used. Sign in with your admin password (forgot it? docs/box.md)."
}

# Optional: ssh_key=ssh-ed25519 AAAA... in bip-box.txt lets that key sign in as "bip" (never a password).
box_ssh_keys() {
  local f key home tmp
  f="$(box_file)"; key="$(box_get ssh_key "$f")"
  [ -n "$key" ] || return 0
  case "$key" in ssh-ed25519\ *|ecdsa-sha2-*\ *|ssh-rsa\ *|sk-ssh-ed25519@openssh.com\ *|sk-ecdsa-sha2-nistp256@openssh.com\ *) ;;
    *) warn "bip-box.txt: ssh_key doesn't look like an SSH public key (ssh-ed25519 AAAA...): ignored."; return 0 ;; esac
  if command -v ssh-keygen >/dev/null 2>&1; then
    tmp="$(mktemp)"; printf '%s\n' "$key" >"$tmp"
    if ! ssh-keygen -l -f "$tmp" >/dev/null 2>&1; then rm -f "$tmp"; warn "bip-box.txt: ssh_key isn't a valid SSH public key: ignored."; return 0; fi
    rm -f "$tmp"
  fi
  home="$(getent passwd "$BOX_USER" 2>/dev/null | cut -d: -f6 || true)"
  [ -n "${BIP_BOX_HOME:-}" ] && home="$BIP_BOX_HOME"
  [ -n "$home" ] && [ -d "$home" ] || { warn "No '$BOX_USER' account on this box: ssh_key ignored."; return 0; }
  mkdir -p "$home/.ssh"; touch "$home/.ssh/authorized_keys"
  grep -qxF "$key" "$home/.ssh/authorized_keys" || printf '%s\n' "$key" >>"$home/.ssh/authorized_keys"
  chmod 700 "$home/.ssh"; chmod 600 "$home/.ssh/authorized_keys"
  chown -R "$BOX_USER:$BOX_USER" "$home/.ssh" 2>/dev/null || true
}

# The box's clock follows the time zone chosen on the page (night updates, logs).
box_tz() {
  [ -n "$CONF_TZ" ] && [ -e "/usr/share/zoneinfo/$CONF_TZ" ] || return 0
  [ "$(timedatectl show -p Timezone --value 2>/dev/null)" = "$CONF_TZ" ] && return 0
  timedatectl set-timezone "$CONF_TZ" 2>/dev/null || true
}

# A screen plugged into the box shows where to go (and the code, until it's used), above the login prompt.
box_issue() {
  local d="$BOX_ROOT/run/issue.d" port="${CONF_WEB_PORT:-8090}" host ip
  [ -n "${BIP_BOX_ISSUE_DIR:-}" ] && d="$BIP_BOX_ISSUE_DIR"
  host="$(hostname -s 2>/dev/null || echo bip)"; ip="$(web_bind)"
  mkdir -p "$d" 2>/dev/null || return 0
  {
    say ""
    if [ "$ip" = 127.0.0.1 ]; then
      say "  Bip box: admin page is local-only. Open http://127.0.0.1:$port on this computer or through an SSH tunnel."
    else
      say "  Bip box: on a phone or computer on your home network, open"
      say "    http://$host.local:$port   or   http://$ip:$port"
    fi
    [ -n "$BOX_CODE" ] && say "  Setup code: $BOX_CODE"
    say ""
  } >"$d/bip-box.issue"
  chmod 644 "$d/bip-box.issue"
  [ -z "$BOX_ROOT" ] && { agetty --reload >/dev/null 2>&1 || true; }
  return 0
}

box_wait_ip() { # the home address may come a little after the network is "online"
  local i
  [ -n "$CONF_WEB_BIND" ] && return 0
  for i in $(seq 1 90); do web_addr_ok "$(lan_ip_detect)" && return 0; sleep 1; done
  warn "No home-network address yet (is the network cable plugged in?)."
}

# ---------------------------------------------------------------------------------------------
# enable: the box's own settings, once
# ---------------------------------------------------------------------------------------------
box_auto_updates() {
  local f="$BOX_ROOT/etc/apt/apt.conf.d/52bip-box"
  mkdir -p "$(dirname "$f")"
  cat >"$f" <<'EOF'
// Bip box (bip-home, docs/box.md): security updates every day, by themselves. When an update needs a
// restart, the box restarts at 5:00 (after the 3:30 backup); the apps start again by themselves.
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
Unattended-Upgrade::Automatic-Reboot "true";
Unattended-Upgrade::Automatic-Reboot-Time "05:00";
Unattended-Upgrade::Remove-Unused-Kernel-Packages "true";
// Docker's own packages too (they come from download.docker.com, not from the system's archive).
Unattended-Upgrade::Origins-Pattern { "origin=Docker"; };
EOF
  chmod 644 "$f"
}

box_ssh_harden() {
  local f="$BOX_ROOT/etc/ssh/sshd_config.d/10-bip-box.conf"
  mkdir -p "$(dirname "$f")"
  cat >"$f" <<'EOF'
# Bip box (bip-home, docs/box.md): SSH only with keys (ssh_key= in bip-box.txt), never as root.
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
EOF
  chmod 644 "$f"
  [ -z "$BOX_ROOT" ] || return 0
  if command -v sshd >/dev/null 2>&1 && ! sshd -t >/dev/null 2>&1; then
    rm -f "$f"; warn "The SSH settings were refused by sshd: left as they were."; return 0
  fi
  systemctl reload ssh >/dev/null 2>&1 || systemctl reload sshd >/dev/null 2>&1 || true
}

box_unit_install() {
  local unit="$BOX_ROOT/etc/systemd/system/$BOX_UNIT.service"
  mkdir -p "$(dirname "$unit")"
  cat >"$unit" <<EOF
# Bip box (bip-home, docs/box.md): at every start, the admin page on the home address and the setup code.
[Unit]
Description=Bip box: admin page and setup code
After=network-online.target docker.service
Wants=network-online.target docker.service
StartLimitIntervalSec=0

[Service]
Type=oneshot
RemainAfterExit=yes
Environment=BIP_HOME=$BIP_HOME
ExecStart=$BIP_HOME/app/bin/bip box boot
StandardOutput=append:/var/log/bip-box.log
StandardError=inherit
Restart=on-failure
RestartSec=60
TimeoutStartSec=15min

[Install]
WantedBy=multi-user.target
EOF
  chmod 644 "$unit"
  [ -z "$BOX_ROOT" ] || return 0
  systemctl daemon-reload && systemctl enable -q "$BOX_UNIT" >/dev/null 2>&1 || warn "Couldn't enable $BOX_UNIT."
}

box_enable() {
  [ "${1:-}" = --force ] || [ -f "$BOX_MARK" ] || \
    die "This computer wasn't prepared as a Bip box (no $BOX_MARK). 'bip box enable' changes system settings (SSH keys only, automatic restarts): see docs/box.md, or use 'bip web' instead."
  step "Setting up the Bip box"
  if [ -z "$BOX_ROOT" ] && [ "${BIP_NO_PACKAGES:-0}" != 1 ] && command -v apt-get >/dev/null 2>&1; then
    DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=600 install -y -qq avahi-daemon unattended-upgrades >/dev/null \
      || warn "Couldn't install avahi-daemon / unattended-upgrades (bip.local or automatic updates may not work)."
    systemctl enable -q --now avahi-daemon >/dev/null 2>&1 || true
  fi
  box_auto_updates;  ok "Automatic security updates: on (restart at 5:00 when needed)."
  box_ssh_harden;    ok "SSH: keys only, never as root."
  box_unit_install;  ok "Starts by itself: $BOX_UNIT service."
  # Through systemd when there is one: if the page doesn't start yet (network, Docker), it retries by itself.
  if [ -z "$BOX_ROOT" ] && [ -d /run/systemd/system ]; then
    systemctl start --no-block "$BOX_UNIT" || die "Couldn't start $BOX_UNIT (journalctl -u $BOX_UNIT)."
    ok "The admin page and the setup code are starting (log: /var/log/bip-box.log)."
  else
    box_boot
  fi
}

box_boot() {
  box_wait_ip
  local wd; wd="$(web_dir)"
  if [ -f "$wd/.off" ]; then
    say "The admin page is off (bip web off): not starting it."
  else
    web_prepare_dirs
    touch "$wd/data/box"; chown "$(web_uid):$(web_uid)" "$wd/data/box" 2>/dev/null || true
    if box_has_password; then box_scrub; else box_arm_code; fi
    web_up
  fi
  box_ssh_keys
  box_tz
  box_issue
  ok "Bip box ready: http://$(hostname -s 2>/dev/null || echo bip).local:${CONF_WEB_PORT:-8090} or http://$(web_bind):${CONF_WEB_PORT:-8090}"
  if [ -n "$BOX_CODE" ]; then say "  The setup code is in bip-box.txt (and on a screen plugged into the box)."; fi
  return 0
}

box_status() {
  local f; f="$(box_file)"
  if [ -f "$BOX_MARK" ]; then say "This computer is a Bip box."; else say "This computer isn't a Bip box (docs/box.md)."; fi
  say "  bip-box.txt:     ${f:-none}"
  if box_has_password; then say "  Admin password:  chosen (the setup code is no longer used)"
  elif [ -f "$(web_dir)/data/setup-token" ]; then say "  Admin password:  not yet; a setup code is waiting (in bip-box.txt)"
  else say "  Admin password:  not yet; no setup code (sudo bip box boot, or sudo bip web)"; fi
  say "  Admin page:      http://$(web_bind):${CONF_WEB_PORT:-8090}"
}

box_remove() { # uninstall
  [ -f "/etc/systemd/system/$BOX_UNIT.service" ] || return 0
  systemctl disable -q "$BOX_UNIT" >/dev/null 2>&1 || true
  rm -f "/etc/systemd/system/$BOX_UNIT.service" /run/issue.d/bip-box.issue
  systemctl daemon-reload >/dev/null 2>&1 || true
}

cmd_box() {
  case "${1:-status}" in
    status) box_status; return 0 ;;
    -h|--help|help) say "Usage: bip box [status]   (enable | boot: run by the box itself, docs/box.md)"; return 0 ;;
  esac
  [ "$(id -u)" = 0 ] || [ "${BIP_ALLOW_USER:-0}" = 1 ] || die "Run it with sudo: sudo bip box $1"
  case "$1" in
    enable) shift; box_enable "$@" ;;
    boot) box_boot ;;
    *) die "Usage: bip box [status | enable | boot]" ;;
  esac
}
