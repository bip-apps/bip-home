#!/usr/bin/env bash
# shellcheck disable=SC2016  # check commands are single-quoted on purpose (evaluated later)
# "Back up at a friend's" end to end, with REAL containers (restic + rest-server), on one computer, in a
# throwaway setup: two bip-home folders under /tmp/biphome-test-e2e.*, Docker network biphome-test-net,
# containers biphome-test-*, ports 18460+ on 127.0.0.1, a few MB of made-up photos. Touches nothing
# else (no real bip-home, Immich, BipPic...). Needs docker (user in the docker group), python3, openssl,
# curl, flock. Codes and passwords stay in files under the test folder; output shows only ok/FAIL.
#   bash tests/buddy-e2e.sh            (removes its containers, network and folders at the end)
#   KEEP=1 bash tests/buddy-e2e.sh     (keeps them for a look)
# Images restic/restic and restic/rest-server are pulled if missing and NOT removed (see the end).
set -Eeuo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
root="$(mktemp -d /tmp/biphome-test-e2e.XXXXXX)"
NET=biphome-test-net
export NO_COLOR=1 BIP_ALLOW_USER=1 BIP_NO_TAILSCALE=1 BIP_NO_CRON=1 BIP_YES=1
export BIP_PREFIX=biphome-test- BIP_NETWORK=$NET BIP_PROJECT=biphome-test BIP_LAN_BIND=127.0.0.1 BIP_LAN_IP=127.0.0.1
export BIP_BUDDY_PORT=18460 BIP_BUDDY_UID="$(id -u)" BIP_BUDDY_CLIENT_NET=host BIP_BUDDY_RETRY="1"
export BIP_BUDDY_UPLOAD_KBPS=0 BIP_BUDDY_DOWNLOAD_KBPS=0 BIP_EMAIL=test@example.org BIP_TZ=UTC
FRIEND="$root/friend" OWNER="$root/owner" NEWBOX="$root/newbox"

cleanup() {
  [ "${KEEP:-0}" = 1 ] && { echo "kept: $root"; return; }
  docker ps -aq --filter name=biphome-test- | xargs -r docker rm -f >/dev/null 2>&1 || true
  docker network rm "$NET" >/dev/null 2>&1 || true
  # Files written by containers may belong to other users: removed from a container.
  docker run --rm -v /tmp:/t alpine:3.21 rm -rf "/t/$(basename "$root")" >/dev/null 2>&1 || rm -rf "$root"
}
trap cleanup EXIT

fails=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); [ -f "$root/last.log" ] && hide <"$root/last.log" | tail -20 | sed 's/^/     /'; fi; }
# Show logs without the codes and passwords.
hide() { sed -E 's/bip(buddy|kit)1\.[A-Za-z0-9_-]+/bip\11.[code]/g; s/[a-z0-9]{5}(-[a-z0-9]{5}){3,}/[password]/g'; }
bip() { local h="$1"; shift; BIP_HOME="$h" "$here/bin/bip" "$@" >"$root/last.log" 2>&1 || echo "rc=$?" >>"$root/last.log"; }
emitted() { sed -n "s/^::bip:: $1=//p" "$root/last.log" | tail -n1; }
setup_home() { # folder
  mkdir -p "$1"
  ( export BIP_HOME="$1"; for f in common compose access backup buddy; do . "$here/lib/$f.sh"; done
    conf_load; CONF_APPS=""; CONF_ACCESS="lan"; conf_save )
}
creds() { sed -n "s/^RESTIC_REST_$2=//p" "$OWNER/secrets/buddy/to-$1/rest.env"; }

docker network inspect "$NET" >/dev/null 2>&1 && { echo "network $NET exists already: stop"; exit 1; }
setup_home "$FRIEND"; setup_home "$OWNER"

