#!/usr/bin/env python3
# bip-home admin page helper. MIT License - https://github.com/bip-apps/bip-home
#
# Runs on the host as root (systemd unit bip-home-web.service, installed by `bip web`). The admin
# page itself runs in an unprivileged container WITHOUT the Docker socket; when you press a button it
# asks this helper, over a Unix socket that only the page's user can open, to run one of a FIXED
# list of `bip` commands. Arguments are checked here (the page is not trusted) and passed as an
# argument list, never through a shell. So the page can do what the `bip` command does, and nothing
# else: it can't run other programs, read files, or reach Docker.
#
# Protocol: one JSON request per connection (at most 64 KiB), one JSON answer.
#   {"op": "start", "action": A, "args": {...}, "secrets": {...}} -> {"ok": true, "job": ID}
#   {"op": "call",  "action": A, ...}   quick read-only actions, waits    -> {"ok", "rc", "out"}
#   {"op": "job", "job": ID, "offset": N}  output since N                -> {"ok", "data", "offset", "done", "rc"}
#   {"op": "jobs"}                         recent jobs                     -> {"ok", "jobs": [...]}
#   {"op": "cancel", "job": ID}            stop a running job
# Secrets (tunnel tokens, parent PIN) go to `bip` as environment variables, never in the argument
# list, and are blanked out of the output. The output of `password` is never kept.
import json
import os
import posixpath
import re
import signal
import socket
import struct
import subprocess
import sys
import threading
import time
import uuid

BIP_HOME = os.environ.get("BIP_HOME", "/opt/bip-home")
BIP = os.environ.get("BIP_WEB_BIP") or os.path.join(BIP_HOME, "app", "bin", "bip")
SOCK_DIR = os.path.join(BIP_HOME, "web", "sock")
SOCK = os.path.join(SOCK_DIR, "runner.sock")
WEB_UID = int(os.environ.get("BIP_WEB_UID", "10790"))
MAX_REQ = 64 * 1024
MAX_OUT = 2 * 1024 * 1024
KEEP_JOBS = 20
CALL_TIMEOUT = 120

MODES = ("lan", "tailscale", "domain")
RE_EMAIL = re.compile(r"^[^@\s'\"\\`$<>]{1,64}@[A-Za-z0-9.-]{1,190}\.[A-Za-z]{2,63}$")
RE_TZ = re.compile(r"^(UTC|[A-Za-z]+(/[A-Za-z0-9_+-]+){1,2})$")
RE_DOMAIN = re.compile(r"^(?=.{4,253}$)([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.){2,}[a-z]{2,63}$")
RE_NAME = re.compile(r"^[^\x00-\x1f\x7f<>\"`\\$;|&{}]{1,40}$")
RE_PIN = re.compile(r"^[0-9]{4,12}$")
RE_TUNNEL = re.compile(r"^eyJ[A-Za-z0-9_=+/-]{20,4000}$")
RE_CFAPI = re.compile(r"^[A-Za-z0-9_-]{20,200}$")
RE_DIR = re.compile(r"^/[A-Za-z0-9._/ -]{1,200}$")
RE_JWT = re.compile(r"eyJ[A-Za-z0-9_=+/-]{30,}")
BACKUP_ROOTS = ("/mnt/", "/media/", "/srv/", "/home/", "/data/", "/backup/", "/backups/")
# Back up at a friend's (docs/buddy.md): the code a friend's box made (address + login: a secret),
# and the short names bip gives friends ("sam", "alex-2").
RE_BUDDY_CODE = re.compile(r"^bipbuddy1\.[A-Za-z0-9_-]{40,2000}$")
RE_BUDDY_ID = re.compile(r"^[a-z0-9][a-z0-9-]{1,30}$")

# Read-only actions may run while a change (setup, update, access...) is running; changes run one at a time.
READ_ONLY = {"facts", "version", "status", "doctor", "info", "access_list", "pair", "invite", "passkey",
             "password", "backup_list", "buddy_status", "buddy_kit"}
