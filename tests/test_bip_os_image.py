import os
from pathlib import Path
import subprocess
import tempfile
import unittest
import json

ROOT = Path(__file__).resolve().parents[1]

class BipOSImageTests(unittest.TestCase):
    def test_pinned_vendor_artifact(self):
        base = json.loads((ROOT / "box/os/profile.json").read_text())["base"]
        self.assertRegex(base["base_image_url"],
            r"^https://cloud-images\.ubuntu\.com/releases/noble/release-[0-9]{8}/ubuntu-24\.04-server-cloudimg-amd64\.img$")
        self.assertRegex(base["base_image_digest"], r"^[0-9a-f]{64}$")
        self.assertEqual(base["signing_fingerprint"], "D2EB44626FDDC30B513D5BB71A5D6C4C7DB87C81")

    def test_scripts_parse(self):
        for script, shell in (
            ("tools/build-bip-os-vm.sh", "bash"),
            ("tools/test-bip-os-vm-boot.sh", "bash"),
            ("box/os/vm-customize-guest.sh", "sh"),
            ("box/os/vm-boot-check.sh", "sh"),
        ):
            subprocess.run([shell, "-n", str(ROOT / script)], check=True)

    def test_build_and_boot_refuse_non_ci(self):
        env = dict(os.environ)
        env.pop("GITHUB_ACTIONS", None)
        env.pop("RUNNER_OS", None)
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / "never-created"
            for script in ("tools/build-bip-os-vm.sh", "tools/test-bip-os-vm-boot.sh"):
                run = subprocess.run(["bash", str(ROOT / script), str(target)],
                    env=env, capture_output=True, text=True)
                self.assertNotEqual(run.returncode, 0)
                self.assertIn("disposable", run.stderr)
                self.assertFalse(target.exists())

if __name__ == "__main__":
    unittest.main(verbosity=2)