# --- Made-up photos on the owner's box (and Immich-like thumbnails that must not be copied) ---
P="$OWNER/data/photos"; mkdir -p "$P/library/admin/2026" "$P/thumbs/x" "$P/encoded-video"
for i in 1 2 3; do head -c 1500000 /dev/urandom >"$P/library/admin/2026/IMG_000$i.jpg"; done
printf 'FAMILY-SECRET-MARKER-%s\n' {1..2000} >"$P/library/admin/2026/notes.txt"
head -c 300000 /dev/urandom >"$P/thumbs/x/thumb.webp"
bip "$OWNER" backup
check "owner: local backup made" '[ -n "$(ls "$OWNER"/backups/bip-home-*.tar.gz 2>/dev/null)" ]'

# --- 1. Friend (Alex): a place for Sam, home network (127.0.0.1 here), 1 GB ---
BIP_EMIT=1 bip "$FRIEND" buddy invite --name Sam --from Alex --quota 1 --mode lan
code_sam="$(emitted buddy_code)"
check "friend: invite made" '[ "${code_sam#bipbuddy1.}" != "$code_sam" ]'
check "friend: store container running, add-only, private, quota" \
  'docker inspect -f "{{.Config.Cmd}}" biphome-test-buddy-sam | grep -q -- "--append-only" && docker inspect -f "{{.Config.Cmd}}" biphome-test-buddy-sam | grep -q -- "--private-repos --append-only --max-size 1000000000"'
check "friend: store listens on 127.0.0.1 only" '[ "$(docker port biphome-test-buddy-sam 8000)" = "127.0.0.1:18460" ]'
check "friend: store is read-only, no capabilities, not root" \
  '[ "$(docker inspect -f "{{.HostConfig.ReadonlyRootfs}} {{.HostConfig.CapDrop}} {{.Config.User}}" biphome-test-buddy-sam)" = "true [ALL] $(id -u):$(id -u)" ]'
check "friend: only a hash of the login password is kept" 'grep -q "^sam:{SHA}" "$FRIEND/secrets/buddy/hosted-sam.htpasswd"'
check "friend: no login, no entry" '[ "$(curl -sk -o /dev/null -w "%{http_code}" https://127.0.0.1:18460/sam/config)" = 401 ]'

# --- 2. Owner (Sam) joins ---
BIP_BUDDY_CODE="$code_sam" bip "$OWNER" buddy join --name Alex
check "owner: joined (certificate checked, repository made)" 'grep -q "certificate checked" "$root/last.log" && grep -q "Encrypted repository made" "$root/last.log"'
check "owner: secrets mode 600/700" '[ "$(stat -c %a "$OWNER/secrets/buddy/to-alex/password") $(stat -c %a "$OWNER/secrets/buddy/to-alex")" = "600 700" ]'
check "friend: never stores the login password itself" '! grep -rqF "$(sed -n "s/^RESTIC_REST_PASSWORD=//p" "$OWNER/secrets/buddy/to-alex/rest.env")" "$FRIEND"'
check "owner: recovery kit written (600)" '[ "$(stat -c %a "$OWNER/buddy/recovery-kit-alex.html")" = 600 ]'
check "owner: no password in the join output" '! grep -qF "$(cat "$OWNER/secrets/buddy/to-alex/password")" "$root/last.log" && ! grep -qF "$(creds alex PASSWORD)" "$root/last.log"'
BIP_BUDDY_CODE="$code_sam" bip "$OWNER" buddy join --name "Alex again" || true
check "the same code can't start a second copy" 'grep -q "already used" "$root/last.log"'

# --- 3. First copy and what the friend's disk holds ---
bip "$OWNER" buddy backup
check "owner: first copy" 'grep -q "Copied." "$root/last.log"'
check "friend: repository there, nothing readable" '[ -f "$FRIEND/data/buddies/sam/config" ] && ! grep -rqa "FAMILY-SECRET-MARKER" "$FRIEND/data/buddies"'
check "no password in the backup output" '! grep -qF "$(cat "$OWNER/secrets/buddy/to-alex/password")" "$root/last.log"'
user="$(creds alex USERNAME)"; pass="$(creds alex PASSWORD)"; ca="$OWNER/secrets/buddy/to-alex/ca.crt"
snap="$(curl -s --cacert "$ca" -u "$user:$pass" -H 'Accept: application/vnd.x.restic.rest.v2' https://127.0.0.1:18460/sam/snapshots/ | python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["name"])')"
check "store lists one snapshot" '[ -n "$snap" ]'

