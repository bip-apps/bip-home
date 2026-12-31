"""Exercise the real web/runner boundary without installing services.

Linux only: two independent processes, a real HTTP session and Unix socket,
and an executable fixture in a temporary directory. No Docker, network
services, production data or root privileges needed.
"""
import hashlib
import http.client
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest

WEB = Path(__file__).resolve().parents[1]
OWNER = "test-owner@example.invalid"
PASSWORD = "fixture-only-admin-password"
TOKEN = "fixture-only-setup-token"

# Replace ONLY the command at the end of the real runner's allowlist.
# Never import or execute the real installer in this test.
CLI = r'''#!/usr/bin/env python3
import os
from pathlib import Path
import sys
import time

root = Path(os.environ["BIP_HOME"])
args = sys.argv[1:]
if args == ["web", "facts"]:
    ready = (root / "fixture-ready").is_file()
    print("::bip:: done=" + str(int(ready)))
    if ready:
        print("::bip:: apps=bipplay bippic")
        print("::bip:: access=lan")
        print("::bip:: address=bipplay lan https://192.168.55.20:8474")
        print("::bip:: address=bippic lan https://192.168.55.20:2283")
    sys.exit(0)
if args != ["setup", "--yes"]:
    sys.exit(92)
if tuple(os.environ.get(k) for k in ("BIP_EMAIL", "BIP_TZ", "BIP_APPS", "BIP_ACCESS", "BIP_EMIT", "BIP_YES")) != (
    "test-owner@example.invalid", "UTC", "both", "lan", "1", "1"):
    sys.exit(93)
# The first attempt has an explicit test-controlled gate and fails health.
if not (root / "fixture-attempted").exists():
    (root / "fixture-attempted").touch()
    print("Owner:", os.environ["BIP_EMAIL"], flush=True)
    end = time.monotonic() + 15
    while not (root / "fixture-release").exists():
        if time.monotonic() > end:
            sys.exit(94)
        time.sleep(.02)
    print("Fixture health check failed", flush=True)
    sys.exit(37)
(root / "fixture-ready").touch()
print("::bip:: pair_link=https://192.168.55.20:8474/invite/fixture-only")
print("::bip:: pair_code=TEST-ONLY")
print("::bip:: bippic_url=https://192.168.55.20:2283")
'''

WEB_BOOT = r'''
import os
from pathlib import Path
import sys
sys.path.insert(0, sys.argv[1])
import server
srv = server.Server(("127.0.0.1", 0), server.Handler)
port = srv.server_address[1]
server.HOSTS = {f"127.0.0.1:{port}"}
Path(sys.argv[2]).write_text(str(port))
srv.serve_forever()
'''


