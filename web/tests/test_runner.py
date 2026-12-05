# Tests for the host helper: only listed `bip` commands, checked arguments, secrets kept out of
# the argument list and the output. Run: python -m pytest web/tests
import os
import stat
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import runner  # noqa: E402

BIP = runner.BIP
TOKEN = "eyJhIjoiYWNjdCIsInQiOiJ0dW5uZWwiLCJzIjoic2VjcmV0In0"


class BuildTest(unittest.TestCase):
    def test_simple_actions(self):
        self.assertEqual(runner.build("doctor")[0], [BIP, "doctor"])
        self.assertEqual(runner.build("update")[0], [BIP, "update", "--yes"])
        self.assertEqual(runner.build("pair", {"mode": "home"})[0], [BIP, "pair", "lan"])
        self.assertEqual(runner.build("pair", {})[0], [BIP, "pair"])

    def test_unknown_refused(self):
        for a in ("uninstall", "secret", "logs", "config", "", "doctor; rm -rf /"):
            with self.assertRaises(runner.Refused):
                runner.build(a)

    def test_invite(self):
        argv, env = runner.build("invite", {"app": "bipplay", "kind": "kid", "name": "Émilie", "age": "8", "mode": "tailscale"},
                                 {"pin": "1234"})
        self.assertEqual(argv, [BIP, "invite", "bipplay", "--kid", "Émilie", "--age", "8", "--mode", "tailscale"])
        self.assertEqual(env, {"BIP_PARENT_PIN": "1234"})
        self.assertNotIn("1234", argv)
        bad = [{"app": "x", "kind": "adult", "name": "A"},
               {"app": "bippic", "kind": "boss", "name": "A"},
               {"app": "bippic", "kind": "adult", "name": ""},
               {"app": "bippic", "kind": "adult", "name": "--mode"},
               {"app": "bippic", "kind": "adult", "name": "a$(reboot)"},
               {"app": "bippic", "kind": "adult", "name": "x" * 41},
               {"app": "bipplay", "kind": "adult", "name": "A", "age": "8"},
               {"app": "bipplay", "kind": "kid", "name": "A", "age": "99"},
               {"app": "bipplay", "kind": "kid", "name": "A", "mode": "internet"}]
        for a in bad:
            with self.assertRaises(runner.Refused, msg=a):
                runner.build("invite", a)
        with self.assertRaises(runner.Refused):
            runner.build("invite", {"app": "bipplay", "kind": "adult", "name": "A"}, {"pin": "12; ls"})

    def test_invite_circle(self):
        # One QR code for photos and videos: the age goes along (BipPic hands it to BipPlay); the
        # addresses are the servers' own, so a chosen mode is checked but not passed on.
        argv, _ = runner.build("invite", {"app": "circle", "kind": "kid", "name": "Léo", "age": "9", "mode": "lan"})
        self.assertEqual(argv, [BIP, "invite", "circle", "--kid", "Léo", "--age", "9"])
        argv, _ = runner.build("invite", {"app": "circle", "kind": "adult", "name": "Sam"})
        self.assertEqual(argv, [BIP, "invite", "circle", "--adult", "Sam"])
        for a in ({"app": "circle", "kind": "adult", "name": "A", "age": "8"},
                  {"app": "circle", "kind": "kid", "name": "A", "mode": "internet"},
                  {"app": "both", "kind": "adult", "name": "A"}):
            with self.assertRaises(runner.Refused, msg=a):
                runner.build("invite", a)

    def test_setup(self):
        argv, env = runner.build("setup", {"email": "me@example.org", "tz": "Europe/Paris", "apps": "both", "access": "domain",
                                           "domain": "Photos.Example.org"}, {"cf_tunnel_token": "--token " + TOKEN})
        self.assertEqual(argv, [BIP, "setup", "--yes"])
        self.assertEqual(env["BIP_DOMAIN"], "photos.example.org")
        self.assertEqual(env["BIP_CF_TUNNEL_TOKEN"], TOKEN)
        self.assertEqual(env["BIP_ACCESS"], "domain")
        with self.assertRaises(runner.Refused):   # domain needs the token
            runner.build("setup", {"email": "me@example.org", "apps": "both", "access": "domain", "domain": "photos.example.org"})
        for a in ({"email": "nope", "apps": "both", "access": "lan"},
                  {"email": "me@example.org", "apps": "all", "access": "lan"},
                  {"email": "me@example.org", "apps": "both", "access": "lan", "tz": "../../etc"},
                  {"email": "me@example.org", "apps": "both", "access": "everywhere"},
                  {"email": "me@example.org", "apps": "both", "access": "domain", "domain": "localhost"}):
            with self.assertRaises(runner.Refused, msg=a):
                runner.build("setup", a, {"cf_tunnel_token": TOKEN})

    def test_backup_dirs(self):
        self.assertEqual(runner.build("backup_dir", {"dir": "/mnt/disk/bip"})[0], [BIP, "config", "backup-dir", "/mnt/disk/bip"])
        self.assertEqual(runner.build("backup", {"to": runner.BIP_HOME + "/backups"})[0][-1], runner.BIP_HOME + "/backups")
        for d in ("/etc", "/", "/mnt", "/mnt/disk", "/home/alice", "/mnt/disk/../../etc", "relative/x", "/mnt/disk/$(x)", "/usr/lib/bip"):
            with self.assertRaises(runner.Refused, msg=d):
                runner.build("backup_dir", {"dir": d})

    def test_auto_updates_switch(self):
        self.assertEqual(runner.build("auto_updates", {"on": "off"})[0], [BIP, "config", "auto-updates", "off"])
        self.assertEqual(runner.build("auto_updates", {"on": "on"})[0], [BIP, "config", "auto-updates", "on"])
        for bad in ("", "yes", "on; rm -rf /", "weekly"):
            with self.assertRaises(runner.Refused, msg=bad):
                runner.build("auto_updates", {"on": bad})

    def test_access(self):
        self.assertEqual(runner.build("access_add", {"mode": "wifi"})[0], [BIP, "access", "add", "lan"])
        argv, env = runner.build("access_add", {"mode": "domain", "domain": "photos.example.org"},
                                 {"cf_tunnel_token": TOKEN, "cf_api_token": "a" * 40})
        self.assertEqual(argv, [BIP, "access", "add", "domain", "photos.example.org"])
        self.assertEqual(set(env), {"BIP_CF_TUNNEL_TOKEN", "BIP_CF_API_TOKEN"})
        with self.assertRaises(runner.Refused):
            runner.build("access_remove", {})
        with self.assertRaises(runner.Refused):
            runner.build("access_add", {"mode": "domain", "domain": "photos.example.org"}, {"cf_tunnel_token": "not-a-token"})

    def test_buddy(self):
        # Back up at a friend's: the code is a secret (environment, never the argument list).
        code = "bipbuddy1." + "eyJ2IjoxLCJhIjoiaHR0cHM6Ly9oLmV4YW1wbGUub3JnIn0" + "A" * 20
        argv, env = runner.build("buddy_join", {"name": "Alex"}, {"code": "  Code: " + code[:30] + "\n " + code[30:] + " "})
        self.assertEqual(argv, [BIP, "buddy", "join", "--name", "Alex"])
        self.assertEqual(env, {"BIP_BUDDY_CODE": code})
        self.assertNotIn(code, " ".join(argv))
        self.assertEqual(runner.build("buddy_join", {}, {"code": code})[0], [BIP, "buddy", "join"])
        for bad in ({"code": ""}, {"code": "bipbuddy1.short"}, {"code": "bipkit1." + "A" * 60}, {"code": "hello " * 20}):
            with self.assertRaises(runner.Refused, msg=bad):
                runner.build("buddy_join", {}, bad)
        for bad in ({"name": "--yes"}, {"name": "a$(reboot)"}, {"name": "x" * 41}):
            with self.assertRaises(runner.Refused, msg=bad):
                runner.build("buddy_join", bad, {"code": code})
        self.assertEqual(runner.build("buddy_backup")[0], [BIP, "buddy", "backup"])
        self.assertEqual(runner.build("buddy_check")[0], [BIP, "buddy", "check"])
        self.assertEqual(runner.build("buddy_status")[0], [BIP, "buddy", "status"])
        self.assertEqual(runner.build("buddy_invite", {"name": "Sam", "from": "Alex", "quota": "250", "mode": "wifi"})[0],
                         [BIP, "buddy", "invite", "--name", "Sam", "--from", "Alex", "--quota", "250", "--mode", "lan"])
        self.assertEqual(runner.build("buddy_invite", {"name": "Sam", "from": "Alex", "quota": 7})[0][-2:], ["--quota", "7"])
        for bad in ({"name": "Sam", "from": "Alex", "quota": "0"}, {"name": "Sam", "from": "Alex", "quota": "1e9"},
                    {"name": "Sam", "from": "Alex", "quota": "-5"}, {"name": "", "from": "Alex", "quota": "5"},
                    {"name": "Sam", "from": "--mode", "quota": "5"}, {"name": "Sam", "from": "Alex", "quota": "5", "mode": "ftp"}):
            with self.assertRaises(runner.Refused, msg=bad):
                runner.build("buddy_invite", bad)
        self.assertEqual(runner.build("buddy_allow_cleanup", {"user": "sam-2"})[0], [BIP, "buddy", "allow-cleanup", "sam-2", "--hours", "48"])
        self.assertEqual(runner.build("buddy_allow_cleanup", {"user": "sam", "hours": "6"})[0][-1], "6")
        for bad in ({"user": "../x"}, {"user": "-h"}, {"user": "sam", "hours": "500"}, {"user": "sam", "hours": "1;ls"}):
            with self.assertRaises(runner.Refused, msg=bad):
                runner.build("buddy_allow_cleanup", bad)
        self.assertEqual(runner.build("buddy_kit")[0], [BIP, "buddy", "kit", "--stdout"])
        self.assertEqual(runner.build("buddy_kit", {"id": "alex"})[0], [BIP, "buddy", "kit", "alex", "--stdout"])
        with self.assertRaises(runner.Refused):
            runner.build("buddy_kit", {"id": "--out=/etc/x"})
        # Still refused: what the page must never do.
        for a in ("buddy_restore", "buddy_leave", "buddy_remove", "buddy_cleanup", "buddy"):
            with self.assertRaises(runner.Refused, msg=a):
                runner.build(a)

    def test_redact(self):
        out = runner.redact(f"token {TOKEN} pin 4321 ok eyJ{'x' * 40}", ["4321"])
        self.assertNotIn("4321", out)
        self.assertNotIn(TOKEN, out)
        self.assertNotIn("eyJxxx", out)

    def test_env(self):
        env = runner.base_env()
        self.assertEqual(env["BIP_YES"], "1")
        self.assertEqual(env["BIP_EMIT"], "1")
        self.assertEqual(env["NO_COLOR"], "1")