CALLABLE = {"facts", "version", "status", "access_list", "backup_list", "password", "buddy_status", "buddy_kit"}
# Outputs that ARE secrets on purpose: only as a quick call (the page asks for its password first), never
# as a job (jobs keep their output in memory for the page to read back).
SECRET_OUTPUT = {"password", "buddy_kit"}


class Refused(Exception):
    pass


def _s(args, key, default=""):
    v = args.get(key, default)
    if v is None:
        v = default
    if not isinstance(v, (str, int)):
        raise Refused(f"{key}: wrong type")
    return str(v).strip()


def _mode(args, key="mode", required=False):
    m = _s(args, key)
    if m in ("home", "wifi"):
        m = "lan"
    if not m and not required:
        return ""
    if m not in MODES:
        raise Refused("mode must be lan, tailscale or domain")
    return m


def _domain(v):
    v = v.lower().removeprefix("https://").split("/")[0]
    if not RE_DOMAIN.match(v):
        raise Refused("use a full name with your domain, like photos.example.org")
    return v


def _backup_dir(v):
    if not v or not RE_DIR.match(v) or ".." in v.split("/"):
        raise Refused("folder: use a full path like /mnt/backup-disk/bip")
    v = posixpath.normpath(v)
    home = posixpath.normpath(BIP_HOME) + "/"
    parts = [p for p in v.split("/") if p]
    if v.startswith(home):
        return v
    if not v.startswith(BACKUP_ROOTS):
        raise Refused("folder: choose a place under /mnt, /media, /srv, /home, /data or /backup")
    if len(parts) < 3:
        raise Refused("folder: use a sub-folder, like /mnt/backup-disk/bip (not the disk or home folder itself)")
    return v


def _secrets(secrets, args):
    """Optional Cloudflare tokens -> env."""
    env = {}
    t = _s(secrets, "cf_tunnel_token")
    if t:
        t = re.sub(r"^.*--token[ =]", "", t).replace(" ", "").replace("\n", "")
        if not RE_TUNNEL.match(t):
            raise Refused("that doesn't look like a tunnel token (it starts with eyJ)")
        env["BIP_CF_TUNNEL_TOKEN"] = t
    a = _s(secrets, "cf_api_token")
    if a:
        if not RE_CFAPI.match(a):
            raise Refused("that doesn't look like a Cloudflare API token")
        env["BIP_CF_API_TOKEN"] = a
    return env