@unittest.skipUnless(sys.platform.startswith("linux"), "Unix peer credentials require Linux")
class SetupIntegration(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="bip-it-")
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.data = self.root / "data"
        self.data.mkdir()
        self.cli = self.root / "fixture-bip"
        self.cli.write_text(CLI)
        self.cli.chmod(0o700)
        sock = self.root / "web/sock/runner.sock"
        # Do not inherit production BIP_* variables or credentials.
        env = {"PATH": os.defpath, "HOME": str(self.root), "LANG": "C.UTF-8",
               "BIP_HOME": str(self.root), "BIP_WEB_BIP": str(self.cli),
               "BIP_WEB_UID": str(os.getuid()), "BIP_WEB_DATA": str(self.data),
               "BIP_WEB_SOCK": str(sock)}
        self.runner = self.launch([sys.executable, "-I", str(WEB / "runner.py")], env, "runner")
        self.until(sock.exists, self.runner)
        portfile = self.root / "port"
        self.web = self.launch([sys.executable, "-I", "-c", WEB_BOOT, str(WEB / "app"), str(portfile)], env, "web")
        self.until(lambda: portfile.exists() and portfile.stat().st_size, self.web)
        self.port = int(portfile.read_text())
        self.host = f"127.0.0.1:{self.port}"
        self.cookie = self.csrf = ""

    def launch(self, argv, env, name):
        log = (self.root / (name + ".log")).open("wb")
        self.addCleanup(log.close)
        proc = subprocess.Popen(argv, env=env, stdout=log, stderr=subprocess.STDOUT)
        def stop():
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait(timeout=5)
        self.addCleanup(stop)
        return proc

    def until(self, predicate, proc=None, timeout=10):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            if proc is not None and proc.poll() is not None:
                self.fail(f"Fixture process exited: {proc.returncode}")
            result = predicate()
            if result:
                return result
            time.sleep(.025)
        self.fail("Timed out waiting for fixture")

    def request(self, method, path, body=None, *, authenticated=True, headers=None):
        h = {"Host": self.host}
        if authenticated and self.cookie:
            h["Cookie"] = self.cookie
        if method == "POST":
            h.update({"Content-Type": "application/json", "Origin": "http://" + self.host})
            if authenticated and self.csrf:
                h["X-CSRF"] = self.csrf
        h.update(headers or {})
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        try:
            c.request(method, path, json.dumps(body) if body is not None else None, h)
            response = c.getresponse()
            raw = response.read()
            result = json.loads(raw) if response.getheader("Content-Type", "").startswith("application/json") else {}
            if authenticated and response.getheader("Set-Cookie"):
                self.cookie = response.getheader("Set-Cookie").split(";")[0]
            return response.status, result, dict(response.getheaders())
        finally:
            c.close()

    def poll_job(self, job):
        def check():
            code, st, _ = self.request("GET", "/api/job?id=" + job)
            self.assertEqual(code, 200)
            self.assertTrue(st["ok"])
            return st if st["done"] else None
        return self.until(check)

    def test_install_failure_retry_and_private_catalog(self):
        payload = {"action": "setup", "args": {"email": OWNER, "tz": "UTC", "apps": "both", "access": "lan"}}
        self.assertEqual(self.request("POST", "/api/run", payload)[0], 401)
        self.assertEqual(self.request("GET", "/api/connect")[0], 401)
        (self.data / "setup-token").write_text(f"{hashlib.sha256(TOKEN.encode()).hexdigest()} {int(time.time()) + 120}\n")
        code, _, h = self.request("GET", "/setup?token=" + TOKEN)
        self.assertEqual((code, h["Location"]), (303, "/"))
        self.assertIn("HttpOnly", h["Set-Cookie"])
        self.assertIn("SameSite=Strict", h["Set-Cookie"])
        code, _, h = self.request("GET", "/setup?token=" + TOKEN, authenticated=False)
        self.assertEqual((code, h["Location"]), (303, "/?e=token"))
        code, me, _ = self.request("GET", "/api/me")
        self.assertEqual(code, 200)
        self.assertTrue(me["auth"])
        self.assertFalse(me["hasPassword"])
        self.csrf = me["csrf"]
        self.assertEqual(self.request("POST", "/api/run", payload)[0], 403)
        self.assertEqual(self.request("POST", "/api/password", {"new": PASSWORD})[0], 200)
        self.assertEqual(self.request("POST", "/api/run", payload, headers={"Origin": "https://evil.example.invalid"})[0], 403)
        self.assertEqual(self.request("POST", "/api/run", payload, headers={"X-CSRF": "wrong"})[0], 403)
        self.assertEqual(self.request("POST", "/api/run", {"action": "shell"})[0], 400)
        self.assertEqual(self.request("GET", "/api/facts")[1]["emits"]["done"], ["0"])
        self.assertFalse(self.request("GET", "/api/connect")[1]["setupComplete"])
        invalid = {"action": "setup", "args": dict(payload["args"], apps="arbitrary")}
        self.assertFalse(self.request("POST", "/api/run", invalid)[1]["ok"])
        code, first, _ = self.request("POST", "/api/run", payload)
        self.assertEqual(code, 200)
        self.assertTrue(first["ok"])
        self.until((self.root / "fixture-attempted").exists)
        busy = self.request("POST", "/api/run", payload)[1]
        self.assertEqual((busy["error"], busy["job"]), ("busy", first["job"]))
        (self.root / "fixture-release").touch()
        failed = self.poll_job(first["job"])
        self.assertEqual(failed["rc"], 37)
        self.assertIn("Fixture health check failed", failed["data"])
        self.assertNotIn(OWNER, failed["data"])
        self.assertNotIn("pair_link", failed["data"])
        self.assertEqual(self.request("GET", "/api/facts")[1]["emits"]["done"], ["0"])
        self.assertFalse(self.request("GET", "/api/connect")[1]["setupComplete"])
        second = self.request("POST", "/api/run", payload)[1]
        self.assertTrue(second["ok"])
        success = self.poll_job(second["job"])
        self.assertEqual(success["rc"], 0)
        self.assertIn("pair_link=", success["data"])
        self.assertEqual(self.request("GET", "/api/facts")[1]["emits"]["done"], ["1"])
        code, catalog, _ = self.request("GET", "/api/connect")
        self.assertEqual(code, 200)
        self.assertTrue(catalog["setupComplete"])
        self.assertEqual([s["app"] for s in catalog["services"]], ["bipplay", "bippic"])
        for s in catalog["services"]:
            self.assertEqual(s["preferredMode"], "lan")
            self.assertEqual(s["routes"][0]["trust"], "invite_certificate_pin")
            self.assertTrue(s["routes"][0]["requiresPairing"])
        for secret in (OWNER, PASSWORD, TOKEN, "fixture-only", "TEST-ONLY"):
            self.assertNotIn(secret, json.dumps(catalog))
        self.assertEqual(self.request("GET", "/api/job?id=" + second["job"], authenticated=False)[0], 401)
        self.assertEqual(self.request("GET", "/api/connect", authenticated=False)[0], 401)
        self.assertEqual(self.request("POST", "/api/logout", {})[0], 200)
        self.assertEqual(self.request("GET", "/api/connect")[0], 401)
        # Simulate missing helper; the UI should get an error, not a ready catalog.
        self.assertEqual(self.request("POST", "/api/login", {"password": PASSWORD})[0], 200)
        self.runner.terminate()
        self.runner.wait(timeout=5)
        self.assertEqual(self.request("GET", "/api/connect")[0], 503)


if __name__ == "__main__":
    unittest.main()
