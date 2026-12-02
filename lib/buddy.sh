# shellcheck shell=bash
# bip-home: "Back up at a friend's" (backup buddies). For everyone: docs/buddy.md.
#
# Two households with Bip boxes keep an ENCRYPTED copy of each other's photos and backups.
#
#   Your side (the owner):  bip buddy join | backup | check | status | kit | restore | cleanup | leave
#     restic (container restic/restic) encrypts and deduplicates HERE. The repository password is made
#     here, kept in secrets/buddy/ (mode 600) and in the printed recovery kit, and never sent anywhere.
#   Your friend's side:     bip buddy invite | allow-cleanup | remove
#     one restic rest-server container per buddy: --append-only (nothing can be deleted or overwritten
#     from the network), --private-repos (each login sees only its own folder), --max-size (the space you
#     agreed on), its own random login (the htpasswd keeps only a hash). It only ever receives ciphertext.
#
# Reached through Tailscale (the friend shares their box with you), the friend's own domain (Cloudflare
# Tunnel, one path per buddy on backup.<domain>), or the home network (HTTPS with a pinned certificate).
# Never prints a password unless asked for the kit; restic output goes through buddy_redact.

RESTIC_IMAGE="restic/restic:0.18.1"
REST_SERVER_IMAGE="restic/rest-server:0.14.0"
BUDDY_INVITE_DAYS=7                                 # an unused invite is removed after this
BUDDY_ALPHABET='abcdefghjkmnpqrstuvwxyz23456789'    # no 0/o, 1/l/i: easy to read on paper
BUDDY_KEEP="--keep-daily 7 --keep-weekly 8 --keep-monthly 24 --keep-yearly 10"

buddy_dir()  { printf '%s/buddy' "$BIP_HOME"; }
buddy_sdir() { printf '%s/secrets/buddy' "$BIP_HOME"; }
buddy_mkdirs() {
  mkdir -p "$(buddy_dir)/to" "$(buddy_dir)/hosted" "$(buddy_dir)/cache" "$(buddy_sdir)"
  chmod 700 "$(buddy_dir)" "$BIP_HOME/secrets" "$(buddy_sdir)"
}
now_s() { date +%s; }

# ---------------------------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------------------------
# A password that can be read on paper: groups of 5 from BUDDY_ALPHABET (about 4.95 bits each).
buddy_gen_pw() { # length
  local n="${1:-30}" s=""
  while [ "${#s}" -lt "$n" ]; do s="$s$(openssl rand -base64 120 | tr -dc "$BUDDY_ALPHABET")"; done
  printf '%s' "${s:0:$n}" | sed 's/.\{5\}/&-/g; s/-$//'
}

# "Sam & Co" -> "sam-co": the login on the friend's box, and file names here.
buddy_slug() {
  local s
  s="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9]\{1,\}/-/g; s/^-*//' | cut -c1-24 | sed 's/-*$//')"
  [ "${#s}" -ge 2 ] || s="buddy${s}"
  printf '%s' "$s"
}

# KEY=value files (mode 600, written atomically). Values are shell-quoted; read back with `.`.
kv_write() { # file VAR...
  local f="$1" tmp v; shift
  mkdir -p "$(dirname "$f")"
  tmp="$(mktemp "$f.XXXXXX")"
  for v in "$@"; do printf '%s=%q\n' "$v" "${!v-}"; done >"$tmp"
  chmod 600 "$tmp"; mv "$tmp" "$f"
}

# Replace the passwords of buddy <id> (or the ones in the B_ variables) with [hidden].
buddy_redact() {
  local a="${B_PASS:-}" b="${B_REPO_PW:-}"
  sed -e "${a:+s/$a/[hidden]/g}" -e "${b:+s/$b/[hidden]/g}" -e 's#\(rest:https\?://\)[^/@ ]*@#\1[hidden]@#g'
}

buddy_host_of() { local h="${1#https://}"; h="${h%%/*}"; case "$h" in \[*) h="${h%%]*}]" ;; *) h="${h%%:*}" ;; esac; printf '%s' "$h"; }
buddy_port_of() { local h="${1#https://}"; h="${h%%/*}"; case "$h" in *:[0-9]*) printf '%s' "${h##*:}" ;; *) printf 443 ;; esac; }
is_ip() { case "$1" in *[!0-9.]*|"") return 1 ;; *.*.*.*) return 0 ;; esac; return 1; }

days_ago() { # epoch -> whole days (0 if unknown)
  local t="${1:-0}"; [ "$t" -gt 0 ] 2>/dev/null || { echo 0; return; }
  echo $(( ($(now_s) - t) / 86400 ))
}
when() { # epoch -> "5 h ago" / "3 days ago" / "never"
  local t="${1:-0}" s
  [ "$t" -gt 0 ] 2>/dev/null || { echo never; return; }
  s=$(( $(now_s) - t ))
  if [ "$s" -lt 3600 ]; then echo "$(( s / 60 + 1 )) min ago"
  elif [ "$s" -lt 172800 ]; then echo "$(( s / 3600 )) h ago"
  else echo "$(( s / 86400 )) days ago"; fi
}
gb() { awk -v b="${1:-0}" 'BEGIN { printf (b >= 1e10 ? "%.0f GB" : "%.1f GB"), b / 1e9 }'; }

# ---------------------------------------------------------------------------------------------
# Codes. Invite (friend -> you):  bipbuddy1.<base64url JSON>
#   {"v":1, "a": "https://host[:port]", "u": login, "p": password, "q": GB, "n": the friend's name,
#    "m": "tailscale|domain|lan", "fp": SHA-256 of the certificate (home network only), "e": expiry}
# Recovery kit (yours only):        bipkit1.<base64url JSON>  the same + "r": repository password.
# Parsing checks every field and prints `B_X='...'` lines (shell-quoted) for eval.
# ---------------------------------------------------------------------------------------------
buddy_code_make() { # prefix ; values in B_ADDRESS B_USER B_PASS B_QUOTA_GB B_LABEL B_MODE B_FP B_EXPIRES [B_REPO_PW]
  BUDDY_P="$B_PASS" BUDDY_R="${B_REPO_PW:-}" python3 -c '
import base64, json, os, sys
pre, a, u, q, n, m, fp, e = sys.argv[1:9]
d = {"v": 1, "a": a, "u": u, "p": os.environ["BUDDY_P"], "q": int(q), "n": n, "m": m}
if fp: d["fp"] = fp
if int(e or 0): d["e"] = int(e)
if os.environ.get("BUDDY_R"): d["r"] = os.environ["BUDDY_R"]
print(pre + base64.urlsafe_b64encode(json.dumps(d, separators=(",", ":")).encode()).decode().rstrip("="))
' "$1" "$B_ADDRESS" "$B_USER" "$B_QUOTA_GB" "$B_LABEL" "$B_MODE" "${B_FP:-}" "${B_EXPIRES:-0}"
}

# BUDDY_CODE (env) -> B_ lines on stdout, or a plain-words error on stderr (exit 2).
# $1 = bipbuddy1 (invite) or bipkit1 (recovery kit).
buddy_code_parse() {
  python3 -c '
import base64, json, os, re, shlex, sys, time
kind = sys.argv[1]
def fail(msg):
    print(msg, file=sys.stderr); sys.exit(2)
text = re.sub(r"\s+", "", os.environ.get("BUDDY_CODE", ""))
m = re.search(re.escape(kind) + r"\.([A-Za-z0-9_-]+)", text)
if not m:
    fail("That is not a backup-buddy code (it starts with bipbuddy1.)." if kind == "bipbuddy1"
         else "No recovery code found (the line that starts with bipkit1. on your recovery kit).")
raw = m.group(1)
try:
    d = json.loads(base64.urlsafe_b64decode(raw + "=" * (-len(raw) % 4)))
    assert isinstance(d, dict)
except Exception:
    fail("The code is incomplete or damaged: copy it again, all of it.")
if d.get("v") != 1:
    fail("This code is from a newer bip-home: update this box first (bip update).")
s = lambda k: d.get(k) if isinstance(d.get(k), str) else ""
a, u, p, n, mode, fp, r = s("a"), s("u"), s("p"), s("n"), s("m"), s("fp"), s("r")
q, e = d.get("q"), d.get("e", 0)
if not re.fullmatch(r"https://(\[[0-9a-f:]+\]|[A-Za-z0-9.-]{1,253})(:[0-9]{1,5})?", a): fail("The code has a wrong address.")
if not re.fullmatch(r"[a-z0-9][a-z0-9-]{1,30}", u): fail("The code has a wrong login.")
if not re.fullmatch(r"[a-z0-9-]{20,80}", p): fail("The code has a wrong password.")
if not isinstance(q, int) or not 1 <= q <= 100000: fail("The code has a wrong amount of space.")
if not re.fullmatch(r"[^\x00-\x1f\x7f<>\"`\\$;|&{}]{1,40}", n): fail("The code has a wrong name.")
if mode not in ("tailscale", "domain", "lan"): fail("The code has a wrong way to connect.")
if fp and not re.fullmatch(r"[0-9a-f]{64}", fp): fail("The code has a wrong certificate fingerprint.")
if mode == "lan" and not fp: fail("A home-network code needs the certificate fingerprint.")
if not isinstance(e, int): fail("The code has a wrong date.")
if kind == "bipkit1" and not re.fullmatch(r"[a-z0-9-]{20,80}", r): fail("The recovery code has no repository password.")
now = int(os.environ.get("BUDDY_NOW") or time.time())
if kind == "bipbuddy1" and e and e < now:
    fail("This code has expired (they work for 7 days): ask your friend for a new one (bip buddy invite).")
out = {"B_ADDRESS": a, "B_USER": u, "B_PASS": p, "B_QUOTA_GB": str(q), "B_LABEL": n, "B_MODE": mode, "B_FP": fp,
       "B_EXPIRES": str(e)}
if kind == "bipkit1": out["B_REPO_PW"] = r
for k, v in out.items(): print(k + "=" + shlex.quote(v))
' "$1"
}

