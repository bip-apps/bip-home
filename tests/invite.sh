#!/usr/bin/env bash
# shellcheck disable=SC1090,SC2034  # sources lib files by path; sets CONF_* read by those libs
# `bip invite circle` (one QR code for photos and videos) against a fake BipPic server on 127.0.0.1:
# checks the request (admin key, "videos": true, age), the QR code / emitted lines, the photos-only
# fallback, the errors, and that no key or token is printed. Needs bash, python3, curl, openssl.
# Starts no containers. Usage: bash tests/invite.sh
set -Eeuo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
command -v python3 >/dev/null 2>&1 || { echo "skip: python3 is missing"; exit 0; }
tmp="$(mktemp -d)"; pid=""
trap '[ -n "$pid" ] && kill "$pid" 2>/dev/null; rm -rf "$tmp"' EXIT
export NO_COLOR=1 BIP_HOME="$tmp/home" BIP_NO_TAILSCALE=1 BIP_NO_CRON=1 BIP_YES=1 BIP_EMIT=1
export BIP_TS_NAME=host.example.ts.net BIP_PREFIX=bipinvitetest-

# Fake BipPic: POST /family/invites; the body is saved in $tmp/req.json.
cat >"$tmp/fake.py" <<'PY'
import json, sys, time
from http.server import BaseHTTPRequestHandler, HTTPServer
out, port_file = sys.argv[1], sys.argv[2]
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        json.dump({"body": body, "key": self.headers.get("x-api-key")}, open(out, "w"))
        name = body.get("name")
        if name == "Conflict":
            code, ans = 409, {"detail": "BipPlay isn't linked to this server: invite to photos only"}
        else:
            ans = {"url": "https://host.example.ts.net:8443/join/PHOTOCODE123", "approved": True,
                   "app_link": "bippic://join?s=https%3A%2F%2Fhost.example.ts.net%3A8443&c=PHOTOCODE123",
                   "qr_link": "https://host.example.ts.net:8443/join/PHOTOCODE123",
                   "expires_at": int(time.time()) + 2 * 86400, "videos": name != "Down"}
            if name == "Down":
                ans["videos_problem"] = "Photos only: BipPlay is not reachable right now. Try again later for videos."
            code = 200
        data = json.dumps(ans).encode()
        self.send_response(code); self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
s = HTTPServer(("127.0.0.1", 0), H)
open(port_file, "w").write(str(s.server_address[1]))
s.serve_forever()
PY
python3 "$tmp/fake.py" "$tmp/req.json" "$tmp/port" & pid=$!
for _ in $(seq 50); do [ -s "$tmp/port" ] && break; sleep 0.1; done
export BIP_PORT_BIPPIC; BIP_PORT_BIPPIC="$(cat "$tmp/port")"

run() { # args... -> output in $tmp/out, status in $rc
  rc=0
  (
    for f in common compose access bipplay bippic invite; do . "$here/lib/$f.sh"; done
    show_qr() { :; }
    conf_load; CONF_APPS="${APPS:-bipplay bippic}"; CONF_ACCESS="${ACCESS:-tailscale}"
    secret_set IMMICH_API_KEY admin-key-0123456789
    circle_token >/dev/null
    cmd_invite "$@"
  ) >"$tmp/out" 2>&1 || rc=$?
}
fails=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; sed 's/^/     /' "$tmp/out"; fails=$((fails + 1)); fi; }
has() { grep -qxF -- "$1" "$tmp/out"; }
req() { python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(eval(sys.argv[2]))' "$tmp/req.json" "$1"; }

run circle --kid Léo --age 9
check "circle invite made" '[ "$rc" = 0 ] && has "::bip:: invite_app=circle" && has "::bip:: invite_videos=1"'
req_ok() { [ "$(req 'd["key"] == "admin-key-0123456789" and d["body"] == {"name": "Léo", "role": "kid", "videos": True, "age": 9}')" = True ]; }
check "request: admin key, videos, age" req_ok
check "QR code is the photo invite page" 'has "::bip:: invite_qr=https://host.example.ts.net:8443/join/PHOTOCODE123"'
check "no key or token printed" '! grep -q "admin-key-0123456789" "$tmp/out" && ! grep -qF "$(sed -n "s/^CIRCLE_INVITE_TOKEN=//p" "$BIP_HOME/secrets/secrets.env")" "$tmp/out"'

run circle --adult Down
check "BipPlay down: photos only, said so" '[ "$rc" = 0 ] && has "::bip:: invite_app=bippic" && grep -q "invite_problem=Photos only" "$tmp/out"'

run circle --adult Conflict
check "not linked yet: tells to run bip apply" '[ "$rc" != 0 ] && grep -q "bip apply" "$tmp/out"'

run circle --adult Sam --mode lan
check "--mode other than the photo address refused" '[ "$rc" != 0 ] && grep -q "circle invite uses" "$tmp/out"'

APPS=bippic run circle --adult Sam
check "circle needs both apps" '[ "$rc" != 0 ] && grep -q "needs both" "$tmp/out"'

ACCESS=lan BIP_LAN_IP=192.0.2.10 run circle --adult Sam
check "circle needs BipPic family features" '[ "$rc" != 0 ] && grep -q "family features" "$tmp/out"'

run --adult Ana
check "both apps, no app named: circle by default" '[ "$rc" = 0 ] && has "::bip:: invite_app=circle"'

[ "$fails" = 0 ] && echo "All invite checks passed." || { echo "$fails failure(s)"; exit 1; }
