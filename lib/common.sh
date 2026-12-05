# shellcheck shell=bash disable=SC2034
# bip-home: shared helpers (logging, questions, config, secrets, HTTP, JSON).
# Sourced by bin/bip. Never print secret values: use mask() when showing anything sensitive.

# ---------------------------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------------------------
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_B=$'\033[1m'; C_G=$'\033[32m'; C_Y=$'\033[33m'; C_R=$'\033[31m'; C_D=$'\033[2m'; C_0=$'\033[0m'
else
  C_B=""; C_G=""; C_Y=""; C_R=""; C_D=""; C_0=""
fi

say()   { printf '%s\n' "$*"; }
step()  { printf '\n%s==> %s%s\n' "$C_B" "$*" "$C_0"; }
ok()    { printf '  %s[ok]%s %s\n' "$C_G" "$C_0" "$*"; }
warn()  { printf '  %s[!]%s %s\n' "$C_Y" "$C_0" "$*" >&2; }
bad()   { printf '  %s[x]%s %s\n' "$C_R" "$C_0" "$*" >&2; }
die()   { printf '\n%sError:%s %s\n' "$C_R" "$C_0" "$*" >&2; exit 1; }
dim()   { printf '%s%s%s\n' "$C_D" "$*" "$C_0"; }
# Machine-readable lines for the admin page ("::bip:: key=value"), only when it runs the command
# (its helper sets BIP_EMIT=1). The terminal output is unchanged.
emit()  { [ "${BIP_EMIT:-0}" = 1 ] && printf '::bip:: %s=%s\n' "$1" "$2"; return 0; }

# Show only the start of a secret ("abcd…(64 chars)").
mask() { local s="${1:-}"; [ -z "$s" ] && { printf '(empty)'; return; }; printf '%s…(%d chars)' "${s:0:4}" "${#s}"; }

# ---------------------------------------------------------------------------------------------
# Questions (curl | bash friendly: read from /dev/tty). BIP_YES=1 answers with defaults.
# ---------------------------------------------------------------------------------------------
have_tty() { [ -r /dev/tty ] && { : </dev/tty; } 2>/dev/null; }

# ask VAR "Question" "default"
ask() {
  local __var="$1" __q="$2" __def="${3:-}" __ans=""
  if [ "${BIP_YES:-0}" = 1 ]; then
    printf -v "$__var" '%s' "$__def"; return 0
  fi
  have_tty || die "No terminal to ask questions. Re-run with --yes and the BIP_* settings (see README)."
  if [ -n "$__def" ]; then printf '%s %s[%s]%s: ' "$__q" "$C_D" "$__def" "$C_0" >/dev/tty
  else printf '%s: ' "$__q" >/dev/tty; fi
  IFS= read -r __ans </dev/tty || true
  printf -v "$__var" '%s' "${__ans:-$__def}"
}

# ask_secret VAR "Question"   (input hidden)
ask_secret() {
  local __var="$1" __q="$2" __ans=""
  if [ "${BIP_YES:-0}" = 1 ]; then printf -v "$__var" '%s' ""; return 0; fi
  have_tty || die "No terminal to ask questions."
  printf '%s: ' "$__q" >/dev/tty
  IFS= read -rs __ans </dev/tty || true
  printf '\n' >/dev/tty
  printf -v "$__var" '%s' "$__ans"
}

# confirm "Question" [default y|n] -> 0 for yes
confirm() {
  local a; ask a "$1 (y/n)" "${2:-y}"
  case "$a" in y|Y|yes|YES|o|O|oui) return 0 ;; *) return 1 ;; esac
}

# pause "what to do" : waits for Enter (skipped with --yes)
pause() {
  [ "${BIP_YES:-0}" = 1 ] && return 0
  have_tty || return 0
  printf '\n%s%s%s\n%sPress Enter when done...%s' "$C_B" "$1" "$C_0" "$C_D" "$C_0" >/dev/tty
  IFS= read -r _ </dev/tty || true
}

# ---------------------------------------------------------------------------------------------
# Paths and configuration
# ---------------------------------------------------------------------------------------------
BIP_HOME="${BIP_HOME:-/opt/bip-home}"
CONF_FILE="$BIP_HOME/bip.conf"
SECRETS_FILE="$BIP_HOME/secrets/secrets.env"
RUN_DIR="$BIP_HOME/run"         # generated env files and Caddyfile (rewritten by `bip apply`)
SRC_DIR="$BIP_HOME/src"         # public repos, cloned with git
DATA_DIR_DEFAULT="$BIP_HOME/data"

