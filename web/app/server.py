#!/usr/bin/env python3
# bip-home admin page (runs in the bip-admin container). MIT License - https://github.com/bip-apps/bip-home
#
# Python standard library only. It serves a static page (static/) and a small JSON API. It has no
# Docker socket and no access to bip-home's settings or secrets: every action is a request to the
# host helper (runner.py) over a Unix socket, which runs the matching `bip` command.
#
# Security (see docs/web.md):
#   - listens on the home network only (the port is published on the LAN address by `bip web`);
#   - first sign-in with a one-time link made by `bip web` on the server (24 hours, used once), or, on a
#     "Bip box" (docs/box.md), the setup code from the box's bip-box.txt file (typed on the page; same
#     one-time token, only while no admin password exists, 72 hours, rate-limited);
#   - then an admin password, stored as a scrypt hash in /data/admin.json;
#   - session cookie HttpOnly + SameSite=Strict; every POST needs the session's CSRF token in a header
#     and a same-origin Origin/Referer; the Host header must be one of the page's own addresses
#     (stops DNS-rebinding tricks); failed sign-ins are rate-limited per address and overall;
#   - BipPic's admin password is only shown after typing the admin password again.
import base64
import collections
import hashlib
import hmac
import http.server
import ipaddress
import json
import os
import secrets
import socket
import socketserver
import subprocess
import threading
import re
import time
import urllib.parse

DATA = os.environ.get("BIP_WEB_DATA", "/data")
SOCK = os.environ.get("BIP_WEB_SOCK", "/run/bip/runner.sock")
STATIC = os.environ.get("BIP_WEB_STATIC", os.path.join(os.path.dirname(os.path.abspath(__file__)), "static"))
PORT = int(os.environ.get("BIP_WEB_PORT", "8090"))
HOSTS = {h.strip().lower() for h in os.environ.get("BIP_WEB_HOSTS", "").split(",") if h.strip()}
COOKIE = "bip_admin"
IDLE_S = 12 * 3600
MAX_AGE_S = 7 * 24 * 3600
MAX_SESSIONS = 64
MAX_BODY = 32 * 1024
PW_MIN, PW_MAX = 10, 200
FAIL_WINDOW_S = 15 * 60
FAIL_PER_IP = 5
FAIL_GLOBAL = 30
STATIC_FILES = {"app.js": "text/javascript", "style.css": "text/css", "icon.svg": "image/svg+xml"}
# What the page may ask the helper to run (the helper checks the arguments again, and has its own list).
ACTIONS = {"status", "doctor", "info", "access_list", "pair", "invite", "passkey", "backup", "backup_list",
           "backup_dir", "auto_updates", "update_check", "update", "access_add", "access_remove", "setup", "apply", "facts",
           # Back up at a friend's (docs/buddy.md). The recovery kit is not here: /api/reveal only.
           "buddy_join", "buddy_backup", "buddy_check", "buddy_invite", "buddy_allow_cleanup"}
RE_BUDDY_ID = re.compile(r"^[a-z0-9][a-z0-9-]{1,30}$")
SECURITY_HEADERS = {
    "Content-Security-Policy": "default-src 'self'; img-src 'self' data:; style-src 'self'; script-src 'self'; "
                               "connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'",
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "no-referrer",
    "Cache-Control": "no-store",
    "Cross-Origin-Opener-Policy": "same-origin",
    "Cross-Origin-Resource-Policy": "same-origin",
    "Permissions-Policy": "camera=(), microphone=(), geolocation=()",
}


# ---------------------------------------------------------------------------------------------
# Password hashing (scrypt, standard library)
# ---------------------------------------------------------------------------------------------
SCRYPT_N, SCRYPT_R, SCRYPT_P = 2 ** 14, 8, 1
_hash_gate = threading.Semaphore(2)   # scrypt uses ~16 MB each: keep memory small


def hash_password(pw, salt=None, n=SCRYPT_N, r=SCRYPT_R, p=SCRYPT_P):
    salt = salt or secrets.token_bytes(16)
    with _hash_gate:
        dk = hashlib.scrypt(pw.encode("utf-8"), salt=salt, n=n, r=r, p=p, maxmem=64 * 1024 * 1024, dklen=32)
    return "scrypt$%d$%d$%d$%s$%s" % (n, r, p, base64.b64encode(salt).decode(), base64.b64encode(dk).decode())