def build(action, args=None, secrets=None):
    """-> (argv, extra_env). Raises Refused for anything not on the list."""
    args = args if isinstance(args, dict) else {}
    secrets = secrets if isinstance(secrets, dict) else {}
    env = {}
    if action == "facts":
        return [BIP, "web", "facts"], env
    if action == "version":
        return [BIP, "version"], env
    if action == "status":
        return [BIP, "status"], env
    if action == "doctor":
        return [BIP, "doctor"], env
    if action == "info":
        return [BIP, "info"], env
    if action == "access_list":
        return [BIP, "access", "list"], env
    if action == "passkey":
        return [BIP, "passkey"], env
    if action == "password":
        return [BIP, "password"], env
    if action == "backup_list":
        return [BIP, "backup", "--list"], env
    if action == "apply":
        return [BIP, "apply"], env
    if action == "update_check":
        return [BIP, "update", "--dry-run"], env
    if action == "update":
        return [BIP, "update", "--yes"], env
    if action == "pair":
        m = _mode(args)
        return [BIP, "pair"] + ([m] if m else []), env
    if action == "invite":
        app = _s(args, "app")
        if app not in ("bipplay", "bippic", "circle"):
            raise Refused("app must be bipplay, bippic or circle")
        kind = _s(args, "kind")
        if kind not in ("adult", "kid"):
            raise Refused("adult or kid?")
        name = _s(args, "name")
        if not RE_NAME.match(name) or name.startswith("-"):
            raise Refused("the name must be 1 to 40 characters (letters, spaces, - and ')")
        argv = [BIP, "invite", app, "--" + kind, name]
        age = _s(args, "age")
        if age:
            if kind != "kid" or not age.isdigit() or not 3 <= int(age) <= 17:
                raise Refused("age: a number from 3 to 17, for kids")
            if app in ("bipplay", "circle"):
                argv += ["--age", str(int(age))]
        m = _mode(args)
        if m and app != "circle":       # a circle invite uses the addresses the servers are set up with
            argv += ["--mode", m]
        pin = _s(secrets, "pin")
        if pin:
            if not RE_PIN.match(pin):
                raise Refused("the parent PIN is 4 to 12 digits")
            env["BIP_PARENT_PIN"] = pin
        return argv, env
    if action == "backup":
        to = _s(args, "to")
        return [BIP, "backup"] + (["--to", _backup_dir(to)] if to else []), env
    if action == "auto_updates":
        on = _s(args, "on")
        if on not in ("on", "off"):
            raise Refused("on: on or off")
        return [BIP, "config", "auto-updates", on], env
    if action == "backup_dir":
        return [BIP, "config", "backup-dir", _backup_dir(_s(args, "dir"))], env
    # --- Back up at a friend's ---
    if action == "buddy_status":
        return [BIP, "buddy", "status"], env
    if action == "buddy_join":
        code = re.sub(r"\s+", "", _s(secrets, "code"))
        m = re.search(r"bipbuddy1\.[A-Za-z0-9_-]+", code)
        if not m or not RE_BUDDY_CODE.match(m.group(0)):
            raise Refused("that isn't a backup-buddy code (it starts with bipbuddy1.)")
        env["BIP_BUDDY_CODE"] = m.group(0)     # a secret: environment, never the argument list
        argv = [BIP, "buddy", "join"]
        name = _s(args, "name")
        if name:
            if not RE_NAME.match(name) or name.startswith("-"):
                raise Refused("the name must be 1 to 40 characters")
            argv += ["--name", name]
        return argv, env
    if action in ("buddy_backup", "buddy_check"):
        return [BIP, "buddy", action[6:]], env
    if action == "buddy_invite":
        name, me = _s(args, "name"), _s(args, "from")
        for n in (name, me):
            if not RE_NAME.match(n) or n.startswith("-"):
                raise Refused("names must be 1 to 40 characters (letters, spaces, - and ')")
        q = _s(args, "quota")
        if not q.isdigit() or not 1 <= int(q) <= 100000:
            raise Refused("space: a number of GB from 1 to 100000")
        argv = [BIP, "buddy", "invite", "--name", name, "--from", me, "--quota", str(int(q))]
        m = _mode(args)
        if m:
            argv += ["--mode", m]
        return argv, env
    if action == "buddy_allow_cleanup":
        u = _s(args, "user")
        if not RE_BUDDY_ID.match(u):
            raise Refused("which friend?")
        h = _s(args, "hours") or "48"
        if not h.isdigit() or not 1 <= int(h) <= 168:
            raise Refused("hours: 1 to 168")
        return [BIP, "buddy", "allow-cleanup", u, "--hours", str(int(h))], env
    if action == "buddy_kit":
        u = _s(args, "id")
        if u and not RE_BUDDY_ID.match(u):
            raise Refused("which friend?")
        return [BIP, "buddy", "kit"] + ([u] if u else []) + ["--stdout"], env
    if action == "access_add":
        m = _mode(args, required=True)
        argv = [BIP, "access", "add", m]
        if m == "domain":
            argv.append(_domain(_s(args, "domain")))
            env.update(_secrets(secrets, args))
        return argv, env
    if action == "access_remove":
        return [BIP, "access", "remove", _mode(args, required=True)], env
    if action == "setup":
        email = _s(args, "email")
        if not RE_EMAIL.match(email):
            raise Refused("that doesn't look like an email")
        tz = _s(args, "tz") or "UTC"
        if not RE_TZ.match(tz):
            raise Refused("time zone: like Europe/Paris or America/New_York")
        apps = _s(args, "apps")
        if apps not in ("bipplay", "bippic", "both"):
            raise Refused("apps: bipplay, bippic or both")
        mode = _mode(args, "access", required=True)
        env.update({"BIP_EMAIL": email, "BIP_TZ": tz, "BIP_APPS": apps, "BIP_ACCESS": mode})
        if mode == "domain":
            env["BIP_DOMAIN"] = _domain(_s(args, "domain"))
            env.update(_secrets(secrets, args))
            if "BIP_CF_TUNNEL_TOKEN" not in env:
                raise Refused("your own domain needs the Cloudflare tunnel token")
        return [BIP, "setup", "--yes"], env
    raise Refused("unknown action")