# Settings that can be given as environment variables at install time (useful for tests and
# for unattended installs). They are saved in bip.conf, so later `bip` commands reuse them.
CONF_KEYS="EMAIL TZ APPS ACCESS PROJECT PREFIX NETWORK BIN_DIR DATA_DIR PHOTOS_DIR BACKUP_DIR BACKUP_KEEP
 PORT_BIPPLAY PORT_BIPPIC PORT_POCKETID PORT_IMMICH PORT_PROXY LAN_BIND LAN_IP LAN_PORT_PLAY LAN_PORT_PHOTOS
 TS_NAME TS_PORT_PLAY TS_PORT_PHOTOS TS_PORT_AUTH DOMAIN_PHOTOS DOMAIN_AUTH DOMAIN_PLAY
 NO_TAILSCALE NO_CRON IMMICH_RELEASE BIPPLAY_REPO BIPPIC_REPO BIPPIC_PRIMARY_URL WEB_PORT WEB_BIND WEB_UID
 DOMAIN_BACKUP BUDDY_DIR BUDDY_PORT BUDDY_UID BUDDY_UPLOAD_KBPS BUDDY_DOWNLOAD_KBPS BUDDY_CHECK_DAYS BUDDY_CLIENT_NET
 AUTO_UPDATE"

conf_defaults() {
  : "${CONF_EMAIL:=}"
  : "${CONF_TZ:=}"
  : "${CONF_APPS:=}"
  : "${CONF_ACCESS:=}"
  : "${CONF_PROJECT:=bip-home}"
  : "${CONF_PREFIX:=bip-}"
  : "${CONF_NETWORK:=bip-home}"
  : "${CONF_BIN_DIR:=/usr/local/bin}"
  : "${CONF_DATA_DIR:=$DATA_DIR_DEFAULT}"
  : "${CONF_PHOTOS_DIR:=$CONF_DATA_DIR/photos}"
  : "${CONF_BACKUP_DIR:=$BIP_HOME/backups}"
  : "${CONF_BACKUP_KEEP:=14}"
  : "${CONF_AUTO_UPDATE:=weekly}"   # weekly = Sundays 4:00 (after the 3:30 backup), with rollback; off = by hand
  : "${CONF_PORT_BIPPLAY:=8787}"    # 127.0.0.1 only
  : "${CONF_PORT_BIPPIC:=8791}"     # 127.0.0.1 only
  : "${CONF_PORT_POCKETID:=1411}"   # 127.0.0.1 only
  : "${CONF_PORT_IMMICH:=2283}"     # 127.0.0.1 only
  : "${CONF_PORT_PROXY:=8780}"      # 127.0.0.1 only: Caddy (Immich + BipPic paths) for Tailscale
  : "${CONF_LAN_BIND:=}"            # empty = the LAN address; tests use 127.0.0.1
  : "${CONF_LAN_IP:=}"
  : "${CONF_LAN_PORT_PLAY:=7443}"
  : "${CONF_LAN_PORT_PHOTOS:=7444}"
  : "${CONF_TS_NAME:=}"
  : "${CONF_TS_PORT_PLAY:=443}"
  : "${CONF_TS_PORT_PHOTOS:=8443}"
  : "${CONF_TS_PORT_AUTH:=9443}"
  : "${CONF_DOMAIN_PHOTOS:=}"
  : "${CONF_DOMAIN_AUTH:=}"
  : "${CONF_DOMAIN_PLAY:=}"
  : "${CONF_NO_TAILSCALE:=0}"       # 1 = never run tailscale commands (tests)
  : "${CONF_NO_CRON:=0}"            # 1 = don't install the nightly backup in /etc/cron.d (tests)
  : "${CONF_IMMICH_RELEASE:=v3.4.2}" # Immich release whose docker-compose.yml / example.env we use
  : "${CONF_BIPPLAY_REPO:=https://github.com/bip-apps/BipPlay.git}"
  : "${CONF_BIPPIC_REPO:=https://github.com/bip-apps/BipPic.git}"
  : "${CONF_BIPPIC_PRIMARY_URL:=}"
  : "${CONF_WEB_PORT:=8090}"        # admin page (bip web), on the home-network address only
  : "${CONF_WEB_BIND:=}"            # empty = the LAN address; tests use 127.0.0.1
  : "${CONF_WEB_UID:=10790}"        # user of the admin page's container
  # Back up at a friend's (docs/buddy.md)
  : "${CONF_DOMAIN_BACKUP:=}"       # empty = backup.<your domain>
  : "${CONF_BUDDY_DIR:=$CONF_DATA_DIR/buddies}"   # friends' encrypted copies you keep
  : "${CONF_BUDDY_PORT:=8460}"      # first store port (127.0.0.1; home-network stores on the home address)
  : "${CONF_BUDDY_UID:=10791}"      # user of the store containers
  : "${CONF_BUDDY_UPLOAD_KBPS:=1250}"   # upload limit of your copies, KiB/s (about 10 Mbit/s); 0 = none
  : "${CONF_BUDDY_DOWNLOAD_KBPS:=2500}" # download limit of the weekly check, KiB/s; 0 = none
  : "${CONF_BUDDY_CHECK_DAYS:=7}"   # how often a part of the copy is read back and verified
  : "${CONF_BUDDY_CLIENT_NET:=bridge}"  # network of the restic container (tests: host)
}