def verify_password(pw, stored):
    try:
        kind, n, r, p, salt, dk = stored.split("$")
        if kind != "scrypt":
            return False
        want = hash_password(pw, base64.b64decode(salt), int(n), int(r), int(p))
    except (ValueError, TypeError):
        return False
    return hmac.compare_digest(want.encode(), stored.encode())


# ---------------------------------------------------------------------------------------------
# Stored state: /data/admin.json (password hash), /data/setup-token ("<sha256 hex> <expiry epoch>")
# ---------------------------------------------------------------------------------------------
def _path(name):
    return os.path.join(DATA, name)


def _write(name, text):
    tmp = _path(name + ".tmp")
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(text)
    os.replace(tmp, _path(name))


def admin_hash():
    try:
        with open(_path("admin.json")) as f:
            return json.load(f).get("hash") or ""
    except (OSError, ValueError):
        return ""


def set_admin_password(pw):
    _write("admin.json", json.dumps({"hash": hash_password(pw), "changed": int(time.time())}))


_token_lock = threading.Lock()


def normalize_code(code):
    """A typed setup code: letters and digits only, upper case ("abcd-efgh 2345" -> "ABCDEFGH2345").
    Must match `box_norm` in lib/box.sh, which stores the code's SHA-256."""
    return re.sub(r"[^A-Za-z0-9]", "", code).upper() if isinstance(code, str) else ""


def is_box():
    """A Bip box (docs/box.md): the sign-in page offers to type the setup code."""
    return os.path.exists(_path("box"))


def use_setup_token(token):
    """True once for a valid, unexpired token from `bip web`; the token is deleted when used."""
    if not token or len(token) > 200:
        return False
    with _token_lock:
        try:
            with open(_path("setup-token")) as f:
                digest, expiry = f.read().split()[:2]
        except (OSError, ValueError):
            return False
        got = hashlib.sha256(token.encode("utf-8", "replace")).hexdigest()
        if not hmac.compare_digest(got, digest.lower()):
            return False
        try:
            os.unlink(_path("setup-token"))
        except OSError:
            return False
        return time.time() < int(expiry)


# ---------------------------------------------------------------------------------------------
# Sessions and sign-in rate limit (in memory: restarting the page signs everyone out)
# ---------------------------------------------------------------------------------------------
class Session:
    def __init__(self, via_token):
        self.id = secrets.token_urlsafe(32)
        self.csrf = secrets.token_urlsafe(32)
        self.created = self.seen = time.time()
        self.via_token = via_token


class Sessions:
    def __init__(self):
        self.d = {}
        self.lock = threading.Lock()

    def new(self, via_token=False):
        s = Session(via_token)
        with self.lock:
            self._expire()
            while len(self.d) >= MAX_SESSIONS:
                self.d.pop(min(self.d.values(), key=lambda x: x.seen).id)
            self.d[s.id] = s
        return s

    def get(self, sid):
        if not sid:
            return None
        with self.lock:
            self._expire()
            s = self.d.get(sid)
            if s:
                s.seen = time.time()
            return s

    def drop(self, sid):
        with self.lock:
            self.d.pop(sid, None)

    def drop_others(self, keep):
        with self.lock:
            self.d = {k: v for k, v in self.d.items() if k == keep}

    def _expire(self):
        now = time.time()
        for k in [k for k, s in self.d.items() if now - s.seen > IDLE_S or now - s.created > MAX_AGE_S]:
            del self.d[k]


class Limiter:
    def __init__(self):
        self.ip = collections.defaultdict(collections.deque)
        self.all = collections.deque()
        self.lock = threading.Lock()

    def _trim(self, q, now):
        while q and now - q[0] > FAIL_WINDOW_S:
            q.popleft()

    def blocked(self, ip):
        now = time.time()
        with self.lock:
            q = self.ip[ip]
            self._trim(q, now)
            self._trim(self.all, now)
            return len(q) >= FAIL_PER_IP or len(self.all) >= FAIL_GLOBAL

    def fail(self, ip):
        now = time.time()
        with self.lock:
            self.ip[ip].append(now)
            self.all.append(now)

    def ok(self, ip):
        with self.lock:
            self.ip.pop(ip, None)


