#!/usr/bin/env bash
# shellcheck disable=SC1090,SC2034  # sources lib files by path; sets CONF_* read by those libs
# Tests for lib/box.sh (the Bip box, docs/box.md) in a temporary folder standing in for / : reading and
# writing bip-box.txt, the setup code (chosen, missing, too weak), the stored token (SHA-256 of the
# normalized code, like web/app/server.py), erasing it once used, SSH keys, and the files
# `bip box enable` writes. Starts nothing, needs no root. Usage: bash tests/box.sh
set -Eeuo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export NO_COLOR=1 BIP_HOME="$tmp/opt" BIP_BOX_ROOT="$tmp/root" BIP_BOX_ISSUE_DIR="$tmp/root/run/issue.d"
export BIP_WEB_BIND=192.0.2.10
mkdir -p "$BIP_HOME" "$BIP_BOX_ROOT/boot/firmware" "$BIP_BOX_ROOT/etc"
for f in common web box; do . "$here/lib/$f.sh"; done
conf_load
fails=0
check() { # <name> <command...>
  local name="$1"; shift
  if "$@"; then echo "ok   $name"; else echo "FAIL $name"; fails=$((fails + 1)); fi
}
token_digest() { cut -d' ' -f1 "$(web_dir)/data/setup-token"; }
sha() { printf '%s' "$1" | sha256sum | cut -d' ' -f1; }
web_prepare_dirs
bt="$BIP_BOX_ROOT/boot/firmware/bip-box.txt"

# --- bip-box.txt: key=value, Windows line endings and a BOM don't matter ---
printf '\xEF\xBB\xBF# note\r\nsetup_code = My Box Code 2026 \r\n# setup_code=ignored\r\nssh_key=\r\n' >"$bt"
check "read value (BOM, CRLF, spaces)" [ "$(box_get setup_code "$bt")" = "My Box Code 2026" ]
check "missing key is empty" [ -z "$(box_get nothing "$bt")" ]
check "normalize" [ "$(printf '%s' ' ab-cd ef12 ' | box_norm)" = "ABCDEF12" ]

# Same normalization as the page (web/app/server.py normalize_code).
if command -v python3 >/dev/null 2>&1 || command -v py >/dev/null 2>&1; then
  pyb="$(command -v python3 || command -v py)"
  if "$pyb" -c 'import sys' >/dev/null 2>&1; then
    for s in "abc-DEF 123" "  x_y.z!9 " "été-42"; do
      a="$(printf '%s' "$s" | box_norm)"
      b="$(cd "$here/web/app" && "$pyb" -I -c 'import sys; sys.path.insert(0, "."); import server; print(server.normalize_code(sys.argv[1]), end="")' "$s")"
      check "same normalization as the page: '$s'" [ "$a" = "$b" ]
    done
  fi
fi

# --- strength ---
check "code ok"            box_code_ok "MYBOXCODE2026"
check "too short refused"  bash -c "! (. '$here/lib/common.sh'; . '$here/lib/web.sh'; . '$here/lib/box.sh'; box_code_ok ABCDEF123)"
check "repeated refused"   bash -c "! (. '$here/lib/common.sh'; . '$here/lib/web.sh'; . '$here/lib/box.sh'; box_code_ok AAAAAAAAAAAA)"
check "example refused"    bash -c "! (. '$here/lib/common.sh'; . '$here/lib/web.sh'; . '$here/lib/box.sh'; BOX_CODE_MIN=8; box_code_ok CHANGEME)"
g="$(box_gen_code)"
check "generated code format ($g)" bash -c "[[ '$g' =~ ^[2-9A-HJ-NP-Z]{4}-[2-9A-HJ-NP-Z]{4}-[2-9A-HJ-NP-Z]{4}$ ]]"
check "generated codes differ" [ "$(box_gen_code)" != "$(box_gen_code)" ]

# --- a chosen code becomes the one-time token; nothing else changes ---
box_arm_code
check "chosen code armed" [ "$(token_digest)" = "$(sha MYBOXCODE2026)" ]
check "chosen code kept in the file" [ "$(box_get setup_code "$bt")" = "My Box Code 2026" ]
exp="$(cut -d' ' -f2 "$(web_dir)/data/setup-token")"
check "expires in 72 hours" [ "$exp" -gt "$(( $(date +%s) + 259000 ))" ] && [ "$exp" -le "$(( $(date +%s) + 259200 ))" ]
[ "$(uname -o 2>/dev/null)" = Msys ] || check "token file private" [ "$(stat -c %a "$(web_dir)/data/setup-token")" = 600 ]
check "comment line untouched" grep -q '^# setup_code=ignored' "$bt"