def base_env():
    env = {k: v for k, v in os.environ.items()
           if k.startswith("BIP_") and k not in ("BIP_WEB_BIP", "BIP_EMIT", "BIP_YES")}
    env.update({
        "PATH": os.environ.get("PATH", "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"),
        "HOME": os.environ.get("HOME", "/root"),
        "LANG": "C.UTF-8",
        "BIP_HOME": BIP_HOME,
        "NO_COLOR": "1",
        "BIP_EMIT": "1",   # machine-readable "::bip:: key=value" lines for the page
        "BIP_YES": "1",    # never wait for terminal answers: the page gives them up front
    })
    return env


def redact(text, hidden):
    for h in hidden:
        if h and len(h) >= 4:
            text = text.replace(h, "[hidden]")
    return RE_JWT.sub("[hidden]", text)


class Job:
    def __init__(self, action, argv, env, hidden):
        self.id = uuid.uuid4().hex[:16]
        self.action = action
        self.started = time.time()
        self.out = []
        self.size = 0
        self.rc = None
        self.lock = threading.Lock()
        self.hidden = hidden
        self.proc = subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                     stderr=subprocess.STDOUT, env=env, start_new_session=True)
        threading.Thread(target=self._pump, daemon=True).start()

    def _pump(self):
        for raw in iter(self.proc.stdout.readline, b""):
            line = redact(raw.decode("utf-8", "replace"), self.hidden)
            with self.lock:
                if self.size < MAX_OUT:
                    self.out.append(line)
                    self.size += len(line)
        self.rc = self.proc.wait()
        self.hidden = ()

    @property
    def done(self):
        return self.rc is not None

    def text(self):
        with self.lock:
            return "".join(self.out)

    def cancel(self):
        if not self.done:
            try:
                os.killpg(self.proc.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass

    def info(self):
        return {"id": self.id, "action": self.action, "started": int(self.started), "done": self.done,
                "rc": self.rc, "readOnly": self.action in READ_ONLY}


class Runner:
    def __init__(self):
        self.jobs = {}
        self.order = []
        self.lock = threading.Lock()

    def busy(self):
        return next((j for j in self.jobs.values() if not j.done and j.action not in READ_ONLY), None)

    def any_running(self):
        return any(not j.done for j in self.jobs.values())

    def start(self, action, args, secrets):
        if action in SECRET_OUTPUT:
            raise Refused("not a job")
        argv, extra = build(action, args, secrets)
        env = base_env()
        env.update(extra)
        with self.lock:
            if action not in READ_ONLY:
                b = self.busy()
                if b:
                    return {"ok": False, "error": "busy", "job": b.id, "action": b.action}
            job = Job(action, argv, env, tuple(extra.values()))
            self.jobs[job.id] = job
            self.order.append(job.id)
            while len(self.order) > KEEP_JOBS:
                old = self.order[0]
                if not self.jobs[old].done:
                    break
                self.order.pop(0)
                self.jobs.pop(old, None)
        return {"ok": True, "job": job.id}

    def call(self, action, args, secrets):
        if action not in CALLABLE:
            raise Refused("not a quick action")
        argv, extra = build(action, args, secrets)
        env = base_env()
        env.update(extra)
        try:
            p = subprocess.run(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                               env=env, timeout=CALL_TIMEOUT, start_new_session=True)
        except subprocess.TimeoutExpired:
            return {"ok": False, "error": "timeout"}
        out = p.stdout.decode("utf-8", "replace")
        if action not in SECRET_OUTPUT:   # `bip password` and the recovery kit are secrets on purpose
            out = redact(out, extra.values())
        return {"ok": True, "rc": p.returncode, "out": out}

    def handle(self, req):
        op = req.get("op")
        if op == "start":
            return self.start(str(req.get("action", "")), req.get("args"), req.get("secrets"))
        if op == "call":
            return self.call(str(req.get("action", "")), req.get("args"), req.get("secrets"))
        if op == "job":
            j = self.jobs.get(str(req.get("job", "")))
            if not j:
                return {"ok": False, "error": "no such job"}
            off = req.get("offset", 0)
            off = off if isinstance(off, int) and off >= 0 else 0
            t = j.text()
            return {"ok": True, "data": t[off:off + 256 * 1024], "offset": min(len(t), off + 256 * 1024),
                    "done": j.done and off + 256 * 1024 >= len(t), "rc": j.rc, "action": j.action}
        if op == "jobs":
            return {"ok": True, "jobs": [self.jobs[i].info() for i in reversed(self.order)]}
        if op == "cancel":
            j = self.jobs.get(str(req.get("job", "")))
            if not j:
                return {"ok": False, "error": "no such job"}
            j.cancel()
            return {"ok": True}
        raise Refused("unknown op")


def peer_uid(conn):
    try:
        creds = conn.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, struct.calcsize("3i"))
        return struct.unpack("3i", creds)[1]
    except (OSError, AttributeError):
        return -1