# Environment (BIP_<KEY>) wins over the saved file, so a test can override anything.
# Except BIP_APPS / BIP_ACCESS: those are answers to the setup questions (read by `bip setup`).
conf_load() {
  local k v
  # shellcheck source=/dev/null
  [ -f "$CONF_FILE" ] && . "$CONF_FILE"
  for k in $CONF_KEYS; do
    case "$k" in APPS|ACCESS) continue ;; esac
    v="BIP_$k"
    if [ -n "${!v+x}" ]; then printf -v "CONF_$k" '%s' "${!v}"; fi
  done
  conf_defaults
}

conf_save() {
  local k v tmp
  mkdir -p "$BIP_HOME"
  tmp="$(mktemp "$BIP_HOME/.bip.conf.XXXXXX")"
  {
    echo "# bip-home settings. Change them with the bip command (bip access ..., bip config ...)."
    for k in $CONF_KEYS; do
      v="CONF_$k"; printf 'CONF_%s=%q\n' "$k" "${!v}"
    done
  } >"$tmp"
  chmod 600 "$tmp"; mv "$tmp" "$CONF_FILE"
}

has_app()    { case " $CONF_APPS " in *" $1 "*) return 0 ;; esac; return 1; }
has_access() { case " $CONF_ACCESS " in *" $1 "*) return 0 ;; esac; return 1; }
list_add()   { case " $1 " in *" $2 "*) printf '%s' "$1" ;; *) printf '%s' "${1:+$1 }$2" ;; esac; }
list_del()   { local out="" x; for x in $1; do [ "$x" = "$2" ] || out="${out:+$out }$x"; done; printf '%s' "$out"; }

cname() { printf '%s%s' "$CONF_PREFIX" "$1"; }   # container name

# ---------------------------------------------------------------------------------------------
# Secrets: generated once with openssl, kept in secrets/secrets.env (mode 600), never printed.
# ---------------------------------------------------------------------------------------------
gen_hex()    { openssl rand -hex "${1:-32}"; }
gen_alnum()  { openssl rand -base64 64 | tr -dc 'A-Za-z0-9' | head -c "${1:-32}"; }
gen_b64()    { openssl rand -base64 "${1:-32}"; }

secret_get() {
  local name="$1"
  [ -f "$SECRETS_FILE" ] || return 0
  sed -n "s/^${name}=//p" "$SECRETS_FILE" | tail -n 1
}

secret_set() {
  local name="$1" value="$2" tmp
  mkdir -p "$(dirname "$SECRETS_FILE")"; chmod 700 "$(dirname "$SECRETS_FILE")"
  touch "$SECRETS_FILE"; chmod 600 "$SECRETS_FILE"
  tmp="$(mktemp "$SECRETS_FILE.XXXXXX")"
  grep -v "^${name}=" "$SECRETS_FILE" >"$tmp" || true
  printf '%s=%s\n' "$name" "$value" >>"$tmp"
  chmod 600 "$tmp"; mv "$tmp" "$SECRETS_FILE"
}

# secret NAME generator-command...  -> prints the secret, creating it the first time
secret() {
  local name="$1"; shift
  local v; v="$(secret_get "$name")"
  if [ -z "$v" ]; then v="$("$@")"; secret_set "$name" "$v"; fi
  printf '%s' "$v"
}

