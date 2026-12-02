#!/usr/bin/env bash
# shellcheck disable=SC1090,SC2034  # sources lib files by path; sets CONF_* / B_* read by those libs
# Tests for lib/buddy.sh ("Back up at a friend's", docs/buddy.md) without containers or network:
# pairing codes (made, read back, pasted with spaces, damaged, expired, wrong fields), recovery-kit
# codes, readable passwords, names, the settings files, the friend's store settings (address per
# way to connect, ports, Cloudflare path), plain-words warnings, the kit page, the cron lines, and that
# no password is printed where it shouldn't be. Needs bash, python3, openssl. Usage: bash tests/buddy.sh
set -Eeuo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
command -v python3 >/dev/null 2>&1 || { echo "skip: python3 is missing"; exit 0; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export NO_COLOR=1 BIP_HOME="$tmp/home" BIP_NO_TAILSCALE=1 BIP_NO_CRON=1 BIP_YES=1
export BIP_TS_NAME=friend-box.tail1234.ts.net BIP_LAN_IP=192.0.2.10 BIP_DOMAIN_PHOTOS=photos.example.org
export BIP_PREFIX=bipbuddytest- BIP_EMAIL=alex@example.org
mkdir -p "$BIP_HOME"
for f in common compose access backup buddy doctor; do . "$here/lib/$f.sh"; done
conf_load
fails=0
check() { local name="$1"; shift; if "$@"; then echo "ok   $name"; else echo "FAIL $name"; fails=$((fails + 1)); fi; }
parses() { BUDDY_CODE="$2" buddy_code_parse "$1" >"$tmp/parsed" 2>"$tmp/err"; }
refused() { ! BUDDY_CODE="$2" buddy_code_parse "$1" >/dev/null 2>"$tmp/err" && grep -q "$3" "$tmp/err"; }
b64() { python3 -c 'import base64,sys;print(base64.urlsafe_b64encode(sys.argv[1].encode()).decode().rstrip("="))' "$1"; }

# --- readable passwords and names ---
pw="$(buddy_gen_pw 30)"
check "password: 30 letters in groups of 5" bash -c '[[ "$1" =~ ^([abcdefghjkmnpqrstuvwxyz23456789]{5}-){5}[abcdefghjkmnpqrstuvwxyz23456789]{5}$ ]]' _ "$pw"
check "passwords differ" [ "$pw" != "$(buddy_gen_pw 30)" ]
check "slug" [ "$(buddy_slug "Sam & Co")" = sam-co ]
check "slug of accents/short" [ "$(buddy_slug "É")" = buddy ]
check "slug length" [ "$(buddy_slug "$(printf 'a%.0s' {1..60})" | wc -c)" -le 25 ]

# --- invite code: made, read back ---
B_ADDRESS=https://friend-box.tail1234.ts.net:8560; B_USER=sam; B_PASS="$(buddy_gen_pw 25)"; B_QUOTA_GB=300
B_LABEL="Alex"; B_MODE=tailscale; B_FP=""; B_EXPIRES=$(( $(date +%s) + 7 * 86400 ))
pass="$B_PASS"
code="$(buddy_code_make bipbuddy1.)"
check "code starts with bipbuddy1." [ "${code#bipbuddy1.}" != "$code" ]
check "code is url-safe" bash -c '[[ "$1" =~ ^bipbuddy1\.[A-Za-z0-9_-]+$ ]]' _ "$code"
for v in B_ADDRESS B_USER B_PASS B_QUOTA_GB B_LABEL B_MODE B_FP; do printf -v "$v" '%s' ""; done
check "code parses" parses bipbuddy1 "$code"
eval "$(cat "$tmp/parsed")"
check "fields back" [ "$B_ADDRESS|$B_USER|$B_PASS|$B_QUOTA_GB|$B_LABEL|$B_MODE" = "https://friend-box.tail1234.ts.net:8560|sam|$pass|300|Alex|tailscale" ]
spaced="Code:  $(printf '%s' "$code" | sed 's/.\{40\}/&\n   /g')  "
check "pasted with spaces and line breaks" parses bipbuddy1 "$spaced"
check "not a code" refused bipbuddy1 "hello" "starts with bipbuddy1"
check "damaged code" refused bipbuddy1 "bipbuddy1.${code:12:30}" "damaged"
check "expired code" refused bipbuddy1 "$(B_EXPIRES=$(( $(date +%s) - 10 )) buddy_code_make bipbuddy1.)" "expired"
check "newer format" refused bipbuddy1 "bipbuddy1.$(b64 '{"v":2}')" "newer"
bad() { b64 "$(python3 -c 'import json,sys; d={"v":1,"a":"https://h.example.org","u":"sam","p":"abcde-fghjk-mnpqr-stuvw-xyz23","q":10,"n":"Alex","m":"domain"}; d.update(json.loads(sys.argv[1])); print(json.dumps(d))' "$1")"; }
check "good handmade code" parses bipbuddy1 "bipbuddy1.$(bad '{}')"
check "address with a path refused" refused bipbuddy1 "bipbuddy1.$(bad '{"a":"https://h.example.org/x"}')" "address"
check "address with a login refused" refused bipbuddy1 "bipbuddy1.$(bad '{"a":"https://u:p@h.example.org"}')" "address"
check "plain http refused" refused bipbuddy1 "bipbuddy1.$(bad '{"a":"http://h.example.org"}')" "address"
check "login with a slash refused" refused bipbuddy1 "bipbuddy1.$(bad '{"u":"../x"}')" "login"
check "short password refused" refused bipbuddy1 "bipbuddy1.$(bad '{"p":"abc"}')" "password"
check "quota 0 refused" refused bipbuddy1 "bipbuddy1.$(bad '{"q":0}')" "space"
check "quota as text refused" refused bipbuddy1 "bipbuddy1.$(bad '{"q":"10"}')" "space"
check "name with \$( refused" refused bipbuddy1 "bipbuddy1.$(bad '{"n":"a$(reboot)"}')" "name"
check "unknown mode refused" refused bipbuddy1 "bipbuddy1.$(bad '{"m":"ftp"}')" "way to connect"
check "home network needs fingerprint" refused bipbuddy1 "bipbuddy1.$(bad '{"m":"lan","a":"https://192.0.2.10:8460"}')" "fingerprint"
check "home network with fingerprint" parses bipbuddy1 "bipbuddy1.$(bad "{\"m\":\"lan\",\"a\":\"https://192.0.2.10:8460\",\"fp\":\"$(printf 'a%.0s' {1..64})\"}")"
check "wrong fingerprint refused" refused bipbuddy1 "bipbuddy1.$(bad '{"m":"lan","a":"https://192.0.2.10:8460","fp":"xyz"}')" "fingerprint"
check "a kit code is not an invite" refused bipbuddy1 "bipkit1.$(bad '{}')" "starts with bipbuddy1"
# Values come back shell-quoted: a name with a quote can't break out of eval.
check "quote in the name stays a name" parses bipbuddy1 "bipbuddy1.$(bad '{"n":"O'"'"'Brien x"}')"
( eval "$(cat "$tmp/parsed")"; [ "$B_LABEL" = "O'Brien x" ] ) && echo "ok   quoted eval" || { echo "FAIL quoted eval"; fails=$((fails + 1)); }

# --- recovery-kit code ---
B_ADDRESS=https://192.0.2.10:8460; B_USER=sam; B_PASS="$pass"; B_QUOTA_GB=300; B_LABEL=Alex; B_MODE=lan
B_FP="$(printf 'b%.0s' {1..64})"; B_REPO_PW="$(buddy_gen_pw 30)"; repo="$B_REPO_PW"
kit="$(B_EXPIRES=0 buddy_code_make bipkit1.)"
check "kit code parses" parses bipkit1 "$kit"
check "kit has the repository password" grep -qx "B_REPO_PW=$repo" "$tmp/parsed"
check "invite code isn't a kit" refused bipkit1 "$code" "bipkit1"
check "kit without repository password refused" refused bipkit1 "bipkit1.$(bad '{}')" "repository password"

# --- settings files ---
B_LABEL="Alex & \"Jo\" O'Neil"
kv_write "$tmp/kv" B_LABEL B_USER
check "settings file mode 600" [ "$(stat -c %a "$tmp/kv")" = 600 ]
( B_LABEL=""; . "$tmp/kv"; [ "$B_LABEL" = "Alex & \"Jo\" O'Neil" ] ) && echo "ok   settings read back" || { echo "FAIL settings read back"; fails=$((fails + 1)); }

# --- redaction ---
B_PASS="$pass"; B_REPO_PW="$repo"
out="$(printf 'login %s repo %s url rest:https://sam:%s@h:1/sam/\n' "$pass" "$repo" "$pass" | buddy_redact)"
check "passwords hidden" bash -c '! grep -q -e "$1" -e "$2" <<<"$3" && grep -q "rest:https://\[hidden\]@h" <<<"$3"' _ "$pass" "$repo" "$out"

# --- your side: join state on disk (without restic) ---
buddy_mkdirs
id=alex; B_ID=$id; B_LABEL=Alex; B_MODE=tailscale; B_ADDRESS=https://friend-box.tail1234.ts.net:8560; B_USER=sam
B_QUOTA_GB=100; B_FP=""; B_JOINED=$(( $(date +%s) - 30 * 86400 ))
kv_write "$(buddy_dir)/to/$id.conf" $B_VARS
mkdir -p "$(buddy_sdir)/to-$id"
printf 'RESTIC_REST_USERNAME=sam\nRESTIC_REST_PASSWORD=%s\n' "$pass" >"$(buddy_sdir)/to-$id/rest.env"
printf '%s' "$repo" >"$(buddy_sdir)/to-$id/password"
for v in $S_VARS; do printf -v "$v" '%s' ""; done
S_LAST_OK=$(( $(date +%s) - 5 * 86400 )); S_LAST_TRY=$(( $(date +%s) - 3600 )); S_LAST_ERROR=unreachable
S_SIZE=91000000000; S_LAST_CHECK=$(( $(date +%s) - 20 * 86400 )); S_CHECK_OK=1
buddy_save_state "$id"
check "ids" [ "$(buddy_ids)" = alex ]
buddy_load alex
check "load reads the passwords" [ "$B_PASS|$B_REPO_PW" = "$pass|$repo" ]
buddy_warnings alex >"$tmp/w"
check "warn: not reachable for 5 days" grep -q "Alex's box hasn't been reachable for 5 days" "$tmp/w"
check "warn: 91% of the space" grep -q "uses 91% of the space Alex gave you" "$tmp/w"
check "warn: not checked for 20 days" grep -q "wasn't checked for 20 days" "$tmp/w"
check "warn: no recovery kit" grep -q "No recovery kit yet" "$tmp/w"
S_LAST_OK=$(date +%s); S_LAST_ERROR=""; S_SIZE=1000; S_LAST_CHECK=$(date +%s); S_KIT_AT=$(date +%s); buddy_save_state alex
check "no warning when all is well" [ -z "$(buddy_warnings alex)" ]
S_CHECK_OK=0; buddy_save_state alex
check "warn: check failed" bash -c 'grep -q "found a problem" <<<"$1"' _ "$(buddy_warnings alex)"
BIP_EMIT=1 buddy_status >"$tmp/st" 2>&1
check "status emits the copy" grep -q "^::bip:: buddy_to=alex|Alex|tailscale|" "$tmp/st"
check "status prints no password" bash -c '! grep -q -e "$1" -e "$2" "$3"' _ "$pass" "$repo" "$tmp/st"

# --- recovery kit page ---
buddy_kit_html alex >"$tmp/kit.html"
check "kit page has both passwords" bash -c 'grep -q "$1" "$3" && grep -q "$2" "$3"' _ "$pass" "$repo" "$tmp/kit.html"
k="$(grep -o 'bipkit1\.[A-Za-z0-9_-]*' "$tmp/kit.html" | head -n1)"
check "kit page's code parses" parses bipkit1 "$k"
check "kit page's code has everything" bash -c 'grep -qx "B_REPO_PW=$1" "$2" && grep -qx "B_USER=sam" "$2"' _ "$repo" "$tmp/parsed"
buddy_kit_cmd alex --out "$tmp/kit2.html" >"$tmp/kitout" 2>&1
check "kit file mode 600" [ "$(stat -c %a "$tmp/kit2.html")" = 600 ]
check "kit command prints no password" bash -c '! grep -q -e "$1" -e "$2" "$3"' _ "$pass" "$repo" "$tmp/kitout"

# --- your friend's side: store settings ---
CONF_ACCESS="tailscale domain lan"; CONF_TS_NAME=friend-box.tail1234.ts.net; CONF_LAN_BIND=192.0.2.10
B_USER=sam; B_LABEL=Sam; B_MODE=tailscale; B_QUOTA_GB=200; B_PORT=8460; B_INVITED=$(date +%s); B_PAIRED=0; B_CLEANUP_UNTIL=0
hosted_save
check "store address (Tailscale)" [ "$(hosted_address)" = https://friend-box.tail1234.ts.net:8560 ]
B_MODE=lan; check "store address (home network)" [ "$(hosted_address)" = https://192.0.2.10:8460 ]
CONF_DOMAIN_BACKUP="$(buddy_domain)"
B_MODE=domain; check "store address (domain)" [ "$(hosted_address)" = https://backup.example.org ]
hosted_save
check "next free port" [ "$(hosted_free_port)" = 8461 ]
check "Cloudflare: one path to that store only" [ "$(buddy_routes)" = "backup.example.org http://bipbuddytest-buddy-sam:8000 ^/sam/" ]
CONF_APPS=bippic; CONF_DOMAIN_AUTH=auth.example.org
domain_routes >"$tmp/routes"
check "domain routes include the store path" grep -qx "backup.example.org http://bipbuddytest-buddy-sam:8000 ^/sam/" "$tmp/routes"
check "domain routes keep photos" grep -qx "photos.example.org http://bipbuddytest-caddy:8780" "$tmp/routes"
ingress="$(python3 -c 'import json,sys
rules=[]
for l in sys.stdin:
    f=l.split()
    if len(f) < 2: continue
    r={"hostname":f[0],"service":f[1]}
    if len(f) > 2: r["path"]=f[2]
    rules.append(r)
print(json.dumps(rules))' <"$tmp/routes")"
check "Cloudflare rule has the path" bash -c 'grep -q "\"path\": \"^/sam/\"" <<<"$1"' _ "$ingress"

# --- the cron lines (written to a fake /etc) ---
check "cron: copy after the nightly backup, store sync hourly" bash -c '
  grep -n "bip buddy nightly" "$1" | grep -q "bip backup --quiet" && grep -q "bip buddy store-sync" "$1"' _ "$here/lib/backup.sh"

echo
if [ "$fails" = 0 ]; then echo "All buddy tests passed."; else echo "$fails buddy test(s) failed."; exit 1; fi