def serve_conn(runner, conn):
    try:
        conn.settimeout(15)
        if peer_uid(conn) not in (WEB_UID, 0, os.getuid()):
            return
        buf = b""
        while not buf.endswith(b"\n"):
            chunk = conn.recv(8192)
            if not chunk:
                break
            buf += chunk
            if len(buf) > MAX_REQ:
                raise Refused("request too big")
        req = json.loads(buf.decode("utf-8"))
        if not isinstance(req, dict):
            raise Refused("bad request")
        ans = runner.handle(req)
    except Refused as e:
        ans = {"ok": False, "error": str(e)}
    except (ValueError, OSError) as e:
        ans = {"ok": False, "error": "bad request" if isinstance(e, ValueError) else "io"}
    try:
        conn.sendall(json.dumps(ans).encode("utf-8") + b"\n")
    except OSError:
        pass
    finally:
        conn.close()


def main():
    os.umask(0o077)
    os.makedirs(SOCK_DIR, exist_ok=True)
    os.chmod(SOCK_DIR, 0o755)
    if os.path.exists(SOCK):
        os.unlink(SOCK)
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    srv.bind(SOCK)
    if os.getuid() == 0:
        os.chown(SOCK, WEB_UID, WEB_UID)
    os.chmod(SOCK, 0o600)
    srv.listen(16)
    srv.settimeout(5)
    runner = Runner()
    me = os.path.abspath(__file__)
    mtime = os.path.getmtime(me)
    print(f"bip-home admin helper: listening on {SOCK} for uid {WEB_UID}", flush=True)
    while True:
        try:
            conn, _ = srv.accept()
        except socket.timeout:
            # `bip update` replaced this file: restart with the new code once nothing is running.
            try:
                if os.path.getmtime(me) != mtime and not runner.any_running():
                    srv.close()
                    os.execv(sys.executable, [sys.executable, "-I", me])
            except OSError:
                pass
            continue
        threading.Thread(target=serve_conn, args=(runner, conn), daemon=True).start()


if __name__ == "__main__":
    main()
