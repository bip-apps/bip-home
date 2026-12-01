# Tests for the Bip box files (box/, docs/box.md): the cloud-init files parse, the Raspberry Pi
# user-data and the mini-PC autoinstall carry the same settings, and nothing in them sets a password
# or exposes anything. Run: python -m pytest tests/test_box.py   (needs PyYAML; skipped without it)
import os
import shutil
import subprocess
import unittest

try:
    import yaml
except ImportError:  # pragma: no cover
    yaml = None

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
BOX = os.path.join(ROOT, "box")


def read(*p):
    with open(os.path.join(BOX, *p), encoding="utf-8") as f:
        return f.read()


def bash_works():
    """A working bash (on Windows, `bash` may be WSL's launcher without a distribution)."""
    if not shutil.which("bash"):
        return False
    try:
        return subprocess.run(["bash", "-c", "exit 0"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                              timeout=20).returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


def walk_keys(node):
    if isinstance(node, dict):
        for k, v in node.items():
            yield k
            yield from walk_keys(v)
    elif isinstance(node, list):
        for v in node:
            yield from walk_keys(v)


@unittest.skipIf(yaml is None, "PyYAML not installed")
class BoxFilesTest(unittest.TestCase):
    def setUp(self):
        self.pi_text = read("user-data")
        self.mini_text = read("mini-pc", "autoinstall.yaml")
        self.pi = yaml.safe_load(self.pi_text)
        self.mini = yaml.safe_load(self.mini_text)

    def test_cloud_config_headers(self):
        self.assertTrue(self.pi_text.startswith("#cloud-config\n"))
        self.assertTrue(self.mini_text.startswith("#cloud-config\n"))
        self.assertNotIn("\r", self.pi_text)

    def test_cidata_copy_is_identical(self):
        self.assertEqual(read("mini-pc", "cidata", "user-data"), self.mini_text)
        self.assertEqual(read("mini-pc", "cidata", "meta-data"), "")

    def test_same_settings_on_pi_and_mini_pc(self):
        self.assertEqual(self.mini["autoinstall"]["user-data"], self.pi)

    def test_no_password_anywhere(self):
        for doc in (self.pi, self.mini):
            keys = set(walk_keys(doc))
            for bad in ("passwd", "password", "plain_text_passwd", "hashed_passwd", "chpasswd", "identity"):
                self.assertNotIn(bad, keys)
        self.assertIs(self.pi["ssh_pwauth"], False)
        self.assertIs(self.pi["disable_root"], True)
        (user,) = self.pi["users"]
        self.assertEqual(user["name"], "bip")
        self.assertIs(user["lock_passwd"], True)
        self.assertIs(self.mini["autoinstall"]["ssh"]["allow-pw"], False)

    def test_box_basics(self):
        self.assertEqual(self.pi["hostname"], "bip")
        for p in ("avahi-daemon", "unattended-upgrades"):
            self.assertIn(p, self.pi["packages"])
        files = {f["path"]: f for f in self.pi["write_files"]}
        self.assertIn("/etc/bip-box/box", files)
        unit = files["/etc/systemd/system/bip-box-install.service"]["content"]
        self.assertIn("ConditionPathExists=!/etc/systemd/system/bip-box.service", unit)
        self.assertIn("Restart=on-failure", unit)
        script = files["/usr/local/sbin/bip-box-install"]
        self.assertEqual(script["permissions"], "0755")
        self.assertIn('exec bash "$f" --box', script["content"])
        self.assertIn("https://raw.githubusercontent.com/bip-apps/bip-home/main/install.sh", script["content"])
        self.assertIn(["systemctl", "start", "--no-block", "bip-box-install.service"], self.pi["runcmd"])
        ai = self.mini["autoinstall"]
        self.assertEqual(ai["version"], 1)
        self.assertEqual(ai["updates"], "all")

    @unittest.skipIf(not bash_works(), "no bash")
    def test_first_boot_script_syntax(self):
        files = {f["path"]: f for f in self.pi["write_files"]}
        r = subprocess.run(["bash", "-n"], input=files["/usr/local/sbin/bip-box-install"]["content"].encode(),
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_settings_file(self):
        text = read("bip-box.txt")
        lines = [ln for ln in text.splitlines() if ln and not ln.startswith("#")]
        self.assertEqual(lines, ["setup_code=", "ssh_key="])   # shipped empty: no shared default code


if __name__ == "__main__":
    unittest.main()