# ---------------------------------------------------------------------------------------------
# HTTP (curl). Secret headers go through a temporary 600 file, never the command line.
# http METHOD URL [JSON_BODY] [HEADER_LINE...]  -> sets HTTP_CODE and HTTP_BODY
# ---------------------------------------------------------------------------------------------
HTTP_CODE=""; HTTP_BODY=""
http() {
  local method="$1" url="$2" body="${3:-}"; shift 3 2>/dev/null || shift $#
  local hdr out
  hdr="$(mktemp)"; chmod 600 "$hdr"
  printf 'Accept: application/json\n' >"$hdr"
  [ -n "$body" ] && printf 'Content-Type: application/json\n' >>"$hdr"
  local h; for h in "$@"; do printf '%s\n' "$h" >>"$hdr"; done
  if [ -n "$body" ]; then
    out="$(printf '%s' "$body" | curl -sS -m 60 -X "$method" -H @"$hdr" --data-binary @- -w '\n%{http_code}' "$url" 2>/dev/null || printf '\n000')"
  else
    out="$(curl -sS -m 60 -X "$method" -H @"$hdr" -w '\n%{http_code}' "$url" 2>/dev/null || printf '\n000')"
  fi
  rm -f "$hdr"
  HTTP_CODE="${out##*$'\n'}"
  HTTP_BODY="${out%$'\n'*}"
}

# wait_http URL [seconds] [HEADER_LINE] -> 0 when the URL answers 2xx
wait_http() {
  local url="$1" secs="${2:-300}" h="${3:-}" i=0
  while [ "$i" -lt "$secs" ]; do
    if [ -n "$h" ]; then http GET "$url" "" "$h"; else http GET "$url" ""; fi
    case "$HTTP_CODE" in 2*) return 0 ;; esac
    sleep 5; i=$((i + 5))
  done
  return 1
}

# ---------------------------------------------------------------------------------------------
# JSON with python3 (present on Ubuntu/Debian; the installer adds it if missing).
# json_get 'python expression on d' <<<"$json"     e.g. json_get 'd["accessToken"]'
# ---------------------------------------------------------------------------------------------
json_get() {
  python3 -c 'import json,sys
d=json.load(sys.stdin)
v=eval(sys.argv[1],{"d":d})
print(v if not isinstance(v,(dict,list,bool)) and v is not None else json.dumps(v))' "$1"
}

# json_obj key value key value ... -> compact JSON object of strings ("@true"/"@false"/"@[..]" raw)
json_obj() {
  python3 -c 'import json,sys
a=sys.argv[1:]; o={}
for i in range(0,len(a),2):
    v=a[i+1]
    o[a[i]]=json.loads(v[1:]) if v.startswith("@") else v
print(json.dumps(o))' "$@"
}

# ---------------------------------------------------------------------------------------------
# Docker
# ---------------------------------------------------------------------------------------------
dc() { docker compose -p "$CONF_PROJECT" -f "$BIP_HOME/docker-compose.yml" --project-directory "$BIP_HOME" "$@"; }
dc_immich() { docker compose -p immich -f "$BIP_HOME/immich/docker-compose.yml" -f "$BIP_HOME/immich/docker-compose.override.yml" --project-directory "$BIP_HOME/immich" "$@"; }

container_running() { [ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null)" = true ]; }
container_health()  {
  local j; j="$(docker inspect -f '{{json .State.Health}}' "$1" 2>/dev/null)" || { echo missing; return 0; }
  case "$j" in null|"") echo none ;; *) printf '%s' "$j" | json_get 'd.get("Status","none")' ;; esac
}

# ---------------------------------------------------------------------------------------------
# Machine facts
# ---------------------------------------------------------------------------------------------
lan_ip_detect() {
  local ip
  ip="$(ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p' | head -n1)"
  [ -n "$ip" ] || ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
  printf '%s' "$ip"
}
mem_gb()  { awk '/MemTotal/ {printf "%d", ($2/1024/1024)+0.5}' /proc/meminfo; }
free_gb() { df -Pk "$1" 2>/dev/null | awk 'NR==2 {printf "%d", $4/1024/1024}'; }

# URL helpers: https://host[:port] without ":443"
https_url() { if [ "${2:-443}" = 443 ]; then printf 'https://%s' "$1"; else printf 'https://%s:%s' "$1" "$2"; fi; }