@unittest.skipUnless(hasattr(os, "killpg"), "POSIX only")
class JobTest(unittest.TestCase):
    """Runs a fake `bip` to check jobs, the one-change-at-a-time rule, and that secrets stay hidden."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.fake = os.path.join(self.tmp.name, "bip")
        with open(self.fake, "w") as f:
            f.write('#!/bin/sh\necho "args: $*"\necho "pin=$BIP_PARENT_PIN yes=$BIP_YES code=$BIP_BUDDY_CODE"\n'
                    '[ "$1" = update ] && sleep 2\necho "::bip:: done=1"\nexit 0\n')
        os.chmod(self.fake, stat.S_IRWXU)
        self.old = runner.BIP
        runner.BIP = self.fake

    def tearDown(self):
        runner.BIP = self.old
        self.tmp.cleanup()

    def wait(self, r, job):
        for _ in range(100):
            a = r.handle({"op": "job", "job": job, "offset": 0})
            if a["done"]:
                return a
            time.sleep(0.05)
        self.fail("job didn't end")

    def test_job_and_secret_hidden(self):
        r = runner.Runner()
        a = r.handle({"op": "start", "action": "invite", "args": {"app": "bipplay", "kind": "adult", "name": "Sam"},
                      "secrets": {"pin": "98765"}})
        self.assertTrue(a["ok"])
        out = self.wait(r, a["job"])
        self.assertEqual(out["rc"], 0)
        self.assertIn("args: invite bipplay --adult Sam", out["data"])
        self.assertIn("pin=[hidden] yes=1", out["data"])
        self.assertNotIn("98765", out["data"])

    def test_one_change_at_a_time(self):
        r = runner.Runner()
        a = r.handle({"op": "start", "action": "update"})
        b = r.handle({"op": "start", "action": "apply"})
        self.assertFalse(b["ok"])
        self.assertEqual(b["error"], "busy")
        self.assertEqual(b["job"], a["job"])
        c = r.handle({"op": "start", "action": "doctor"})   # read-only: fine meanwhile
        self.assertTrue(c["ok"])
        self.wait(r, a["job"])
        self.assertTrue(r.handle({"op": "start", "action": "apply"})["ok"])

    def test_call_and_password(self):
        r = runner.Runner()
        a = r.handle({"op": "call", "action": "password"})
        self.assertTrue(a["ok"])
        self.assertIn("args: password", a["out"])
        self.assertEqual(r.handle({"op": "jobs"})["jobs"], [])   # never kept as a job
        with self.assertRaises(runner.Refused):
            r.handle({"op": "call", "action": "update"})

    def test_secret_outputs_never_jobs(self):
        # The BipPic password and the recovery kit: quick calls only (the page asks its password first),
        # never jobs, whose output stays in memory for anyone signed in to read back.
        r = runner.Runner()
        for a in ("password", "buddy_kit"):
            with self.assertRaises(runner.Refused):
                r.handle({"op": "start", "action": a})
        a = r.handle({"op": "call", "action": "buddy_kit", "args": {"id": "alex"}})
        self.assertIn("args: buddy kit alex --stdout", a["out"])
        self.assertEqual(r.handle({"op": "jobs"})["jobs"], [])

    def test_buddy_join_code_hidden(self):
        r = runner.Runner()
        code = "bipbuddy1." + "B" * 60
        a = r.handle({"op": "start", "action": "buddy_join", "args": {}, "secrets": {"code": code}})
        out = self.wait(r, a["job"])
        self.assertIn("args: buddy join", out["data"])
        self.assertNotIn(code, out["data"])


if __name__ == "__main__":
    unittest.main()