SESSIONS = Sessions()
LIMIT = Limiter()


# ---------------------------------------------------------------------------------------------
# The host helper
# ---------------------------------------------------------------------------------------------
class HelperDown(Exception):
    pass


def helper(req, timeout=150):
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(timeout)
        s.connect(SOCK)
        s.sendall(json.dumps(req).encode() + b"\n")
        buf = b""
        while True:
            chunk = s.recv(65536)
            if not chunk:
                break
            buf += chunk
        s.close()
        return json.loads(buf.decode())
    except (OSError, ValueError, AttributeError) as e:
        raise HelperDown(str(e))


def parse_emits(text):
    """'::bip:: key=value' lines (printed by `bip` for the page) -> {key: [values...]}."""
    out = {}
    for line in text.splitlines():
        if line.startswith("::bip:: ") and "=" in line:
            k, v = line[8:].split("=", 1)
            out.setdefault(k.strip(), []).append(v)
    return out



# The connection catalog is intentionally admin-only and contains configured routes,
# not proof of reachability or permission to use them. Never return helper output,
# user info, secrets, passkeys, or pairing links here.
CONNECT_APPS = ("bipplay", "bippic")
CONNECT_MODES = ("lan", "tailscale", "domain")
CONNECT_LAN = tuple(ipaddress.ip_network(n) for n in (
    "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "fc00::/7"))
DNS_LABEL = re.compile(r"^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$")


def safe_connect_url(value, mode):
    # Reject credentials, whitespace, query strings, fragments, and non-root
    # paths: these are service origins, not invitations or arbitrary links.
    if not isinstance(value, str) or not value.isascii() or len(value) > 300:
        return None
    if any(c.isspace() or ord(c) < 32 or c == "\\" for c in value):
        return None
    try:
        u = urllib.parse.urlsplit(value)
        host = u.hostname
        if (u.scheme != "https" or not host or u.username is not None or
                u.password is not None or u.path not in ("", "/") or
                "?" in value or "#" in value):
            return None
        port = u.port
        if port is not None and not 1 <= port <= 65535:
            return None
        try:
            ip = ipaddress.ip_address(host)
        except ValueError:
            ip = None
        if mode == "lan":
            if ip is None or not any(ip in network for network in CONNECT_LAN if ip.version == network.version):
                return None
        else:
            if ip is not None or len(host) > 253:
                return None
            labels = host.split(".")
            if len(labels) < 2 or not all(DNS_LABEL.fullmatch(x) for x in labels):
                return None
            if mode == "tailscale" and not host.endswith(".ts.net"):
                return None
            if mode == "domain" and (host.endswith((".ts.net", ".local", ".localhost", ".internal")) or labels[-1].isdigit()):
                return None
            if mode not in ("tailscale", "domain"):
                return None
        origin_host = "[" + host + "]" if ip is not None and ip.version == 6 else host
        return "https://" + origin_host + (":" + str(port) if port and port != 443 else "")
    except (ValueError, UnicodeError):
        return None


def connect_plan(emits):
    def last(key):
        values = emits.get(key) or [""]
        return values[-1]
    apps = [a for a in CONNECT_APPS if a in last("apps").split()]
    modes = [m for m in CONNECT_MODES if m in last("access").split()]
    ready = last("done") == "1"
    routes = {}
    if ready:
        for entry in emits.get("address", []):
            parts = entry.split()
            if len(parts) != 3:
                continue
            app, mode, raw = parts
            if app not in apps or mode not in modes:
                continue
            url = safe_connect_url(raw, mode)
            if url is not None:
                routes.setdefault((app, mode), set()).add(url)
    services = []
    for app in apps:
        choices = []
        for mode in modes:
            candidates = routes.get((app, mode), set())
            # Ambiguous same-mode routes are not safe automatic suggestions.
            if len(candidates) != 1:
                continue
            choices.append({
                "mode": mode, "origin": next(iter(candidates)),
                "trust": "invite_certificate_pin" if mode == "lan" else "verified_https",
                "requiresPairing": True, "availability": "configured",
            })
        services.append({"app": app, "routes": choices,
                         "preferredMode": choices[0]["mode"] if choices else None})
    return {"schema": "bip-connect/catalog-v1", "setupComplete": ready,
            "routeOrder": list(CONNECT_MODES), "services": services,
            "automaticDiscovery": False, "automaticReconnect": False}

def qr_svg(text):
    try:
        p = subprocess.run(["qrencode", "-t", "SVG", "-m", "2", "-l", "M", "-o", "-"], input=text.encode(),
                           stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=10)
        return p.stdout if p.returncode == 0 else b""
    except (OSError, subprocess.TimeoutExpired):
        return b""


# ---------------------------------------------------------------------------------------------
# HTTP
# ---------------------------------------------------------------------------------------------
class Handler(http.server.BaseHTTPRequestHandler):
    server_version = "bip-admin"
    sys_version = ""
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):   # no access log: URLs may carry one-time links
        pass

    # --- helpers ---
    def send(self, code, body=b"", ctype="application/json", headers=None):
        if isinstance(body, (dict, list)):
            body = json.dumps(body).encode()
        elif isinstance(body, str):
            body = body.encode()
        self.send_response(code)
        for k, v in SECURITY_HEADERS.items():
            self.send_header(k, v)
        self.send_header("Content-Type", ctype + ("; charset=utf-8" if ctype.startswith("text/") or ctype.endswith("json") else ""))
        self.send_header("Content-Length", str(len(body)))
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def err(self, code, msg):
        self.send(code, {"error": msg})

    def ip(self):
        return self.client_address[0]

    def host_ok(self):
        host = (self.headers.get("Host") or "").lower()
        # 127.0.0.1:<port> is the container's own health check (a browser never sends it for a LAN page).
        return not HOSTS or host in HOSTS or host == f"127.0.0.1:{PORT}"

    def session(self):
        raw = self.headers.get("Cookie") or ""
        for part in raw.split(";"):
            k, _, v = part.strip().partition("=")
            if k == COOKIE:
                return SESSIONS.get(v)
        return None

    def cookie(self, s):
        if s is None:
            return f"{COOKIE}=; Path=/; HttpOnly; SameSite=Strict; Max-Age=0"
        return f"{COOKIE}={s.id}; Path=/; HttpOnly; SameSite=Strict; Max-Age={MAX_AGE_S}"

    def same_origin(self):
        host = self.headers.get("Host") or ""
        want = "http://" + host
        origin = self.headers.get("Origin")
        if origin is not None:
            return origin in (want, "https://" + host)
        ref = self.headers.get("Referer") or ""
        return ref.startswith(want + "/") or ref.startswith("https://" + host + "/")

    def body(self):
        try:
            n = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            return None
        if n < 0 or n > MAX_BODY:
            return None
        try:
            d = json.loads(self.rfile.read(n).decode() or "{}")
        except (ValueError, UnicodeDecodeError):
            return None
        return d if isinstance(d, dict) else None

    # --- GET ---
    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        if not self.host_ok():
            return self.err(421, "Use the address printed by `bip web`.")
        u = urllib.parse.urlsplit(self.path)
        q = urllib.parse.parse_qs(u.query)
        path = u.path
        if path in ("/", "/index.html"):
            return self.static("index.html", "text/html")
        if path.startswith("/static/") and path[8:] in STATIC_FILES:
            return self.static(path[8:], STATIC_FILES[path[8:]])
        if path == "/setup":
            token = (q.get("token") or [""])[0]
            if LIMIT.blocked(self.ip()):
                return self.send(303, b"", "text/plain", {"Location": "/?e=wait"})
            if use_setup_token(token):
                LIMIT.ok(self.ip())
                s = SESSIONS.new(via_token=True)
                return self.send(303, b"", "text/plain", {"Location": "/", "Set-Cookie": self.cookie(s)})
            LIMIT.fail(self.ip())
            return self.send(303, b"", "text/plain", {"Location": "/?e=token"})
        if path == "/api/me":
            s = self.session()
            if not s:
                return self.send(200, {"auth": False, "hasPassword": bool(admin_hash()), "box": is_box()})
            return self.send(200, {"auth": True, "csrf": s.csrf, "hasPassword": bool(admin_hash()),
                                   "viaToken": s.via_token})
        s = self.session()
        if not s:
            return self.err(401, "Please sign in.")
        if not admin_hash() and path != "/api/me":
            return self.err(403, "Choose your admin password first.")
        if path == "/api/facts":
            return self.api_facts()
        if path == "/api/connect":
            return self.api_connect()
        if path == "/api/jobs":
            return self.relay({"op": "jobs"})
        if path == "/api/job":
            try:
                off = int((q.get("offset") or ["0"])[0])
            except ValueError:
                off = 0
            return self.relay({"op": "job", "job": (q.get("id") or [""])[0][:64], "offset": max(0, off)})
        if path == "/api/backups":
            return self.api_call("backup_list")
        if path == "/api/buddy":
            return self.api_call("buddy_status")
        if path == "/qr":
            d = (q.get("d") or [""])[0]
            if not d or len(d) > 1500:
                return self.err(400, "bad QR text")
            svg = qr_svg(d)
            return self.send(200, svg, "image/svg+xml") if svg else self.err(404, "no QR")
        return self.err(404, "not found")

    def static(self, name, ctype):
        try:
            with open(os.path.join(STATIC, name), "rb") as f:
                return self.send(200, f.read(), ctype)
        except OSError:
            return self.err(404, "not found")

    def relay(self, req):
        try:
            return self.send(200, helper(req))
        except HelperDown:
            return self.err(503, "The bip-home helper isn't running. On the server: sudo systemctl restart bip-home-web")

    def api_call(self, action):
        try:
            r = helper({"op": "call", "action": action})
        except HelperDown:
            return self.err(503, "The bip-home helper isn't running. On the server: sudo systemctl restart bip-home-web")
        if not r.get("ok"):
            return self.err(502, r.get("error") or "failed")
        out = r.get("out", "")
        return self.send(200, {"rc": r.get("rc"), "out": out, "emits": parse_emits(out)})

    def api_facts(self):
        return self.api_call("facts")

    def api_connect(self):
        try:
            r = helper({"op": "call", "action": "facts"})
        except HelperDown:
            return self.err(503, "The Bip Home helper is unavailable.")
        if not r.get("ok") or r.get("rc") != 0:
            return self.err(502, "Could not read the connection settings.")
        return self.send(200, connect_plan(parse_emits(r.get("out", ""))))

    # --- POST ---
    def do_POST(self):
        if not self.host_ok():
            return self.err(421, "Use the address printed by `bip web`.")
        if not self.same_origin():
            return self.err(403, "Cross-site request refused.")
        path = urllib.parse.urlsplit(self.path).path
        d = self.body()
        if d is None:
            return self.err(400, "bad request")
        if path == "/api/login":
            return self.login(d)
        if path == "/api/claim":
            return self.claim(d)
        s = self.session()
        if not s:
            return self.err(401, "Please sign in.")
        if not hmac.compare_digest((self.headers.get("X-CSRF") or "").encode(), s.csrf.encode()):
            return self.err(403, "Please reload the page.")
        if path == "/api/logout":
            SESSIONS.drop(s.id)
            return self.send(200, {"ok": True}, headers={"Set-Cookie": self.cookie(None)})
        if path == "/api/password":
            return self.change_password(s, d)
        if not admin_hash():
            return self.err(403, "Choose your admin password first.")
        if path == "/api/run":
            action = d.get("action")
            if action not in ACTIONS:
                return self.err(400, "unknown action")
            args = d.get("args") if isinstance(d.get("args"), dict) else {}
            sec = d.get("secrets") if isinstance(d.get("secrets"), dict) else {}
            return self.relay({"op": "start", "action": action, "args": args, "secrets": sec})
        if path == "/api/cancel":
            return self.relay({"op": "cancel", "job": str(d.get("job", ""))[:64]})
        if path == "/api/reveal":
            return self.reveal(d)
        return self.err(404, "not found")

    def check_pw(self, pw):
        """True if the admin password is right; otherwise sends the error and returns False."""
        ip = self.ip()
        if LIMIT.blocked(ip):
            self.err(429, "Too many tries. Wait 15 minutes.")
            return False
        stored = admin_hash()
        if not stored or not isinstance(pw, str) or not verify_password(pw, stored):
            LIMIT.fail(ip)
            self.err(401, "Wrong password.")
            return False
        LIMIT.ok(ip)
        return True

    def login(self, d):
        if not admin_hash():
            return self.err(403, "No password yet: on the server, run `bip web` and open the link it prints.")
        if not self.check_pw(d.get("password")):
            return None
        s = SESSIONS.new()
        return self.send(200, {"ok": True}, headers={"Set-Cookie": self.cookie(s)})

    def claim(self, d):
        """First sign-in by typing the setup code (Bip box) instead of opening the link. Same one-time
        token as the link, so the same rules: used once, expires, rate-limited; only before the admin
        password exists (afterwards: the password, or `bip web` on the server)."""
        ip = self.ip()
        if LIMIT.blocked(ip):
            return self.err(429, "Too many tries. Wait 15 minutes.")
        if admin_hash():
            return self.err(403, "This box already has an admin password: sign in with it.")
        raw = d.get("code")
        if not isinstance(raw, str) or len(raw) > 200:
            return self.err(400, "bad request")
        norm = normalize_code(raw)
        # The code from bip-box.txt (stored normalized), or a `bip web` link's token typed by hand.
        if (len(norm) >= 10 and use_setup_token(norm)) or use_setup_token(raw.strip()):
            LIMIT.ok(ip)
            s = SESSIONS.new(via_token=True)
            return self.send(200, {"ok": True}, headers={"Set-Cookie": self.cookie(s)})
        LIMIT.fail(ip)
        return self.err(401, "That code doesn't work (already used, too old, or mistyped).")

    def change_password(self, s, d):
        new = d.get("new")
        if not isinstance(new, str) or not PW_MIN <= len(new) <= PW_MAX:
            return self.err(400, f"Use {PW_MIN} to {PW_MAX} characters.")
        # The one-time link proves you are at the server: it may set a password without the old one.
        if admin_hash() and not s.via_token:
            if not self.check_pw(d.get("current")):
                return None
        set_admin_password(new)
        s.via_token = False
        SESSIONS.drop_others(s.id)
        return self.send(200, {"ok": True})

    def reveal(self, d):
        if d.get("what") == "buddy_kit":
            return self.reveal_kit(d)
        if not self.check_pw(d.get("password")):
            return None
        try:
            r = helper({"op": "call", "action": "password"})
        except HelperDown:
            return self.err(503, "The bip-home helper isn't running.")
        out = r.get("out", "") if r.get("ok") else ""
        email = pw = ""
        for line in out.splitlines():
            line = line.strip()
            if line.startswith("email:"):
                email = line[6:].strip()
            elif line.startswith("password:"):
                pw = line[9:].strip()
        if not pw:
            return self.err(404, "No BipPic password here.")
        return self.send(200, {"email": email, "password": pw})

    def reveal_kit(self, d):
        """The recovery kit of "Back up at a friend's" (a printable page with its passwords): like the BipPic
        password, only after the admin password is typed again, and never kept by the page."""
        bid = str(d.get("id") or "")
        if bid and not RE_BUDDY_ID.match(bid):
            return self.err(400, "which friend?")
        if not self.check_pw(d.get("password")):
            return None
        try:
            r = helper({"op": "call", "action": "buddy_kit", "args": {"id": bid} if bid else {}})
        except HelperDown:
            return self.err(503, "The bip-home helper isn't running.")
        out = r.get("out", "") if r.get("ok") else ""
        i = out.find("<!doctype html>")
        if r.get("rc") != 0 or i < 0:
            return self.err(404, "No recovery kit here (back up at a friend's first).")
        return self.send(200, {"html": out[i:], "name": f"bip-recovery-kit{'-' + bid if bid else ''}.html"})


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def main():
    srv = Server(("0.0.0.0", PORT), Handler)   # inside the container; published on the LAN address only
    print(f"bip-home admin page on port {PORT}", flush=True)
    srv.serve_forever()


if __name__ == "__main__":
    main()