# ---------------------------------------------------------------------------------------------
# Your side: configuration and state. One buddy = one id (from the friend's name).
#   buddy/to/<id>.conf    B_LABEL B_MODE B_ADDRESS B_USER B_QUOTA_GB B_FP B_JOINED
#   buddy/to/<id>.state   S_LAST_OK S_LAST_TRY S_LAST_ERROR S_FIRST_FAIL S_SIZE S_SNAPSHOTS S_LAST_CHECK S_CHECK_OK S_KIT_AT
#   secrets/buddy/to-<id>/  rest.env (login), password (repository), ca.crt (home network only)
# ---------------------------------------------------------------------------------------------
B_VARS="B_ID B_LABEL B_MODE B_ADDRESS B_USER B_QUOTA_GB B_FP B_JOINED"
S_VARS="S_LAST_OK S_LAST_TRY S_LAST_ERROR S_FIRST_FAIL S_SIZE S_SNAPSHOTS S_LAST_CHECK S_CHECK_OK S_KIT_AT"
buddy_ids() { local f; for f in "$(buddy_dir)"/to/*.conf; do [ -f "$f" ] && basename "$f" .conf; done; return 0; }
buddy_load() { # id
  local v f
  for v in $B_VARS $S_VARS B_PASS B_REPO_PW; do printf -v "$v" '%s' ""; done
  f="$(buddy_dir)/to/$1.conf"; [ -f "$f" ] || die "No backup at a friend's called '$1' (bip buddy status)."
  # shellcheck source=/dev/null
  . "$f"
  # shellcheck source=/dev/null
  [ -f "$(buddy_dir)/to/$1.state" ] && . "$(buddy_dir)/to/$1.state"
  B_ID="$1"
  [ -f "$(buddy_sdir)/to-$1/rest.env" ] && B_PASS="$(sed -n 's/^RESTIC_REST_PASSWORD=//p' "$(buddy_sdir)/to-$1/rest.env")"
  [ -f "$(buddy_sdir)/to-$1/password" ] && B_REPO_PW="$(cat "$(buddy_sdir)/to-$1/password")"
  return 0
}
buddy_save_state() { # id  (S_ vars)
  # shellcheck disable=SC2086
  kv_write "$(buddy_dir)/to/$1.state" $S_VARS
}

# docker run arguments for restic (up to the image) -> BUDDY_DARGS. Least privilege: no capabilities
# (callers add DAC_READ_SEARCH to read the photos, CHOWN... to restore), no-new-privileges, low CPU
# weight, the login and repository password as files/env from secrets/, never on the command line.
buddy_client_args() { # secret-dir cache-dir
  local sd="$1" cache="$2" host ip
  mkdir -p "$cache"; chmod 700 "$cache"
  BUDDY_DARGS=(--rm --name "$(cname "buddycopy-${B_ID:-restore}")" --label com.centurylinklabs.watchtower.enable=false
    --cap-drop ALL --security-opt no-new-privileges:true --memory 1g --pids-limit 256 --cpu-shares 128
    --network "${CONF_BUDDY_CLIENT_NET:-bridge}"
    --env-file "$sd/rest.env" -e RESTIC_PASSWORD_FILE=/run/buddy/password
    -e "RESTIC_REPOSITORY=rest:$B_ADDRESS/$B_USER/" -e RESTIC_CACHE_DIR=/cache -e "TZ=${CONF_TZ:-UTC}"
    -v "$sd:/run/buddy:ro" -v "$cache:/cache")
  [ -f "$sd/ca.crt" ] && BUDDY_DARGS+=(-e RESTIC_CACERT=/run/buddy/ca.crt)
  # bip runs as root on a box; without root (tests, BIP_ALLOW_USER=1) restic runs as the same user.
  [ "$(id -u)" = 0 ] || BUDDY_DARGS+=(--user "$(id -u):$(id -g)")
  # Tailscale (MagicDNS) and .local names don't resolve inside containers: resolve them here.
  host="$(buddy_host_of "$B_ADDRESS")"
  if [ "$B_MODE" != domain ] && ! is_ip "$host"; then
    ip="$(getent ahostsv4 "$host" 2>/dev/null | awk 'NR==1 {print $1}')"
    [ -n "$ip" ] || ip="$( { ts_allowed && tailscale ip -4 "$host"; } 2>/dev/null | head -n1)"
    [ -n "$ip" ] && BUDDY_DARGS+=(--add-host "$host:$ip")
  fi
  return 0
}

# restic in a container, at low priority, output passed through buddy_redact. Returns restic's status.
# BUDDY_EXTRA: more docker arguments (mounts, capabilities).
BUDDY_EXTRA=()
buddy_restic_in() { # secret-dir cache-dir restic-args...
  local sd="$1" cache="$2" rcf rc; shift 2
  buddy_client_args "$sd" "$cache"
  rcf="$(mktemp)"
  { docker run "${BUDDY_DARGS[@]}" "${BUDDY_EXTRA[@]}" --entrypoint nice "$RESTIC_IMAGE" -n 19 ionice -c 3 restic "$@" 2>&1 \
      && echo 0 >"$rcf" || echo "$?" >"$rcf"; } | buddy_redact
  rc="$(cat "$rcf" 2>/dev/null)"; rm -f "$rcf"
  return "${rc:-1}"
}
buddy_restic() { local id="$1"; shift; buddy_restic_in "$(buddy_sdir)/to-$id" "$(buddy_dir)/cache/$id" "$@"; }
# Same, stdout only (JSON), stderr redacted.
buddy_restic_out() { # id restic-args...
  local id="$1"; shift
  buddy_client_args "$(buddy_sdir)/to-$id" "$(buddy_dir)/cache/$id"
  docker run "${BUDDY_DARGS[@]}" --entrypoint restic "$RESTIC_IMAGE" "$@" 2> >(buddy_redact >&2)
}

# What went wrong, in plain words, from restic's output.
buddy_reason() { # log-file
  if grep -qiE 'connection refused|no such host|i/o timeout|deadline exceeded|no route to host|network is unreachable|dial tcp|EOF' "$1"; then echo unreachable
  elif grep -qiE 'unexpected HTTP response \((401|403)\)|unauthorized' "$1" && grep -qiE 'delete|remove' "$1"; then echo addonly
  elif grep -qiE '401|unauthorized' "$1"; then echo login
  elif grep -qiE '507|413|insufficient storage|too large|no space' "$1"; then echo full
  elif grep -qiE 'wrong password|no key found' "$1"; then echo key
  elif grep -qiE 'x509|certificate' "$1"; then echo certificate
  else echo other; fi
}
buddy_reason_text() { # reason label
  case "$1" in
    unreachable) echo "$2's box couldn't be reached (is it on, and connected?)." ;;
    login) echo "$2's box refused the login (did they remove your space?)." ;;
    full) echo "The space $2 gave you is full." ;;
    key) echo "The repository password doesn't match (secrets/buddy changed?)." ;;
    certificate) echo "$2's box has a different certificate than when you joined." ;;
    addonly) echo "$2's box keeps your copy add-only: old versions can't be removed without their OK." ;;
    *) echo "The copy to $2's box failed (details: /var/log/bip-home-buddy.log)." ;;
  esac
}

# The home-network store has its own certificate: fetch it and check it is the one in the code.
buddy_fetch_cert() { # address fingerprint out-file
  local host port pem fp
  host="$(buddy_host_of "$1")"; port="$(buddy_port_of "$1")"
  pem="$(openssl s_client -connect "$host:$port" -servername "$host" </dev/null 2>/dev/null | openssl x509 -outform PEM 2>/dev/null)" \
    || { bad "Couldn't reach $host:$port (same home network? is the friend's box on?)"; return 1; }
  fp="$(printf '%s\n' "$pem" | openssl x509 -outform DER | openssl dgst -sha256 -r | cut -d' ' -f1)"
  [ "$fp" = "$2" ] || { bad "The box at $host:$port has a different certificate than the code says: stopped (wrong box, or ask for a new code)."; return 1; }
  printf '%s\n' "$pem" >"$3"; chmod 600 "$3"
}

# ---------------------------------------------------------------------------------------------
# bip buddy join <code>
# ---------------------------------------------------------------------------------------------
buddy_join() {
  local code="${BIP_BUDDY_CODE:-}" label="" id sd log out
  while [ $# -gt 0 ]; do
    case "$1" in
      --name) label="${2:-}"; shift 2 ;;
      -*) die "Usage: bip buddy join <code> [--name \"Alex\"]" ;;
      *) code="$1"; shift ;;
    esac
  done
  [ -n "$code" ] || ask_secret code "Paste the code your friend gave you (it starts with bipbuddy1.)"
  out="$(BUDDY_CODE="$code" buddy_code_parse bipbuddy1)" || die "Not set up."
  eval "$out"
  [ -n "$label" ] && B_LABEL="$label"
  printf '%s' "$B_LABEL" | grep -qE '^[^<>"`\\$;|&{}]{1,40}$' || die "Use a name of 1 to 40 letters."
  id="$(buddy_slug "$B_LABEL")"; B_ID="$id"
  buddy_mkdirs
  [ -f "$(buddy_dir)/to/$id.conf" ] && die "You already back up at $B_LABEL's. Another friend with the same name? Add --name \"$B_LABEL 2\"."
  step "Back up at $B_LABEL's: setting up"
  sd="$(buddy_sdir)/to-$id"; rm -rf "$sd"; mkdir -p "$sd"; chmod 700 "$sd"
  B_REPO_PW="$(buddy_gen_pw 30)"
  ( umask 077
    printf 'RESTIC_REST_USERNAME=%s\nRESTIC_REST_PASSWORD=%s\n' "$B_USER" "$B_PASS" >"$sd/rest.env"
    printf '%s' "$B_REPO_PW" >"$sd/password" )
  if [ "$B_MODE" = lan ]; then
    buddy_fetch_cert "$B_ADDRESS" "$B_FP" "$sd/ca.crt" || { rm -rf "$sd"; die "Not set up."; }
    ok "The friend's box is the one in the code (certificate checked)."
  fi
  log="$(mktemp)"
  if ! buddy_restic_in "$sd" "$(buddy_dir)/cache/$id" init >"$log" 2>&1; then
    sed 's/^/    /' "$log" >&2
    if grep -qiE 'already|config file already exists' "$log"; then
      rm -rf "$sd" "$(buddy_dir)/cache/$id" "$log"; die "This code was already used. Ask $B_LABEL for a new one (bip buddy invite)."
    fi
    local r; r="$(buddy_reason "$log")"; rm -rf "$sd" "$(buddy_dir)/cache/$id" "$log"
    case "$r" in
      unreachable) [ "$B_MODE" = tailscale ] && warn "Tailscale: did you accept $B_LABEL's shared box (docs/buddy.md, step 2)? Is this box signed in to your own Tailscale account?"
        die "$(buddy_reason_text "$r" "$B_LABEL")" ;;
      *) die "$(buddy_reason_text "$r" "$B_LABEL")" ;;
    esac
  fi
  rm -f "$log"
  ok "Encrypted repository made at $B_LABEL's (only this box has its password)."
  # shellcheck disable=SC2034
  B_JOINED="$(now_s)"
  # shellcheck disable=SC2086
  kv_write "$(buddy_dir)/to/$id.conf" $B_VARS
  local v; for v in $S_VARS; do printf -v "$v" '%s' ""; done
  buddy_save_state "$id"
  buddy_kit_write "$id" "$(buddy_dir)/recovery-kit-$id.html"
  backup_install_cron
  emit buddy_joined "$id"
  say ""
  ok "Done. Your photos and backups will be copied to $B_LABEL's box every night (after the 3:30 backup)."
  say "  First copy now (can take hours or days for many photos; it goes on where it stopped): ${C_B}bip buddy backup${C_0}"
  say "  ${C_B}Print your recovery kit now${C_0}: without it, nobody can open this copy if this box is lost."
  say "  It is in $(buddy_dir)/recovery-kit-$id.html (or on the admin page: Backups > Get my recovery kit)."
}

# ---------------------------------------------------------------------------------------------
# bip buddy backup [id] / nightly / check
# ---------------------------------------------------------------------------------------------
# The newest local backup (bip backup), unpacked (and the database dump un-gzipped) so restic can
# deduplicate it from one night to the next.
buddy_stage() { # dir
  local d="$1" tar
  rm -rf "$d"; mkdir -p "$d"; chmod 700 "$d"
  tar="$(find "$CONF_BACKUP_DIR" -maxdepth 1 -name 'bip-home-*.tar.gz' -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -n1 | cut -d' ' -f2-)"
  [ -n "$tar" ] || { warn "No local backup to copy yet (bip backup): only the photos are copied."; return 0; }
  tar xzf "$tar" -C "$d" || { warn "The local backup $tar couldn't be read: only the photos are copied."; return 0; }
  [ -f "$d/immich-db.sql.gz" ] && gunzip -f "$d/immich-db.sql.gz"
  basename "$tar" >"$d/FROM"
  local age; age="$(days_ago "$(stat -c %Y "$tar")")"
  [ "$age" -ge 2 ] && warn "The newest local backup is $age days old (bip doctor)."
  return 0
}

buddy_backup_once() { # id -> 0 when a snapshot was saved
  local id="$1" stage log rc=0 kb paths
  buddy_load "$id"
  stage="$(buddy_dir)/staging-$id"
  buddy_stage "$stage"
  BUDDY_EXTRA=(--cap-add DAC_READ_SEARCH -v "$stage:/bip/settings:ro")
  paths=(/bip/settings)
  if [ -d "$CONF_PHOTOS_DIR" ]; then BUDDY_EXTRA+=(-v "$CONF_PHOTOS_DIR:/bip/photos:ro"); paths+=(/bip/photos); fi
  kb="${CONF_BUDDY_UPLOAD_KBPS:-0}"
  local lim=(); [ "$kb" -gt 0 ] 2>/dev/null && lim=(--limit-upload "$kb")
  log="$(mktemp)"
  S_LAST_TRY="$(now_s)"
  # Thumbnails and transcoded videos are made again by Immich: not copied.
  buddy_restic "$id" backup --host bip-home --tag bip-home "${lim[@]}" --exclude-caches \
    --exclude /bip/photos/thumbs --exclude /bip/photos/encoded-video "${paths[@]}" 2>&1 | tee "$log" || rc=$?
  rm -rf "$stage"; BUDDY_EXTRA=()
  if [ "$rc" = 0 ]; then
    S_LAST_OK="$S_LAST_TRY"; S_LAST_ERROR=""; S_FIRST_FAIL=""
    local st; st="$(buddy_restic_out "$id" stats --mode raw-data --json 2>/dev/null | json_get 'd.get("total_size",0)' 2>/dev/null || true)"
    [ -n "$st" ] && S_SIZE="$st"
    st="$(buddy_restic_out "$id" snapshots --json 2>/dev/null | json_get 'len(d)' 2>/dev/null || true)"
    [ -n "$st" ] && S_SNAPSHOTS="$st"
  else
    S_LAST_ERROR="$(buddy_reason "$log")"; S_FIRST_FAIL="${S_FIRST_FAIL:-$S_LAST_TRY}"
  fi
  rm -f "$log"
  buddy_save_state "$id"
  return "$rc"
}

# One run at a time per buddy (a first copy can take days; the next night just skips).
buddy_locked() { # id command...
  local id="$1"; shift
  mkdir -p "$(buddy_dir)"
  ( flock -n 9 || { warn "A copy to this friend is already running: skipped."; exit 75; }; "$@" ) 9>"$(buddy_dir)/.lock-$id"
}

buddy_backup_retry() { # id
  local id="$1" d
  buddy_backup_once "$id" && return 0
  for d in ${BIP_BUDDY_RETRY:-300 1200 3600}; do
    [ "$S_LAST_ERROR" = full ] || [ "$S_LAST_ERROR" = key ] && return 1   # waiting won't help
    say "  Trying again in $(( d / 60 )) min..."; sleep "$d"
    buddy_backup_once "$id" && return 0
  done
  return 1
}

buddy_check_once() { # id [full]
  local id="$1" sub kb lim=() rc=0
  buddy_load "$id"
  sub="--read-data-subset=$(( ($(now_s) / 604800) % 52 + 1 ))/52"   # a different 1/52 of the data each week
  [ "${2:-}" = full ] && sub="--read-data"
  kb="${CONF_BUDDY_DOWNLOAD_KBPS:-0}"; [ "$kb" -gt 0 ] 2>/dev/null && lim=(--limit-download "$kb")
  buddy_restic "$id" check "$sub" "${lim[@]}" || rc=$?
  buddy_load "$id"
  S_LAST_CHECK="$(now_s)"; if [ "$rc" = 0 ]; then S_CHECK_OK=1; else S_CHECK_OK=0; fi
  buddy_save_state "$id"
  return "$rc"
}

buddy_backup_cmd() { # [id] [--quiet]
  local ids id fails=0
  ids="$(buddy_pick "${1:-}")"
  for id in $ids; do
    buddy_load "$id"
    step "Copy to $B_LABEL's box (encrypted)"
    if buddy_locked "$id" buddy_backup_once "$id"; then
      buddy_load "$id"; ok "Copied. $(gb "${S_SIZE:-0}") of $B_QUOTA_GB GB used at $B_LABEL's."
    else
      buddy_load "$id"; bad "$(buddy_reason_text "${S_LAST_ERROR:-other}" "$B_LABEL")"; fails=$((fails + 1))
    fi
  done
  [ "$fails" = 0 ]
}

buddy_check_cmd() { # [id] [--full]
  local id ids full="" fails=0 a
  for a in "$@"; do [ "$a" = --full ] && full=full; done
  ids="$(buddy_pick "$( [ "${1:-}" != --full ] && echo "${1:-}")")"
  for id in $ids; do
    buddy_load "$id"
    step "Checking your copy at $B_LABEL's (reads part of it back and verifies it)"
    if buddy_locked "$id" buddy_check_once "$id" "$full"; then ok "Your copy at $B_LABEL's is complete and readable."
    else bad "The check found a problem with your copy at $B_LABEL's: run bip buddy check --full, or ask for help."; fails=$((fails + 1)); fi
  done
  [ "$fails" = 0 ]
}

# Cron, every night after `bip backup`: copy (with retries), and a weekly partial check.
buddy_nightly() {
  local id
  for id in $(buddy_ids); do
    buddy_load "$id"
    say "$(date '+%F %T') copy to $B_LABEL's"
    if buddy_locked "$id" buddy_backup_retry "$id"; then
      buddy_load "$id"
      if [ $(( $(now_s) - ${S_LAST_CHECK:-0} )) -ge $(( ${CONF_BUDDY_CHECK_DAYS:-7} * 86400 - 3600 )) ]; then
        say "$(date '+%F %T') weekly check"
        buddy_locked "$id" buddy_check_once "$id" || true
      fi
    fi
  done
  buddy_store_sync --quiet || true
  return 0
}

buddy_pick() { # [id] -> ids (all when empty)
  if [ -n "${1:-}" ]; then
    [ -f "$(buddy_dir)/to/$1.conf" ] || die "No backup at a friend's called '$1' (bip buddy status)."
    echo "$1"
  else
    local ids; ids="$(buddy_ids)"
    [ -n "$ids" ] || die "You don't back up at a friend's yet. Ask a friend for a code (bip buddy invite on their box), then: bip buddy join <code>"
    echo "$ids"
  fi
}

# Plain-words warnings for one buddy (one per line). Used by status, the admin page and bip doctor.
buddy_warnings() { # id
  local id="$1" d
  buddy_load "$id"
  if [ -z "$S_LAST_OK" ]; then
    if [ -n "$S_LAST_TRY" ] && [ -n "$S_LAST_ERROR" ]; then buddy_reason_text "$S_LAST_ERROR" "$B_LABEL"
    elif [ "$(days_ago "$B_JOINED")" -ge 2 ]; then echo "The first copy to $B_LABEL's hasn't finished yet."; fi
  else
    d="$(days_ago "$S_LAST_OK")"
    if [ "$d" -ge 2 ]; then
      if [ "$S_LAST_ERROR" = unreachable ]; then echo "$B_LABEL's box hasn't been reachable for $d days."
      else echo "No copy at $B_LABEL's for $d days. $( [ -n "$S_LAST_ERROR" ] && buddy_reason_text "$S_LAST_ERROR" "$B_LABEL")"; fi
    fi
  fi
  if [ -n "$S_SIZE" ] && [ "$B_QUOTA_GB" -gt 0 ] 2>/dev/null; then
    local pct=$(( S_SIZE / (B_QUOTA_GB * 10000000) ))
    [ "$pct" -ge 85 ] && echo "Your copy uses $pct% of the space $B_LABEL gave you: ask them for more, or for a clean-up (docs/buddy.md)."
  fi
  if [ -n "$S_LAST_OK" ]; then
    if [ "$S_CHECK_OK" = 0 ]; then echo "The last check of your copy at $B_LABEL's found a problem: bip buddy check --full"
    elif [ -z "$S_LAST_CHECK" ] && [ "$(days_ago "$S_LAST_OK")" -lt 2 ] && [ "$(days_ago "$B_JOINED")" -ge 8 ]; then echo "Your copy at $B_LABEL's was never checked: bip buddy check"
    elif [ -n "$S_LAST_CHECK" ] && [ "$(days_ago "$S_LAST_CHECK")" -ge 15 ]; then echo "Your copy at $B_LABEL's wasn't checked for $(days_ago "$S_LAST_CHECK") days: bip buddy check"; fi
  fi
  [ -n "$S_KIT_AT" ] || echo "No recovery kit yet: without it, nobody can open your copy if this box is lost (bip buddy kit)."
  return 0
}

# ---------------------------------------------------------------------------------------------
# Recovery kit: a printable page with everything needed to open the copy on a new box.
# ---------------------------------------------------------------------------------------------
buddy_kit_html() { # id -> HTML on stdout (has the passwords!)
  local id="$1" code qr="" fp_line=""
  buddy_load "$id"
  [ -n "$B_REPO_PW" ] || die "The repository password of '$id' is missing."
  code="$(B_EXPIRES=0 buddy_code_make bipkit1.)"
  command -v qrencode >/dev/null 2>&1 && qr="$(printf '%s' "$code" | qrencode -t SVG -m 2 -l M -o - 2>/dev/null | sed -n '/<svg/,$p')"
  [ -n "$B_FP" ] && fp_line="<tr><th>Certificate (home network)</th><td><code>$B_FP</code></td></tr>"
  cat <<EOF
<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>bip-home recovery kit - copy at $B_LABEL's</title>
<style>body{font:15px/1.5 system-ui,sans-serif;max-width:46em;margin:2em auto;padding:0 1em;color:#111}
code,.pw{font:15px ui-monospace,monospace;word-break:break-all}.pw{font-size:20px;letter-spacing:.05em}
table{border-collapse:collapse;width:100%}th,td{border:1px solid #999;padding:.4em;text-align:left;vertical-align:top}
.warn{border:2px solid #b00;padding:.6em 1em}.qr svg{width:220px;height:220px}</style></head><body>
<h1>Recovery kit: your photos at $B_LABEL's</h1>
<p class="warn"><b>Keep this page safe and private</b> (print it, store it with your important papers, not next to the box).
Without it, nobody (not you, not $B_LABEL, not the bip-home authors) can open your copy if your box is lost.
With it, anyone who can reach $B_LABEL's box can read your copy.</p>
<table>
<tr><th>Copy kept at</th><td>$B_LABEL's box</td></tr>
<tr><th>Address</th><td><code>$B_ADDRESS/$B_USER/</code> (via $B_MODE)</td></tr>
<tr><th>Login</th><td><code>$B_USER</code></td></tr>
<tr><th>Login password</th><td class="pw">$B_PASS</td></tr>
<tr><th>Repository password</th><td class="pw">$B_REPO_PW</td></tr>
$fp_line
<tr><th>Made</th><td>$(date '+%Y-%m-%d')</td></tr>
</table>
<h2>Restore on a new box</h2>
<ol>
<li>Install bip-home on the new computer (README), then reach $B_LABEL's box the same way as before
($B_MODE: for Tailscale, sign the new box in to your Tailscale account; $B_LABEL's shared box must be in it).</li>
<li>Run <code>sudo bip buddy restore</code> and answer the questions with the lines above (or save this file
on the box and run <code>sudo bip buddy restore --kit recovery-kit.html</code>).</li>
<li>It brings back your photos and a backup file of your settings and databases; follow the steps it prints
(docs/buddy.md, "Restore").</li>
</ol>
<p>The same, in one line (for <code>--kit</code>, or to scan):</p>
<p><code>$code</code></p>
<div class="qr">$qr</div>
<p><small>Encrypted with restic (AES-256). Experts can also use restic directly:
RESTIC_REPOSITORY=rest:https://LOGIN:LOGIN-PASSWORD@${B_ADDRESS#https://}/$B_USER/ and the repository password.</small></p>
</body></html>
EOF
}

buddy_kit_write() { # id file
  local id="$1" f="$2"
  ( umask 077; buddy_kit_html "$id" >"$f.tmp" ) && mv "$f.tmp" "$f" && chmod 600 "$f"
  buddy_load "$id"; S_KIT_AT="$(now_s)"; buddy_save_state "$id"
  ok "Recovery kit saved: $f (readable by root only)."
}

buddy_kit_cmd() { # [id] [--out FILE] [--stdout]
  local id="" out="" stdout=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --out) out="${2:-}"; shift 2 ;;
      --stdout) stdout=1; shift ;;
      -*) die "Usage: bip buddy kit [name] [--out FILE]" ;;
      *) id="$1"; shift ;;
    esac
  done
  local ids; ids="$(buddy_pick "$id")"
  [ "$(printf '%s\n' "$ids" | wc -l)" = 1 ] || die "Which friend? bip buddy kit <name>   ($(echo "$ids" | tr '\n' ' '))"
  id="$ids"
  if [ "$stdout" = 1 ]; then   # the admin page (after its password was typed again)
    buddy_kit_html "$id"
    buddy_load "$id"; S_KIT_AT="$(now_s)"; buddy_save_state "$id"
    return 0
  fi
  buddy_kit_write "$id" "${out:-$(buddy_dir)/recovery-kit-$id.html}"
  say "  Open it in a browser and ${C_B}print it${C_0} (or copy it to a USB stick you keep elsewhere)."
  say "  It holds the passwords to your copy: once printed, delete the file: rm ${out:-$(buddy_dir)/recovery-kit-$id.html}"
}

# ---------------------------------------------------------------------------------------------
# bip buddy restore: on a new (or the same) box, with the recovery kit.
# ---------------------------------------------------------------------------------------------
buddy_restore() {
  local kit="" to="" snap=latest list=0 out sd cache stamp
  while [ $# -gt 0 ]; do
    case "$1" in
      --kit) kit="${2:-}"; shift 2 ;;
      --to) to="${2:-}"; shift 2 ;;
      --snapshot) snap="${2:-}"; shift 2 ;;
      --list) list=1; shift ;;
      *) die "Usage: bip buddy restore [--kit FILE] [--list] [--snapshot ID] [--to FOLDER]" ;;
    esac
  done
  [ -z "$kit" ] || [ -f "$kit" ] || die "No file $kit"
  local code="${BIP_BUDDY_KIT:-}"
  [ -n "$kit" ] && code="$(grep -o 'bipkit1\.[A-Za-z0-9_-]*' "$kit" | head -n1)"
  if [ -n "$code" ]; then
    out="$(BUDDY_CODE="$code" buddy_code_parse bipkit1)" || die "Not restored."
    eval "$out"
  else
    say "Type the lines of your recovery kit (Enter after each)."
    ask B_ADDRESS "Address (https://...)" ""; B_ADDRESS="${B_ADDRESS%/}"; B_ADDRESS="${B_ADDRESS%/*}"
    ask B_USER "Login" ""
    ask_secret B_PASS "Login password (hidden)"
    ask_secret B_REPO_PW "Repository password (hidden)"
    ask B_FP "Certificate (home network only; else press Enter)" ""
    # shellcheck disable=SC2034
    B_LABEL="your friend"; B_MODE=tailscale; [ -n "$B_FP" ] && B_MODE=lan
    case "$B_ADDRESS" in *.ts.net*) ;; https://*) [ -z "$B_FP" ] && B_MODE=domain ;; *) die "The address starts with https://" ;; esac
  fi
  B_ID="restore"
  stamp="$(date +%Y%m%d-%H%M%S)"
  sd="$(buddy_sdir)/restore-$$"; cache="$(buddy_dir)/cache/restore-$$"
  buddy_mkdirs; mkdir -p "$sd"; chmod 700 "$sd"
  BUDDY_TMP_SD="$sd"; BUDDY_TMP_CACHE="$cache"   # globals: the trap runs after this function's locals are gone
  trap 'rm -rf "$BUDDY_TMP_SD" "$BUDDY_TMP_CACHE"' EXIT
  ( umask 077
    printf 'RESTIC_REST_USERNAME=%s\nRESTIC_REST_PASSWORD=%s\n' "$B_USER" "$B_PASS" >"$sd/rest.env"
    printf '%s' "$B_REPO_PW" >"$sd/password" )
  if [ -n "$B_FP" ]; then buddy_fetch_cert "$B_ADDRESS" "$B_FP" "$sd/ca.crt" || die "Not restored."; fi
  if [ "$list" = 1 ]; then
    step "Copies kept at $B_LABEL's"
    buddy_restic_in "$sd" "$cache" snapshots || die "Couldn't open the copy (address, login and passwords right? friend's box reachable?)."
    return 0
  fi
  to="${to:-$BIP_HOME/restore-$stamp}"
  case "$to" in /*) ;; *) die "--to needs a full path, like /mnt/big-disk/restore" ;; esac
  mkdir -p "$to"; chmod 700 "$to"
  step "Restoring the copy at $B_LABEL's ($snap) into $to"
  say "  Photos can take hours. It shows nothing while it works; leave it running."
  BUDDY_EXTRA=(--cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER -v "$to:/restore")
  buddy_restic_in "$sd" "$cache" restore "$snap" --target /restore || { BUDDY_EXTRA=(); die "The restore failed (see above)."; }
  BUDDY_EXTRA=()
  # The settings part goes back into a normal bip-home backup file, for docs/restore.md.
  if [ -d "$to/bip/settings" ]; then
    local s="$to/bip/settings" f="$to/bip-home-restored-$stamp.tar.gz"
    [ -f "$s/immich-db.sql" ] && gzip -f "$s/immich-db.sql"
    tar czf "$f" -C "$s" --exclude=./FROM . && chmod 600 "$f"
    ok "Settings and databases: $f (from $(cat "$s/FROM" 2>/dev/null || echo 'the copy'))"
  fi
  [ -d "$to/bip/photos" ] && ok "Photos: $to/bip/photos ($(du -sh "$to/bip/photos" 2>/dev/null | cut -f1))"
  emit buddy_restored "$to"
  say ""
  say "Next (docs/buddy.md, \"Restore\"):"
  say "  1. Install bip-home with the same answers as before, then: bip uninstall (keeps the folders)."
  say "  2. Photos back:   rsync -a $to/bip/photos/ ${CONF_PHOTOS_DIR}/"
  say "  3. Settings and databases: follow docs/restore.md with the file bip-home-restored-$stamp.tar.gz"
  say "  4. Then: bip buddy join again with a new code from your friend (or keep using this copy)."
}

# ---------------------------------------------------------------------------------------------
# bip buddy cleanup [id]: remove old versions (needs the friend's OK: add-only otherwise).
# ---------------------------------------------------------------------------------------------
buddy_cleanup() {
  local id ids log
  ids="$(buddy_pick "${1:-}")"
  for id in $ids; do
    buddy_load "$id"
    step "Clean-up of your copy at $B_LABEL's (keeps 7 daily, 8 weekly, 24 monthly, 10 yearly versions)"
    log="$(mktemp)"
    # shellcheck disable=SC2086
    # restic forget exits 0 even when the store refuses to delete (403, add-only): read its output too.
    if ! buddy_locked "$id" buddy_restic "$id" forget --host bip-home $BUDDY_KEEP >"$log" 2>&1 \
       || grep -qiE 'unable to remove|unexpected HTTP response \(403\)' "$log"; then
      sed 's/^/    /' "$log"
      rm -f "$log"
      die "$B_LABEL's box keeps your copy add-only (nothing was removed). Ask $B_LABEL to allow a clean-up: on their box, bip buddy allow-cleanup $B_USER (or their admin page, Backups). Then run this again within 48 hours."
    fi
    cat "$log"; rm -f "$log"
    buddy_locked "$id" buddy_restic "$id" prune --max-unused 5% || die "The clean-up stopped half-way (nothing is lost): run it again."
    S_SIZE="$(buddy_restic_out "$id" stats --mode raw-data --json 2>/dev/null | json_get 'd.get("total_size",0)' 2>/dev/null || echo "$S_SIZE")"
    buddy_save_state "$id"
    ok "Done: $(gb "${S_SIZE:-0}") used at $B_LABEL's."
  done
}

buddy_leave() { # id
  [ -n "${1:-}" ] || die "Usage: bip buddy leave <name>"
  buddy_load "$1"
  say "This stops copying to $B_LABEL's box and forgets its passwords here."
  say "Your encrypted copy stays on $B_LABEL's box until they remove it (bip buddy remove $B_USER --delete-data);"
  say "with your recovery kit you can still restore from it until then."
  [ "${BIP_YES:-0}" = 1 ] || confirm "Continue?" n || exit 0
  rm -rf "$(buddy_sdir)/to-$1" "$(buddy_dir)/cache/$1" "$(buddy_dir)/to/$1.conf" "$(buddy_dir)/to/$1.state" "$(buddy_dir)/recovery-kit-$1.html"
  ok "Stopped. Tell $B_LABEL they can remove your copy."
}

# ---------------------------------------------------------------------------------------------
# Your friend's side: a quota-limited, add-only store per buddy.
#   buddy/hosted/<user>.conf     B_USER B_LABEL B_MODE B_QUOTA_GB B_PORT B_INVITED B_PAIRED B_CLEANUP_UNTIL
#   secrets/buddy/hosted-<user>.htpasswd   "<user>:{SHA}..." of a random 25-letter password (only the hash)
#   $CONF_BUDDY_DIR/<user>/      their encrypted repository (ciphertext only)
# ---------------------------------------------------------------------------------------------
H_VARS="B_USER B_LABEL B_MODE B_QUOTA_GB B_PORT B_INVITED B_PAIRED B_CLEANUP_UNTIL"
hosted_users() { local f; for f in "$(buddy_dir)"/hosted/*.conf; do [ -f "$f" ] && basename "$f" .conf; done; return 0; }
hosted_load() {
  local v f="$(buddy_dir)/hosted/$1.conf"
  for v in $H_VARS; do printf -v "$v" '%s' ""; done
  [ -f "$f" ] || die "You don't keep a copy for '$1' (bip buddy status)."
  # shellcheck source=/dev/null
  . "$f"
}
hosted_save() {
  # shellcheck disable=SC2086
  kv_write "$(buddy_dir)/hosted/$B_USER.conf" $H_VARS
}
hosted_data() { printf '%s/%s' "$CONF_BUDDY_DIR" "$1"; }
hosted_ts_port() { echo $(( $1 + 100 )); }
buddy_uid() { printf '%s' "${CONF_BUDDY_UID:-10791}"; }
buddy_lan_bind() { printf '%s' "${CONF_LAN_BIND:-${CONF_LAN_IP:-$(lan_ip_detect)}}"; }

# Address the buddy's box uses to reach the store.
hosted_address() { # (B_ vars)
  case "$B_MODE" in
    tailscale) https_url "$CONF_TS_NAME" "$(hosted_ts_port "$B_PORT")" ;;
    domain) https_url "$CONF_DOMAIN_BACKUP" 443 ;;
    lan) https_url "$(buddy_lan_bind)" "$B_PORT" ;;
  esac
}

# The home-network store's own certificate (only used with mode lan), readable by the store's user.
buddy_tls() {
  local d ip host; d="$(buddy_dir)/tls"; ip="$(buddy_lan_bind)"
  host="$(hostname -s 2>/dev/null || echo bip-home)"
  [ -n "$ip" ] || die "Couldn't find this computer's address on the home network."
  if [ ! -f "$d/crt" ] || ! openssl x509 -in "$d/crt" -noout -ext subjectAltName 2>/dev/null | grep -q "IP Address:$ip\$\|IP Address:$ip,"; then
    mkdir -p "$d"
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 \
      -subj "/CN=bip-home backup store ${host}" -addext "subjectAltName=IP:${ip},DNS:${host}.local,DNS:${host}" \
      -addext "keyUsage=digitalSignature" -addext "extendedKeyUsage=serverAuth" \
      -keyout "$d/key" -out "$d/crt" >/dev/null 2>&1 || die "openssl couldn't make the certificate."
  fi
  chown "$(buddy_uid):$(buddy_uid)" "$d" "$d/key" "$d/crt" 2>/dev/null || true
  chmod 700 "$d"; chmod 400 "$d/key"; chmod 444 "$d/crt"
}
buddy_tls_fp() { openssl x509 -in "$(buddy_dir)/tls/crt" -outform DER | openssl dgst -sha256 -r | cut -d' ' -f1; }

# Create or update the store container of one buddy (re-created only when its settings change).
hosted_up() { # user
  hosted_load "$1"
  local name spec cur pub data append=(--append-only) tls=() vols=()
  name="$(cname "buddy-$B_USER")"; data="$(hosted_data "$B_USER")"
  [ "${B_CLEANUP_UNTIL:-0}" -gt "$(now_s)" ] 2>/dev/null && append=()
  mkdir -p "$data"; chown "$(buddy_uid):$(buddy_uid)" "$data" 2>/dev/null || true; chmod 700 "$data"
  if [ "$B_MODE" = lan ]; then
    buddy_tls
    pub="$(buddy_lan_bind):$B_PORT:8000"
    tls=(--tls --tls-cert /etc/bip-buddy/tls/crt --tls-key /etc/bip-buddy/tls/key)
    vols=(-v "$(buddy_dir)/tls:/etc/bip-buddy/tls:ro")
  else
    pub="127.0.0.1:$B_PORT:8000"
  fi
  # BIP_BUDDY_TEST_MAX_BYTES: tests fill a tiny store (GB is the smallest quota otherwise).
  local args=(--path /data --listen :8000 --private-repos "${append[@]}" --max-size "${BIP_BUDDY_TEST_MAX_BYTES:-$(( B_QUOTA_GB * 1000000000 ))}"
    --htpasswd-file /etc/bip-buddy/htpasswd "${tls[@]}")
  spec="$REST_SERVER_IMAGE $pub $(buddy_uid) ${args[*]}"
  cur="$(docker inspect -f '{{index .Config.Labels "bip.buddy.spec"}}' "$name" 2>/dev/null || true)"
  if [ "$cur" != "$spec" ] || ! container_running "$name"; then
    ensure_network
    docker rm -f "$name" >/dev/null 2>&1 || true
    docker run -d --name "$name" --restart unless-stopped \
      --read-only --cap-drop ALL --security-opt no-new-privileges:true --user "$(buddy_uid):$(buddy_uid)" \
      --memory 256m --pids-limit 64 --network "$CONF_NETWORK" -p "$pub" \
      -v "$data:/data/$B_USER" -v "$(buddy_sdir)/hosted-$B_USER.htpasswd:/etc/bip-buddy/htpasswd:ro" "${vols[@]}" \
      --label "bip.buddy.spec=$spec" --label com.centurylinklabs.watchtower.enable=false \
      --entrypoint rest-server "$REST_SERVER_IMAGE" "${args[@]}" >/dev/null \
      || { bad "The backup store for $B_LABEL didn't start (docker logs $name)."; return 1; }
  fi
  if [ "$B_MODE" = tailscale ] && ts_allowed && command -v tailscale >/dev/null 2>&1; then
    tailscale serve --bg --https="$(hosted_ts_port "$B_PORT")" "http://127.0.0.1:$B_PORT" >/dev/null 2>&1 \
      || { bad "tailscale serve failed for the backup store (Tailscale admin > DNS: MagicDNS and HTTPS on)."; return 1; }
  fi
  return 0
}

hosted_down() { # user
  hosted_load "$1"
  docker rm -f "$(cname "buddy-$B_USER")" >/dev/null 2>&1 || true
  if [ "$B_MODE" = tailscale ] && ts_allowed && command -v tailscale >/dev/null 2>&1; then
    tailscale serve --https="$(hosted_ts_port "$B_PORT")" off >/dev/null 2>&1 || true
  fi
  return 0
}

hosted_used() { du -sb "$(hosted_data "$1")" 2>/dev/null | cut -f1; }
hosted_last_write() { find "$(hosted_data "$1")/snapshots" -type f -printf '%T@\n' 2>/dev/null | sort -rn | head -n1 | cut -d. -f1; }

# Ports for the next store: CONF_BUDDY_PORT, +1, ... (Tailscale HTTPS: +100).
hosted_free_port() {
  local p="${CONF_BUDDY_PORT:-8460}" u used=" "
  for u in $(hosted_users); do used="$used$(sed -n 's/^B_PORT=//p' "$(buddy_dir)/hosted/$u.conf") "; done
  while case "$used" in *" $p "*) true ;; *) false ;; esac; do p=$((p + 1)); done
  echo "$p"
}

buddy_invite() {
  local name="" quota="" mode="" me="${BIP_BUDDY_ME:-}" pw user free
  while [ $# -gt 0 ]; do
    case "$1" in
      --name) name="${2:-}"; shift 2 ;;
      --from) me="${2:-}"; shift 2 ;;
      --quota) quota="${2:-}"; shift 2 ;;
      --mode) mode="${2:-}"; shift 2 ;;
      *) die "Usage: bip buddy invite --name \"Sam\" [--from \"Alex\"] [--quota GB] [--mode tailscale|domain|lan]" ;;
    esac
  done
  [ -n "$name" ] || ask name "Who is it for (your friend's name)" ""
  printf '%s' "$name" | grep -qE '^[^<>"`\\$;|&{}]{1,40}$' || die "Use a name of 1 to 40 letters."
  [ -n "$me" ] || ask me "Your name, as $name will see it" "$(printf '%s' "${CONF_EMAIL%%@*}" | sed 's/[^A-Za-z0-9 ._-]//g' | cut -c1-40)"
  printf '%s' "$me" | grep -qE '^[^<>"`\\$;|&{}]{1,40}$' || die "Your name: 1 to 40 letters (--from \"Alex\")."
  [ -n "$quota" ] || ask quota "How much space do you give them, in GB (agree on it together)" "200"
  case "$quota" in ''|*[!0-9]*) die "Space: a number of GB, like 200." ;; esac
  [ "$quota" -ge 1 ] && [ "$quota" -le 100000 ] || die "Space: from 1 to 100000 GB."
  if [ -z "$mode" ]; then
    if has_access tailscale && [ -n "$CONF_TS_NAME" ]; then mode=tailscale
    elif has_access domain && [ -n "$(buddy_domain)" ]; then mode=domain
    else mode=lan; fi
  fi
  case "$mode" in
    tailscale) has_access tailscale && [ -n "$CONF_TS_NAME" ] || die "Tailscale isn't on here: bip access add tailscale (or --mode lan / domain)." ;;
    domain) has_access domain || die "Your own domain isn't on here: bip access add domain ... (or --mode tailscale / lan)."
      CONF_DOMAIN_BACKUP="$(buddy_domain)"; [ -n "$CONF_DOMAIN_BACKUP" ] || die "No domain name found."; conf_save ;;
    lan|home|wifi) mode=lan ;;
    *) die "--mode: tailscale, domain or lan" ;;
  esac
  user="$(buddy_slug "$name")"
  buddy_mkdirs
  [ -f "$(buddy_dir)/hosted/$user.conf" ] && die "You already keep a copy for '$user'. A new code: bip buddy remove $user, then invite again."
  mkdir -p "$CONF_BUDDY_DIR"; chmod 711 "$CONF_BUDDY_DIR" 2>/dev/null || true
  free="$(free_gb "$CONF_BUDDY_DIR")"
  [ -n "$free" ] && [ "$free" -lt "$quota" ] && warn "Only $free GB free in $CONF_BUDDY_DIR for $quota GB promised (it fills up slowly; another disk: BIP_BUDDY_DIR)."
  pw="$(buddy_gen_pw 25)"
  ( umask 077; printf '%s:{SHA}%s\n' "$user" "$(printf '%s' "$pw" | openssl dgst -sha1 -binary | openssl base64)" >"$(buddy_sdir)/hosted-$user.htpasswd" )
  chown "$(buddy_uid):$(buddy_uid)" "$(buddy_sdir)/hosted-$user.htpasswd" 2>/dev/null || true
  chmod 400 "$(buddy_sdir)/hosted-$user.htpasswd"
  # shellcheck disable=SC2034
  { B_USER="$user"; B_LABEL="$name"; B_MODE="$mode"; B_QUOTA_GB="$quota"; B_PORT="$(hosted_free_port)"
    B_INVITED="$(now_s)"; B_PAIRED=0; B_CLEANUP_UNTIL=0; }
  hosted_save
  step "A place for $name's encrypted copy ($quota GB, add-only)"
  hosted_up "$user" || { hosted_remove "$user" 1 >/dev/null 2>&1; die "Not set up."; }
  [ "$mode" = domain ] && buddy_domain_route
  # The store answers (401 without the login) before the code is handed out.
  local i=0; until curl -sk -o /dev/null -m 3 "$( [ "$mode" = lan ] && echo https || echo http )://$( [ "$mode" = lan ] && buddy_lan_bind || echo 127.0.0.1 ):$B_PORT/"; do
    i=$((i + 1)); [ "$i" -ge 20 ] && { warn "The store doesn't answer yet (docker logs $(cname "buddy-$user"))."; break; }; sleep 1; done
  hosted_load "$user"
  # The code: address + login + password (shown only now; this box keeps only a hash).
  local B_ADDRESS B_PASS="$pw" B_FP="" B_EXPIRES code
  B_ADDRESS="$(hosted_address)"; B_EXPIRES=$(( B_INVITED + BUDDY_INVITE_DAYS * 86400 ))
  [ "$mode" = lan ] && B_FP="$(buddy_tls_fp)"
  B_LABEL="$me"   # in the code: the name the other box shows ("At Alex's")
  code="$(buddy_code_make bipbuddy1.)"
  emit buddy_code "$code"; emit buddy_qr "$code"; emit buddy_for "$name"; emit buddy_mode "$mode"
  say ""
  show_qr "$code"
  say "  Code for $name (works once, for $BUDDY_INVITE_DAYS days; send it privately, it's a key to $quota GB of your disk):"
  say ""
  say "${C_B}$code${C_0}"
  say ""
  say "  On $name's box: ${C_B}sudo bip buddy join <the code>${C_0}  (or their admin page: Backups > Back up at a friend's > paste)"
  case "$mode" in
    tailscale) say "  First, share this box with $name in Tailscale: login.tailscale.com > Machines > $CONF_TS_NAME > ... > Share,"
               say "  send them the link; they accept it with their own Tailscale account (docs/buddy.md, step 2)." ;;
    domain) say "  It goes through your domain: $(hosted_address)/$user/ (only $name's login can open it)." ;;
    lan) say "  Home network: $name's box must be on this network ($(hosted_address))." ;;
  esac
  say "  You will only ever see encrypted data: you can't open $name's photos, and nobody can delete them through the network."
}

# backup.<parent of your photo/BipPlay domain>
buddy_domain() {
  [ -n "$CONF_DOMAIN_BACKUP" ] && { printf '%s' "$CONF_DOMAIN_BACKUP"; return 0; }
  local d="${CONF_DOMAIN_PHOTOS:-$CONF_DOMAIN_PLAY}"
  [ -n "$d" ] && printf 'backup.%s' "${d#*.}"
  return 0
}

# Cloudflare: one public hostname (backup.<domain>), one path per buddy, to that buddy's store only.
buddy_domain_route() {
  if [ -n "${BIP_CF_API_TOKEN:-}" ]; then
    cloudflare_configure "$BIP_CF_API_TOKEN" && return 0
    warn "Automatic Cloudflare setup didn't work: add it by hand (below)."
  fi
  domain_print_routes
}

hosted_remove() { # user [quiet] ; keeps the data unless BUDDY_DELETE_DATA=1
  local u="$1"
  hosted_down "$u"
  rm -f "$(buddy_dir)/hosted/$u.conf" "$(buddy_sdir)/hosted-$u.htpasswd"
  if [ "${BUDDY_DELETE_DATA:-0}" = 1 ]; then rm -rf "$(hosted_data "$u")"
  else rmdir "$(hosted_data "$u")" 2>/dev/null || true; fi
  return 0
}

buddy_remove() { # user [--delete-data]
  local u="${1:-}" del=0 a
  [ -n "$u" ] || die "Usage: bip buddy remove <name> [--delete-data]"
  for a in "$@"; do [ "$a" = --delete-data ] && del=1; done
  hosted_load "$u"
  say "This stops keeping a copy for $B_LABEL. $( [ $del = 1 ] && echo "Their encrypted copy is ${C_R}DELETED${C_0} from this box." || echo "Their encrypted copy stays in $(hosted_data "$u") (delete it with --delete-data)." )"
  say "Tell $B_LABEL first: they should back up somewhere else."
  [ "${BIP_YES:-0}" = 1 ] || confirm "Continue?" n || exit 0
  BUDDY_DELETE_DATA="$del" hosted_remove "$u"
  has_access domain && [ "$B_MODE" = domain ] && [ -f "$BIP_HOME/.cf-auto" ] && say "  Cloudflare: remove the path /$u/ of $(buddy_domain) (or bip access add domain again)."
  ok "Done."
}

buddy_allow_cleanup() { # user [--hours N]
  local u="${1:-}" hours=48
  [ -n "$u" ] || die "Usage: bip buddy allow-cleanup <name> [--hours 48]"
  shift; [ "${1:-}" = --hours ] && hours="${2:-48}"
  case "$hours" in ''|*[!0-9]*) die "--hours: 1 to 168" ;; esac
  [ "$hours" -ge 1 ] && [ "$hours" -le 168 ] || die "--hours: 1 to 168"
  hosted_load "$u"
  B_CLEANUP_UNTIL=$(( $(now_s) + hours * 3600 )); hosted_save
  hosted_up "$u" || die "Couldn't restart the store."
  ok "For the next $hours hours, $B_LABEL's box can remove old versions of its copy (bip buddy cleanup on their box)."
  say "  Afterwards it is add-only again by itself. Only do this when $B_LABEL asked you (a box that was broken into could delete its copy meanwhile)."
}

# Hourly (cron) and on bip apply: stores running, invites that were never used removed after 7 days,
# clean-up windows closed when their time is up.
buddy_store_sync() {
  local u n; n="$(now_s)"
  for u in $(hosted_users); do
    hosted_load "$u"
    if [ "$B_PAIRED" != 1 ]; then
      if [ -f "$(hosted_data "$u")/config" ]; then B_PAIRED=1; hosted_save
      elif [ $(( n - B_INVITED )) -gt $(( BUDDY_INVITE_DAYS * 86400 )) ]; then
        [ "${1:-}" = --quiet ] || say "  Invite for $B_LABEL was never used: removed."
        hosted_remove "$u"; continue
      fi
    fi
    if [ "${B_CLEANUP_UNTIL:-0}" -gt 0 ] && [ "$B_CLEANUP_UNTIL" -le "$n" ]; then B_CLEANUP_UNTIL=0; hosted_save; fi
    hosted_up "$u" || true
  done
  return 0
}

buddy_remove_all_stores() { local u; for u in $(hosted_users); do hosted_down "$u"; done; return 0; }

# Lines for domain_routes: "hostname service path"
buddy_routes() {
  local u
  for u in $(hosted_users); do
    hosted_load "$u"
    [ "$B_MODE" = domain ] && echo "$(buddy_domain) http://$(cname "buddy-$u"):8000 ^/$u/"
  done
  return 0
}

# ---------------------------------------------------------------------------------------------
# bip buddy status
# ---------------------------------------------------------------------------------------------
buddy_status() {
  local id u w any=0 used last
  step "Back up at a friend's"
  for id in $(buddy_ids); do
    any=1; buddy_load "$id"
    if [ -n "$S_LAST_OK" ]; then
      ok "At $B_LABEL's: last copy $(when "$S_LAST_OK"), $(gb "${S_SIZE:-0}") of $B_QUOTA_GB GB, $( [ -n "$S_LAST_CHECK" ] && echo "verified $(when "$S_LAST_CHECK")" || echo "not verified yet")."
    else
      say "  At $B_LABEL's: no complete copy yet$( [ -n "$S_LAST_TRY" ] && echo " (last try $(when "$S_LAST_TRY"))")."
    fi
    emit buddy_to "$id|$B_LABEL|$B_MODE|${S_LAST_OK:-0}|${S_LAST_TRY:-0}|$S_LAST_ERROR|${S_SIZE:-0}|$B_QUOTA_GB|${S_LAST_CHECK:-0}|$S_CHECK_OK|${S_KIT_AT:-0}|${S_SNAPSHOTS:-0}"
    while IFS= read -r w; do [ -n "$w" ] && { warn "$w"; emit buddy_warn "$id|$w"; }; done < <(buddy_warnings "$id")
  done
  [ "$any" = 1 ] || say "  Not yet. Ask a friend with a Bip box for a code, then: bip buddy join <code>"
  any=0
  step "Copies you keep for friends (encrypted: you can't open them)"
  for u in $(hosted_users); do
    any=1; hosted_load "$u"
    used="$(hosted_used "$u")"; last="$(hosted_last_write "$u")"
    if [ "$B_PAIRED" = 1 ]; then
      ok "$B_LABEL: $(gb "${used:-0}") of $B_QUOTA_GB GB, last copy $(when "${last:-0}")$( [ "${B_CLEANUP_UNTIL:-0}" -gt "$(now_s)" ] && echo ", clean-up allowed until $(date -d "@$B_CLEANUP_UNTIL" '+%a %H:%M')")."
    else
      say "  $B_LABEL: invited $(when "$B_INVITED"), not joined yet (the code works $BUDDY_INVITE_DAYS days)."
    fi
    container_running "$(cname "buddy-$u")" || warn "The store for $B_LABEL is stopped: bip apply"
    emit buddy_host "$u|$B_LABEL|$B_MODE|${used:-0}|$B_QUOTA_GB|${last:-0}|$B_PAIRED|${B_CLEANUP_UNTIL:-0}|$B_INVITED"
  done
  [ "$any" = 1 ] || say "  None. Keep a copy for a friend: bip buddy invite --name \"Sam\" --quota 200"
  return 0
}

buddy_doctor() {
  local id w u
  [ -n "$(buddy_ids)$(hosted_users)" ] || return 0
  step "Back up at a friend's"
  for id in $(buddy_ids); do
    buddy_load "$id"
    local n=0
    while IFS= read -r w; do [ -n "$w" ] && { d_bad "$w"; n=$((n + 1)); }; done < <(buddy_warnings "$id")
    [ "$n" = 0 ] && d_ok "Copy at $B_LABEL's: $(when "$S_LAST_OK"), verified $(when "${S_LAST_CHECK:-0}")."
  done
  for u in $(hosted_users); do
    hosted_load "$u"
    if container_running "$(cname "buddy-$u")"; then d_ok "Store for $B_LABEL is running ($(gb "$(hosted_used "$u")") of $B_QUOTA_GB GB)."
    else d_bad "The store for $B_LABEL is stopped."; d_fix "bip apply"; fi
  done
}

cmd_buddy() {
  local sub="${1:-status}"; shift || true
  case "$sub" in help|-h|--help) buddy_usage; return 0 ;; esac
  [ "$(id -u)" = 0 ] || [ "${BIP_ALLOW_USER:-0}" = 1 ] || die "Run it with sudo: sudo bip buddy $sub"
  case "$sub" in
    status|"") buddy_status ;;
    join) buddy_join "$@" ;;
    backup|now) buddy_backup_cmd "$@" ;;
    nightly) buddy_nightly ;;
    check) buddy_check_cmd "$@" ;;
    kit) buddy_kit_cmd "$@" ;;
    restore) buddy_restore "$@" ;;
    cleanup) buddy_cleanup "$@" ;;
    leave) buddy_leave "$@" ;;
    invite) buddy_invite "$@" ;;
    allow-cleanup) buddy_allow_cleanup "$@" ;;
    remove) buddy_remove "$@" ;;
    store-sync) buddy_store_sync "$@" ;;
    limit) case "${1:-}" in ''|*[!0-9]*) die "Usage: bip buddy limit KBPS   (upload speed in KiB/s; 0 = no limit)" ;; esac
      CONF_BUDDY_UPLOAD_KBPS="$1"; conf_save; ok "Copies to friends: at most $1 KiB/s$( [ "$1" = 0 ] && echo ' (no limit)')." ;;
    help|-h|--help) buddy_usage ;;
    *) buddy_usage; exit 2 ;;
  esac
}

buddy_usage() {
  cat <<EOF
Back up at a friend's (encrypted; your friend can't read it, and can't lose it by mistake). docs/buddy.md

 Your side:
  bip buddy join <code> [--name Alex]   use the code your friend's box made
  bip buddy status                      last copy, space used, last check, warnings
  bip buddy backup                      copy now (also every night, after the 3:30 backup)
  bip buddy check [--full]              read the copy back and verify it (part of it weekly by itself)
  bip buddy kit [--out FILE]            your recovery kit (print it: without it the copy can't be opened)
  bip buddy restore [--kit FILE] [--list] [--to FOLDER]   bring the copy back (new box)
  bip buddy cleanup                     remove old versions (your friend allows it first)
  bip buddy limit KBPS                  upload speed limit (KiB/s, 0 = none)
  bip buddy leave <name>                stop copying there
 Your friend's side (keeping a copy for them):
  bip buddy invite --name Sam [--from Alex] [--quota 200] [--mode tailscale|domain|lan]   a code for them
  bip buddy allow-cleanup <name> [--hours 48]    let them remove old versions for a while
  bip buddy remove <name> [--delete-data]        stop keeping their copy
EOF
}
