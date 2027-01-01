# Tests for the admin page server: sign-in, one-time token, CSRF, password hashing, protected routes.
# Run: python -m pytest web/tests   (or: python -m unittest discover -s web/tests)
import hashlib
import http.client
import json
import os
import sys
import tempfile
import threading
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "app"))
import server  # noqa: E402

HOST = "127.0.0.1"


class FakeHelper:
    def __init__(self):
        self.calls = []

    def __call__(self, req, timeout=150):
        self.calls.append(req)
        op = req.get("op")
        if op == "call" and req.get("action") == "facts":
            return {"ok": True, "rc": 0, "out": "::bip:: done=1\n::bip:: apps=bipplay bippic\n"}
        if op == "call" and req.get("action") == "password":
            return {"ok": True, "rc": 0, "out": "BipPic / Immich admin sign-in (keep it private):\n  email:    a@example.org\n  password: s3cret-value\n"}
        if op == "call" and req.get("action") == "buddy_kit":
            return {"ok": True, "rc": 0, "out": "<!doctype html>\n<p>repository password: kit-s3cret</p>\n"}
        if op == "call" and req.get("action") == "buddy_status":
            return {"ok": True, "rc": 0, "out": "::bip:: buddy_to=alex|Alex|tailscale|1|1||5|100|1|1|1|2\n"}
        if op == "start":
            return {"ok": True, "job": "abc"}
        if op == "jobs":
            return {"ok": True, "jobs": []}
        return {"ok": True}


class ServerTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        server.SCRYPT_N = 2 ** 10   # fast tests; the format stores n, so verification still follows the hash
        cls.srv = server.Server((HOST, 0), server.Handler)
        cls.port = cls.srv.server_address[1]
        cls.host = f"{HOST}:{cls.port}"
        server.HOSTS = {cls.host}
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()
        cls.srv.server_close()

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        server.DATA = self.tmp.name
        server.SESSIONS.d.clear()
        server.LIMIT.ip.clear()
        server.LIMIT.all.clear()
        self.fake = FakeHelper()
        server.helper = self.fake
        self.cookie = ""
        self.csrf = ""

    def tearDown(self):
        self.tmp.cleanup()

    # --- helpers ---
    def req(self, method, path, body=None, headers=None, host=None, origin=True):
        c = http.client.HTTPConnection(HOST, self.port, timeout=10)
        h = {"Host": host or self.host}
        if self.cookie:
            h["Cookie"] = self.cookie
        if body is not None:
            h["Content-Type"] = "application/json"
            if origin:
                h["Origin"] = "http://" + (host or self.host)
            if self.csrf:
                h["X-CSRF"] = self.csrf
        h.update(headers or {})
        c.request(method, path, body=json.dumps(body) if body is not None else None, headers=h)
        r = c.getresponse()
        data = r.read()
        sc = r.getheader("Set-Cookie")
        if sc:
            v = sc.split(";")[0]
            self.cookie = "" if v.endswith("=") else v
        c.close()
        try:
            j = json.loads(data) if data and r.getheader("Content-Type", "").startswith("application/json") else None
        except ValueError:
            j = None
        return r, j, data

    def make_token(self, token="tok123", expiry=None):
        with open(os.path.join(server.DATA, "setup-token"), "w") as f:
            f.write(f"{hashlib.sha256(token.encode()).hexdigest()} {expiry or int(time.time()) + 3600}\n")

    def sign_in_with_token(self):
        self.make_token()
        r, _, _ = self.req("GET", "/setup?token=tok123")
        self.assertEqual(r.status, 303)
        self.assertEqual(r.getheader("Location"), "/")
        sc = r.getheader("Set-Cookie")
        self.assertIn("HttpOnly", sc)
        self.assertIn("SameSite=Strict", sc)
        _, me, _ = self.req("GET", "/api/me")
        self.assertTrue(me["auth"])
        self.csrf = me["csrf"]
        return me

    # --- tests ---
    def test_password_hash_roundtrip(self):
        h = server.hash_password("correct horse battery")
        self.assertTrue(h.startswith("scrypt$"))
        self.assertNotIn("correct horse", h)
        self.assertTrue(server.verify_password("correct horse battery", h))
        self.assertFalse(server.verify_password("wrong", h))
        self.assertFalse(server.verify_password("x", "garbage"))
        self.assertNotEqual(h, server.hash_password("correct horse battery"))   # salted

    def test_index_and_security_headers(self):
        r, _, data = self.req("GET", "/")
        self.assertEqual(r.status, 200)
        self.assertIn(b"Bip Home", data)
        self.assertIn("frame-ancestors 'none'", r.getheader("Content-Security-Policy"))
        self.assertEqual(r.getheader("X-Content-Type-Options"), "nosniff")
        r, _, _ = self.req("GET", "/static/app.js")
        self.assertEqual(r.status, 200)
        r, _, data = self.req("GET", "/static/../server.py")
        self.assertIn(r.status, (401, 404))   # only the listed static files are served
        self.assertNotIn(b"import", data)

    def test_wrong_host_refused(self):
        r, _, _ = self.req("GET", "/api/me", host="evil.example:8090")
        self.assertEqual(r.status, 421)

    def test_routes_need_session(self):
        for p in ("/api/facts", "/api/connect", "/api/jobs", "/api/job?id=x", "/api/backups", "/qr?d=x"):
            r, _, _ = self.req("GET", p)
            self.assertEqual(r.status, 401, p)
        r, _, _ = self.req("POST", "/api/run", {"action": "doctor"})
        self.assertEqual(r.status, 401)
        self.assertEqual(self.fake.calls, [])


    def test_connect_catalog_admin_only_and_no_secrets(self):
        self.sign_in_with_token()
        r, _, _ = self.req("GET", "/api/connect")
        self.assertEqual(r.status, 403)
        self.req("POST", "/api/password", {"new": "a long enough password"})
        original = self.fake
        def catalog_helper(req, timeout=150):
            if req.get("action") == "facts":
                return {"ok": True, "rc": 0, "out": (
                    "::bip:: done=1\n::bip:: apps=bipplay bippic\n"
                    "::bip:: access=domain tailscale lan\n"
                    "::bip:: address=bipplay domain https://play.example.org\n"
                    "::bip:: address=bipplay tailscale https://home.tail123.ts.net:8443\n"
                    "::bip:: address=bipplay lan https://192.168.1.10:7443\n"
                    "::bip:: address=bippic lan https://192.168.1.10:7444\n"
                    "::bip:: email=private@example.org\n::bip:: bippic_qr=secret-qr\n")}
            return original(req, timeout)
        server.helper = catalog_helper
        r, body, data = self.req("GET", "/api/connect")
        self.assertEqual(r.status, 200)
        self.assertEqual(r.getheader("Cache-Control"), "no-store")
        self.assertEqual(body["routeOrder"], ["lan", "tailscale", "domain"])
        self.assertEqual(body["services"][0]["preferredMode"], "lan")
        self.assertEqual([x["mode"] for x in body["services"][0]["routes"]], ["lan", "tailscale", "domain"])
        self.assertEqual(body["services"][0]["routes"][0]["trust"], "invite_certificate_pin")
        self.assertTrue(all(x["requiresPairing"] for x in body["services"][0]["routes"]))
        self.assertNotIn(b"private@example.org", data)
        self.assertNotIn(b"secret-qr", data)
        self.assertFalse(body["automaticDiscovery"])
        self.assertFalse(body["automaticReconnect"])

    def test_connect_catalog_rejects_invalid_or_ambiguous_routes(self):
        for raw, mode in [
            ("http://192.168.1.2", "lan"),
            ("https://8.8.8.8", "lan"),
            ("https://user:secret@192.168.1.2", "lan"),
            ("https://192.168.1.2?code=secret", "lan"),
            ("https://192.168.1.2#secret", "lan"),
            ("https://home.tail123.ts.net.example.org", "tailscale"),
            ("https://home.tail123.ts.net/secret", "tailscale"),
            ("https://home.local", "domain"),
            ("https://home.tail123.ts.net", "domain"),
            ("https://home.example.org:99999", "domain"),
            ("https://home.example.org", "unknown"),
        ]:
            self.assertIsNone(server.safe_connect_url(raw, mode), (raw, mode))
        self.assertEqual(server.safe_connect_url("https://[fd00::1]:7443/", "lan"), "https://[fd00::1]:7443")
        data = server.connect_plan({"done":["1"],"apps":["bipplay"],"access":["lan"],"address":[
            "bipplay lan https://10.0.0.2:7443", "bipplay lan https://10.0.0.3:7443",
            "bipplay domain https://example.org", "bippic lan https://10.0.0.2:7444"]})
        self.assertEqual(data["services"], [{"app":"bipplay","routes":[],"preferredMode":None}])

    def test_token_is_one_time(self):
        self.make_token()
        r, _, _ = self.req("GET", "/setup?token=tok123")
        self.assertEqual(r.getheader("Location"), "/")
        self.cookie = ""
        r, _, _ = self.req("GET", "/setup?token=tok123")
        self.assertEqual(r.getheader("Location"), "/?e=token")
        self.assertFalse(os.path.exists(os.path.join(server.DATA, "setup-token")))

    def test_token_wrong_or_expired(self):
        self.make_token()
        r, _, _ = self.req("GET", "/setup?token=nope")
        self.assertEqual(r.getheader("Location"), "/?e=token")
        self.assertIsNone(r.getheader("Set-Cookie"))
        self.make_token(expiry=int(time.time()) - 5)
        r, _, _ = self.req("GET", "/setup?token=tok123")
        self.assertEqual(r.getheader("Location"), "/?e=token")

    # --- Bip box: the setup code typed on the page (docs/box.md) ---
    def test_normalize_code(self):
        self.assertEqual(server.normalize_code(" abcd-EFGH 2345\n"), "ABCDEFGH2345")
        self.assertEqual(server.normalize_code("été-42"), "T42")   # letters and digits a-z/0-9 only, like lib/box.sh
        self.assertEqual(server.normalize_code(None), "")

    def test_claim_with_code(self):
        self.make_token("ABCDEFGH2345")                          # lib/box.sh stores the normalized code
        _, me, _ = self.req("GET", "/api/me")
        self.assertFalse(me["box"])
        open(os.path.join(server.DATA, "box"), "w").close()
        _, me, _ = self.req("GET", "/api/me")
        self.assertTrue(me["box"])
        r, j, _ = self.req("POST", "/api/claim", {"code": "abcd-efgh 2345"})
        self.assertEqual(r.status, 200, j)
        _, me, _ = self.req("GET", "/api/me")
        self.assertTrue(me["auth"])
        self.assertTrue(me["viaToken"])
        self.assertFalse(os.path.exists(os.path.join(server.DATA, "setup-token")))   # used once
        self.cookie = ""
        r, _, _ = self.req("POST", "/api/claim", {"code": "ABCD-EFGH-2345"})
        self.assertEqual(r.status, 401)

    def test_claim_with_link_token_typed(self):
        self.make_token("0123abcdef")                            # a `bip web` token, typed by hand
        r, _, _ = self.req("POST", "/api/claim", {"code": " 0123abcdef "})
        self.assertEqual(r.status, 200)

    def test_claim_refused(self):
        self.make_token("ABCDEFGH2345")
        r, _, _ = self.req("POST", "/api/claim", {"code": "wrong-code-1234"})
        self.assertEqual(r.status, 401)
        self.assertIsNone(r.getheader("Set-Cookie"))
        r, _, _ = self.req("POST", "/api/claim", {"code": 12345})
        self.assertEqual(r.status, 400)
        r, _, _ = self.req("POST", "/api/claim", {"code": "ABCDEFGH2345"}, origin=False,
                           headers={"Origin": "http://evil.example"})
        self.assertEqual(r.status, 403)                          # cross-site
        self.make_token("ABCDEFGH2345", expiry=int(time.time()) - 5)
        r, _, _ = self.req("POST", "/api/claim", {"code": "ABCDEFGH2345"})
        self.assertEqual(r.status, 401)                          # expired

    def test_claim_short_code_never_matches_normalized(self):
        self.make_token("ABC")                                   # below the 10-character minimum
        r, _, _ = self.req("POST", "/api/claim", {"code": "a-b-c"})
        self.assertEqual(r.status, 401)

    def test_claim_only_before_admin_password(self):
        self.make_token("ABCDEFGH2345")
        server.set_admin_password("an admin password")
        r, _, _ = self.req("POST", "/api/claim", {"code": "ABCDEFGH2345"})
        self.assertEqual(r.status, 403)
        self.assertTrue(os.path.exists(os.path.join(server.DATA, "setup-token")))

    def test_claim_rate_limited(self):
        self.make_token("ABCDEFGH2345")
        for _ in range(server.FAIL_PER_IP):
            r, _, _ = self.req("POST", "/api/claim", {"code": "nope-nope-nope"})
            self.assertEqual(r.status, 401)
        r, _, _ = self.req("POST", "/api/claim", {"code": "ABCDEFGH2345"})
        self.assertEqual(r.status, 429)                          # even the right code, until the window ends
        self.assertTrue(os.path.exists(os.path.join(server.DATA, "setup-token")))

    def test_first_password_then_login(self):
        me = self.sign_in_with_token()
        self.assertFalse(me["hasPassword"])
        r, _, _ = self.req("GET", "/api/facts")
        self.assertEqual(r.status, 403)   # password first
        r, j, _ = self.req("POST", "/api/password", {"new": "short"})
        self.assertEqual(r.status, 400)
        r, j, _ = self.req("POST", "/api/password", {"new": "a long enough password"})
        self.assertEqual(r.status, 200, j)
        with open(os.path.join(server.DATA, "admin.json")) as f:
            stored = f.read()
        self.assertNotIn("a long enough password", stored)
        r, j, _ = self.req("GET", "/api/facts")
        self.assertEqual(r.status, 200)
        self.assertEqual(j["emits"]["done"], ["1"])
        # Sign out, then sign in with the password.
        r, _, _ = self.req("POST", "/api/logout", {})
        self.assertEqual(r.status, 200)
        self.csrf = ""
        r, _, _ = self.req("GET", "/api/facts")
        self.assertEqual(r.status, 401)
        r, _, _ = self.req("POST", "/api/login", {"password": "wrong password!"})
        self.assertEqual(r.status, 401)
        r, _, _ = self.req("POST", "/api/login", {"password": "a long enough password"})
        self.assertEqual(r.status, 200)
        _, me, _ = self.req("GET", "/api/me")
        self.assertTrue(me["auth"])
        self.assertFalse(me["viaToken"])

    def test_change_password_needs_current(self):
        self.sign_in_with_token()
        self.req("POST", "/api/password", {"new": "first password 1"})
        r, _, _ = self.req("POST", "/api/password", {"new": "second password 2"})
        self.assertEqual(r.status, 401)
        r, _, _ = self.req("POST", "/api/password", {"current": "first password 1", "new": "second password 2"})
        self.assertEqual(r.status, 200)

    def test_csrf_and_origin(self):
        self.sign_in_with_token()
        self.req("POST", "/api/password", {"new": "a long enough password"})
        good = self.csrf
        self.csrf = ""
        r, _, _ = self.req("POST", "/api/run", {"action": "doctor"})
        self.assertEqual(r.status, 403)   # no CSRF header
        self.csrf = "forged"
        r, _, _ = self.req("POST", "/api/run", {"action": "doctor"})
        self.assertEqual(r.status, 403)
        self.csrf = good
        r, _, _ = self.req("POST", "/api/run", {"action": "doctor"}, headers={"Origin": "http://evil.example"})
        self.assertEqual(r.status, 403)
        r, _, _ = self.req("POST", "/api/run", {"action": "doctor"}, origin=False)
        self.assertEqual(r.status, 403)   # neither Origin nor Referer
        self.assertEqual([c for c in self.fake.calls if c.get("op") == "start"], [])
        r, j, _ = self.req("POST", "/api/run", {"action": "doctor"})
        self.assertEqual(r.status, 200)
        self.assertEqual(j["job"], "abc")

    def test_unknown_and_secret_actions_refused(self):
        self.sign_in_with_token()
        self.req("POST", "/api/password", {"new": "a long enough password"})
        for a in ("password", "uninstall", "secret", "rm -rf /"):
            r, _, _ = self.req("POST", "/api/run", {"action": a})
            self.assertEqual(r.status, 400, a)
        self.assertEqual([c for c in self.fake.calls if c.get("op") == "start"], [])

    def test_login_rate_limit(self):
        self.sign_in_with_token()
        self.req("POST", "/api/password", {"new": "a long enough password"})
        self.cookie = self.csrf = ""
        for _ in range(server.FAIL_PER_IP):
            r, _, _ = self.req("POST", "/api/login", {"password": "nope nope nope"})
            self.assertEqual(r.status, 401)
        r, _, _ = self.req("POST", "/api/login", {"password": "a long enough password"})
        self.assertEqual(r.status, 429)   # blocked even with the right password

    def test_reveal_needs_password_again(self):
        self.sign_in_with_token()
        self.req("POST", "/api/password", {"new": "a long enough password"})
        r, j, _ = self.req("POST", "/api/reveal", {"password": "wrong one"})
        self.assertEqual(r.status, 401)
        self.assertNotIn("password", [c.get("action") for c in self.fake.calls])
        r, j, _ = self.req("POST", "/api/reveal", {"password": "a long enough password"})
        self.assertEqual(r.status, 200)
        self.assertEqual(j, {"email": "a@example.org", "password": "s3cret-value"})

    def test_buddy(self):
        # Back up at a friend's: status, the listed actions, and the recovery kit only with the password.
        self.sign_in_with_token()
        self.req("POST", "/api/password", {"new": "a long enough password"})
        r, j, _ = self.req("GET", "/api/buddy")
        self.assertEqual(r.status, 200)
        self.assertEqual(j["emits"]["buddy_to"][0].split("|")[1], "Alex")
        for a in ("buddy_join", "buddy_backup", "buddy_check", "buddy_invite", "buddy_allow_cleanup"):
            r, _, _ = self.req("POST", "/api/run", {"action": a, "args": {}, "secrets": {"code": "bipbuddy1.x"}})
            self.assertEqual(r.status, 200, a)
        joins = [c for c in self.fake.calls if c.get("action") == "buddy_join"]
        self.assertEqual(joins[0]["secrets"], {"code": "bipbuddy1.x"})
        for a in ("buddy_kit", "buddy_restore", "buddy_leave", "buddy_remove"):
            r, _, _ = self.req("POST", "/api/run", {"action": a})
            self.assertEqual(r.status, 400, a)
        r, _, _ = self.req("POST", "/api/reveal", {"what": "buddy_kit", "password": "wrong one"})
        self.assertEqual(r.status, 401)
        self.assertNotIn("buddy_kit", [c.get("action") for c in self.fake.calls])
        r, _, _ = self.req("POST", "/api/reveal", {"what": "buddy_kit", "id": "../etc", "password": "a long enough password"})
        self.assertEqual(r.status, 400)
        r, j, _ = self.req("POST", "/api/reveal", {"what": "buddy_kit", "id": "alex", "password": "a long enough password"})
        self.assertEqual(r.status, 200)
        self.assertTrue(j["html"].startswith("<!doctype html>"))
        self.assertIn("kit-s3cret", j["html"])
        self.assertEqual(j["name"], "bip-recovery-kit-alex.html")
        self.assertEqual(self.fake.calls[-1], {"op": "call", "action": "buddy_kit", "args": {"id": "alex"}})

    def test_password_change_signs_out_others(self):
        self.sign_in_with_token()
        self.req("POST", "/api/password", {"new": "a long enough password"})
        mine, my_csrf = self.cookie, self.csrf
        self.cookie = self.csrf = ""
        self.req("POST", "/api/login", {"password": "a long enough password"})
        other = self.cookie
        self.cookie, self.csrf = mine, my_csrf
        r, _, _ = self.req("POST", "/api/password", {"current": "a long enough password", "new": "another long password"})
        self.assertEqual(r.status, 200)
        self.cookie = other
        r, _, _ = self.req("GET", "/api/facts")
        self.assertEqual(r.status, 401)

    def test_parse_emits(self):
        e = server.parse_emits("hello\n::bip:: a=1\n::bip:: b=x=y\n::bip:: a=2\n")
        self.assertEqual(e, {"a": ["1", "2"], "b": ["x=y"]})

    def test_body_too_big(self):
        self.sign_in_with_token()
        r, _, _ = self.req("POST", "/api/password", {"new": "x" * (server.MAX_BODY + 10)})
        self.assertEqual(r.status, 400)


if __name__ == "__main__":
    unittest.main()
