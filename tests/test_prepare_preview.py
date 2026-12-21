import importlib.util
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

path = Path(__file__).resolve().parents[1] / "tools/prepare_preview.py"
spec = importlib.util.spec_from_file_location("preview", path)
preview = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = preview
spec.loader.exec_module(preview)


class PreviewTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.old = self.root / "old.apk"
        self.new = self.root / "new.apk"
        self.old.write_bytes(b"old")
        self.new.write_bytes(b"new")
        self.out = self.root / "staging"
        self.package = "app.bippic"
        self.cert = "a" * 64
        self.old_code = 10
        self.new_code = 11
        self.new_package = self.package
        self.new_cert = self.cert
        self.debug = False

    def fake_tool(self, command):
        candidate = Path(command[-1]).name == "candidate.apk"
        if command[0] == "apksigner":
            cert = self.new_cert if candidate else self.cert
            if self.debug and candidate:
                return f"Signer #1 certificate DN: CN=Android Debug\nSigner #1 certificate SHA-256 digest: {cert}\n"
            return f"Signer #1 certificate SHA-256 digest: {cert}\n"
        pkg = self.new_package if candidate else self.package
        code = self.new_code if candidate else self.old_code
        return f"package: name='{pkg}' versionCode='{code}' versionName='1.0.{code}' platformBuildVersionName='17'\n"

    def prepare(self, layout="bippic-phone", installed=10):
        with patch.object(preview, "run_checked", side_effect=self.fake_tool):
            return preview.prepare(baseline_path=self.old, candidate_path=self.new,
                package=self.package, installed_build=installed, pin=self.cert,
                source_commit="b"*40, layout=layout, output=self.out, apksigner="apksigner", aapt2="aapt2")

    def test_bippic_metadata(self):
        evidence = self.prepare()
        self.assertEqual((self.out/"BipPic.apk").read_bytes(), self.new.read_bytes())
        data = json.loads((self.out/"version.json").read_text())
        self.assertEqual(data, {"versionName":"1.0.11","versionCode":11,"sha256":preview.digest(self.new)})
        self.assertEqual(evidence["device_acceptance"], "pending")
        self.assertEqual(evidence["deployment"], "not_performed")

    def test_bipplay_metadata(self):
        self.prepare("bipplay-phone")
        self.assertEqual(json.loads((self.out/"phone.json").read_text())["build"], 11)
        self.assertTrue((self.out/"phone.apk").is_file())

    def test_bipplay_tv_metadata(self):
        self.prepare("bipplay-tv")
        self.assertEqual(json.loads((self.out/"tv.json").read_text())["version"], "1.0.11")
        self.assertTrue((self.out/"tv.apk").is_file())

    def test_bippic_tv_no_invented_update_manifest(self):
        self.prepare("bippic-tv")
        self.assertEqual({p.name for p in self.out.iterdir()}, {"BipPic-TV.apk","release-evidence.json"})

    def reject(self):
        with self.assertRaises(preview.Rejected):
            self.prepare()
        self.assertFalse(self.out.exists())

    def test_wrong_package(self):
        self.new_package = "app.other"
        self.reject()

    def test_wrong_certificate(self):
        self.new_cert = "c"*64
        self.reject()

    def test_same_build(self):
        self.new_code = self.old_code
        self.reject()

    def test_older_build(self):
        self.new_code = 9
        self.reject()

    def test_debug_certificate(self):
        self.debug = True
        self.reject()

    def test_baseline_not_installed_build(self):
        with self.assertRaises(preview.Rejected):
            self.prepare(installed=12)
        self.assertFalse(self.out.exists())

    def test_collision_does_not_overwrite(self):
        self.out.mkdir()
        sentinel = self.out/"existing"
        sentinel.write_text("preserve")
        with self.assertRaises(preview.Rejected):
            self.prepare()
        self.assertEqual(sentinel.read_text(),"preserve")

    def test_unverifiable_apk(self):
        with patch.object(preview, "run_checked", side_effect=preview.Rejected("invalid signature")):
            with self.assertRaises(preview.Rejected):
                preview.prepare(baseline_path=self.old,candidate_path=self.new,package=self.package,
                    installed_build=10,pin=self.cert,source_commit="b"*40,layout="bippic-phone",
                    output=self.out,apksigner="apksigner",aapt2="aapt2")
        self.assertFalse(self.out.exists())

    def test_multi_signer_rejected(self):
        with patch.object(preview, "run_checked", return_value="Signer #1 certificate SHA-256 digest: "+"a"*64+"\nSigner #2 certificate SHA-256 digest: "+"b"*64):
            with self.assertRaises(preview.Rejected):
                preview.inspect_apk(self.old, "apksigner", "aapt2")


if __name__ == "__main__":
    unittest.main()