# --- 4. Deleting must fail (add-only): raw HTTP and restic itself ---
code="$(curl -s -o /dev/null -w '%{http_code}' --cacert "$ca" -u "$user:$pass" -X DELETE "https://127.0.0.1:18460/sam/snapshots/$snap")"
check "DELETE of a snapshot refused ($code)" '[ "$code" = 403 ]'
code="$(curl -s -o /dev/null -w '%{http_code}' --cacert "$ca" -u "$user:$pass" -X POST --data-binary x "https://127.0.0.1:18460/sam/snapshots/$snap")"
check "overwriting a snapshot refused ($code)" '[ "$code" = 403 ]'
nsnap() { curl -s --cacert "$ca" -u "$user:$pass" -H "Accept: application/vnd.x.restic.rest.v2" https://127.0.0.1:18460/sam/snapshots/ | python3 -c "import json,sys; print(len(json.load(sys.stdin)))"; }
# 3 snapshots the same day: the policy forgets the middle one (restic keeps the newest and the oldest).
bip "$OWNER" buddy backup; bip "$OWNER" buddy backup
bip "$OWNER" buddy cleanup
check "restic forget refused, plain-words message" 'grep -q "keeps your copy add-only" "$root/last.log"'
check "all 3 snapshots still there" '[ "$(nsnap)" = 3 ]'
check "wrong password refused" '[ "$(curl -s -o /dev/null -w "%{http_code}" --cacert "$ca" -u "$user:nope" https://127.0.0.1:18460/sam/config)" = 401 ]'

# --- 5. Another buddy (Kim) can't touch Sam's copy; Kim's unused invite expires ---
BIP_EMIT=1 bip "$FRIEND" buddy invite --name Kim --from Alex --quota 1 --mode lan
code_kim="$(emitted buddy_code)"
kp="$(BUDDY_CODE="$code_kim" bash -c '. "$1/lib/common.sh"; . "$1/lib/buddy.sh"; eval "$(buddy_code_parse bipbuddy1)"; printf "%s" "$B_PASS"' _ "$here")"
check "Kim's store on the next port" '[ "$(docker port biphome-test-buddy-kim 8000)" = "127.0.0.1:18461" ]'
check "Kim's login can't read Sam's copy" '[ "$(curl -sk -o /dev/null -w "%{http_code}" -u "kim:$kp" https://127.0.0.1:18460/sam/config)" = 401 ]'
check "Kim's login can't reach Sam's folder on Kim's store" '[ "$(curl -sk -o /dev/null -w "%{http_code}" -u "kim:$kp" https://127.0.0.1:18461/sam/config)" = 401 ]'
sed -i 's/^B_INVITED=.*/B_INVITED=1000/' "$FRIEND/buddy/hosted/kim.conf"
bip "$FRIEND" buddy store-sync
check "unused invite removed after 7 days" '[ ! -f "$FRIEND/buddy/hosted/kim.conf" ] && ! docker inspect biphome-test-buddy-kim >/dev/null 2>&1'
check "joined buddy kept (paired)" 'grep -q "^B_PAIRED=1" "$FRIEND/buddy/hosted/sam.conf"'

# --- 6. A change, a second copy (deduplicated), status, check ---
printf 'new photo\n' >"$P/library/admin/2026/IMG_0004.jpg"
before="$(du -sb "$FRIEND/data/buddies/sam" | cut -f1)"
bip "$OWNER" backup; bip "$OWNER" buddy backup
after="$(du -sb "$FRIEND/data/buddies/sam" | cut -f1)"
check "second copy small (dedup: +$(( (after - before) / 1024 )) kB)" '[ $(( after - before )) -lt 1500000 ]'
bip "$OWNER" buddy check
check "check passes" 'grep -q "complete and readable" "$root/last.log"'
BIP_EMIT=1 bip "$OWNER" buddy status
check "status: copy, size, verified" 'grep -q "^::bip:: buddy_to=alex|Alex|lan|" "$root/last.log" && grep -q "verified" "$root/last.log"'
BIP_EMIT=1 bip "$FRIEND" buddy status
check "friend status: Sam, used of 1 GB" 'grep -q "^::bip:: buddy_host=sam|Sam|lan|[0-9]*|1|[0-9]*|1|" "$root/last.log"'

# --- 7. Clean-up with the friend's OK, then add-only again ---
bip "$FRIEND" buddy allow-cleanup sam --hours 1
check "friend: clean-up window open (no --append-only)" '! docker inspect -f "{{.Config.Cmd}}" biphome-test-buddy-sam | grep -q -- "--append-only"'
n1="$(nsnap)"; bip "$OWNER" buddy cleanup; n2="$(nsnap)"
check "owner: clean-up done, old versions removed ($n1 -> $n2)" 'grep -q "Done:" "$root/last.log" && [ "$n2" -lt "$n1" ]'
sed -i 's/^B_CLEANUP_UNTIL=.*/B_CLEANUP_UNTIL=1000/' "$FRIEND/buddy/hosted/sam.conf"
bip "$FRIEND" buddy store-sync
check "window closed: add-only again" 'docker inspect -f "{{.Config.Cmd}}" biphome-test-buddy-sam | grep -q -- "--append-only"'
snap="$(curl -s --cacert "$ca" -u "$user:$pass" -H 'Accept: application/vnd.x.restic.rest.v2' https://127.0.0.1:18460/sam/snapshots/ | python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["name"])')"
check "DELETE refused again" '[ "$(curl -s -o /dev/null -w "%{http_code}" --cacert "$ca" -u "$user:$pass" -X DELETE "https://127.0.0.1:18460/sam/snapshots/$snap")" = 403 ]'

# --- 8. A full store says so in plain words ---
BIP_BUDDY_TEST_MAX_BYTES=2000000 BIP_EMIT=1 bip "$FRIEND" buddy invite --name Lou --from Alex --quota 1 --mode lan
code_lou="$(emitted buddy_code)"
BIP_BUDDY_CODE="$code_lou" bip "$OWNER" buddy join --name "Alex small"
bip "$OWNER" buddy backup alex-small || true
check "full store: plain-words message" 'grep -q "The space Alex small gave you is full" "$root/last.log"'

# --- 9. Restore on a new box with the recovery kit only ---
mkdir -p "$NEWBOX"; cp "$OWNER/buddy/recovery-kit-alex.html" "$root/kit.html"
bip "$NEWBOX" buddy restore --kit "$root/kit.html" --list
check "restore: lists the copies" 'grep -q "snapshots" "$root/last.log" || grep -qE "[0-9a-f]{8} +[0-9-]{10}" "$root/last.log"'
bip "$NEWBOX" buddy restore --kit "$root/kit.html" --to "$root/restored"
R="$root/restored/bip/photos"
check "restore: photos identical" '(cd "$P/library" && find . -type f -exec sha256sum {} + | sort) >"$root/a" && (cd "$R/library" && find . -type f -exec sha256sum {} + | sort) >"$root/b" && cmp -s "$root/a" "$root/b"'
check "restore: thumbnails not copied" '[ ! -e "$R/thumbs" ]'
check "restore: settings back as a bip-home backup file" 'tar tzf "$root"/restored/bip-home-restored-*.tar.gz | grep -q "settings/bip.conf"'
check "restore: no password printed" '! grep -qF "$(cat "$OWNER/secrets/buddy/to-alex/password")" "$root/last.log"'
check "restore: temporary secrets removed" '[ -z "$(ls "$NEWBOX/secrets/buddy" 2>/dev/null)" ]'
bad_kit="$(sed 's/bipkit1\.[A-Za-z0-9_-]*/bipkit1.eyJ2IjoxfQ/' "$root/kit.html")"; printf '%s' "$bad_kit" >"$root/bad.html"
bip "$NEWBOX" buddy restore --kit "$root/bad.html" --list || true
check "restore: a damaged kit is refused in plain words" 'grep -q "The code has a wrong" "$root/last.log"'

echo
if [ "$fails" = 0 ]; then echo "All end-to-end buddy tests passed."; else echo "$fails end-to-end test(s) failed."; exit 1; fi