# --- no code: the box makes one and writes it in the file ---
printf 'setup_code=\nssh_key=\n' >"$bt"
BOX_CODE=""; box_arm_code
c="$(box_get setup_code "$bt")"
check "generated code written ($c)" [ -n "$c" ] && [ "$c" = "$BOX_CODE" ]
check "generated code armed" [ "$(token_digest)" = "$(sha "$(printf '%s' "$c" | box_norm)")" ]
check "note above it" grep -q '^# bip: The box made this setup code' "$bt"
box_arm_code
check "same code at the next start" [ "$(box_get setup_code "$bt")" = "$c" ]
check "only one note" [ "$(grep -c '^# bip: ' "$bt")" = 1 ]

# --- too weak: replaced, with an explanation ---
printf 'setup_code=1234\n' >"$bt"
box_arm_code
check "weak code replaced" [ "$(box_get setup_code "$bt")" != 1234 ]
check "weak code explained" grep -q 'too short or too simple' "$bt"

# --- no file at all: created on the boot drive ---
rm -f "$bt"; box_arm_code
check "file created on the boot drive" [ -n "$(box_get setup_code "$bt")" ]

# --- once the admin password exists: erased, never armed again ---
printf '{"hash": "scrypt$x"}' >"$(web_dir)/data/admin.json"
rm -f "$(web_dir)/data/setup-token"
box_scrub
check "code erased after use" [ -z "$(box_get setup_code "$bt")" ]
check "erase explained" grep -q 'setup code was used' "$bt"
rm -f "$(web_dir)/data/admin.json"

# --- SSH key (optional) ---
export BIP_BOX_HOME="$tmp/home-bip"; mkdir -p "$BIP_BOX_HOME"
printf 'ssh_key=not a key\n' >"$bt"
box_ssh_keys 2>/dev/null
check "bad ssh key ignored" [ ! -s "$BIP_BOX_HOME/.ssh/authorized_keys" ]
if command -v ssh-keygen >/dev/null 2>&1; then
  ssh-keygen -q -t ed25519 -N "" -C test@example.org -f "$tmp/k" >/dev/null
  printf 'ssh_key=%s\r\n' "$(cat "$tmp/k.pub")" >"$bt"
  box_ssh_keys; box_ssh_keys
  check "ssh key added once" [ "$(grep -c ssh-ed25519 "$BIP_BOX_HOME/.ssh/authorized_keys")" = 1 ]
fi

# --- screen message ---
BOX_CODE="ABCD-EFGH-JKLM"; box_issue
check "screen shows address and code" grep -q 'Setup code: ABCD-EFGH-JKLM' "$BIP_BOX_ISSUE_DIR/bip-box.issue"
check "screen shows the page" grep -q 'http://192.0.2.10:8090' "$BIP_BOX_ISSUE_DIR/bip-box.issue"

# --- enable: refuses on a computer that isn't a box; writes the system files under BIP_BOX_ROOT ---
check "enable refused without the box mark" bash -c "! (BIP_HOME='$BIP_HOME' BIP_BOX_ROOT='$BIP_BOX_ROOT' NO_COLOR=1; . '$here/lib/common.sh'; . '$here/lib/web.sh'; . '$here/lib/box.sh'; box_enable) 2>/dev/null"
box_auto_updates; box_ssh_harden; box_unit_install
check "auto updates on" grep -q 'Unattended-Upgrade "1"' "$BIP_BOX_ROOT/etc/apt/apt.conf.d/52bip-box"
check "ssh passwords off" grep -qx 'PasswordAuthentication no' "$BIP_BOX_ROOT/etc/ssh/sshd_config.d/10-bip-box.conf"
check "root ssh off" grep -qx 'PermitRootLogin no' "$BIP_BOX_ROOT/etc/ssh/sshd_config.d/10-bip-box.conf"
check "service runs bip box boot" grep -qx "ExecStart=$BIP_HOME/app/bin/bip box boot" "$BIP_BOX_ROOT/etc/systemd/system/bip-box.service"

# --- the installer knows --box / --unattended ---
check "install.sh --box" grep -q 'exec "$BIP_HOME/app/bin/bip" box enable' "$here/install.sh"
check "install.sh --unattended" grep -q 'web --first-run --no-link' "$here/install.sh"

echo
if [ "$fails" = 0 ]; then echo "All box tests passed."; else echo "$fails box test(s) failed."; exit 1; fi
